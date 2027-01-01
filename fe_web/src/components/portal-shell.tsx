"use client";

import type { ReactNode } from "react";
import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import gsap from "gsap";
import { useGSAP } from "@gsap/react";
import { Brand } from "@/components/brand";
import { ConnectionStatusDot } from "@/components/connection-status";
import { CreatorCredit } from "@/components/creator-credit";
import { UiIcon, type IconName } from "@/components/ui-icon";
import { backend } from "@/lib/client-api";
import { LanguageToggle, useLocale } from "@/lib/i18n";
import { languageHeader } from "@/lib/locale-text";
import { subscribeRealtime, useRealtimeState } from "@/lib/reverb-client";
import { avatarBackendUrl, type DeepCtUser } from "@/lib/types";

gsap.registerPlugin(useGSAP);

type NavigationItem = readonly [string, IconName, string];

const adminNavigation: readonly NavigationItem[] = [
  ["/dashboard", "dashboard", "nav.dashboard"],
  ["/admin/users", "users", "nav.users"],
  ["/admin/access-requests", "request", "nav.accessRequests"],
  ["/admin/messages", "message", "nav.messages"],
  ["/admin/news", "news", "nav.news"],
  ["/admin/models", "model", "nav.models"],
  ["/admin/storage", "database", "nav.storage"],
  ["/admin/queue", "workflow", "nav.queue"],
  ["/workspace/profile", "shield", "nav.account"],
  ["/admin/activity", "activity", "nav.activity"],
];

const userNavigation: readonly NavigationItem[] = [
  ["/dashboard", "dashboard", "nav.dashboard"],
  ["/workspace/predictions", "prediction", "nav.predictions"],
  ["/workspace/models", "model", "nav.availableModels"],
  ["/workspace/messages", "message", "nav.messages"],
  ["/workspace/profile", "shield", "nav.account"],
  ["/workspace/activity", "activity", "nav.myActivity"],
];

type NotifRow = {
  id: string;
  title: string;
  body: string;
  link?: string | null;
  read: boolean;
  created_at?: string | null;
};

function initials(name: string): string {
  return name
    .split(/\s+/)
    .slice(0, 2)
    .map((part) => part[0])
    .join("")
    .toUpperCase();
}

