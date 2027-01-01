"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { Brand } from "@/components/brand";
import { ConnectionStatusDot } from "@/components/connection-status";
import { notifyDownloadComplete } from "@/components/download-notifications";
import { useLocale } from "@/lib/i18n";

const navItems = [
  ["#home", "nav.home"],
  ["#about", "nav.about"],
  ["#research", "nav.research"],
  ["#join", "nav.join"],
] as const;

type MobileRelease = {
  available: boolean;
  version_name: string | null;
  version_code: number | null;
  filename: string | null;
  size_bytes: number | null;
  updated_at: string | null;
  release_notes: string | null;
  download_url: string | null;
};

function formatApkSize(bytes?: number | null): string {
  if (!bytes || bytes <= 0) return "";
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function formatReleaseDate(value: string | null, locale: "id" | "en"): string {
  if (!value) return "";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  return new Intl.DateTimeFormat(locale === "id" ? "id-ID" : "en-US", {
    dateStyle: "long",
    timeZone: "Asia/Jakarta",
  }).format(date);
}

export function SiteHeader() {
  const { locale, t } = useLocale();
  const [open, setOpen] = useState(false);
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [active, setActive] = useState("#home");
  const [release, setRelease] = useState<MobileRelease | null>(null);
  const [releaseLoading, setReleaseLoading] = useState(false);
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [downloading, setDownloading] = useState(false);
  const toggle = useRef<HTMLButtonElement>(null);
  const drawerToggle = useRef<HTMLButtonElement>(null);

  const loadRelease = async () => {
    setReleaseLoading(true);
    try {
      const response = await fetch("/api/mobile-app/latest", {
        cache: "no-store",
        headers: { Accept: "application/json" },
      });
      if (!response.ok) return;
      const json = (await response.json()) as { data?: MobileRelease };
      if (json.data) setRelease(json.data);
    } catch {
      // Non-fatal.
    } finally {
      setReleaseLoading(false);
    }
  };

  useEffect(() => {
    let mounted = true;
    fetch("/api/mobile-app/latest", {
      cache: "no-store",
      headers: { Accept: "application/json" },
    })
      .then((response) => (response.ok ? response.json() : null))
      .then((json: { data?: MobileRelease } | null) => {
        if (!mounted || !json?.data) return;
        setRelease(json.data);
        // A "new version" notification opens the page as /?app=android.
        if (new URLSearchParams(window.location.search).get("app") === "android") setConfirmOpen(true);
      })
      .catch(() => null);
    return () => {
      mounted = false;
    };
  }, []);

  useEffect(() => {
    document.body.classList.toggle("menu-open", open || confirmOpen);
    const close = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (confirmOpen) { setConfirmOpen(false); return; }
      if (drawerOpen) { setDrawerOpen(false); drawerToggle.current?.focus(); return; }
      if (open) { setOpen(false); toggle.current?.focus(); }
    };
    const resize = () => { if (window.innerWidth > 900) setOpen(false); };
    window.addEventListener("keydown", close);
    window.addEventListener("resize", resize);
    return () => {
      document.body.classList.remove("menu-open");
      window.removeEventListener("keydown", close);
      window.removeEventListener("resize", resize);
    };
  }, [open, drawerOpen, confirmOpen]);

  useEffect(() => {
    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) if (entry.isIntersecting) setActive(`#${entry.target.id}`);
      },
      { rootMargin: "-15% 0px -60% 0px" },
    );
    navItems.forEach(([href]) => {
      const element = document.querySelector(href);
      if (element) observer.observe(element);
    });
    return () => observer.disconnect();
  }, []);

  function openMobileDownloadPrompt() {
    setOpen(false);
    setDrawerOpen(false);
    void loadRelease();
    setConfirmOpen(true);
  }

  function confirmDownloadApk() {
    if (!release?.available || !release.download_url) return;
    setDownloading(true);
    const filename = release.filename || "deepct-ai.apk";
    const anchor = document.createElement("a");
    anchor.href = release.download_url;
    anchor.download = filename;
    anchor.rel = "noopener";
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    notifyDownloadComplete(
      `apk-${Date.now()}`,
      filename,
      release.size_bytes ? formatApkSize(release.size_bytes) : undefined,
    );
    window.setTimeout(() => {
      setDownloading(false);
      setConfirmOpen(false);
    }, 900);
  }

  const versionTag =
    release?.available && release.version_name
      ? `v${release.version_name}${release.size_bytes ? ` · ${formatApkSize(release.size_bytes)}` : ""}`
      : releaseLoading
        ? t("common.loading")
        : "Android APK";
  const updatedOn = release?.available ? formatReleaseDate(release.updated_at, locale) : "";

  return (
    <>
      <header className="site-header">
        <div className="site-header__inner bl-container">
          <Brand compact />

          <button
            className="menu-button"
            ref={toggle}
            type="button"
            aria-expanded={open}
            aria-controls="primary-navigation"
            onClick={() => setOpen((value) => !value)}
          >
            <span className="sr-only">Menu</span>
            <span />
            <span />
            <span />
          </button>

          <nav
            id="primary-navigation"
            className={`site-nav${open ? " site-nav--open" : ""}`}
            aria-label="Primary navigation"
          >
            {navItems.map(([href, key]) => (
              <a
                key={href}
                href={href}
                className={active === href ? "is-active" : ""}
                aria-current={active === href ? "location" : undefined}
                onClick={() => {
                  setActive(href);
                  setOpen(false);
                }}
              >
                {t(key)}
              </a>
            ))}

            <button
              type="button"
              className="site-nav__mobile-item"
              onClick={openMobileDownloadPrompt}
            >
              <span>{t("nav.mobileApp")}</span>
              <small>{versionTag}</small>
              {updatedOn && <small>{t("apk.updated")}: {updatedOn}</small>}
            </button>

            <ConnectionStatusDot light />

            <Link className="button site-nav__login" href="/login">
              {t("nav.login")}
            </Link>

            <div className="header-hamburger-wrap">
              <button
                ref={drawerToggle}
                type="button"
                className="header-hamburger-btn"
                aria-label={t("nav.mobileApp")}
                aria-expanded={drawerOpen}
                aria-controls="header-extra-menu"
                onClick={() => setDrawerOpen((value) => !value)}
              >
                <span />
                <span />
                <span />
              </button>

              {drawerOpen && (
                <>
                  <button
                    type="button"
                    className="header-menu-backdrop"
                    aria-label={t("common.close")}
                    onClick={() => setDrawerOpen(false)}
                  />
                  <div id="header-extra-menu" className="header-extra-menu" role="menu">
                    <span className="header-extra-menu__heading">{t("apk.badge")}</span>
                    <button
                      type="button"
                      role="menuitem"
                      className="header-extra-menu__item"
                      onClick={openMobileDownloadPrompt}
                    >
                      <strong>{t("nav.mobileApp")}</strong>
                      <small>{versionTag}</small>
                      {updatedOn && <small>{t("apk.updated")}: {updatedOn}</small>}
                    </button>
                  </div>
                </>
              )}
            </div>
          </nav>
        </div>
      </header>

      {confirmOpen && (
        <div
          className="apk-modal-backdrop"
          role="presentation"
          onClick={(event) => {
            if (event.target === event.currentTarget && !downloading) setConfirmOpen(false);
          }}
        >
          <div className="apk-modal" role="dialog" aria-modal="true" aria-labelledby="apk-download-title">
            <span className="eyebrow">{t("apk.badge")}</span>
            <h2 id="apk-download-title">{t("apk.title")}</h2>
            {releaseLoading && !release ? (
              <p className="apk-modal__copy">
                <span className="btn-spinner-row">
                  <span className="ui-spinner ui-spinner--dark" aria-hidden="true" />
                  {t("common.loading")}
                </span>
              </p>
            ) : release?.available ? (
              <>
                <p className="apk-modal__copy">{t("apk.availableCopy")}</p>
                <p className="apk-modal__copy">{t("apk.compatibility")}</p>
                <dl className="apk-modal__meta">
                  <div>
                    <dt>{t("apk.version")}</dt>
                    <dd>v{release.version_name}</dd>
                  </div>
                  {release.version_code ? (
                    <div>
                      <dt>{t("apk.releaseNumber")}</dt>
                      <dd>#{release.version_code}</dd>
                    </div>
                  ) : null}
                  {formatReleaseDate(release.updated_at, locale) ? (
                    <div>
                      <dt>{t("apk.updated")}</dt>
                      <dd>{formatReleaseDate(release.updated_at, locale)}</dd>
                    </div>
                  ) : null}
                  {release.size_bytes ? (
                    <div>
                      <dt>{t("apk.size")}</dt>
                      <dd>{formatApkSize(release.size_bytes)}</dd>
                    </div>
                  ) : null}
                </dl>
                <p className="apk-modal__notes">{t("apk.updateHint")}</p>
              </>
            ) : (
              <p className="apk-modal__copy">{t("apk.unavailableCopy")}</p>
            )}

            <div className="apk-modal__actions">
              <button
                type="button"
                className="button button--primary"
                disabled={!release?.available || downloading}
                onClick={confirmDownloadApk}
              >
                {downloading ? (
                  <span className="btn-spinner-row">
                    <span className="ui-spinner" aria-hidden="true" />
                    {t("apk.downloading")}
                  </span>
                ) : (
                  t("apk.download")
                )}
              </button>
              <button
                type="button"
                className="button button--secondary"
                disabled={downloading}
                onClick={() => setConfirmOpen(false)}
              >
                {t("common.cancel")}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
