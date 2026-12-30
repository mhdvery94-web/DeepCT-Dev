"use client";

import { useRef, useState } from "react";
import {
  notifyDownloadComplete,
  notifyDownloadError,
  notifyDownloadStart,
} from "@/components/download-notifications";
import { useLocale } from "@/lib/i18n";
import { startPredictionDownload } from "@/lib/prediction-download";

function inferFilename(path: string): string {
  const match = /\/predictions\/(\d+)\/download\/(results|complete)$/.exec(path);
  return match ? `${match[2]}_${match[1]}.zip` : "deepct_archive.zip";
}

export function PredictionDownload({
  path,
  children,
  className,
}: {
  path: string;
  children: React.ReactNode;
  className?: string;
}) {
  const { tr } = useLocale();
  const preparing = useRef(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function download() {
    if (preparing.current) return;
    preparing.current = true;
    setBusy(true);
    setError("");
    const filename = inferFilename(path);
    const toastId = `pred-${Date.now()}-${filename}`;
    notifyDownloadStart(
      toastId,
      filename,
      tr("Memverifikasi arsip ZIP di server…", "Preparing verified ZIP archive…"),
    );
    try {
      await startPredictionDownload(path);
      notifyDownloadComplete(
        toastId,
        filename,
        tr("Tersimpan ke folder Unduhan browser.", "Saving to your browser Downloads folder."),
      );
    } catch (reason) {
      const message =
        reason instanceof Error
          ? reason.message
          : tr("Gagal memulai unduhan.", "Unable to start download.");
      setError(message);
      notifyDownloadError(toastId, filename, message);
    } finally {
      preparing.current = false;
      setBusy(false);
    }
  }

  return (
    <span>
      <button
        type="button"
        className={className}
        disabled={busy}
        aria-busy={busy}
        onClick={() => void download()}
      >
        {busy ? tr("Menyiapkan unduhan…", "Preparing download…") : children}
      </button>
      <span aria-live="polite" role="status">
        {error}
      </span>
    </span>
  );
}