export function PortalShell({ user, children }: { user: DeepCtUser; children: ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  const { t } = useLocale();
  const [open, setOpen] = useState(false);
  const [bellOpen, setBellOpen] = useState(false);
  const [loggingOut, setLoggingOut] = useState(false);
  const [unreadNotifs, setUnreadNotifs] = useState(0);
  const [unreadMessages, setUnreadMessages] = useState(0);
  const [notifItems, setNotifItems] = useState<NotifRow[]>([]);
  const [notifLoading, setNotifLoading] = useState(false);
  const [notifError, setNotifError] = useState("");
  const main = useRef<HTMLDivElement>(null);
  const toggle = useRef<HTMLButtonElement>(null);
  const countsInFlight = useRef(false);
  const bellOpenRef = useRef(false);
  const realtimeState = useRealtimeState();

  useEffect(() => {
    bellOpenRef.current = bellOpen;
  }, [bellOpen]);

  const navigation = user.role === "admin" ? adminNavigation : userNavigation;
  const matchedNav = navigation.find(
    ([href]) => pathname === href || (href !== "/dashboard" && pathname.startsWith(`${href}/`)),
  );
  const currentLabel =
    pathname.startsWith("/workspace/notifications")
      ? t("nav.notifications")
      : matchedNav
        ? t(matchedNav[2])
        : t("nav.workspace");

  const avatar = user.avatar_url
    // eslint-disable-next-line @next/next/no-img-element
    ? <img src={avatarBackendUrl(user.id, user.avatar_version)} alt="" />
    : initials(user.name);

  const fetchCounts = useCallback(async () => {
    if (countsInFlight.current) return;
    countsInFlight.current = true;
    try {
      const json = await backend("/notifications/unread-count");
      const data = (json.data ?? {}) as { notifications?: number; messages?: number };
      setUnreadNotifs(Number(data.notifications ?? 0));
      setUnreadMessages(Number(data.messages ?? 0));
    } catch {
      // Non-fatal background poll (401 still dispatches deepct:auth-expired via backend()).
    } finally {
      countsInFlight.current = false;
    }
  }, []);

  const loadBellItems = useCallback(async () => {
    setNotifLoading(true);
    setNotifError("");
    try {
      const json = await backend("/notifications?per_page=8");
      setNotifItems(Array.isArray(json.data) ? (json.data as NotifRow[]) : []);
      if (typeof json.meta?.unread === "number") setUnreadNotifs(json.meta.unread);
    } catch (reason) {
      setNotifError(reason instanceof Error ? reason.message : t("common.error"));
    } finally {
      setNotifLoading(false);
    }
  }, [t]);

  useEffect(() => {
    void Promise.resolve().then(() => fetchCounts());
    const intervalMs = realtimeState === "connected" ? 60000 : 30000;
    const timer = window.setInterval(() => {
      if (!document.hidden) void fetchCounts();
    }, intervalMs);
    const onVisible = () => {
      if (!document.hidden) void fetchCounts();
    };
    const onUnreadChanged = () => {
      void fetchCounts();
      if (bellOpenRef.current) void loadBellItems();
    };
    document.addEventListener("visibilitychange", onVisible);
    window.addEventListener("deepct:unread-changed", onUnreadChanged);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
      window.removeEventListener("deepct:unread-changed", onUnreadChanged);
    };
  }, [fetchCounts, loadBellItems, pathname, realtimeState]);

  useEffect(() => {
    const channel = `private-user.${user.id}`;
    const offNotif = subscribeRealtime(channel, "notification.created", () => {
      void fetchCounts();
      if (bellOpenRef.current) void loadBellItems();
    });
    const offCounts = subscribeRealtime(channel, "unread.updated", (payload) => {
      const data = payload as { notifications?: number; messages?: number } | null;
      if (data && typeof data.notifications === "number") {
        setUnreadNotifs(data.notifications);
      }
      if (data && typeof data.messages === "number") {
        setUnreadMessages(data.messages);
      }
      if (!data || (typeof data.notifications !== "number" && typeof data.messages !== "number")) {
        void fetchCounts();
      }
    });
    return () => {
      offNotif();
      offCounts();
    };
  }, [user.id, fetchCounts, loadBellItems]);

  useEffect(() => {
    document.body.classList.toggle("menu-open", open);
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (bellOpen) setBellOpen(false);
      if (open) { setOpen(false); toggle.current?.focus(); }
    };
    const resize = () => { if (window.innerWidth > 800) setOpen(false); };
    window.addEventListener("keydown", closeOnEscape);
    window.addEventListener("resize", resize);
    return () => {
      document.body.classList.remove("menu-open");
      window.removeEventListener("keydown", closeOnEscape);
      window.removeEventListener("resize", resize);
    };
  }, [open, bellOpen]);

  useGSAP(
    () => {
      if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
      gsap.fromTo(
        ".portal-content",
        { autoAlpha: 0, y: 12 },
        { autoAlpha: 1, y: 0, duration: 0.35, ease: "power3.out", clearProps: "transform,opacity,visibility" },
      );
    },
    { scope: main, dependencies: [pathname], revertOnUpdate: true },
  );

  async function toggleBell() {
    const next = !bellOpen;
    setBellOpen(next);
    if (next) await loadBellItems();
  }

  async function markAllNotificationsRead() {
    await backend("/notifications/read-all", "POST", {}).catch(() => null);
    setUnreadNotifs(0);
    setNotifItems((prev) => prev.map((item) => ({ ...item, read: true })));
    window.dispatchEvent(new CustomEvent("deepct:unread-changed"));
  }

  async function openNotification(item: NotifRow) {
    setBellOpen(false);
    if (!item.read) {
      void backend(`/notifications/${item.id}/read`, "POST", {})
        .then(() => {
          void fetchCounts();
          window.dispatchEvent(new CustomEvent("deepct:unread-changed"));
        })
        .catch(() => null);
    }
    const link = (item.link ?? "").trim();
    if (link === "messages") {
      router.push(user.role === "admin" ? "/admin/messages" : "/workspace/messages");
    } else if (link === "access-requests" && user.role === "admin") {
      router.push("/admin/access-requests");
    } else if (link === "models") {
      router.push(user.role === "admin" ? "/admin/models" : "/workspace/models");
    } else if (link === "storage" && user.role === "admin") {
      router.push("/admin/storage");
    } else if (link === "queue" && user.role === "admin") {
      router.push("/admin/queue");
    } else if (link === "users" && user.role === "admin") {
      router.push("/admin/users");
    } else if (link === "mobile-app") {
      // The landing page holds the APK details and the download button.
      router.push("/?app=android");
    } else if (link === "dashboard") {
      router.push("/dashboard");
    } else if (link.startsWith("predictions/")) {
      const targetId = link.slice("predictions/".length).trim();
      router.push(targetId ? `/workspace/predictions?open=${encodeURIComponent(targetId)}` : "/workspace/predictions");
    } else if (link.startsWith("predictions")) {
      router.push("/workspace/predictions");
    } else {
      router.push("/workspace/notifications");
    }
  }

  async function logout() {
    if (loggingOut) return;
    setLoggingOut(true);
    try {
      const controller = new AbortController();
      const timer = window.setTimeout(() => controller.abort(), 8000);
      await fetch("/api/auth/logout", { method: "POST", signal: controller.signal, headers: languageHeader() }).catch(() => null);
      window.clearTimeout(timer);
    } finally {
      router.replace("/login");
      router.refresh();
    }
  }

  return (
    <div className="portal flat-portal">
      <aside id="portal-navigation" className={`portal-sidebar${open ? " is-open" : ""}`}>
        <div className="portal-sidebar__brand">
          <Brand compact />
        </div>
        <span className="portal-sidebar__label">
          {user.role === "admin" ? t("nav.adminSection") : t("nav.researchSection")}
        </span>
        <nav className="portal-nav" aria-label="Portal navigation">
          {navigation.map(([href, icon, key]) => {
            const active = pathname === href || (href !== "/dashboard" && pathname.startsWith(`${href}/`));
            const label = t(key);
            const showMsgBadge = (href === "/admin/messages" || href === "/workspace/messages") && unreadMessages > 0;
            return (
              <Link
                href={href}
                prefetch={false}
                key={href}
                className={active ? "is-active" : ""}
                aria-current={active ? "page" : undefined}
                title={label}
                onClick={() => setOpen(false)}
              >
                <span className="portal-nav__icon"><UiIcon name={icon} size={18} /></span>
                <span className="portal-nav__label">{label}</span>
                {showMsgBadge && (
                  <span className="portal-nav__badge" aria-label={`${unreadMessages} unread`}>
                    {unreadMessages > 99 ? "99+" : unreadMessages}
                  </span>
                )}
              </Link>
            );
          })}
        </nav>
        <div className="portal-user">
          <span className="portal-user__avatar" aria-hidden="true">{avatar}</span>
          <span className="portal-user__copy">
            <strong>{user.name}</strong>
            <span>{user.email}</span>
          </span>
          <button
            className="logout-button"
            type="button"
            title={t("nav.logout")}
            aria-label={t("nav.logout")}
            disabled={loggingOut}
            onClick={logout}
          >
            {loggingOut ? <span className="ui-spinner ui-spinner--sm" aria-hidden="true" /> : <UiIcon name="logout" size={17} />}
          </button>
        </div>
      </aside>
      <button
        className={`portal-backdrop${open ? " is-open" : ""}`}
        type="button"
        tabIndex={open ? 0 : -1}
        aria-label={t("common.close")}
        onClick={() => setOpen(false)}
      />
      <div className="portal-main" ref={main}>
        <header className="portal-topbar">
          <div className="portal-topbar__title">
            <button
              className="portal-menu-button"
              ref={toggle}
              type="button"
              aria-label="Toggle navigation"
              aria-controls="portal-navigation"
              aria-expanded={open}
              onClick={() => setOpen((value) => !value)}
            >
              <UiIcon name="menu" size={19} />
            </button>
            <span>
              <small>{t("nav.workspace")}</small>
              <strong>{currentLabel}</strong>
            </span>
          </div>
          <div className="portal-topbar__status">
            <ConnectionStatusDot />
            <LanguageToggle />
            <div className="bell-wrap">
              <button
                type="button"
                className="bell-button"
                aria-label={t("nav.notifications")}
                aria-expanded={bellOpen}
                onClick={() => void toggleBell()}
              >
                <UiIcon name="bell" size={17} />
                {unreadNotifs > 0 && (
                  <span className="bell-badge">
                    {unreadNotifs > 99 ? "99+" : unreadNotifs}
                  </span>
                )}
              </button>
              {bellOpen && (
                <>
                  <button
                    type="button"
                    className="bell-backdrop"
                    aria-label={t("common.close")}
                    onClick={() => setBellOpen(false)}
                  />
                  <div className="bell-popover" role="dialog" aria-label={t("notif.title")}>
                    <div className="bell-popover__head">
                      <strong>{t("notif.title")}</strong>
                      {unreadNotifs > 0 && (
                        <button
                          type="button"
                          className="button button--secondary button--sm"
                          onClick={() => void markAllNotificationsRead()}
                        >
                          {t("common.markAllRead")}
                        </button>
                      )}
                    </div>
                    <div className="bell-popover__list">
                      {notifLoading ? (
                        <div className="bell-item"><small>{t("common.loading")}</small></div>
                      ) : notifError ? (
                        <div className="bell-item"><small>{notifError}</small></div>
                      ) : notifItems.length === 0 ? (
                        <div className="bell-item"><small>{t("notif.empty")}</small></div>
                      ) : (
                        notifItems.map((item) => (
                          <button
                            key={item.id}
                            type="button"
                            className={`bell-item${item.read ? "" : " is-unread"}`}
                            onClick={() => void openNotification(item)}
                          >
                            <strong>{item.title}</strong>
                            {item.body && <p>{item.body}</p>}
                            {item.created_at && (
                              <small>{new Date(item.created_at).toLocaleString()}</small>
                            )}
                          </button>
                        ))
                      )}
                    </div>
                    <div className="bell-popover__foot">
                      <Link href="/workspace/notifications" onClick={() => setBellOpen(false)}>
                        {t("common.viewAll")}
                      </Link>
                      <button type="button" onClick={() => setBellOpen(false)}>
                        {t("common.close")}
                      </button>
                    </div>
                  </div>
                </>
              )}
            </div>
            <span className="portal-account__avatar" aria-hidden="true">{avatar}</span>
            <span className="portal-account__copy">
              <strong>{user.name}</strong>
              <small>{user.role === "admin" ? t("role.admin") : t("role.user")}</small>
            </span>
            <Link
              className="portal-account__security"
              href="/change-password"
              aria-label={t("common.changePassword")}
              title={t("common.changePassword")}
            >
              <UiIcon name="shield" size={16} />
            </Link>
          </div>
        </header>
        {children}
        <footer className="portal-footer">
          <CreatorCredit />
          <span className="template-credit">
            <Link href="/privacy-policy">{t("nav.privacy")}</Link> · DeepCT-AI v1.0
          </span>
        </footer>
      </div>
      {loggingOut && (
        <div className="auth-loading-overlay" role="status" aria-live="polite">
          <div className="auth-loading-card">
            <span className="ui-spinner ui-spinner--lg" aria-hidden="true" />
            <strong>{t("nav.logout")}…</strong>
          </div>
        </div>
      )}
    </div>
  );
}
