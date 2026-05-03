"""FFmpeg 视频处理模块 — 自动转码 MP4 / 片段剪辑 / 缩略图生成

录制完成后自动将 OBS 输出（MKV/FLV 等）转码为 MP4 (H.264 + AAC)，
确保浏览器可直接播放。同时支持按时间裁剪片段和生成缩略图。

依赖: ffmpeg (系统安装)
"""

from __future__ import annotations

import asyncio
import logging
import os
import shutil
import subprocess
import time
from pathlib import Path
from typing import Optional

logger = logging.getLogger(__name__)

MP4_OUTPUT_DIR_NAME = "clips"

_FFMPEG_AVAILABLE: bool | None = None


def check_ffmpeg() -> bool:
    global _FFMPEG_AVAILABLE
    if _FFMPEG_AVAILABLE is None:
        _FFMPEG_AVAILABLE = shutil.which("ffmpeg") is not None
        if not _FFMPEG_AVAILABLE:
            logger.warning("ffmpeg not found — MP4 conversion will be disabled. Install: sudo apt install ffmpeg")
    return _FFMPEG_AVAILABLE


def get_clips_dir() -> Path:
    base = Path(os.environ.get("CS2_INSIGHT_LOG_DIR", "/opt/cs2-insight/logs")).parent
    clips = base / MP4_OUTPUT_DIR_NAME
    clips.mkdir(parents=True, exist_ok=True)
    return clips


def _ffmpeg_cmd() -> list[str]:
    return ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]


async def convert_to_mp4(
    source: Path,
    *,
    output_path: Optional[Path] = None,
    crf: int = 20,
    preset: str = "medium",
    audio_bitrate: str = "192k",
    copy_streams: bool = False,
    timeout: float = 600.0,
) -> Optional[Path]:
    if not check_ffmpeg():
        logger.warning("ffmpeg 不可用，跳过 MP4 转码: %s", source)
        return None

    if not source.is_file():
        logger.error("源文件不存在: %s", source)
        return None

    if output_path is None:
        output_path = get_clips_dir() / f"{source.stem}.mp4"

    if source.suffix.lower() == ".mp4" and copy_streams:
        if source.resolve() == output_path.resolve():
            return source
        try:
            shutil.copy2(source, output_path)
            logger.info("MP4 直接复制: %s -> %s", source, output_path)
            return output_path
        except OSError as e:
            logger.warning("MP4 复制失败: %s", e)
            return None

    if source.suffix.lower() == ".mp4" and not copy_streams:
        try:
            probe = await _probe_format(source)
            if probe.get("needs_reencode", False) is False:
                try:
                    await _remux_to_mp4(source, output_path, timeout=60.0)
                    return output_path
                except Exception:
                    pass
        except Exception:
            pass

    cmd = _ffmpeg_cmd() + [
        "-i", str(source),
        "-c:v", "libx264",
        "-crf", str(crf),
        "-preset", preset,
        "-c:a", "aac",
        "-b:a", audio_bitrate,
        "-movflags", "+faststart",
        "-pix_fmt", "yuv420p",
        str(output_path),
    ]

    logger.info("转码 MP4: %s -> %s (crf=%d preset=%s)", source, output_path, crf, preset)
    start = time.monotonic()

    try:
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            _, stderr = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()
            logger.error("转码超时 (%.0fs): %s", timeout, source)
            return None

        elapsed = time.monotonic() - start

        if proc.returncode != 0:
            err_msg = stderr.decode(errors="replace")[:500] if stderr else ""
            logger.error("转码失败 (rc=%d, %.1fs): %s\n%s", proc.returncode, elapsed, source, err_msg)
            if output_path.exists():
                output_path.unlink(missing_ok=True)
            return None

        if not output_path.is_file():
            logger.error("转码完成但输出文件不存在: %s", output_path)
            return None

        size_mb = output_path.stat().st_size / (1024 * 1024)
        logger.info("转码完成: %.1fs, %.1fMB -> %s", elapsed, size_mb, output_path)
        return output_path

    except Exception as e:
        logger.error("转码异常: %s -> %s", source, e)
        if output_path.exists():
            output_path.unlink(missing_ok=True)
        return None


