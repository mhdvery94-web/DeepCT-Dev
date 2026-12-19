"use client";

import { useRouter } from "next/navigation";
import { useTransition } from "react";
import { UiIcon } from "@/components/ui-icon";
import { useLocale } from "@/lib/i18n";

export function RefreshButton() {
  const router = useRouter();
  const { tr } = useLocale();
  const [pending, startTransition] = useTransition();
  return (
    <button
      className="dashboard-refresh"
      type="button"
      disabled={pending}
      onClick={() => startTransition(() => router.refresh())}
    >
      <UiIcon name="refresh" size={16} />
      {pending ? tr("Menyegarkan…", "Refreshing…") : tr("Segarkan", "Refresh")}
    </button>
  );
}
