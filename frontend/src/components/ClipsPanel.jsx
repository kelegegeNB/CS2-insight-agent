import { useState, useEffect, useCallback } from "react";
import { Film, Download, Trash2, RefreshCw, Play, HardDrive, Clock } from "lucide-react";

function formatSize(mb) {
  if (mb >= 1024) return `${(mb / 1024).toFixed(1)} GB`;
  return `${mb} MB`;
}

function formatDate(ts) {
  if (!ts) return "";
  const d = new Date(ts * 1000);
  return d.toLocaleString("zh-CN", { month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" });
}

export default function ClipsPanel() {
  const [clips, setClips] = useState([]);
  const [loading, setLoading] = useState(false);
  const [playing, setPlaying] = useState(null);

  const fetchClips = useCallback(async () => {
    setLoading(true);
    try {
      const res = await fetch("/api/clips");
      const data = await res.json();
      setClips(data.clips || []);
    } catch {
      /* ignore */
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    fetchClips();
    const interval = setInterval(fetchClips, 15000);
    return () => clearInterval(interval);
  }, [fetchClips]);

  const handleDelete = async (filename) => {
    if (!window.confirm(`确定删除 ${filename}？`)) return;
    try {
      await fetch(`/api/clips/${encodeURIComponent(filename)}`, { method: "DELETE" });
      setClips((prev) => prev.filter((c) => c.filename !== filename));
      if (playing === filename) setPlaying(null);
    } catch {
      /* ignore */
    }
  };

  const totalSize = clips.reduce((sum, c) => sum + (c.size_mb || 0), 0);

  return (
    <div className="space-y-4">
      <div className="flex items-center justify-between">
        <div className="flex items-center gap-2">
          <Film className="h-4 w-4 text-cs2-orange" />
          <h3 className="text-sm font-bold text-zinc-200">视频片段</h3>
          <span className="rounded-full bg-cs2-bg-input px-2 py-0.5 text-[10px] font-mono text-cs2-text-secondary">
            {clips.length}
          </span>
        </div>
        <div className="flex items-center gap-3">
          <div className="flex items-center gap-1 text-[10px] text-cs2-text-secondary">
            <HardDrive className="h-3 w-3" />
            {formatSize(totalSize)}
          </div>
          <button
            type="button"
            onClick={fetchClips}
            disabled={loading}
            className="rounded-lg border border-cs2-border bg-cs2-bg-input px-2.5 py-1.5 text-[11px] text-zinc-400 transition-all hover:border-cs2-orange/30 hover:text-zinc-200 disabled:opacity-50"
          >
            <RefreshCw className={`h-3 w-3 ${loading ? "animate-spin" : ""}`} />
          </button>
        </div>
      </div>

      {clips.length === 0 ? (
        <div className="flex flex-col items-center justify-center rounded-xl border border-dashed border-cs2-border py-12 text-center">
          <Film className="mb-3 h-10 w-10 text-cs2-text-secondary/30" />
          <p className="text-xs text-cs2-text-secondary">暂无视频片段</p>
          <p className="mt-1 text-[10px] text-cs2-text-secondary/60">录制完成后将自动生成 MP4</p>
        </div>
      ) : (
        <div className="grid gap-2.5">
          {clips.map((clip) => (
            <div
              key={clip.filename}
              className="group flex items-center gap-3 rounded-xl border border-cs2-border bg-cs2-bg-card p-3 transition-all hover:border-cs2-orange/20 card-hover"
            >
              <button
                type="button"
                onClick={() => setPlaying(playing === clip.filename ? null : clip.filename)}
                className="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg bg-cs2-orange/10 text-cs2-orange transition-all hover:bg-cs2-orange/20 hover:scale-105"
              >
                <Play className="h-4 w-4" />
              </button>

              <div className="min-w-0 flex-1">
                <p className="truncate text-xs font-medium text-zinc-200" title={clip.filename}>
                  {clip.filename}
                </p>
                <div className="mt-1 flex items-center gap-3 text-[10px] text-cs2-text-secondary">
                  <span className="flex items-center gap-1">
                    <HardDrive className="h-2.5 w-2.5" />
                    {formatSize(clip.size_mb)}
                  </span>
                  <span className="flex items-center gap-1">
                    <Clock className="h-2.5 w-2.5" />
                    {formatDate(clip.modified_at)}
                  </span>
                </div>
              </div>

              <div className="flex shrink-0 items-center gap-1.5">
                <a
                  href={`/api/clips/${encodeURIComponent(clip.filename)}`}
                  download
                  className="rounded-lg border border-cs2-border bg-cs2-bg-input p-2 text-zinc-400 transition-all hover:border-cs2-orange/30 hover:text-cs2-orange"
                  title="下载 MP4"
                >
                  <Download className="h-3.5 w-3.5" />
                </a>
                <button
                  type="button"
                  onClick={() => handleDelete(clip.filename)}
                  className="rounded-lg border border-cs2-border bg-cs2-bg-input p-2 text-zinc-400 transition-all hover:border-red-500/30 hover:text-red-400"
                  title="删除"
                >
                  <Trash2 className="h-3.5 w-3.5" />
                </button>
              </div>
            </div>
          ))}
        </div>
      )}

      {playing && (
        <div className="overflow-hidden rounded-xl border border-cs2-border bg-black animate-scale-in">
          <video
            src={`/api/clips/${encodeURIComponent(playing)}`}
            controls
            autoPlay
            className="w-full"
            style={{ maxHeight: "360px" }}
          />
        </div>
      )}
    </div>
  );
}
