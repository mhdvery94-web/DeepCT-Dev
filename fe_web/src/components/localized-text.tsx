"use client";

import { useLocale } from "@/lib/i18n";

export function Tr({ id, en }: { id: string; en: string }) {
  const { tr } = useLocale();
  return <>{tr(id, en)}</>;
}

export function PortalHeading({
  eyebrowId,
  eyebrowEn,
  titleId,
  titleEn,
  descId,
  descEn,
}: {
  eyebrowId: string;
  eyebrowEn: string;
  titleId: string;
  titleEn: string;
  descId?: string;
  descEn?: string;
}) {
  const { tr } = useLocale();
  return (
    <header className="portal-heading">
      <div>
        <span className="eyebrow">{tr(eyebrowId, eyebrowEn)}</span>
        <h1>{tr(titleId, titleEn)}</h1>
        {descId && descEn && <p>{tr(descId, descEn)}</p>}
      </div>
    </header>
  );
}

export function LocalizedDate({ value }: { value: string }) {
  const { locale } = useLocale();
  return (
    <time dateTime={value}>
      {new Intl.DateTimeFormat(locale === "id" ? "id-ID" : "en-GB", {
        dateStyle: "long",
        timeZone: "Asia/Jakarta",
      }).format(new Date(value))}
    </time>
  );
}
