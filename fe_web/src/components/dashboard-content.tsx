"use client";

import type { CSSProperties } from "react";
import Link from "next/link";
import { RefreshButton } from "@/components/refresh-button";
import { UiIcon, type IconName } from "@/components/ui-icon";
import { useLocale } from "@/lib/i18n";
import type { DeepCtUser, UserStats } from "@/lib/types";

type ModuleItem = readonly [string, IconName, string];

const adminModules: readonly ModuleItem[] = [
  ["/admin/users", "users", "nav.users"],
  ["/admin/access-requests", "request", "nav.accessRequests"],
  ["/admin/messages", "message", "nav.messages"],
  ["/admin/news", "news", "nav.news"],
  ["/admin/models", "model", "nav.models"],
  ["/admin/storage", "database", "nav.storage"],
  ["/admin/queue", "workflow", "nav.queue"],
];

const userModules: readonly ModuleItem[] = [
  ["/workspace/predictions", "prediction", "nav.predictions"],
  ["/workspace/models", "model", "nav.availableModels"],
  ["/workspace/messages", "message", "nav.messages"],
  ["/workspace/profile", "shield", "nav.account"],
];

export function DashboardContent({
  user,
  stats,
}: {
  user: DeepCtUser;
  stats: UserStats | null;
}) {
  const { locale, t } = useLocale();
  const isId = locale === "id";
  const isAdmin = user.role === "admin";
  const modules = isAdmin ? adminModules : userModules;
  const statuses = Object.entries(stats?.analyses_by_status ?? {});
  const largestCount = Math.max(1, ...statuses.map(([, count]) => count));
  const onlinePercent =
    stats && stats.models_total > 0
      ? Math.round((stats.models_online / stats.models_total) * 100)
      : 0;

  const cards: readonly [IconName, string, number | undefined, string][] = [
    ["activity", isId ? "Total Aktivitas" : "Total Activities", stats?.activities_total, "red"],
    ["dashboard", isId ? "Hari Ini" : "Today", stats?.activities_today, "navy"],
    ["prediction", isId ? "Total Analisis" : "Total Analyses", stats?.analyses_total, "rose"],
    ["model", isId ? "Model Online" : "Models Online", stats?.models_online, "wine"],
  ];

  const statusLabel = (key: string) => {
    const map: Record<string, string> = {
      uploaded: isId ? "Diunggah" : "Uploaded",
      pending: isId ? "Antrean" : "Queued",
      processing: isId ? "Diproses" : "Processing",
      completed: isId ? "Selesai" : "Completed",
      failed: isId ? "Gagal" : "Failed",
    };
    return map[key.toLowerCase()] ?? key.replaceAll("_", " ");
  };

  return (
    <main className="portal-content dashboard-page">
      <header className="portal-heading dashboard-heading">
        <div>
          <span className="eyebrow">BRIN · DeepCT-AI</span>
          <h1>{isId ? `Halo, ${user.name.split(" ")[0]}.` : `Hello, ${user.name.split(" ")[0]}.`}</h1>
        </div>
        <RefreshButton />
      </header>

      {!stats && (
        <p className="dashboard-notice" role="status">
          {isId ? "Statistik sementara tidak tersedia." : "Statistics temporarily unavailable."}
        </p>
      )}

      <section className="dashboard-board" aria-label="Overview">
        <article className="dashboard-tasks">
          <header className="dashboard-panel-heading">
            <span className="dashboard-panel-icon"><UiIcon name="request" size={18} /></span>
            <div>
              <span className="dashboard-kicker">{isId ? "Akses Cepat" : "Quick Access"}</span>
              <h2>{t("nav.dashboard")}</h2>
            </div>
          </header>
          <nav aria-label="Quick actions">
            {modules.slice(0, 4).map(([href, icon, key], index) => (
              <Link key={href} href={href}>
                <span className="dashboard-task-number">0{index + 1}</span>
                <span>{t(key)}</span>
                <UiIcon name={icon} size={15} />
              </Link>
            ))}
          </nav>
          <Link className="dashboard-panel-link" href={isAdmin ? "/admin/activity" : "/workspace/activity"}>
            {isAdmin ? t("nav.activity") : t("nav.myActivity")} <UiIcon name="arrow" size={14} />
          </Link>
        </article>

        <article className="dashboard-analyses">
          <header className="dashboard-panel-heading">
            <div>
              <span className="dashboard-kicker">{isId ? "Ringkasan" : "Overview"}</span>
              <h2>{isId ? "Status Analisis" : "Jobs by Status"}</h2>
            </div>
            <span className="dashboard-total">
              <strong>{stats?.analyses_total.toLocaleString() ?? "—"}</strong>
              <small>Total</small>
            </span>
          </header>
          {statuses.length > 0 && statuses.some(([, count]) => count > 0) ? (
            <div className="dashboard-chart" role="list">
              {statuses.map(([status, count]) => (
                <div className="dashboard-chart__column" key={status} role="listitem">
                  <strong>{count.toLocaleString()}</strong>
                  <div className="dashboard-chart__track">
                    <span style={{ height: `${(count / largestCount) * 100}%` }} />
                  </div>
                  <small>{statusLabel(status)}</small>
                </div>
              ))}
            </div>
          ) : (
            <div className="dashboard-chart-empty">
              <UiIcon name="prediction" size={26} />
              <p>{t("common.noRecords")}</p>
            </div>
          )}
        </article>

        <article className="dashboard-models">
          <header className="dashboard-panel-heading">
            <div>
              <span className="dashboard-kicker">{isId ? "Ketersediaan" : "Availability"}</span>
              <h2>{isAdmin ? t("nav.models") : t("nav.availableModels")}</h2>
            </div>
            <UiIcon name="model" size={20} />
          </header>
          <div
            className="dashboard-model-ring"
            style={{ "--model-angle": `${Math.min(100, onlinePercent) * 3.6}deg` } as CSSProperties}
          >
            <div>
              <strong>{stats ? `${onlinePercent}%` : "—"}</strong>
              <small>Online</small>
            </div>
          </div>
          <p>
            <strong>{stats?.models_online ?? "—"}</strong> online <span>/ {stats?.models_total ?? "—"}</span>
          </p>
          <Link className="dashboard-panel-link" href={isAdmin ? "/admin/models" : "/workspace/models"}>
            {isAdmin ? t("nav.models") : t("nav.availableModels")} <UiIcon name="arrow" size={14} />
          </Link>
        </article>
      </section>

      <section className="dashboard-stats" aria-label="Statistics">
        {cards.map(([icon, label, value, tone]) => (
          <article className={`dashboard-stat dashboard-stat--${tone}`} key={label}>
            <UiIcon name={icon} size={24} />
            <div>
              <strong>{value?.toLocaleString() ?? "—"}</strong>
              <span>{label}</span>
            </div>
          </article>
        ))}
      </section>

      {isAdmin && (
        <div className="dashboard-admin-summary">
          <Link href="/admin/users">{stats?.users_total ?? "—"} {t("nav.users")}</Link>
          <Link href="/admin/access-requests">{stats?.pending_requests ?? "—"} {t("nav.accessRequests")}</Link>
          <Link href="/admin/storage">
            {stats?.free_bytes == null ? "—" : `${(stats.free_bytes / 1024 ** 3).toFixed(1)} GB`} {isId ? "Kosong" : "Free"}
          </Link>
        </div>
      )}

      <section className="dashboard-modules">
        <header className="dashboard-section-heading">
          <div>
            <span className="dashboard-kicker">{isAdmin ? t("nav.adminSection") : t("nav.researchSection")}</span>
            <h2>{isId ? "Menu Modul" : "Modules"}</h2>
          </div>
          <UiIcon name="dashboard" size={19} />
        </header>
        <div className="dashboard-module-list">
          {modules.map(([href, icon, key]) => (
            <Link href={href} key={href}>
              <span className="dashboard-module-icon"><UiIcon name={icon} size={18} /></span>
              <span><strong>{t(key)}</strong></span>
              <UiIcon name="arrow" size={15} />
            </Link>
          ))}
        </div>
      </section>
    </main>
  );
}
