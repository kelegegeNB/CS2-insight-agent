import { useState, useEffect, useCallback, useRef, createContext, useContext } from "react";
import { X, CheckCircle, AlertCircle, Info, Loader2 } from "lucide-react";

const ToastContext = createContext(null);

const TOAST_ICONS = {
  success: CheckCircle,
  error: AlertCircle,
  info: Info,
  loading: Loader2,
};

const TOAST_STYLES = {
  success: "border-emerald-500/30 bg-emerald-950/80 text-emerald-200",
  error: "border-rose-500/30 bg-rose-950/80 text-rose-200",
  info: "border-cs2-orange/30 bg-cs2-orange/10 text-cs2-orange-light",
  loading: "border-blue-500/30 bg-blue-950/80 text-blue-200",
};

function ToastItem({ toast, onRemove }) {
  const [exiting, setExiting] = useState(false);
  const timerRef = useRef(null);

  const remove = useCallback(() => {
    setExiting(true);
    setTimeout(() => onRemove(toast.id), 200);
  }, [toast.id, onRemove]);

  useEffect(() => {
    if (toast.type === "loading") return;
    const duration = toast.duration || 4000;
    timerRef.current = window.setTimeout(remove, duration);
    return () => window.clearTimeout(timerRef.current);
  }, [toast.type, toast.duration, remove]);

  const Icon = TOAST_ICONS[toast.type] || TOAST_ICONS.info;

  return (
    <div
      className={`pointer-events-auto flex max-w-sm items-start gap-2.5 rounded-lg border px-3.5 py-2.5 shadow-xl glass-effect ${
        TOAST_STYLES[toast.type] || TOAST_STYLES.info
      } ${exiting ? "animate-toast-out" : "animate-toast-in"}`}
      role="alert"
    >
      <Icon className={`h-4 w-4 shrink-0 mt-0.5 ${toast.type === "loading" ? "animate-spin" : ""}`} />
      <p className="min-w-0 flex-1 text-[12px] leading-relaxed break-words">{toast.message}</p>
      {toast.type !== "loading" && (
        <button
          type="button"
          onClick={remove}
          className="shrink-0 rounded p-0.5 opacity-60 hover:opacity-100 transition-opacity"
        >
          <X className="h-3.5 w-3.5" />
        </button>
      )}
    </div>
  );
}

export function ToastProvider({ children }) {
  const [toasts, setToasts] = useState([]);
  const idRef = useRef(0);

  const addToast = useCallback((message, type = "info", duration) => {
    const id = ++idRef.current;
    setToasts((prev) => [...prev.slice(-7), { id, message, type, duration }]);
    return id;
  }, []);

  const removeToast = useCallback((id) => {
    setToasts((prev) => prev.filter((t) => t.id !== id));
  }, []);

  const toast = useCallback(
    (message, opts = {}) => addToast(message, opts.type || "info", opts.duration),
    [addToast]
  );
  toast.success = (msg, opts) => addToast(msg, "success", opts?.duration);
  toast.error = (msg, opts) => addToast(msg, "error", opts?.duration);
  toast.info = (msg, opts) => addToast(msg, "info", opts?.duration);
  toast.loading = (msg) => addToast(msg, "loading");

  return (
    <ToastContext.Provider value={toast}>
      {children}
      <div className="pointer-events-none fixed right-4 top-4 z-[200] flex flex-col gap-2">
        {toasts.map((t) => (
          <ToastItem key={t.id} toast={t} onRemove={removeToast} />
        ))}
      </div>
    </ToastContext.Provider>
  );
}

export function useToast() {
  const ctx = useContext(ToastContext);
  if (!ctx) throw new Error("useToast must be used within ToastProvider");
  return ctx;
}
