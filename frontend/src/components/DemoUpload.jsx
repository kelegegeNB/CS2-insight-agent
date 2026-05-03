import { useState, useCallback } from "react";
import { Upload, FileVideo, Zap } from "lucide-react";

function collectDemFiles(fileList) {
  if (!fileList?.length) return [];
  return Array.from(fileList).filter((f) => f.name?.toLowerCase().endsWith(".dem"));
}

export default function DemoUpload({ onUpload }) {
  const [dragOver, setDragOver] = useState(false);

  const handleDrop = useCallback(
    (e) => {
      e.preventDefault();
      setDragOver(false);
      const dems = collectDemFiles(e.dataTransfer.files);
      if (dems.length) onUpload(dems);
    },
    [onUpload]
  );

  const handleFileInput = useCallback(
    (e) => {
      const dems = collectDemFiles(e.target.files);
      if (dems.length) onUpload(dems);
      e.target.value = "";
    },
    [onUpload]
  );

  return (
    <div
      onDragOver={(e) => {
        e.preventDefault();
        setDragOver(true);
      }}
      onDragLeave={() => setDragOver(false)}
      onDrop={handleDrop}
      className={`relative flex flex-col items-center justify-center rounded-2xl border-2 border-dashed transition-all duration-300 cursor-pointer py-20 sm:py-24 gradient-border ${
        dragOver
          ? "border-cs2-orange bg-cs2-orange/5 shadow-[0_0_40px_rgba(255,140,0,0.12)] scale-[1.01]"
          : "border-cs2-border hover:border-cs2-orange/30 bg-cs2-bg-card card-hover"
      }`}
    >
      <input
        type="file"
        accept=".dem"
        multiple
        onChange={handleFileInput}
        className="absolute inset-0 h-full w-full cursor-pointer opacity-0"
      />

      <div
        className={`mb-5 flex h-20 w-20 items-center justify-center rounded-2xl transition-all duration-300 ${
          dragOver
            ? "bg-cs2-orange/20 scale-110"
            : "bg-cs2-bg-input"
        }`}
      >
        {dragOver ? (
          <FileVideo className="h-10 w-10 text-cs2-orange animate-fade-in" />
        ) : (
          <Upload className="h-10 w-10 text-cs2-text-secondary" />
        )}
      </div>

      <p className="mb-2 text-base font-bold tracking-wide">
        {dragOver ? (
          <span className="text-cs2-orange animate-fade-in">松开即可上传</span>
        ) : (
          <span className="text-zinc-200">拖拽 .dem 文件到此处</span>
        )}
      </p>
      <p className="text-xs text-cs2-text-secondary">或点击浏览 — 支持多选 / 批量导入</p>

      <div className="mt-8 flex items-center gap-3">
        <div className="h-px w-16 bg-gradient-to-r from-transparent to-cs2-border" />
        <div className="flex items-center gap-1.5">
          <Zap className="h-3 w-3 text-cs2-orange/60" />
          <span className="font-mono text-[10px] tracking-[0.2em] text-cs2-text-secondary uppercase">Demo 解析流水线</span>
        </div>
        <div className="h-px w-16 bg-gradient-to-l from-transparent to-cs2-border" />
      </div>

      <div className="mt-6 grid grid-cols-3 gap-4 text-center">
        <div className="animate-fade-in" style={{ animationDelay: "0.1s" }}>
          <div className="mx-auto mb-1.5 flex h-8 w-8 items-center justify-center rounded-lg bg-cs2-highlight/10">
            <span className="text-sm">🎯</span>
          </div>
          <p className="text-[10px] text-cs2-text-secondary">高光提取</p>
        </div>
        <div className="animate-fade-in" style={{ animationDelay: "0.2s" }}>
          <div className="mx-auto mb-1.5 flex h-8 w-8 items-center justify-center rounded-lg bg-cs2-fail/10">
            <span className="text-sm">💀</span>
          </div>
          <p className="text-[10px] text-cs2-text-secondary">下饭检测</p>
        </div>
        <div className="animate-fade-in" style={{ animationDelay: "0.3s" }}>
          <div className="mx-auto mb-1.5 flex h-8 w-8 items-center justify-center rounded-lg bg-fuchsia-500/10">
            <span className="text-sm">🎬</span>
          </div>
          <p className="text-[10px] text-cs2-text-secondary">OBS 导播</p>
        </div>
      </div>
    </div>
  );
}
