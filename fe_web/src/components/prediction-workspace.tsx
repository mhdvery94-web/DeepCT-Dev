"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import { PredictionDownload } from "@/components/prediction-download";
import { PredictionFrameViewer } from "@/components/prediction-frame-viewer";
import { SinogramResults } from "@/components/sinogram-results";
import { asRow, asRows, backend, BackendError, bytes, display, uploadArchive, type ApiResult, type Row } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";
import { preparePredictionArchive, validatePredictionFiles } from "@/lib/prediction-files";
import { subscribeRealtime, useRealtimeState } from "@/lib/reverb-client";
import { modelTask, parseSinogramDetails, scanLabel, scanTypes, type ScanType } from "@/lib/sinogram";
import { estimatePredictionRemainingSeconds, estimateRemainingSeconds, monotonicNowMs } from "@/lib/upload-estimate";

const activeStatuses = ["pending", "processing"];

type UploadClock = {
  totalStartedAt: number;
  phaseStartedAt: number;
  phase: "preparing" | "uploading" | "validating";
  baseProgress: number;
  hasProgress: boolean;
};

export function PredictionWorkspace() {
  const { locale, tr } = useLocale();
  const isId = locale === "id";
  const statusLabels: Record<string, string> = {
    uploaded: tr("Belum dijalankan", "Not started"),
    pending: tr("Antrean", "Queued"),
    processing: tr("Diproses", "Processing"),
    completed: tr("Selesai", "Completed"),
    failed: tr("Gagal", "Failed"),
  };
  const [result, setResult] = useState<ApiResult>();
  const [models, setModels] = useState<Row[]>([]);
  const [modelId, setModelId] = useState("");
  const [files, setFiles] = useState<File[]>([]);
  const [selected, setSelected] = useState<Row>();
  const [selectedId, setSelectedId] = useState<Row["id"]>();
  const [scanType, setScanType] = useState<ScanType>("auto");
  // The same choice for a run that is already on the server but not started.
  const [savedScanType, setSavedScanType] = useState<ScanType>("auto");
  // Kept apart from `error`, which every successful refresh clears.
  const [startError, setStartError] = useState<{ id: Row["id"]; message: string }>();
  const [status, setStatus] = useState("");
  const [page, setPage] = useState(1);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [uploading, setUploading] = useState(false);
  const [uploadProgress, setUploadProgress] = useState(0);
  const [uploadPhaseKey, setUploadPhaseKey] = useState<"" | "preparing" | "uploading" | "validating">("");
  const [uploadNowMs, setUploadNowMs] = useState(0);
  const [uploadTiming, setUploadTiming] = useState<UploadClock>({
    totalStartedAt: 0,
    phaseStartedAt: 0,
    phase: "preparing",
    baseProgress: 0,
    hasProgress: false,
  });
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [modelError, setModelError] = useState("");
  const [userId, setUserId] = useState<number>();
  const uploadController = useRef<AbortController | null>(null);
  const review = useRef<HTMLElement>(null);
  const fileInput = useRef<HTMLInputElement>(null);
  const selection = useRef<Row["id"] | undefined>(undefined);
  const refreshSequence = useRef(0);
  const realtimeState = useRealtimeState();

  useEffect(() => {
    if (!uploading) return;
    const timer = window.setInterval(() => setUploadNowMs(monotonicNowMs()), 1000);
    return () => window.clearInterval(timer);
  }, [uploading]);

  const uploadPhaseLabel =
    uploadPhaseKey === "preparing"
      ? tr("Menyiapkan berkas", "Preparing files")
      : uploadPhaseKey === "uploading"
        ? tr("Mengunggah", "Uploading")
        : uploadPhaseKey === "validating"
          ? tr("Memvalidasi frame yang diunggah", "Validating uploaded frames")
          : "";
  const uploadElapsedSeconds = Math.max(
    0,
    Math.floor((uploadNowMs - uploadTiming.totalStartedAt) / 1000),
  );
  const uploadRemainingSeconds = uploading && uploadTiming.phase !== "validating"
    ? estimateRemainingSeconds(
        uploadProgress,
        uploadTiming.baseProgress,
        uploadNowMs - uploadTiming.phaseStartedAt,
      )
    : undefined;

  const loadModels = useCallback(async (signal?: AbortSignal) => {
    try { setModels(asRows((await backend("/me/models", "GET", undefined, signal)).data)); setModelError(""); }
    catch (reason) { if (!signal?.aborted) setModelError(reason instanceof Error ? reason.message : tr("Gagal memuat model.", "Unable to load models.")); }
  }, [tr]);
  const refresh = useCallback(async (signal?: AbortSignal) => {
    const sequence = ++refreshSequence.current;
    const historyReq = backend("/predictions?" + new URLSearchParams({ page: String(page), per_page: "15", ...(status ? { status } : {}) }), "GET", undefined, signal);
    const detailReq = selectedId === undefined ? Promise.resolve(undefined) : backend("/predictions/" + selectedId, "GET", undefined, signal);
    const [listRes, currentRes] = await Promise.allSettled([historyReq, detailReq]);
    if (signal?.aborted || sequence !== refreshSequence.current) return;

    if (listRes.status === "fulfilled") {
      setResult(listRes.value);
      setError("");
    } else {
      const reason = listRes.reason;
      setError(reason instanceof Error ? reason.message : tr("Gagal memuat prediksi.", "Unable to refresh predictions."));
    }

    if (selectedId !== undefined && selection.current === selectedId) {
      if (currentRes.status === "fulfilled" && currentRes.value) {
        const fresh = asRow(currentRes.value.data);
        setSelected((previous) => ({
          ...fresh,
          model: fresh.model ?? previous?.model,
        }));
      } else if (currentRes.status === "rejected" && currentRes.reason instanceof BackendError && currentRes.reason.status === 404) {
        selection.current = undefined;
        setSelectedId(undefined);
        setSelected(undefined);
      }
    }
    setLoading(false);
  }, [page, status, selectedId, tr]);

  useEffect(() => {
    const controller = new AbortController();
    void Promise.resolve().then(() => loadModels(controller.signal));
    void backend("/user", "GET", undefined, controller.signal)
      .then((res) => {
        const id = Number(asRow(res.data).id);
        if (!controller.signal.aborted && id > 0) setUserId(id);
      })
      .catch(() => null);
    const openParam = new URLSearchParams(window.location.search).get("open");
    if (openParam) {
      const id = Number(openParam);
      if (Number.isInteger(id) && id > 0) {
        selection.current = id;
        void Promise.resolve().then(() => {
          if (!controller.signal.aborted) setSelectedId(id);
        });
        void backend("/predictions/" + id, "GET", undefined, controller.signal)
          .then((res) => {
            if (!controller.signal.aborted && selection.current === id) {
              setSelected(asRow(res.data));
              window.requestAnimationFrame(() => review.current?.scrollIntoView({ block: "start" }));
            }
          })
          .catch(() => null);
      }
    }
    return () => controller.abort();
  }, [loadModels]);

  const hasActiveJobs = activeStatuses.includes(String(selected?.status)) || asRows(result?.data).some((row) => activeStatuses.includes(String(row.status)));
  useEffect(() => {
    const controller = new AbortController();
    let running = false;
    const poll = async () => {
      if (running || controller.signal.aborted) return;
      running = true;
      try { await refresh(controller.signal); } finally { running = false; }
    };
    void poll();
    const intervalMs = realtimeState === "connected"
      ? (hasActiveJobs ? 15000 : 60000)
      : (hasActiveJobs ? 3000 : 15000);
    const timer = window.setInterval(() => { if (!document.hidden) void poll(); }, intervalMs);
    const onVisible = () => { if (!document.hidden) void poll(); };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      controller.abort();
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [refresh, hasActiveJobs, realtimeState]);

  useEffect(() => {
    const offModels = subscribeRealtime("private-models", "model.status.changed", () => {
      void loadModels();
    });
    const offPrediction = userId
      ? subscribeRealtime(`private-user.${userId}`, "prediction.updated", () => {
          void refresh();
        })
      : () => {};
    return () => {
      offModels();
      offPrediction();
    };
  }, [userId, loadModels, refresh]);
  useEffect(() => () => uploadController.current?.abort(), []);

  function open(row: Row) {
    if (selection.current !== row.id) setSavedScanType("auto");
    selection.current = row.id;
    setSelected(row); setSelectedId(row.id);
    void backend("/predictions/" + row.id).then((response) => {
      if (selection.current === row.id) setSelected((previous) => ({ ...previous, ...asRow(response.data) }));
    }).catch((reason) => { if (selection.current === row.id) setError(reason instanceof Error ? reason.message : tr("Gagal memuat prediksi.", "Unable to load prediction.")); });
    window.requestAnimationFrame(() => review.current?.scrollIntoView({ block: "start", behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth" }));
  }
  // The model decides what the upload means, and with it everything below.
  const chosenModel = models.find((model) => String(model.id) === modelId);
  const task = modelTask(chosenModel);
  const sinogram = task === "sinogram_restoration";
  const selectedSinogram = modelTask(selected) === "sinogram_restoration";

  async function upload(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const controller = new AbortController();
    try { validatePredictionFiles(files, task); } catch (reason) { setError((reason as Error).message); return; }
    if (!modelId) { setError(tr("Pilih model yang tersedia terlebih dahulu.", "Choose an available model first.")); return; }
    const startedAt = monotonicNowMs();
    let clock: UploadClock = {
      totalStartedAt: startedAt,
      phaseStartedAt: startedAt,
      phase: "preparing",
      baseProgress: 0,
      hasProgress: false,
    };
    setUploadTiming(clock);
    setUploadNowMs(startedAt);
    uploadController.current = controller; setBusy(true); setUploading(true); setError(""); setNotice(""); setUploadProgress(0);
    try {
      setUploadPhaseKey("preparing");
      const archive = await preparePredictionArchive(files, (percent) => {
        setUploadProgress(percent);
      }, controller.signal, task);
      const transferStartedAt = monotonicNowMs();
      clock = {
        ...clock,
        phaseStartedAt: transferStartedAt,
        phase: "uploading",
        baseProgress: 0,
        hasProgress: false,
      };
      setUploadTiming(clock);
      setUploadNowMs(transferStartedAt);
      setUploadPhaseKey("uploading"); setUploadProgress(0);
      const response = await uploadArchive(archive, { purpose: "prediction", model_id: Number(modelId) }, (percent) => {
        const now = monotonicNowMs();
        let timingChanged = false;
        if (clock.phase === "uploading" && !clock.hasProgress && percent > 0) {
          clock = {
            ...clock,
            baseProgress: percent,
            phaseStartedAt: now,
            hasProgress: true,
          };
          timingChanged = true;
        }
        setUploadProgress(percent);
        if (percent >= 100 && clock.phase !== "validating") {
          clock = {
            ...clock,
            phase: "validating",
            phaseStartedAt: now,
            baseProgress: 0,
            hasProgress: false,
          };
          setUploadPhaseKey("validating");
          timingChanged = true;
        }
        if (timingChanged) setUploadTiming(clock);
      }, controller.signal);
      const row = { ...asRow(response.data), file_name: archive.name, model: chosenModel, task };
      setPage(1); setStatus(""); setFiles([]); form.reset(); setUploading(false); setScanType("auto");
      // Choosing the model and the files was the whole question, so run it.
      await start(row, sinogram ? { scan_type: scanType } : {});
    } catch (reason) {
      setError(controller.signal.aborted
        ? tr("Unggahan dijeda. Pilih berkas yang sama untuk melanjutkan.", "Upload paused. Select the same files and upload again to resume.")
        : reason instanceof Error ? reason.message : tr("Unggahan gagal.", "Upload failed."));
    } finally { setBusy(false); setUploading(false); uploadController.current = null; }
  }
  async function start(row: Row, options: { scan_type?: ScanType } = {}) {
    setBusy(true); setError(""); setNotice(""); setStartError(undefined);
    try {
      await backend("/predictions/" + row.id + "/start", "POST", options);
      const updated = asRow((await backend("/predictions/" + row.id)).data);
      open({ ...row, ...updated }); setNotice(tr("Prediksi berjalan. Kemajuannya tampil di bawah.", "Prediction is running. Its progress is shown below."));
    } catch (reason) {
      // The upload is kept, so show it with its own button to try again.
      open(row); setSavedScanType(options.scan_type ?? "auto");
      setStartError({ id: row.id, message: reason instanceof Error ? reason.message : tr("Gagal menjalankan prediksi.", "Unable to run the prediction.") });
    }
    finally { setBusy(false); }
  }
  async function remove(row: Row) {
    if (!window.confirm(tr("Hapus permanen prediksi beserta berkasnya? Unduh hasil yang masih dibutuhkan terlebih dahulu.", "Permanently delete this prediction and its application files? Download any results you still need first."))) return;
    setBusy(true); setError(""); setNotice("");
    try {
      await backend("/predictions/" + row.id, "DELETE");
      if (selectedId === row.id) { selection.current = undefined; setSelectedId(undefined); setSelected(undefined); }
      setResult((previous) => previous ? { ...previous, data: asRows(previous.data).filter((item) => item.id !== row.id) } : previous);
      setNotice(tr("Prediksi dihapus.", "Prediction deleted."));
    } catch (reason) { setError(reason instanceof Error ? reason.message : tr("Gagal menghapus prediksi.", "Unable to delete prediction.")); }
    finally { setBusy(false); }
  }
  return <div className="data-module prediction-workspace" aria-busy={loading || busy}>
    {error && <p className="form-message form-message--error" role="alert">{error}</p>}
    {notice && <p className="form-message form-message--success" role="status">{notice}</p>}
    <section className="module-panel">
      <h2>{!chosenModel ? tr("Unggah data", "Upload data") : sinogram ? tr("Unggah sinogram", "Upload sinograms") : tr("Unggah frame CT", "Upload CT frames")}</h2>
      <p>{!chosenModel
        ? tr("Pilih model dulu. Jenis file yang diminta mengikuti model yang dipilih.", "Choose a model first. The files asked for follow the model you choose.")
        : sinogram
          ? tr("Pilih satu atau beberapa sinogram .tif 16-bit selebar 64–256 piksel, atau satu arsip ZIP. Baris proyeksi yang hilang dideteksi otomatis, dan celah di atas 30% tinggi sinogram ditolak.", "Choose one or more 16-bit .tif sinograms 64–256 pixels wide, or one ZIP archive. Missing projection rows are detected automatically, and gaps above 30% of the sinogram height are refused.")
          : tr("Pilih satu arsip ZIP (chunk 32 MiB mendukung resume) atau beberapa berkas .tif / .tiff bernomor sekaligus.", "Choose one ZIP archive (resumable 32 MiB chunks) or select multiple numbered .tif / .tiff frames at once.")}</p>
      <form className="module-form" onSubmit={upload}>
        <label><span>{tr("Model tersedia", "Available model")}</span><select name="model_id" required value={modelId} disabled={busy} onChange={(event) => {
          const next = event.target.value;
          // Files picked for one kind of model may not suit the other.
          if (modelTask(models.find((model) => String(model.id) === next)) !== task) { setFiles([]); if (fileInput.current) fileInput.current.value = ""; }
          setModelId(next); setError("");
        }}><option value="" disabled>{tr("Pilih model", "Select a model")}</option>{([["frame_interpolation", tr("Citra CT (sinar-X / neutron)", "CT images (X-ray / neutron)")], ["sinogram_restoration", tr("Sinogram Gamma CT", "Gamma CT sinograms")]] as const).map(([group, label]) => {
          const members = models.filter((model) => modelTask(model) === group);
          return members.length > 0 && <optgroup key={group} label={label}>{members.map((model) => <option key={model.id} value={model.id} disabled={model.is_available === false}>{display(model.name)} · {display(model.version)} · {display(model.status)}</option>)}</optgroup>;
        })}</select></label>
        {modelError && <p role="alert" className="form-message form-message--error">{modelError}</p>}
        {!models.length && !modelError && <p className="module-note">{tr("Belum ada model yang tersedia. Hubungi administrator.", "No models are available yet. Contact your administrator or check availability again.")}</p>}
        {models.length > 0 && !models.some((m) => m.is_available !== false) && !modelError && <p role="alert" className="form-message form-message--error">{tr("Semua model terdaftar sedang offline. Tunggu atau hubungi administrator.", "All registered models are currently offline. Please wait or contact an administrator before uploading.")}</p>}
        <label><span>{sinogram ? tr("Sinogram TIFF atau arsip ZIP", "Sinogram TIFFs or ZIP archive") : tr("Arsip ZIP atau frame TIFF", "ZIP archive or TIFF frames")}</span><input ref={fileInput} name="frames" type="file" multiple required disabled={busy || !chosenModel} onChange={(event) => {
          const picked = Array.from(event.target.files ?? []);
          try { validatePredictionFiles(picked, task); setFiles(picked); setError(""); }
          catch (reason) { setFiles([]); setError((reason as Error).message); event.target.value = ""; }
        }} /></label>
        {files.length > 0 && <p className="module-note" role="status">{files.length === 1 ? files[0].name : `${files.length} ${sinogram ? tr("sinogram dipilih", "sinograms selected") : tr("frame TIFF dipilih", "TIFF frames selected")}`} · {bytes(files.reduce((sum, file) => sum + file.size, 0))}</p>}
        {sinogram && <ScanTypeField value={scanType} disabled={busy} onChange={setScanType} />}
        {uploading && <div className="prediction-upload-progress" role="status">
          <span>{uploadPhaseLabel} · {uploadProgress}%</span>
          <progress aria-label={uploadPhaseLabel} value={uploadPhaseKey === "validating" ? undefined : uploadProgress} max={100} />
          <small className="module-note">
            {tr(`Berjalan: ${formatDurationClock(uploadElapsedSeconds, isId)}`, `Elapsed: ${formatDurationClock(uploadElapsedSeconds, isId)}`)}
            {uploadRemainingSeconds !== undefined
              ? ` · ${tr(`Sisa ~${formatDurationClock(uploadRemainingSeconds, isId)}`, `ETA ~${formatDurationClock(uploadRemainingSeconds, isId)}`)}`
              : uploadTiming.phase === "validating"
                ? ` · ${tr("Validasi server sedang berlangsung", "Server validation in progress")}`
                : ` · ${tr("Menghitung estimasi", "Calculating estimate")}`}
          </small>
        </div>}
        <div className="module-actions"><button className="button button--primary" disabled={busy || !files.length || !chosenModel || chosenModel.is_available === false}>{uploading ? uploadPhaseLabel + "…" : tr("Jalankan prediksi", "Run prediction")}</button><button type="button" className="button button--secondary" disabled={busy} onClick={() => void loadModels()}>{tr("Segarkan model", "Refresh models")}</button>{uploading && <button type="button" className="button button--secondary" onClick={() => uploadController.current?.abort()}>{tr("Jeda unggahan", "Pause upload")}</button>}</div>
        <p className="module-note">{tr("Berkas diunggah lalu prediksi langsung berjalan dengan model yang dipilih.", "The files are uploaded and the prediction starts right away with the chosen model.")}</p>
      </form>
    </section>
    {selected && <section ref={review} className="module-panel prediction-review" aria-labelledby="prediction-review-title">
      <div className="module-actions"><h2 id="prediction-review-title">{selected.status === "completed" ? tr("Hasil prediksi", "Prediction results") : selected.status === "uploaded" ? tr("Prediksi belum dijalankan", "Prediction not started") : tr("Progres analisis", "Analysis progress")}</h2><button type="button" className="button button--secondary" disabled={busy} onClick={() => { selection.current = undefined; setSelected(undefined); setSelectedId(undefined); }}>{tr("Tutup pratinjau", "Close preview")}</button></div>
      <p>{display(selected.file_name || selected.job_id)} · {display(asRow(selected.model).name)} · {display(selected.input_files_count)} {selectedSinogram ? tr("sinogram", "sinograms") : tr("frame input", "input frames")}</p>
      <PredictionProgress prediction={selected} />
      {selected.status === "uploaded" && startError?.id === selected.id && <p className="form-message form-message--error" role="alert">{startError?.message}</p>}
      {selected.status === "uploaded" && selectedSinogram && <div className="module-form"><ScanTypeField value={savedScanType} disabled={busy} onChange={setSavedScanType} /></div>}
      {selected.status === "uploaded" && <div className="module-actions"><button type="button" className="button button--primary" disabled={busy || !hasFiles(selected)} onClick={() => void start(selected, selectedSinogram ? { scan_type: savedScanType } : {})}>{busy ? tr("Memulai…", "Starting…") : tr("Jalankan prediksi", "Run prediction")}</button><p className="module-note">{tr("Berkasnya sudah terunggah, jadi tidak perlu diunggah ulang.", "The files are already uploaded; there is no need to send them again.")}</p></div>}
      {selected.status === "completed" && hasFiles(selected) && <ResultDownloads prediction={selected} />}
      {selectedSinogram && ["completed", "failed"].includes(String(selected.status)) && <SinogramResults key={"sinogram-" + selected.id + selected.status} predictionId={selected.id} details={parseSinogramDetails(selected.frame_provenance)} filesAvailable={hasFiles(selected)} />}
      {hasFiles(selected) && (selected.status === "uploaded" || (selected.status === "completed" && !selectedSinogram)) && <PredictionFrameViewer key={String(selected.id) + String(selected.status)} predictionId={selected.id} completed={selected.status === "completed"} noun={selectedSinogram ? "sinogram" : "frame"} />}
      {!hasFiles(selected) && <p className="module-note">{tr("Berkas input & hasil penuh sudah tidak tersedia. Thumbnail arsip ditampilkan di bawah.", "The full input and result files are no longer available. Retained evidence and history are shown below.")}</p>}
      {!hasFiles(selected) && Array.isArray(selected.evidence) && <div className="frame-gallery">{selected.evidence.map((name) => <figure key={String(name)}>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img loading="lazy" alt={String(name)} src={"/api/backend/predictions/" + selected.id + "/evidence/" + encodeURIComponent(String(name))} /><figcaption>{String(name)}</figcaption>
      </figure>)}</div>}
      {!selectedSinogram && Boolean(selected.validation || selected.frame_provenance) && <PredictionMetadata key={String(selected.id)} validation={selected.validation} provenance={selected.frame_provenance} />}
    </section>}
    <section aria-labelledby="prediction-history-title"><div className="module-toolbar"><h2 id="prediction-history-title">{tr("Riwayat prediksi", "Prediction history")}</h2><select aria-label={tr("Filter status prediksi", "Filter predictions by status")} value={status} onChange={(event) => { setStatus(event.target.value); setPage(1); }}><option value="">{tr("Semua status", "All statuses")}</option>{Object.entries(statusLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select><button type="button" className="button button--secondary" disabled={busy} onClick={() => { setError(""); void refresh(); }}>{tr("Segarkan", "Refresh predictions")}</button></div>
      {typeof result?.meta?.queue_message === "string" && <p className="module-note" role="status">{result.meta.queue_message}</p>}
      <div className="module-table-wrap"><table className="module-table"><thead><tr><th>{tr("Dataset / model", "Dataset / model")}</th><th>{tr("Status", "Status")}</th><th>{tr("File", "Files")}</th><th>{tr("Aksi", "Actions")}</th></tr></thead><tbody>
        {asRows(result?.data).map((row) => <tr key={row.id}><td><strong>{display(row.file_name || row.job_id)}</strong><br />{display(asRow(row.model).name)}</td><td><span className={"prediction-status prediction-status--" + row.status}>{statusLabels[String(row.status)] ?? display(row.status)}</span>{row.status === "pending" && <p>{tr("Posisi antrean", "Queue position")}: {row.queue_position == null ? tr("menunggu slot", "waiting for a slot") : display(row.queue_position)}</p>}{row.status === "processing" && <p role="status">{tr("Analisis sedang berjalan…", "Analysis in progress…")}</p>}</td><td>{display(row.input_files_count)} {tr("input", "input")} / {Number(row.output_files_count) || 0} {tr("hasil", "result")}</td><td><div className="row-actions"><button type="button" disabled={busy} onClick={() => open(row)}>{row.status === "completed" ? tr("Lihat hasil", "View results") : tr("Pratinjau / progres", "Preview / progress")}</button>{row.status === "uploaded" && <button type="button" disabled={busy || !hasFiles(row)} onClick={() => modelTask(row) === "sinogram_restoration" ? open(row) : void start(row)}>{tr("Jalankan", "Run")}</button>}{row.status === "completed" && hasFiles(row) && <PredictionDownload path={"/api/backend/predictions/" + row.id + "/download/results"}>{tr("Unduh hasil", "Download results")}</PredictionDownload>}{!activeStatuses.includes(String(row.status)) && <button type="button" className="danger-action" disabled={busy} onClick={() => void remove(row)}>{tr("Hapus", "Delete")}</button>}</div></td></tr>)}
        {!asRows(result?.data).length && <tr><td colSpan={4}>{loading ? tr("Memuat prediksi…", "Loading predictions…") : tr("Belum ada prediksi.", "No predictions found.")}</td></tr>}
      </tbody></table></div>
      {result?.pagination && <div className="module-pagination"><span>{result.pagination.total} {tr("prediksi · halaman", "predictions · page")} {result.pagination.current_page} / {result.pagination.last_page}</span><button type="button" className="button button--secondary" disabled={busy || page <= 1} onClick={() => setPage(page - 1)}>{tr("Sebelumnya", "Previous page")}</button><button type="button" className="button button--secondary" disabled={busy || page >= result.pagination.last_page} onClick={() => setPage(page + 1)}>{tr("Berikutnya", "Next page")}</button></div>}
    </section>
  </div>;
}

function ScanTypeField({ value, disabled, onChange }: { value: ScanType; disabled: boolean; onChange: (type: ScanType) => void }) {
  const { locale, tr } = useLocale();
  return <><label><span>{tr("Jenis pemindaian", "Scan type")}</span><select name="scan_type" value={value} disabled={disabled} onChange={(event) => onChange(event.target.value as ScanType)}>{scanTypes.map((type) => <option key={type} value={type}>{scanLabel(type, locale)}</option>)}</select></label><p className="module-note">{tr("Pilih 180° kalau objek hanya diputar setengah putaran. Deteksi otomatis sering tidak mengenalinya.", "Choose 180° if the object was only turned halfway. Automatic detection often misses this.")}</p></>;
}

function hasFiles(prediction: Row): boolean {
  return !prediction.files_deleted_at && (!prediction.expires_at || Date.parse(String(prediction.expires_at)) > Date.now());
}

function ResultDownloads({ prediction }: { prediction: Row }) {
  const { tr } = useLocale();
  return <div className="module-actions prediction-downloads"><PredictionDownload className="button button--primary" path={"/api/backend/predictions/" + prediction.id + "/download/results"}>{tr("Unduh hasil", "Download results")}</PredictionDownload><PredictionDownload className="button button--secondary" path={"/api/backend/predictions/" + prediction.id + "/download/complete"}>{tr("Unduh arsip lengkap", "Download complete archive")}</PredictionDownload></div>;
}

function PredictionMetadata({ validation, provenance }: { validation: unknown; provenance: unknown }) {
  const { tr } = useLocale();
  const [open, setOpen] = useState(false);
  const [showAll, setShowAll] = useState(false);
  const provList = Array.isArray(provenance) ? provenance : null;
  const provPreview = provList && !showAll && provList.length > 50 ? provList.slice(0, 50) : provenance;
  return (
    <details className="prediction-metadata" onToggle={(event) => setOpen(event.currentTarget.open)}>
      <summary>{tr("Metrik riset & riwayat frame", "Research metrics and frame provenance")}{provList ? ` (${provList.length} ${tr("frame dibuat", "generated frames")})` : ""}</summary>
      {open && (
        <>
          {Boolean(validation) && <><h3>{tr("Validasi", "Validation")}</h3><pre>{JSON.stringify(validation, null, 2)}</pre></>}
          {Boolean(provenance) && (
            <>
              <h3>{tr("Riwayat frame", "Frame provenance")}</h3>
              <pre>{JSON.stringify(provPreview, null, 2)}</pre>
              {provList && provList.length > 50 && !showAll && (
                <button type="button" className="button button--secondary" onClick={() => setShowAll(true)}>
                  {tr(`Tampilkan semua ${provList.length} entri`, `Show all ${provList.length} provenance entries`)}
                </button>
              )}
            </>
          )}
        </>
      )}
    </details>
  );
}

function formatDurationClock(totalSeconds: number, isId: boolean): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = s % 60;
  if (h > 0) return isId ? `${h}j ${m}m ${sec}d` : `${h}h ${m}m ${sec}s`;
  if (m > 0) return isId ? `${m}m ${sec}d` : `${m}m ${sec}s`;
  return isId ? `${sec}d` : `${sec}s`;
}

function PredictionProgress({ prediction }: { prediction: Row }) {
  const { locale, tr } = useLocale();
  const isId = locale === "id";
  const status = String(prediction.status);
  const sinogram = modelTask(prediction) === "sinogram_restoration";
  const [noun, nouns] = sinogram ? ["sinogram", "sinograms"] : ["frame", "frames"];
  const [nowMs, setNowMs] = useState(() => Date.now());
  const isLive = status === "pending" || status === "processing";

  useEffect(() => {
    if (!isLive) return;
    const id = window.setInterval(() => setNowMs(Date.now()), 1000);
    return () => window.clearInterval(id);
  }, [isLive]);

  const stage = ["uploaded", "pending", "processing", "completed"].indexOf(status);
  const generated = Number(prediction.output_files_count) || 0;
  const expected = Number(prediction.expected_output_files_count) || 0;
  const pct = expected > 0 ? Math.min(100, Math.round((generated / expected) * 100)) : 0;

  const anchorIso =
    status === "processing"
      ? String(prediction.processing_started_at ?? prediction.updated_at ?? prediction.created_at ?? "")
      : String(prediction.queued_at ?? prediction.created_at ?? "");
  const anchorMs = anchorIso ? Date.parse(anchorIso) : NaN;
  const elapsedSec = Number.isFinite(anchorMs)
    ? Math.max(0, Math.floor((nowMs - anchorMs) / 1000))
    : Number(prediction.processing_time_seconds ?? 0);

  const remainingSec = status === "processing" && elapsedSec > 0
    ? estimatePredictionRemainingSeconds(expected, generated, elapsedSec, Number(prediction.processing_time_seconds) || undefined)
    : undefined;
  const etaLabel = remainingSec === undefined ? "" : ` · ETA ~${formatDurationClock(remainingSec, isId)}`;

  const stageLabels = [
    tr("Diunggah", "Uploaded"),
    tr("Antrean", "Queued"),
    tr("Diproses", "Processing"),
    tr("Selesai", "Completed"),
  ];
  return <div className="prediction-progress" role="status" aria-live="polite">
    <ol className="prediction-steps" aria-label={tr("Tahap analisis", "Analysis stages")}>{stageLabels.map((label, index) => <li key={index} className={stage >= index ? "is-reached" : ""} aria-current={stage === index && status !== "completed" ? "step" : undefined}><span>{stage > index || status === "completed" ? "✓" : index + 1}</span>{label}</li>)}</ol>
    {status === "pending" && <p><strong>{prediction.queue_position == null ? tr("Menunggu slot antrean.", "Waiting for a queue slot.") : `${tr("Posisi antrean", "Queue position")}: ${prediction.queue_position}.`}</strong>{prediction.estimated_wait_minutes != null ? Number(prediction.queue_position) === 1 ? tr(` Perkiraan selesai sekitar ${prediction.estimated_wait_minutes} menit setelah dimulai.`, ` Usually about ${prediction.estimated_wait_minutes} minute(s) once it starts.`) : tr(` Perkiraan selesai sekitar ${prediction.estimated_wait_minutes} menit dari sekarang.`, ` Usually about ${prediction.estimated_wait_minutes} minute(s) from now.`) : ""}{elapsedSec > 0 ? ` (${tr("Menunggu", "Waiting")}: ${formatDurationClock(elapsedSec, isId)})` : ""}</p>}
    {status === "pending" && typeof prediction.queue_stalled_message === "string" && <p className="module-note">{prediction.queue_stalled_message}</p>}
    {status === "processing" && (
      expected > 0
        ? <><p>{tr(`Model sedang memproses ${noun} Anda (${generated} / ${expected} selesai · ${pct}% · ${formatDurationClock(elapsedSec, isId)}${etaLabel}).`, `The model is processing your ${nouns} (${generated} / ${expected} generated · ${pct}% · ${formatDurationClock(elapsedSec, isId)}${etaLabel}).`)}</p><progress aria-label={tr("Analisis berjalan", "Analysis processing")} value={generated} max={expected} /></>
        : generated > 0
          ? <><p>{tr(`Model sedang memproses ${noun} Anda (${generated} selesai · ${formatDurationClock(elapsedSec, isId)}).`, `The model is processing your ${nouns} (${generated} generated · ${formatDurationClock(elapsedSec, isId)}).`)}</p><progress aria-label={tr("Analisis berjalan", "Analysis processing")} /></>
          : <><p>{tr(`Model sedang memproses ${noun} Anda (${formatDurationClock(elapsedSec, isId)}).`, `The model is processing your ${nouns} (${formatDurationClock(elapsedSec, isId)}).`)}</p><progress aria-label={tr("Analisis berjalan", "Analysis processing")} /></>
    )}
    {status === "completed" && <p className="form-message form-message--success">{tr("Analisis selesai", "Analysis completed")} · {display(prediction.output_files_count)} {sinogram ? tr("sinogram dipulihkan", "sinograms restored") : tr("frame hasil", "result frames")}{Number(prediction.processing_time_seconds) > 0 ? " · " + prediction.processing_time_seconds + tr(" detik", " seconds") : ""}. {tr("Pratinjau hasil tersedia di bawah.", "Your result preview is below.")}</p>}
    {status === "failed" && <p className="form-message form-message--error" role="alert">{tr("Analisis gagal.", "Analysis failed.")} {display(prediction.error_message || tr("Hubungi administrator dengan ID pekerjaan ini.", "Contact your administrator with this job ID."))}</p>}
  </div>;
}
