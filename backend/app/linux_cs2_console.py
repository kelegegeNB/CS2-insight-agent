"""Linux: focus CS2 and inject lines into the developer console.

Uses xdotool to find the CS2 window, bring it to focus, and simulate
keyboard input for console command injection.  This is the Linux
equivalent of win_cs2_console.py which uses SendInput / PostMessage on
Windows.

Requirements:
  - xdotool (apt install xdotool / dnf install xdotool)
  - X11 display (CS2 on Linux runs under X11 or XWayland)
  - CS2 launched with -console so the developer console is accessible

Fallback for non-Linux: all functions return False / 0 (same pattern as
win_cs2_console.py on non-Windows).
"""

from __future__ import annotations

import logging
import os
import shutil
import subprocess
import sys
import time

logger = logging.getLogger(__name__)

__all__ = [
    "find_cs2_hwnd",
    "ensure_cs2_foreground",
    "inject_console_command",
    "inject_console_sequence",
    "send_cs2_space_taps",
]

_XDOTOOL_AVAILABLE: bool | None = None


def _check_xdotool() -> bool:
    global _XDOTOOL_AVAILABLE
    if _XDOTOOL_AVAILABLE is None:
        _XDOTOOL_AVAILABLE = shutil.which("xdotool") is not None
        if not _XDOTOOL_AVAILABLE:
            logger.warning("xdotool not found — console injection will not work. Install: sudo apt install xdotool")
    return _XDOTOOL_AVAILABLE


