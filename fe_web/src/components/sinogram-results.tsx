"use client";

import { useState } from "react";
import type { Row } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";
import { framePreviewUrl, type PredictionFrame } from "@/lib/prediction-frames";
import { sinogramReason, type SinogramDetail } from "@/lib/sinogram";

const PAGE_SIZE = 10;

/** Every uploaded sinogram, with the chosen one shown before and after restoration. */
export function SinogramResults({ predictionId, details, filesAvailable }: { predictionId: Row["id"]; details: SinogramDetail[]; filesAvailable: boolean }) {
  const { locale, tr } = useLocale();
  const [picked, setPicked] = useState<number>();
  const [page, setPage] = useState(0);
  if (!details.length) return null;

  // The details arrive after the panel opens, so the default is worked out on
  // every render rather than kept from the first one.
  const chosen = picked ?? Math.max(0, details.findIndex((detail) => detail.status === "restored"));
  const current = details[Math.min(chosen, details.length - 1)];
  const restored = details.filter((detail) => detail.status === "restored").length;
  const warnings = details.filter((detail) => detail.warning).length;
  const rejected = details.length - restored;
  const pages = Math.ceil(details.length / PAGE_SIZE);
  const first = page * PAGE_SIZE;
  const percent = (value?: number) => value === undefined ? "–" : value.toLocaleString(locale === "id" ? "id-ID" : "en-US") + "%";

  return <section className="sinogram-results" aria-label={tr("Hasil pemulihan sinogram", "Sinogram restoration results")}>
    <p className="module-note" role="status">
      {tr(`${restored} dari ${details.length} sinogram dipulihkan`, `${restored} of ${details.length} sinograms restored`)}
      {warnings > 0 && ` · ${warnings} ${tr("perlu diperiksa", "to check")}`}
      {rejected > 0 && ` · ${rejected} ${tr("ditolak", "refused")}`}
    </p>
    {filesAvailable && <div className="sinogram-pair">
      <SinogramImage predictionId={predictionId} frame={{ name: current.source, kind: "input" }} label={tr("Sebelum", "Before")} />
      {current.status === "restored" && current.frame
        ? <SinogramImage predictionId={predictionId} frame={{ name: current.frame, kind: "output" }} label={tr("Sesudah", "After")} />
        : <p className="form-message form-message--error">{sinogramReason(current, locale)}</p>}
    </div>}
    {current.warning && <p className="form-message sinogram-warning" role="note">{tr(
      `Celah terlebar ${percent(current.widestGapPercent)} dari tinggi sinogram. Periksa kembali baris yang dipulihkan sebelum dipakai.`,
      `The widest gap is ${percent(current.widestGapPercent)} of the sinogram height. Check the restored rows before using them.`,
    )}</p>}
    <div className="module-table-wrap"><table className="module-table"><thead><tr>
      <th>{tr("Sinogram", "Sinogram")}</th><th>{tr("Baris hilang", "Missing rows")}</th><th>{tr("Celah terlebar", "Widest gap")}</th><th>{tr("Pemindaian", "Scan")}</th><th>{tr("Hasil", "Result")}</th>
    </tr></thead><tbody>
      {details.slice(first, first + PAGE_SIZE).map((detail, offset) => <tr key={detail.source}>
        <td><button type="button" className="button button--secondary button--sm" aria-pressed={chosen === first + offset} onClick={() => setPicked(first + offset)}>{detail.source}</button></td>
        <td>{detail.missingRows === undefined ? "–" : `${detail.missingRows} / ${detail.totalRows}`}</td>
        <td>{detail.widestGapRows === undefined ? "–" : `${detail.widestGapRows} ${tr("baris", "rows")} (${percent(detail.widestGapPercent)})`}</td>
        <td>{detail.scan ? `${detail.scan}°` : "–"}</td>
        <td><span className={"prediction-status prediction-status--" + (detail.status === "rejected" ? "failed" : detail.warning ? "pending" : "completed")}>
          {detail.status === "rejected" ? tr("Ditolak", "Refused") : detail.warning ? tr("Perlu diperiksa", "Check") : tr("Dipulihkan", "Restored")}
        </span>{detail.status === "rejected" && <p className="module-note">{sinogramReason(detail, locale)}</p>}</td>
      </tr>)}
    </tbody></table></div>
    {pages > 1 && <div className="module-pagination">
      <span>{page + 1} / {pages}</span>
      <button type="button" className="button button--secondary" disabled={page === 0} onClick={() => setPage(page - 1)}>{tr("Sebelumnya", "Previous page")}</button>
      <button type="button" className="button button--secondary" disabled={page >= pages - 1} onClick={() => setPage(page + 1)}>{tr("Berikutnya", "Next page")}</button>
    </div>}
  </section>;
}

function SinogramImage({ predictionId, frame, label }: { predictionId: Row["id"]; frame: PredictionFrame; label: string }) {
  const { tr } = useLocale();
  const src = framePreviewUrl(predictionId, frame, 512);
  const [failed, setFailed] = useState("");
  return <figure className="frame-stage">
    {failed === src
      ? <p className="module-note">{tr("Pratinjau tidak tersedia untuk TIFF ini. File aslinya tetap ada di unduhan.", "No preview is available for this TIFF. The original file is still in the download.")}</p>
      // eslint-disable-next-line @next/next/no-img-element
      : <img src={src} alt={`${label} · ${frame.name}`} decoding="async" onError={() => setFailed(src)} />}
    <figcaption><strong>{label}</strong><span>{frame.name}</span></figcaption>
  </figure>;
}
