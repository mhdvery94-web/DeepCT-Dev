"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { useLocale } from "@/lib/i18n";
import type { NewsPost } from "@/lib/types";

type MediaKind = "image" | "video";

function mediaUrl(path?: string | null, version?: string | null): string | null {
  if (!path) return null;
  const cleanPath = path.replace(/^https?:\/\/[^/]+\/api/i, "");
  const normalized = cleanPath.startsWith("/") ? cleanPath : `/${cleanPath}`;
  // Public news images & videos go through the direct /api/news/* rewrite for
  // smooth Range 206 streaming and ETag/immutable caching without BFF overhead.
  const base = normalized.startsWith("/news/")
    ? `/api${normalized}`
    : `/api/backend${normalized}`;
  if (!version) return base;
  const sep = base.includes("?") ? "&" : "?";
  return `${base}${sep}v=${encodeURIComponent(version)}`;
}

function formatDate(value: string | null | undefined, locale: "id" | "en"): string {
  if (!value) return locale === "id" ? "Riset terbaru" : "Latest research";
  return new Intl.DateTimeFormat(locale === "id" ? "id-ID" : "en-GB", {
    day: "2-digit",
    month: "short",
    year: "numeric",
  })
    .format(new Date(value))
    .toUpperCase();
}

function formatVideoSize(bytes?: number | null): string | null {
  if (!bytes || bytes <= 0) return null;
  const mb = bytes / (1024 * 1024);
  return mb >= 10 ? `${mb.toFixed(0)} MB` : `${mb.toFixed(1)} MB`;
}

