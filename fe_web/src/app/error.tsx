"use client";

import Link from "next/link";
import { useLocale } from "@/lib/i18n";

export default function ErrorPage({ reset }: { reset: () => void }) {
  const { tr } = useLocale();
  return <main className="public-form-page"><section className="auth-card"><h2>{tr("Sedang tidak tersedia", "Temporarily unavailable")}</h2><p>{tr("Halaman gagal dimuat. Coba beberapa saat lagi.", "We could not load the workspace. Please try again in a moment.")}</p><div className="module-actions"><button className="button button--primary" onClick={reset}>{tr("Coba lagi", "Try again")}</button><Link className="button button--secondary" href="/login">{tr("Kembali ke login", "Back to login")}</Link></div></section></main>;
}
