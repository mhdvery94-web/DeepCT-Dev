"use client";

import { useEffect, useRef, useState } from "react";
import { backend, bytes, type Row } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";
import { filterPredictionFrames, frameKindLabel, framePreviewUrl, parsePredictionFrames, type FrameFilter, type PredictionFrame } from "@/lib/prediction-frames";

const THUMB_BATCH_SIZE = 8;

export function PredictionFrameViewer({ predictionId, completed, noun = "frame" }: { predictionId: Row["id"]; completed: boolean; noun?: "frame" | "sinogram" }) {
  // A new prediction/status starts a fresh sequence and aborts the previous request.
  return <FrameSequence key={JSON.stringify([predictionId, completed])} predictionId={predictionId} completed={completed} noun={noun} />;
}

function FrameSequence({ predictionId, completed, noun }: { predictionId: Row["id"]; completed: boolean; noun: "frame" | "sinogram" }) {
  const { tr } = useLocale();
  const [frames, setFrames] = useState<PredictionFrame[]>([]);
  const [kind, setKind] = useState<FrameFilter>(completed ? "all" : "input");
  const [index, setIndex] = useState(0);
  const [sliderValue, setSliderValue] = useState(0);
  const [stageSize, setStageSize] = useState<128 | 512 | 1024>(128);
  const [showThumbs, setShowThumbs] = useState(true);
  const [playing, setPlaying] = useState(false);
  const [error, setError] = useState("");
  const [imageError, setImageError] = useState("");
  const [loadedKey, setLoadedKey] = useState("");
  const [loading, setLoading] = useState(true);
  const [attempt, setAttempt] = useState(0);
  const [imageAttempt, setImageAttempt] = useState(0);
  const sliderTimer = useRef<number | null>(null);
  const positionRef = useRef(0);

  useEffect(() => {
    const controller = new AbortController();
    void backend("/predictions/" + encodeURIComponent(String(predictionId)) + "/frames", "GET", undefined, controller.signal)
      .then((response) => { if (!controller.signal.aborted) { setFrames(parsePredictionFrames(response.data)); setError(""); setLoading(false); } })
      .catch((reason) => { if (!controller.signal.aborted) { setError(reason instanceof Error ? reason.message : tr("Gagal memuat frame.", "Unable to load frames.")); setLoading(false); } });
    return () => controller.abort();
  }, [predictionId, completed, attempt, tr]);

  useEffect(() => () => {
    if (sliderTimer.current !== null) window.clearTimeout(sliderTimer.current);
  }, []);

  const visible = filterPredictionFrames(frames, kind);
  const position = Math.min(index, Math.max(0, visible.length - 1));
  const displayPos = Math.min(sliderValue, Math.max(0, visible.length - 1));
  const current = !loading && !error ? visible[position] : undefined;
  const currentKey = current ? JSON.stringify([current.kind, current.name, stageSize, attempt, imageAttempt]) : "";
  const isImageLoading = Boolean(currentKey) && loadedKey !== currentKey && imageError !== currentKey;
  const firstThumbnail = Math.floor(position / THUMB_BATCH_SIZE) * THUMB_BATCH_SIZE;
  const nextFrame = visible.length > 1 ? visible[(position + 1) % visible.length] : undefined;

  useEffect(() => {
    positionRef.current = position;
  }, [position]);

  // Gently prefetch only the single next frame after the current one finishes loading.
  useEffect(() => {
    if (!nextFrame || isImageLoading || imageError === currentKey) return;
    const img = new window.Image();
    img.decoding = "async";
    img.src = framePreviewUrl(predictionId, nextFrame, stageSize);
  }, [predictionId, nextFrame, stageSize, isImageLoading, imageError, currentKey]);

  useEffect(() => {
    if (!playing || visible.length < 2) return;
    const timer = window.setInterval(() => {
      if (!document.hidden && !isImageLoading) {
        const next = (positionRef.current + 1) % visible.length;
        setIndex(next);
        setSliderValue(next);
        setImageError("");
      }
    }, 600);
    return () => window.clearInterval(timer);
  }, [playing, visible.length, isImageLoading]);

  function selectFrame(value: number) {
    if (sliderTimer.current !== null) {
      window.clearTimeout(sliderTimer.current);
      sliderTimer.current = null;
    }
    const clamped = Math.max(0, Math.min(value, Math.max(0, visible.length - 1)));
    setSliderValue(clamped);
    setIndex(clamped);
    setImageError("");
  }

  function scrubFrame(value: number) {
    const clamped = Math.max(0, Math.min(value, Math.max(0, visible.length - 1)));
    setSliderValue(clamped);
    setPlaying(false);
    if (sliderTimer.current !== null) window.clearTimeout(sliderTimer.current);
    sliderTimer.current = window.setTimeout(() => {
      setIndex(clamped);
      setImageError("");
      sliderTimer.current = null;
    }, 120);
  }

  function selectKind(value: FrameFilter) { setKind(value); selectFrame(0); setPlaying(false); }
  function retry() {
    if (frames.length > 0 && !error) {
      setImageError("");
      setImageAttempt((value) => value + 1);
      return;
    }
    setLoading(true);
    setError("");
    setFrames([]);
    setPlaying(false);
    setAttempt((value) => value + 1);
  }
  const kindLabel = (k: PredictionFrame["kind"]) =>
    k === "input" ? tr("Input", "Input") : tr("Hasil AI", frameKindLabel(k) || "AI");

  return <section className="prediction-frame-viewer" aria-label={completed ? tr("Pratinjau hasil prediksi", "Prediction result preview") : tr("Pratinjau TIFF unggahan", "Uploaded TIFF preview")}>
    <div className="module-actions frame-tabs" role="group" aria-label={tr("Jenis frame", "Frame type")}>
      {completed && <button type="button" className="button button--secondary" aria-pressed={kind === "all"} onClick={() => selectKind("all")}>{tr("Semua frame", "All frames")} ({frames.length})</button>}
      <button type="button" className="button button--secondary" aria-pressed={kind === "input"} onClick={() => selectKind("input")}>{noun === "sinogram" ? tr("Sinogram input", "Input sinograms") : tr("Frame input", "Input frames")} ({filterPredictionFrames(frames, "input").length})</button>
      {completed && <button type="button" className="button button--secondary" aria-pressed={kind === "output"} onClick={() => selectKind("output")}>{tr("Frame AI", "AI frames")} ({filterPredictionFrames(frames, "output").length})</button>}
      <button type="button" className="button button--secondary" aria-pressed={stageSize === 128} onClick={() => setStageSize(128)}>{tr("Cepat 128px", "Fast 128px")}</button>
      <button type="button" className="button button--secondary" aria-pressed={stageSize === 512} onClick={() => setStageSize(512)}>512px</button>
      <button type="button" className="button button--secondary" aria-pressed={stageSize === 1024} onClick={() => setStageSize(1024)}>HD 1024px</button>
      <button type="button" className="button button--secondary" aria-pressed={showThumbs} onClick={() => setShowThumbs((v) => !v)}>
        {showThumbs ? tr("Sembunyikan thumbnail", "Hide thumbnails") : tr("Tampilkan thumbnail", "Show thumbnails")}
      </button>
      <span className="module-note" aria-live="polite">{visible.length} {tr(noun, noun + "s")}</span>
    </div>
    {loading && <p role="status">{tr("Menyiapkan pratinjau TIFF…", "Rendering your TIFF previews…")}</p>}
    {error && <div className="form-message form-message--error" role="alert"><p>{error}</p><button type="button" className="button button--secondary" onClick={retry}>{tr("Coba lagi", "Retry preview")}</button></div>}
    {!loading && !error && !current && <p role="status">{kind === "all" ? tr("Tidak ada frame tersedia.", "No frames are available.") : kind === "input" ? tr("Tidak ada frame input tersedia.", "No input frames are available.") : tr("Tidak ada frame AI tersedia.", "No AI frames are available.")}</p>}
    {current && <>
      <figure className="frame-stage">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          key={currentKey}
          src={framePreviewUrl(predictionId, current, stageSize)}
          alt={kindLabel(current.kind) + " · " + current.name}
          decoding="async"
          onError={() => setImageError(currentKey)}
          onLoad={() => {
            setLoadedKey(currentKey);
            setImageError((value) => value === currentKey ? "" : value);
          }}
        />
        <figcaption>
          <span className="frame-caption-name">
            <span className={"frame-kind-badge frame-kind-badge--" + current.kind}>{kindLabel(current.kind)}</span>
            <strong>{current.name}</strong>
          </span>
          <span>
            {position + 1} / {visible.length} · {stageSize}px · {bytes(current.size)}
            {isImageLoading ? ` · ${tr("Memuat…", "Loading…")}` : ""}
          </span>
        </figcaption>
      </figure>
      {imageError === currentKey && <div className="form-message form-message--error" role="alert"><p>{tr("Frame ini tidak dapat ditampilkan. Coba frame lain atau muat ulang. TIFF asli tetap tersedia pada unduhan.", "This frame could not be rendered. Try another frame or retry the preview. The original TIFF remains in the download.")}</p><button type="button" className="button button--secondary" onClick={retry}>{tr("Coba lagi", "Retry preview")}</button></div>}
      <div className="frame-controls">
        <button type="button" className="button button--secondary" disabled={position === 0} onClick={() => selectFrame(position - 1)}>{noun === "sinogram" ? tr("Sebelumnya", "Previous") : tr("Frame sebelumnya", "Previous frame")}</button>
        <button type="button" className="button button--secondary" disabled={visible.length < 2} onClick={() => setPlaying(!playing)}>{playing ? tr("Jeda", "Pause preview") : tr("Putar", "Play preview")}</button>
        <button type="button" className="button button--secondary" disabled={position >= visible.length - 1} onClick={() => selectFrame(position + 1)}>{noun === "sinogram" ? tr("Berikutnya", "Next") : tr("Frame berikutnya", "Next frame")}</button>
        <label>
          <span>{tr(`${noun === "sinogram" ? "Sinogram" : "Frame"} ${displayPos + 1} dari ${visible.length}`, `${noun === "sinogram" ? "Sinogram" : "Frame"} ${displayPos + 1} of ${visible.length}`)}</span>
          <input
            aria-label={tr("Pilih frame", "Choose frame")}
            type="range"
            min={0}
            max={Math.max(0, visible.length - 1)}
            value={displayPos}
            onChange={(event) => scrubFrame(Number(event.target.value))}
          />
        </label>
      </div>
      {showThumbs && (
        <>
          {visible.length > THUMB_BATCH_SIZE && (
            <div className="module-actions" style={{ justifyContent: "space-between", marginTop: 4 }}>
              <button
                type="button"
                className="button button--secondary button--sm"
                disabled={firstThumbnail === 0}
                onClick={() => selectFrame(Math.max(0, firstThumbnail - THUMB_BATCH_SIZE))}
              >
                ← {tr("Batch sebelumnya", "Prev batch")}
              </button>
              <span className="module-note">
                {firstThumbnail + 1}–{Math.min(visible.length, firstThumbnail + THUMB_BATCH_SIZE)} / {visible.length}
              </span>
              <button
                type="button"
                className="button button--secondary button--sm"
                disabled={firstThumbnail + THUMB_BATCH_SIZE >= visible.length}
                onClick={() => selectFrame(Math.min(visible.length - 1, firstThumbnail + THUMB_BATCH_SIZE))}
              >
                {tr("Batch berikutnya", "Next batch")} →
              </button>
            </div>
          )}
          <div className="frame-thumbnails" aria-label={tr("Thumbnail frame", "Frame thumbnails")}>
            {visible.slice(firstThumbnail, firstThumbnail + THUMB_BATCH_SIZE).map((frame, offset) => <button type="button" key={JSON.stringify([frame.kind, frame.name])} aria-label={kindLabel(frame.kind) + " · " + frame.name} aria-pressed={position === firstThumbnail + offset} onClick={() => selectFrame(firstThumbnail + offset)}>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img loading="lazy" decoding="async" src={framePreviewUrl(predictionId, frame, 128)} alt="" /><span className={"frame-kind-badge frame-kind-badge--" + frame.kind}>{kindLabel(frame.kind)}</span><span>{frame.name}</span>
            </button>)}
          </div>
        </>
      )}
      <p className="module-note">{tr("Mode cepat 128px memakai thumbnail yang sama agar frame yang sudah dilihat tidak perlu diambil ulang. Pilih resolusi lebih tinggi bila perlu; unduhan tetap berisi TIFF 16-bit asli.", "Fast 128px mode reuses the same thumbnails so viewed frames are not fetched again. Choose a higher resolution when needed; downloads always contain the original 16-bit TIFF data.")}</p>
    </>}
  </section>;
}
