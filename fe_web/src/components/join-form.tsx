"use client";

import { FormEvent, useState } from "react";
import Link from "next/link";
import { useLocale } from "@/lib/i18n";
import { languageHeader } from "@/lib/locale-text";

type FormState = { status: "idle" | "submitting" | "success" | "error"; message: string };

export function JoinForm() {
  const { locale, t } = useLocale();
  const isId = locale === "id";
  const [state, setState] = useState<FormState>({ status: "idle", message: "" });

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setState({ status: "submitting", message: "" });

    const form = event.currentTarget;
    const data = new FormData(form);
    const payload = Object.fromEntries(data.entries());

    try {
      const response = await fetch("/api/backend/access-requests", {
        method: "POST",
        headers: { "Content-Type": "application/json", Accept: "application/json", ...languageHeader() },
        body: JSON.stringify(payload),
      });
      const result = (await response.json().catch(() => null)) as
        | { message?: string; errors?: Record<string, string[]> }
        | null;

      if (!response.ok) {
        if (response.status >= 502) {
          window.dispatchEvent(new Event("deepct:connection-error"));
          throw new Error(isId ? "Server sedang tidak dapat dijangkau." : "Server is unreachable.");
        }
        const validation = result?.errors
          ? Object.values(result.errors).flat().find(Boolean)
          : undefined;
        throw new Error(validation ?? result?.message ?? (isId ? "Permintaan gagal dikirim." : "Request failed."));
      }

      window.dispatchEvent(new Event("deepct:connection-restored"));
      form.reset();
      setState({
        status: "success",
        message: result?.message ?? (isId ? "Permintaan diterima untuk ditinjau admin." : "Request received for review."),
      });
    } catch (error) {
      if (error instanceof TypeError) window.dispatchEvent(new Event("deepct:connection-error"));
      setState({
        status: "error",
        message:
          error instanceof TypeError
            ? (isId ? "Koneksi ke server terputus." : "Connection lost.")
            : error instanceof Error
              ? error.message
              : (isId ? "Terjadi kesalahan." : "Unexpected error."),
      });
    }
  }

  if (state.status === "success") {
    return (
      <div className="form-success" role="status">
        <span aria-hidden="true">✓</span>
        <h3>{t("landing.formSuccessTitle")}</h3>
        <p>{state.message}</p>
        <button
          className="button button--secondary"
          type="button"
          onClick={() => setState({ status: "idle", message: "" })}
        >
          {t("landing.formAnother")}
        </button>
      </div>
    );
  }

  return (
    <form className="join-form" onSubmit={submit}>
      <div className="form-grid">
        <label>
          <span>{t("col.firstName")}</span>
          <input name="first_name" autoComplete="given-name" placeholder="Ayu" required maxLength={100} />
        </label>
        <label>
          <span>{t("col.lastName")}</span>
          <input name="last_name" autoComplete="family-name" placeholder="Pratama" required maxLength={100} />
        </label>
      </div>
      <div className="form-grid">
        <label>
          <span>{t("col.email")}</span>
          <input name="email" type="email" autoComplete="email" placeholder="nama@brin.go.id" required maxLength={255} />
        </label>
        <label>
          <span>{t("col.phone")}</span>
          <input name="phone" type="tel" autoComplete="tel" placeholder="+6281234567890" required maxLength={30} />
        </label>
      </div>
      <label>
        <span>{t("col.institution")}</span>
        <input name="institution" autoComplete="organization" placeholder="BRIN / Universitas" required maxLength={255} />
      </label>
      <label>
        <span>{t("col.reason")} <small>({isId ? "opsional" : "optional"})</small></span>
        <textarea name="reason" rows={2} maxLength={2000} placeholder={isId ? "Rekonstruksi CT / riset citra" : "CT reconstruction / imaging research"} />
      </label>

      <p className="join-privacy-note">
        <Link href="/privacy-policy">{t("nav.privacy")}</Link>
      </p>

      {state.status === "error" && (
        <p className="form-message form-message--error" role="alert">{state.message}</p>
      )}

      <button className="button button--primary button--wide" disabled={state.status === "submitting"}>
        {state.status === "submitting" ? (
          <span className="btn-spinner-row">
            <span className="ui-spinner" aria-hidden="true" />
            {t("landing.formSubmitting")}
          </span>
        ) : (
          t("landing.formSubmit")
        )}
      </button>
    </form>
  );
}