async def _remux_to_mp4(source: Path, output_path: Path, timeout: float = 60.0) -> Optional[Path]:
    cmd = _ffmpeg_cmd() + [
        "-i", str(source),
        "-c", "copy",
        "-movflags", "+faststart",
        str(output_path),
    ]
    proc = await asyncio.create_subprocess_exec(
        *cmd,
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.PIPE,
    )
    try:
        _, stderr = await asyncio.wait_for(proc.communicate(), timeout=timeout)
    except asyncio.TimeoutError:
        proc.kill()
        await proc.wait()
        raise RuntimeError(f"remux 超时: {source}")

    if proc.returncode != 0:
        err_msg = stderr.decode(errors="replace")[:300] if stderr else ""
        raise RuntimeError(f"remux 失败 (rc={proc.returncode}): {err_msg}")

    return output_path


async def _probe_format(source: Path) -> dict:
    if not shutil.which("ffprobe"):
        return {"needs_reencode": True}
    cmd = [
        "ffprobe", "-v", "quiet", "-print_format", "json",
        "-show_streams", "-show_format", str(source),
    ]
    proc = await asyncio.create_subprocess_exec(
        *cmd,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL,
    )
    stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=15.0)
    if proc.returncode != 0:
        return {"needs_reencode": True}

    import json
    try:
        info = json.loads(stdout)
    except json.JSONDecodeError:
        return {"needs_reencode": True}

    streams = info.get("streams", [])
    has_h264 = any(s.get("codec_name") == "h264" for s in streams if s.get("codec_type") == "video")
    has_aac = any(s.get("codec_name") == "aac" for s in streams if s.get("codec_type") == "audio")
    return {"needs_reencode": not (has_h264 and has_aac), "streams": streams}


async def clip_segment(
    source: Path,
    start_sec: float,
    duration_sec: float,
    *,
    output_path: Optional[Path] = None,
    crf: int = 20,
    preset: str = "medium",
    timeout: float = 300.0,
) -> Optional[Path]:
    if not check_ffmpeg():
        return None
    if not source.is_file():
        return None
    if output_path is None:
        output_path = get_clips_dir() / f"{source.stem}_clip_{start_sec:.0f}s_{duration_sec:.0f}s.mp4"

    cmd = _ffmpeg_cmd() + [
        "-ss", f"{start_sec:.3f}",
        "-i", str(source),
        "-t", f"{duration_sec:.3f}",
        "-c:v", "libx264",
        "-crf", str(crf),
        "-preset", preset,
        "-c:a", "aac",
        "-b:a", "192k",
        "-movflags", "+faststart",
        "-pix_fmt", "yuv420p",
        str(output_path),
    ]

    proc = await asyncio.create_subprocess_exec(
        *cmd,
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.PIPE,
    )
    try:
        _, stderr = await asyncio.wait_for(proc.communicate(), timeout=timeout)
    except asyncio.TimeoutError:
        proc.kill()
        await proc.wait()
        return None

    if proc.returncode != 0:
        if output_path.exists():
            output_path.unlink(missing_ok=True)
        return None

    return output_path if output_path.is_file() else None


async def generate_thumbnail(
    source: Path,
    *,
    at_sec: float = 1.0,
    width: int = 320,
    output_path: Optional[Path] = None,
    timeout: float = 30.0,
) -> Optional[Path]:
    if not check_ffmpeg():
        return None
    if not source.is_file():
        return None
    if output_path is None:
        output_path = get_clips_dir() / f"{source.stem}_thumb.jpg"

    cmd = _ffmpeg_cmd() + [
        "-ss", f"{at_sec:.3f}",
        "-i", str(source),
        "-vframes", "1",
        "-vf", f"scale={width}:-1",
        "-q:v", "4",
        str(output_path),
    ]

    proc = await asyncio.create_subprocess_exec(
        *cmd,
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.DEVNULL,
    )
    try:
        await asyncio.wait_for(proc.communicate(), timeout=timeout)
    except asyncio.TimeoutError:
        proc.kill()
        await proc.wait()
        return None

    return output_path if output_path.is_file() else None


def list_clips() -> list[dict]:
    clips_dir = get_clips_dir()
    result: list[dict] = []
    for p in sorted(clips_dir.glob("*.mp4"), key=lambda x: x.stat().st_mtime, reverse=True):
        st = p.stat()
        result.append({
            "filename": p.name,
            "path": str(p),
            "size_bytes": st.st_size,
            "size_mb": round(st.st_size / (1024 * 1024), 1),
            "modified_at": st.st_mtime,
        })
    return result


def delete_clip(filename: str) -> bool:
    clips_dir = get_clips_dir()
    safe = Path(filename).name
    if not safe.lower().endswith(".mp4"):
        return False
    target = clips_dir / safe
    if not target.is_file():
        return False
    resolved = target.resolve()
    if not str(resolved).startswith(str(clips_dir.resolve())):
        return False
    target.unlink()
    return True
