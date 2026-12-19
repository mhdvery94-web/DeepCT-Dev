"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { Modal } from "@/components/modal";
import { asRow, backend, bytes, uploadArchive, type Row } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";

export function NewsMediaManager({ post, onClose, onChanged }: {
  post: Row; onClose: () => void; onChanged: () => Promise<void>;
}) {
  const { tr } = useLocale();
  const [current, setCurrent] = useState(post);
  const [busy, setBusy] = useState<"image" | "video" | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [progress, setProgress] = useState<number>();
  const [revision, setRevision] = useState<string>(() => String(post.media_version ?? post.updated_at ?? Date.now()));
  const [selectedImage, setSelectedImage] = useState<File>();
  const [selectedVideo, setSelectedVideo] = useState<File>();
  const [preview, setPreview] = useState("");
  const controller = useRef<AbortController | null>(null);

  useEffect(() => () => controller.current?.abort(), []);
  useEffect(() => {
    if (!selectedImage) return;
    const url = URL.createObjectURL(selectedImage);
    void Promise.resolve().then(() => setPreview(url));
    return () => URL.revokeObjectURL(url);
  }, [selectedImage]);

  async function reload(message: string) {
    const response = await backend(`/admin/news/${post.id}`);
    const next = asRow(response.data);
    setCurrent(next);
    setRevision(String(next.media_version ?? Date.now()));
    setNotice(message);
    await onChanged();
  }

  async function uploadImage(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedImage) return;
    if (!["image/jpeg", "image/png", "image/webp"].includes(selectedImage.type) || selectedImage.size > 3 * 1024 * 1024) {
      setError(tr("Pilih gambar JPEG, PNG, atau WebP maksimal 3 MB.", "Choose a JPEG, PNG or WebP image up to 3 MB.")); return;
    }
    const form = event.currentTarget;
    setBusy("image"); setError(""); setNotice("");
    try {
      const data = new FormData(); data.set("image", selectedImage);
      await backend(`/admin/news/${post.id}`, "POST", data);
      await reload(tr("Foto tersimpan.", "Image saved."));
      setSelectedImage(undefined); setPreview(""); form.reset();
    } catch (reason) { setError(reason instanceof Error ? reason.message : tr("Gagal menyimpan foto.", "Unable to save image.")); }
    finally { setBusy(null); }
  }

  async function uploadVideo(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedVideo) return;
    if (!/\.(mp4|webm)$/i.test(selectedVideo.name) || selectedVideo.size > 50 * 1024 * 1024) {
      setError(tr("Pilih video MP4 atau WebM maksimal 50 MB.", "Choose an MP4 or WebM video up to 50 MB.")); return;
    }
    const form = event.currentTarget;
    const abort = new AbortController(); controller.current = abort;
    setBusy("video"); setError(""); setNotice(""); setProgress(0);
    try {
      await uploadArchive(selectedVideo, { purpose: "news_video", news_post_id: post.id }, setProgress, abort.signal);
      await reload(tr("Video tersimpan.", "Video saved."));
      setSelectedVideo(undefined); form.reset();
    } catch (reason) {
      setError(abort.signal.aborted
        ? tr("Unggahan video dijeda. Klik Unggah video untuk melanjutkan.", "Video upload paused. Click Upload video to resume the same file.")
        : reason instanceof Error ? reason.message : tr("Gagal menyimpan video.", "Unable to save video. Retry to resume."));
    } finally { setBusy(null); setProgress(undefined); controller.current = null; }
  }

  async function remove(kind: "image" | "video") {
    const label = kind === "image" ? tr("foto", "image") : "video";
    if (!window.confirm(tr(`Hapus ${label} dari berita ini?`, `Remove this ${label} from the article?`))) return;
    setBusy(kind); setError(""); setNotice("");
    try {
      await backend(`/admin/news/${post.id}`, "POST", { [`remove_${kind}`]: true });
      await reload(kind === "image" ? tr("Foto dihapus.", "Image removed.") : tr("Video dihapus.", "Video removed."));
    } catch (reason) { setError(reason instanceof Error ? reason.message : tr("Gagal menghapus media.", "Unable to remove media.")); }
    finally { setBusy(null); }
  }

  return <Modal labelledBy="news-media-title" onClose={onClose} busy={busy !== null}>
    <header className="media-manager__header">
      <div><span className="eyebrow">{tr("Berita Riset", "Research News")}</span><h2 id="news-media-title">{tr("Kelola media", "Manage media")}</h2><p>{String(post.title)}</p></div>
      <button className="button button--secondary" disabled={busy !== null} onClick={onClose}>{tr("Tutup", "Close")}</button>
    </header>
    {error && <p className="form-message form-message--error" role="alert">{error}</p>}
    {notice && <p className="form-message form-message--success" role="status">{notice}</p>}
    <div className="news-media-grid">
      <section className="news-media-card" aria-labelledby="news-image-title">
        <div><span className="media-step">01 · {tr("Foto", "Image")}</span><h3 id="news-image-title">{tr("Foto artikel", "Article image")}</h3><p>JPEG, PNG, WebP · {tr("maks. 3 MB", "up to 3 MB")}</p></div>
        <div className="news-media-card__preview">
          {(selectedImage && preview) || current.has_image === true ?
            // Dynamic protected media and a local object URL cannot use the Next image optimizer.
            // eslint-disable-next-line @next/next/no-img-element
            <img src={selectedImage && preview ? preview : `/api/backend/news/${post.id}/image?v=${encodeURIComponent(revision)}`} alt={selectedImage ? tr("Foto terpilih", "Selected article image") : String(post.title)} />
            : <p>{tr("Belum ada foto", "No image yet")}</p>}
        </div>
        <form className="module-form" onSubmit={uploadImage}>
          <label className="media-file-picker"><span>{tr("Pilih foto", "Choose image")}</span><input name="image" type="file" accept="image/jpeg,image/png,image/webp" disabled={busy !== null} required onChange={(event) => setSelectedImage(event.target.files?.[0])} /></label>
          {selectedImage && <small className="media-file-summary">{selectedImage.name} · {bytes(selectedImage.size)}</small>}
          <div className="module-actions"><button className="button button--primary" disabled={busy !== null || !selectedImage}>{busy === "image" ? tr("Menyimpan…", "Saving image…") : tr("Unggah foto", "Upload image")}</button>
            {current.has_image === true && <button className="button button--secondary danger-action" type="button" disabled={busy !== null} onClick={() => void remove("image")}>{tr("Hapus foto", "Remove image")}</button>}</div>
        </form>
      </section>
      <section className="news-media-card" aria-labelledby="news-video-title">
        <div><span className="media-step">02 · Video</span><h3 id="news-video-title">{tr("Video riset", "Research video")}</h3><p>MP4, WebM · {tr("maks. 50 MB", "up to 50 MB")}</p></div>
        <div className="news-media-card__preview">
          {current.has_video === true ? <video src={`/api/backend/news/${post.id}/video?v=${encodeURIComponent(revision)}`} controls playsInline preload="metadata" /> : <p>{tr("Belum ada video", "No video yet")}</p>}
        </div>
        <form className="module-form" onSubmit={uploadVideo}>
          <label className="media-file-picker"><span>{tr("Pilih video", "Choose video")}</span><input name="video" type="file" accept="video/mp4,video/webm" disabled={busy !== null} required onChange={(event) => setSelectedVideo(event.target.files?.[0])} /></label>
          {selectedVideo && <small className="media-file-summary">{selectedVideo.name} · {bytes(selectedVideo.size)}</small>}
          {progress !== undefined && <div role="status" className="media-upload-progress"><progress max={100} value={progress} /><span>{tr("Mengunggah video", "Uploading video")} · {progress}%</span></div>}
          <div className="module-actions"><button className="button button--primary" disabled={busy !== null || !selectedVideo}>{busy === "video" ? tr("Mengunggah…", "Uploading video…") : tr("Unggah video", "Upload video")}</button>
            {busy === "video" && <button className="button button--secondary" type="button" onClick={() => controller.current?.abort()}>{tr("Jeda", "Pause upload")}</button>}
            {current.has_video === true && <button className="button button--secondary danger-action" type="button" disabled={busy !== null} onClick={() => void remove("video")}>{tr("Hapus video", "Remove video")}</button>}</div>
        </form>
      </section>
    </div>
  </Modal>;
}
