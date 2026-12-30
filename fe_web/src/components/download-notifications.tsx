"use client";

import { useEffect, useState } from "react";
import { useLocale } from "@/lib/i18n";

export type DownloadToastPhase = "active" | "done" | "error";

export type DownloadToastItem = {
  id: string;
  filename: string;
  phase: DownloadToastPhase;
  detail?: string;
};

const DOWNLOAD_EVENT = "deepct:download-notification";

function emitDownloadEvent(item: DownloadToastItem) {
  if (typeof window === "undefined") return;
  window.dispatchEvent(new CustomEvent<DownloadToastItem>(DOWNLOAD_EVENT, { detail: item }));
}

export function notifyDownloadStart(id: string, filename: string, detail?: string) {
  emitDownloadEvent({ id, filename, phase: "active", detail });
}

export function notifyDownloadComplete(id: string, filename: string, detail?: string) {
  emitDownloadEvent({ id, filename, phase: "done", detail });
  if (
    typeof window !== "undefined" &&
    "Notification" in window &&
    window.Notification.permission === "granted"
  ) {
    try {
      new window.Notification("DeepCT-AI · Unduhan selesai", {
        body: detail ? `${filename} — ${detail}` : filename,
        icon: "/assets/BRIN_Logo.ico",
      });
    } catch {
      // Browser notification is purely optional enhancement.
    }
  }
}

export function notifyDownloadError(id: string, filename: string, detail: string) {
  emitDownloadEvent({ id, filename, phase: "error", detail });
}

/**
 * Global floating download notification center mounted once in RootLayout.
 * Gives immediate visual feedback for every website download (prediction ZIPs,
 * activity CSV exports, and mobile APK downloads).
 */
export function DownloadNotificationCenter() {
  const { tr } = useLocale();
  const [items, setItems] = useState<DownloadToastItem[]>([]);

  useEffect(() => {
    const timers = new Map<string, number>();

    const onDownload = (event: Event) => {
      const detail = (event as CustomEvent<DownloadToastItem>).detail;
      if (!detail || !detail.id) return;

      const existingTimer = timers.get(detail.id);
      if (existingTimer !== undefined) {
        window.clearTimeout(existingTimer);
        timers.delete(detail.id);
      }

      setItems((prev) => {
        const next = prev.filter((item) => item.id !== detail.id);
        return [...next.slice(-3), detail];
      });

      if (detail.phase === "done" || detail.phase === "error") {
        const timeout = window.setTimeout(() => {
          setItems((prev) => prev.filter((item) => item.id !== detail.id));
          timers.delete(detail.id);
        }, detail.phase === "done" ? 6000 : 8000);
        timers.set(detail.id, timeout);
      }
    };

    window.addEventListener(DOWNLOAD_EVENT, onDownload);
    return () => {
      window.removeEventListener(DOWNLOAD_EVENT, onDownload);
      for (const timer of timers.values()) {
        window.clearTimeout(timer);
      }
      timers.clear();
    };
  }, []);

  if (items.length === 0) return null;

  return (
    <div className="dl-toast-stack" role="region" aria-label={tr("Notifikasi unduhan", "Download notifications")}>
      {items.map((item) => {
        const heading =
          item.phase === "active"
            ? tr("Menyiapkan unduhan…", "Preparing download…")
            : item.phase === "done"
              ? tr("Unduhan dimulai", "Download started")
              : tr("Unduhan gagal", "Download failed");
        const fallbackDetail =
          item.phase === "done"
            ? tr("Periksa folder Unduhan browser Anda.", "Check your browser Downloads folder.")
            : "";
        return (
          <div
            key={item.id}
            className={`dl-toast dl-toast--${item.phase}`}
            role={item.phase === "error" ? "alert" : "status"}
            aria-live="polite"
          >
            <span className="dl-toast__icon" aria-hidden="true">
              {item.phase === "active" ? (
                <span className="ui-spinner ui-spinner--sm" />
              ) : item.phase === "done" ? (
                "✓"
              ) : (
                "!"
              )}
            </span>
            <div className="dl-toast__body">
              <strong>{heading}</strong>
              <span className="dl-toast__file">{item.filename}</span>
              {(item.detail || fallbackDetail) && (
                <small>{item.detail || fallbackDetail}</small>
              )}
            </div>
            <button
              type="button"
              className="dl-toast__close"
              aria-label={tr("Tutup", "Close")}
              onClick={() => setItems((prev) => prev.filter((row) => row.id !== item.id))}
            >
              ×
            </button>
          </div>
        );
      })}
    </div>
  );
}
