"use client";

import { DataModule } from "@/components/data-module";
import { PredictionWorkspace } from "@/components/prediction-workspace";
import { QueueMonitor } from "@/components/queue-monitor";
import { UnifiedMessages } from "@/components/unified-messages";
import { useLocale } from "@/lib/i18n";

const titleKeyMap: Record<string, string> = {
  "User management": "nav.users",
  "Access requests": "nav.accessRequests",
  "Messages": "nav.messages",
  "Support inbox": "nav.messages",
  "Research news": "nav.news",
  "Model management": "nav.models",
  "Available models": "nav.availableModels",
  "Predictions": "nav.predictions",
  "Disk management": "nav.storage",
  "Queue monitor": "nav.queue",
  "Account settings": "nav.account",
  "Activity logs": "nav.activity",
  "My activity": "nav.myActivity",
  "Notifications": "nav.notifications",
};

export function ModulePage({
  eyebrow,
  title,
  description,
}: {
  eyebrow: string;
  title: string;
  description?: string | { id: string; en: string };
}) {
  const { t, locale } = useLocale();
  const translatedTitle = titleKeyMap[title] ? t(titleKeyMap[title]) : title;
  const translatedEyebrow =
    eyebrow.toLowerCase().includes("admin") ? t("nav.adminSection") : t("nav.researchSection");

  return (
    <main className="portal-content">
      <header className="portal-heading">
        <div>
          <span className="eyebrow">{translatedEyebrow}</span>
          <h1>{translatedTitle}</h1>
          {description && <p className="module-note" style={{ marginTop: 4 }}>{typeof description === "string" ? description : description[locale === "id" ? "id" : "en"]}</p>}
        </div>
      </header>
      {title === "Predictions" ? (
        <PredictionWorkspace />
      ) : title === "Queue monitor" ? (
        <QueueMonitor />
      ) : title === "Messages" || title === "Support inbox" ? (
        <UnifiedMessages isAdmin={title === "Support inbox"} />
      ) : (
        <DataModule title={title} />
      )}
    </main>
  );
}
