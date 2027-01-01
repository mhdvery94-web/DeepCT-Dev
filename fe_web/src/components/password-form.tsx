"use client";

import { FormEvent, useState } from "react";
import { useRouter } from "next/navigation";
import { useLocale } from "@/lib/i18n";
import { errorText, languageHeader } from "@/lib/locale-text";

export function PasswordForm() {
  const router = useRouter();
  const { tr } = useLocale();
  const [state, setState] = useState({ submitting: false, message: "", error: false });

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = new FormData(form);
    const password = String(values.get("password") ?? "");
    const confirmation = String(values.get("password_confirmation") ?? "");

    if (password !== confirmation) {
      setState({
        submitting: false,
        error: true,
        message: tr("Konfirmasi kata sandi tidak cocok.", "Password confirmation does not match."),
      });
      return;
    }

    setState({ submitting: true, error: false, message: "" });
    try {
      const response = await fetch("/api/backend/me/password", {
        method: "POST",
        headers: { "Content-Type": "application/json", Accept: "application/json", ...languageHeader() },
        body: JSON.stringify({
          current_password: values.get("current_password"),
          password,
          password_confirmation: confirmation,
        }),
      });
      const payload = (await response.json().catch(() => null)) as
        | { message?: string; errors?: Record<string, string[]> }
        | null;

      if (!response.ok) {
        const validation = payload?.errors
          ? Object.values(payload.errors).flat().find(Boolean)
          : undefined;
        throw new Error(
          validation ??
            payload?.message ??
            tr("Kata sandi tidak dapat diubah.", "Unable to update password."),
        );
      }

      setState({
        submitting: false,
        error: false,
        message: tr("Kata sandi berhasil diubah.", "Password updated successfully."),
      });
      router.replace("/dashboard");
      router.refresh();
    } catch (error) {
      setState({
        submitting: false,
        error: true,
        message: errorText(error, tr("Terjadi kesalahan.", "An unexpected error occurred.")),
      });
    }
  }

  return (
    <form className="password-form" onSubmit={submit}>
      <label>
        <span>{tr("Kata sandi saat ini", "Current password")}</span>
        <input name="current_password" type="password" autoComplete="current-password" required />
      </label>
      <label>
        <span>{tr("Kata sandi baru", "New password")}</span>
        <input name="password" type="password" autoComplete="new-password" minLength={8} required />
      </label>
      <label>
        <span>{tr("Konfirmasi kata sandi baru", "Confirm new password")}</span>
        <input name="password_confirmation" type="password" autoComplete="new-password" minLength={8} required />
      </label>
      {state.message && (
        <p className={`form-message${state.error ? " form-message--error" : ""}`} role="status">
          {state.message}
        </p>
      )}
      <button className="button button--primary" disabled={state.submitting}>
        {state.submitting
          ? tr("Menyimpan…", "Saving…")
          : tr("Ubah kata sandi", "Change password")}
      </button>
    </form>
  );
}