export function NewsShowcase({ posts }: { posts: NewsPost[] }) {
  const { locale, tr } = useLocale();
  const [activeIndex, setActiveIndex] = useState(0);
  const [mediaKind, setMediaKind] = useState<MediaKind>("image");
  const [loadedSrcs, setLoadedSrcs] = useState<Record<string, true>>({});
  const [videoBuffering, setVideoBuffering] = useState(false);
  const imgRef = useRef<HTMLImageElement | null>(null);
  const activePost = posts[activeIndex];

  const imageSrc = activePost?.has_image
    ? mediaUrl(activePost.image_url, activePost.media_version)
    : null;
  const videoSrc = activePost?.has_video
    ? mediaUrl(activePost.video_url, activePost.media_version)
    : null;

  const availableMedia = useMemo(() => {
    if (!activePost) return [];
    const kinds: MediaKind[] = [];
    if (imageSrc) kinds.push("image");
    if (videoSrc) kinds.push("video");
    return kinds;
  }, [activePost, imageSrc, videoSrc]);

  const resolvedMedia = availableMedia.includes(mediaKind)
    ? mediaKind
    : availableMedia[0];

  // Mark already-cached / SSR-hydrated images as loaded right away.
  useEffect(() => {
    if (resolvedMedia !== "image" || !imageSrc) return;
    const el = imgRef.current;
    if (el && el.complete && el.naturalWidth > 0) {
      setLoadedSrcs((prev) => (prev[imageSrc] ? prev : { ...prev, [imageSrc]: true }));
    }
  }, [imageSrc, resolvedMedia]);

  // Preload adjacent slide images in the background so switching slides feels instant.
  useEffect(() => {
    if (posts.length <= 1) return;
    const neighborIndices = [
      (activeIndex + 1) % posts.length,
      (activeIndex - 1 + posts.length) % posts.length,
    ];
    for (const idx of neighborIndices) {
      const candidate = posts[idx];
      if (!candidate?.has_image) continue;
      const src = mediaUrl(candidate.image_url, candidate.media_version);
      if (!src || loadedSrcs[src]) continue;
      const preloader = new window.Image();
      preloader.decoding = "async";
      preloader.onload = () => {
        setLoadedSrcs((prev) => (prev[src] ? prev : { ...prev, [src]: true }));
      };
      preloader.src = src;
    }
  }, [activeIndex, posts, loadedSrcs]);

  if (!activePost) {
    return (
      <div className="news-empty">
        <span className="eyebrow">{tr("Berita Riset", "Research News")}</span>
        <h3>{tr("Publikasi sedang disiapkan", "Publications coming soon")}</h3>
        <p>
          {tr(
            "Berita riset yang sudah diterbitkan oleh admin akan tampil di sini.",
            "Published research updates from administrators will appear here.",
          )}
        </p>
      </div>
    );
  }

  const imageLoaded = Boolean(imageSrc && loadedSrcs[imageSrc]);
  const videoSizeLabel = formatVideoSize(activePost.video_size_bytes);

  const selectPost = (index: number) => {
    setActiveIndex(index);
    const nextMedia: MediaKind = posts[index]?.has_image ? "image" : "video";
    setMediaKind(nextMedia);
    setVideoBuffering(nextMedia === "video");
  };

  const switchMedia = (next: MediaKind) => {
    if (next === resolvedMedia) return;
    setMediaKind(next);
    setVideoBuffering(next === "video");
  };

  return (
    <div className="news-showcase">
      <article className="news-feature">
        <div className={`news-media news-media--${resolvedMedia ?? "empty"}`}>
          {resolvedMedia === "image" && imageSrc && (
            <>
              {!imageLoaded && <div className="news-media__skeleton" aria-hidden="true" />}
              {/* Dynamic media streamed by Laravel with ETag/immutable headers. */}
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img
                key={`img-${activePost.id}-${imageSrc}`}
                ref={imgRef}
                className="news-media__img"
                src={imageSrc}
                alt={activePost.title}
                decoding="async"
                fetchPriority={activeIndex === 0 ? "high" : "auto"}
                onLoad={() =>
                  setLoadedSrcs((prev) => (prev[imageSrc] ? prev : { ...prev, [imageSrc]: true }))
                }
                onError={() =>
                  setLoadedSrcs((prev) => (prev[imageSrc] ? prev : { ...prev, [imageSrc]: true }))
                }
              />
            </>
          )}
          {resolvedMedia === "video" && videoSrc && (
            <>
              <video
                key={`vid-${activePost.id}-${videoSrc}`}
                className="news-media__video"
                src={videoSrc}
                poster={imageSrc ?? undefined}
                controls
                preload="metadata"
                playsInline
                onLoadStart={() => setVideoBuffering(true)}
                onWaiting={() => setVideoBuffering(true)}
                onLoadedData={() => setVideoBuffering(false)}
                onCanPlay={() => setVideoBuffering(false)}
                onPlaying={() => setVideoBuffering(false)}
                onError={() => setVideoBuffering(false)}
              >
                {tr(
                  "Browser Anda tidak mendukung video HTML5.",
                  "Your browser does not support HTML5 video.",
                )}
              </video>
              {videoBuffering && (
                <div className="news-media__loader" role="status" aria-live="polite">
                  <span className="news-media__spinner" aria-hidden="true" />
                  <span>{tr("Memuat video...", "Loading video...")}</span>
                </div>
              )}
            </>
          )}
          {!resolvedMedia && (
            <div className="news-media__placeholder" aria-hidden="true">
              <span>BRIN</span>
              <small>{tr("Publikasi Riset", "Research Publication")}</small>
            </div>
          )}

          {availableMedia.length > 1 && (
            <div className="media-switcher" aria-label={tr("Pilih media", "Select media")}>
              <button
                className={resolvedMedia === "image" ? "is-active" : ""}
                type="button"
                aria-pressed={resolvedMedia === "image"}
                onClick={() => switchMedia("image")}
              >
                {tr("Foto", "Image")}
              </button>
              <button
                className={resolvedMedia === "video" ? "is-active" : ""}
                type="button"
                aria-pressed={resolvedMedia === "video"}
                onClick={() => switchMedia("video")}
              >
                Video{videoSizeLabel ? ` · ${videoSizeLabel}` : ""}
              </button>
            </div>
          )}
        </div>

        <div className="news-feature__copy">
          <div key={`copy-${activePost.id}`} className="news-copy-enter">
            <span className="eyebrow">{formatDate(activePost.published_at, locale)}</span>
            <h3>{activePost.title}</h3>
            <p>{activePost.summary}</p>
            <Link className="button button--secondary news-read-more" href={`/research/${activePost.id}`}>
              {tr("Baca selengkapnya", "Read more")} <span aria-hidden="true">→</span>
            </Link>
          </div>
          <div className="news-feature__footer">
            <span>
              {String(activeIndex + 1).padStart(2, "0")} / {String(posts.length).padStart(2, "0")}
            </span>
            <div className="news-controls">
              <button
                type="button"
                aria-label={tr("Berita sebelumnya", "Previous news")}
                onClick={() => selectPost((activeIndex - 1 + posts.length) % posts.length)}
              >
                ←
              </button>
              <button
                type="button"
                aria-label={tr("Berita berikutnya", "Next news")}
                onClick={() => selectPost((activeIndex + 1) % posts.length)}
              >
                →
              </button>
            </div>
          </div>
        </div>
      </article>

      {posts.length > 1 && (
        <div className="news-index" aria-label={tr("Daftar berita riset", "Research news list")}>
          {posts.map((post, index) => (
            <button
              key={post.id}
              type="button"
              className={index === activeIndex ? "is-active" : ""}
              aria-pressed={index === activeIndex}
              onClick={() => selectPost(index)}
            >
              <span>{String(index + 1).padStart(2, "0")}</span>
              <strong>{post.title}</strong>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
