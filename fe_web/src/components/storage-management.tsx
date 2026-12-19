"use client";

import { useCallback, useEffect, useState } from "react";
import { asRow, asRows, backend, bytes, display, type Row } from "@/lib/client-api";
import { Modal } from "@/components/modal";
import { useLocale } from "@/lib/i18n";

export function StorageManagement() {
  const { locale, t } = useLocale();
  const isId = locale === "id";
  const [report, setReport] = useState<Row>();
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [pending, setPending] = useState<{ path: string; prediction?: Row }>();
  const [confirmed, setConfirmed] = useState(false);

  const refresh = useCallback(async () => {
    try {
      setReport(asRow((await backend("/admin/storage")).data));
      setError("");
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : (isId ? "Gagal membaca penyimpanan." : "Unable to read storage."));
    } finally {
      setLoading(false);
    }
  }, [isId]);

  useEffect(() => { void Promise.resolve().then(refresh); }, [refresh]);

  function requestCleanup(path: string, prediction?: Row) {
    setError("");
    setPending({ path, prediction });
    setConfirmed(false);
  }

  async function cleanup() {
    if (!pending || !confirmed) return;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const result = await backend(pending.path, "POST", {});
      setMessage(result.message ?? (isId ? "Pembersihan selesai." : "Cleanup completed."));
      setPending(undefined);
      await refresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : (isId ? "Pembersihan gagal." : "Cleanup failed."));
    } finally {
      setBusy(false);
    }
  }

  const total = Number(report?.total_bytes);
  const used = Number(report?.used_bytes);
  const mounted = report?.mounted === true;
  const percent = mounted && total > 0 ? Math.min(100, Math.round((used / total) * 100)) : 0;

  return (
    <div className="data-module" aria-busy={loading || busy}>
      <div className="module-toolbar">
        <div className="module-actions">
          <button className="button button--secondary" disabled={busy} onClick={() => void refresh()}>
            {t("common.refresh")}
          </button>
          <button
            className="button button--primary"
            disabled={busy || !report || !mounted}
            onClick={() => requestCleanup("/admin/storage/cleanup")}
          >
            {isId ? "Bersihkan File Kedaluwarsa" : "Clean Expired Files"}
          </button>
        </div>
      </div>

      {error && <p className="form-message form-message--error" role="alert">{error}</p>}
      {message && <p className="form-message form-message--success" role="status">{message}</p>}
      {loading && !report && <p className="module-note" role="status">{t("common.loading")}</p>}

      {report && (
        <>
          {!mounted && (
            <p className="form-message form-message--error">
              {isId ? "Penyimpanan belum ter-mount." : "Storage volume is not mounted."}
            </p>
          )}
          <section className="storage-overview" aria-label="Disk space">
            <article><span>{isId ? "Ruang Kosong" : "Free Space"}</span><strong>{mounted ? bytes(report.free_bytes) : "—"}</strong></article>
            <article><span>{isId ? "Total Volume" : "Total Volume"}</span><strong>{mounted ? bytes(report.total_bytes) : "—"}</strong></article>
            <article><span>{isId ? "Terpakai" : "Used"}</span><strong>{mounted ? `${percent}%` : "—"}</strong><progress max={100} value={percent} /></article>
          </section>

          <section className="module-panel">
            <h2>{isId ? "Rincian Penggunaan" : "Usage Breakdown"}</h2>
            <div className="storage-breakdown">
              {Object.entries(asRow(report.breakdown))
                .filter(([key]) => key !== "id")
                .map(([key, value]) => (
                  <article key={key}>
                    <span>{key === "predictions" ? (isId ? "Prediksi" : "Predictions") : key === "evidence" ? (isId ? "Thumbnail" : "Evidence") : key === "temporary" ? (isId ? "Sementara" : "Temporary") : key.replaceAll("_", " ")}</span>
                    <strong>{bytes(value)}</strong>
                  </article>
                ))}
            </div>
          </section>

          <section className="module-panel">
            <h2>{isId ? "Prediksi Selesai" : "Finished Predictions"}</h2>
            <div className="module-table-wrap">
              <table className="module-table">
                <thead>
                  <tr>
                    <th>Dataset</th>
                    <th>{t("col.user")}</th>
                    <th>{t("col.status")}</th>
                    <th>{isId ? "Ukuran" : "Size"}</th>
                    <th>{t("col.actions")}</th>
                  </tr>
                </thead>
                <tbody>
                  {asRows(report.cleanup_candidates).map((row) => (
                    <tr key={row.id}>
                      <td>{display(row.file_name || row.job_id)}</td>
                      <td>{display(row.owner)}</td>
                      <td>{display(row.status)}</td>
                      <td>{bytes(row.bytes)}</td>
                      <td>
                        <button
                          className="button button--danger button--sm"
                          disabled={busy || report.mounted !== true}
                          onClick={() => requestCleanup(`/admin/storage/predictions/${row.id}/cleanup`, row)}
                        >
                          {isId ? "Hapus File" : "Clean Files"}
                        </button>
                      </td>
                    </tr>
                  ))}
                  {!asRows(report.cleanup_candidates).length && (
                    <tr><td colSpan={5}>{t("common.noRecords")}</td></tr>
                  )}
                </tbody>
              </table>
            </div>
          </section>
        </>
      )}

      {pending && (
        <Modal labelledBy="cleanup-title" onClose={() => setPending(undefined)} busy={busy}>
          <h2 id="cleanup-title" style={{ margin: "0 0 10px", fontSize: 18 }}>
            {pending.prediction
              ? (isId ? "Hapus file prediksi ini?" : "Remove this prediction's files?")
              : (isId ? "Bersihkan file kedaluwarsa?" : "Clean expired files?")}
          </h2>
          {pending.prediction && (
            <dl className="record-details">
              <div><dt>Dataset</dt><dd>{display(pending.prediction.file_name || pending.prediction.job_id)}</dd></div>
              <div><dt>{t("col.user")}</dt><dd>{display(pending.prediction.owner)}</dd></div>
              <div><dt>{isId ? "Ukuran" : "Size"}</dt><dd>{bytes(pending.prediction.bytes)}</dd></div>
            </dl>
          )}
          <label className="cleanup-confirmation">
            <input type="checkbox" checked={confirmed} disabled={busy} onChange={(e) => setConfirmed(e.target.checked)} />
            <span>{isId ? "Saya memahami penghapusan file ini tidak dapat dibatalkan." : "I understand this file cleanup cannot be undone."}</span>
          </label>
          {error && <p className="form-message form-message--error" role="alert">{error}</p>}
          <div className="module-actions">
            <button type="button" className="button button--danger" disabled={!confirmed || busy} onClick={() => void cleanup()}>
              {busy ? t("common.loading") : t("common.delete")}
            </button>
            <button type="button" className="button button--secondary" disabled={busy} onClick={() => setPending(undefined)}>
              {t("common.cancel")}
            </button>
          </div>
        </Modal>
      )}
    </div>
  );
}