def _run_xdotool(*args: str, timeout: float = 10.0) -> str:
    result = subprocess.run(
        ["xdotool", *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )
    return (result.stdout or "").strip()


if sys.platform != "linux":
    def find_cs2_hwnd() -> int:
        return 0

    def ensure_cs2_foreground(timeout: float = 3.0) -> bool:
        return False

    def inject_console_command(cmd: str, *, skip_console_toggle: bool = False) -> bool:
        return False

    def send_cs2_space_taps(count: int) -> bool:
        return False

    def inject_console_sequence(
        lines: list[str],
        *,
        skip_console_toggle: bool = False,
        close_console: bool = True,
    ) -> bool:
        return False

else:

    _CS2_WINDOW_PATTERNS = [
        "Counter-Strike 2",
        "Counter-Strike",
        "cs2",
    ]

    def _console_toggle_key() -> str:
        raw = (os.environ.get("CS2_INSIGHT_CONSOLE_TOGGLE_KEY") or "F10").strip().upper()
        key_map = {
            "`": "grave",
            "~": "grave",
            "OEM_3": "grave",
            "F1": "F1", "F2": "F2", "F3": "F3", "F4": "F4",
            "F5": "F5", "F6": "F6", "F7": "F7", "F8": "F8",
            "F9": "F9", "F10": "F10", "F11": "F11", "F12": "F12",
        }
        return key_map.get(raw, "F10")

    def find_cs2_hwnd() -> int:
        if not _check_xdotool():
            return 0
        try:
            for pattern in _CS2_WINDOW_PATTERNS:
                out = _run_xdotool("search", "--name", pattern)
                if out:
                    for wid_str in out.splitlines():
                        wid_str = wid_str.strip()
                        if wid_str.isdigit():
                            wid = int(wid_str)
                            name_out = _run_xdotool("getwindowname", str(wid))
                            if name_out and "Counter-Strike" in name_out:
                                low = name_out.lower()
                                if any(x in low for x in ("obs ", "obs studio", "streamlabs")):
                                    continue
                                return wid
            out = _run_xdotool("search", "--class", "cs2")
            if out:
                for wid_str in out.splitlines():
                    wid_str = wid_str.strip()
                    if wid_str.isdigit():
                        return int(wid_str)
        except Exception as e:
            logger.debug("xdotool search failed: %s", e)
        return 0

    def ensure_cs2_foreground(timeout: float = 3.0) -> bool:
        if not _check_xdotool():
            return False
        wid = find_cs2_hwnd()
        if not wid:
            logger.error("未找到 Counter-Strike 窗口，无法切到前台")
            return False
        deadline = time.monotonic() + max(0.1, float(timeout))
        while time.monotonic() < deadline:
            try:
                _run_xdotool("windowactivate", "--sync", str(wid), timeout=3.0)
                _run_xdotool("windowfocus", "--sync", str(wid), timeout=3.0)
                _run_xdotool("windowraise", str(wid))
                time.sleep(0.1)
                active = _run_xdotool("getactivewindow")
                if active and int(active.strip()) == wid:
                    return True
            except Exception as e:
                logger.debug("xdotool focus attempt failed: %s", e)
            time.sleep(0.2)
        logger.warning("CS2 前台确认超时: wid=%s timeout=%.2fs", wid, timeout)
        return False

    def _xdotool_type_text(text: str, window_id: int, delay_ms: int = 12) -> None:
        _run_xdotool("windowactivate", "--sync", str(window_id), timeout=3.0)
        _run_xdotool("type", "--delay", str(delay_ms), "--window", str(window_id), text)

    def _xdotool_key(key: str, window_id: int) -> None:
        _run_xdotool("key", "--window", str(window_id), key)

    def _xdotool_key_sequence(keys: str, window_id: int, delay_ms: int = 50) -> None:
        _run_xdotool("key", "--delay", str(delay_ms), "--window", str(window_id), keys)

    def send_cs2_space_taps(count: int) -> bool:
        n = max(0, int(count))
        if n <= 0:
            return True
        if not _check_xdotool():
            return False
        wid = find_cs2_hwnd()
        if not wid:
            logger.error("未找到 Counter-Strike 窗口，无法发送空格 (demo UI)")
            return False
        try:
            focus_timeout = max(0.2, float((os.environ.get("CS2_INSIGHT_FOREGROUND_TIMEOUT_SEC") or "4.0").strip()))
        except ValueError:
            focus_timeout = 4.0
        if not ensure_cs2_foreground(focus_timeout):
            return False
        time.sleep(0.15)
        try:
            between = max(0.02, float((os.environ.get("CS2_INSIGHT_SPEC_PRIME_SPACE_GAP") or "0.09").strip()))
        except ValueError:
            between = 0.09
        for _ in range(n):
            _xdotool_key("space", wid)
            time.sleep(between)
        return True

    def inject_console_sequence(
        lines: list[str],
        *,
        skip_console_toggle: bool = False,
        close_console: bool = True,
    ) -> bool:
        cmds = [ln.strip() for ln in lines if ln and str(ln).strip()]
        if not cmds:
            return True
        if not _check_xdotool():
            return False
        wid = find_cs2_hwnd()
        if not wid:
            logger.error("未找到 Counter-Strike 窗口，无法注入控制台命令")
            return False
        try:
            focus_timeout = max(0.2, float((os.environ.get("CS2_INSIGHT_FOREGROUND_TIMEOUT_SEC") or "4.0").strip()))
        except ValueError:
            focus_timeout = 4.0
        if not ensure_cs2_foreground(focus_timeout):
            return False
        time.sleep(0.12)
        if not skip_console_toggle:
            toggle_key = _console_toggle_key()
            _xdotool_key(toggle_key, wid)
            time.sleep(0.25)
        for cmd in cmds:
            _xdotool_type_text(cmd, wid, delay_ms=8)
            time.sleep(0.03)
            _xdotool_key("Return", wid)
            time.sleep(0.12)
        if close_console and not os.environ.get("CS2_INSIGHT_SKIP_CONSOLE_CLOSE", "").strip().lower() in (
            "1", "true", "yes",
        ):
            time.sleep(0.06)
            close_cmd = (os.environ.get("CS2_INSIGHT_CONSOLE_CLOSE_CMD") or "hideconsole").strip() or "hideconsole"
            _xdotool_type_text(close_cmd, wid, delay_ms=8)
            time.sleep(0.03)
            _xdotool_key("Return", wid)
            time.sleep(0.08)
        return True

    def inject_console_command(cmd: str, *, skip_console_toggle: bool = False) -> bool:
        return inject_console_sequence([cmd], skip_console_toggle=skip_console_toggle)
