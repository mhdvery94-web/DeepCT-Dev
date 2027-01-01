"use client";

import { FormEvent, useState } from "react";
import { useRouter } from "next/navigation";
import { useLocale } from "@/lib/i18n";
import { languageHeader } from "@/lib/locale-text";
import type { DeepCtUser } from "@/lib/types";

export function LoginForm({ nextPath = "/dashboard" }: { nextPath?: string }) {
  const router = useRouter();
  const { locale, t } = useLocale();
  const isId = locale === "id";
  const [error, setError] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [phase, setPhase] = useState<"idle" | "auth" | "redirect">("idle");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setSubmitting(true);
    setPhase("auth");

    if (typeof navigator !== "undefined" && !navigator.onLine) {
      window.dispatchEvent(new Event("deepct:connection-error"));
      setError(isId ? "Koneksi internet terputus." : "No internet connection.");
      setSubmitting(false);
      setPhase("idle");
      return;
    }

    const formData = new FormData(event.currentTarget);
    const controller = new AbortController();
    const timeout = window.setTimeout(() => controller.abort(), 20000);

    try {
      const response = await fetch("/api/auth/login", {
        method: "POST",
        signal: controller.signal,
        headers: { "Content-Type": "application/json", Accept: "application/json", ...languageHeader() },
        body: JSON.stringify({
          email: formData.get("email"),
          password: formData.get("password"),
        }),
      });
      const payload = (await response.json().catch(() => null)) as
        | { message?: string; data?: { user?: DeepCtUser } }
        | null;

      if (response.status === 502 || response.status === 503 || response.status === 504) {
        window.dispatchEvent(new Event("deepct:connection-error"));
        throw new Error(isId ? "Server sedang tidak dapat dijangkau." : "Server is unreachable.");
      }

      if (!response.ok) {
        throw new Error(payload?.message ?? (isId ? "Login gagal." : "Sign in failed."));
      }

      window.dispatchEvent(new Event("deepct:connection-restored"));
      setPhase("redirect");
      const destination = payload?.data?.user?.must_change_password
        ? "/change-password"
        : nextPath;
      router.replace(destination);
      router.refresh();
    } catch (reason) {
      if (reason instanceof DOMException && reason.name === "AbortError") {
        window.dispatchEvent(new Event("deepct:connection-error"));
        setError(isId ? "Waktu koneksi habis." : "Connection timed out.");
      } else if (reason instanceof TypeError) {
        window.dispatchEvent(new Event("deepct:connection-error"));
        setError(isId ? "Koneksi ke server terputus." : "Connection lost.");
      } else {
        setError(reason instanceof Error ? reason.message : (isId ? "Terjadi kesalahan." : "Unexpected error."));
      }
      setSubmitting(false);
      setPhase("idle");
    } finally {
      window.clearTimeout(timeout);
    }
  }

  return (
    <>
      <form className="auth-form" onSubmit={submit} aria-busy={submitting}>
        <label>
          <span>{t("col.email")}</span>
          <input type="email" name="email" autoComplete="email" required autoFocus disabled={submitting} />
        </label>
        <label>
          <span>{isId ? "Kata Sandi" : "Password"}</span>
          <input type="password" name="password" autoComplete="current-password" required disabled={submitting} />
        </label>
        {error && (
          <p className="form-message form-message--error" role="alert">
            {error}
          </p>
        )}
        <button className="button button--primary button--wide" disabled={submitting}>
          {submitting ? (
            <span className="btn-spinner-row">
              <span className="ui-spinner" aria-hidden="true" />
              {phase === "redirect"
                ? (isId ? "Membuka workspace…" : "Opening workspace…")
                : (isId ? "Memverifikasi…" : "Verifying…")}
            </span>
          ) : (
            t("nav.login")
          )}
        </button>
      </form>

      {submitting && (
        <div className="auth-loading-overlay" role="status" aria-live="polite">
          <div className="auth-loading-card">
            <span className="ui-spinner ui-spinner--lg" aria-hidden="true" />
            <strong>
              {phase === "redirect"
                ? (isId ? "Membuka workspace…" : "Opening workspace…")
                : (isId ? "Memverifikasi akun…" : "Verifying account…")}
            </strong>
          </div>
        </div>
      )}
    </>
  );
}
