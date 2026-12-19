"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";
import { backend } from "@/lib/client-api";
import { LanguageToggle, useLocale } from "@/lib/i18n";
import { avatarBackendUrl, type DeepCtUser } from "@/lib/types";

export function ProfileSettings({ user }: { user: DeepCtUser }) {
  const router = useRouter();
  const { locale, t } = useLocale();
  const isId = locale === "id";
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const data = new FormData(event.currentTarget);
      const file = data.get("avatar");
      if (!(file instanceof File) || file.size > 2 * 1024 * 1024) {
        throw new Error(isId ? "Pilih gambar maksimal 2 MB." : "Select an image up to 2 MB.");
      }
      const result = await backend("/me/avatar", "POST", data);
      setMessage(result.message ?? (isId ? "Foto diperbarui." : "Photo updated."));
      router.refresh();
    } catch (reason) {
      setMessage("");
      setError(reason instanceof Error ? reason.message : (isId ? "Gagal menyimpan foto." : "Unable to save photo."));
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="module-panel">
      <div className="module-actions" style={{ justifyContent: "space-between", marginBottom: 12 }}>
        <div>
          <h2 style={{ margin: 0 }}>{user.name}</h2>
          <p className="module-note" style={{ margin: "3px 0 0" }}>
            {user.email} · {user.role === "admin" ? t("role.admin") : t("role.user")}
          </p>
        </div>
        <LanguageToggle />
      </div>

      <dl className="record-details" style={{ marginBlock: 14 }}>
        <div><dt>{t("col.firstName")}</dt><dd>{user.first_name || "—"}</dd></div>
        <div><dt>{t("col.lastName")}</dt><dd>{user.last_name || "—"}</dd></div>
        <div><dt>{t("col.email")}</dt><dd>{user.email}</dd></div>
        <div><dt>{t("col.phone")}</dt><dd>{user.phone || "—"}</dd></div>
        <div><dt>{t("col.institution")}</dt><dd>{user.institution || "—"}</dd></div>
      </dl>

      {/* eslint-disable-next-line @next/next/no-img-element */}
      {user.avatar_url && <img className="profile-photo" src={avatarBackendUrl(user.id, user.avatar_version)} alt="" />}
      {error && <p className="form-message form-message--error" role="alert">{error}</p>}
      {message && <p className="form-message form-message--success" role="status">{message}</p>}

      <form className="module-form" onSubmit={save}>
        <label>
          <span>{t("common.photo")} (JPEG/PNG/WebP ≤ 2 MB)</span>
          <input name="avatar" type="file" accept="image/jpeg,image/png,image/webp" required />
        </label>
        <div className="module-actions">
          <button className="button button--primary" disabled={busy}>{t("common.save")}</button>
          <button
            className="button button--danger"
            type="button"
            disabled={busy || !user.avatar_url}
            onClick={async () => {
              if (!window.confirm(isId ? "Hapus foto profil?" : "Remove profile photo?")) return;
              setBusy(true);
              setError("");
              setMessage("");
              try {
                await backend("/me/avatar", "DELETE");
                setMessage(isId ? "Foto dihapus." : "Photo removed.");
                router.refresh();
              } catch (reason) {
                setMessage("");
                setError(reason instanceof Error ? reason.message : (isId ? "Gagal menghapus foto." : "Unable to remove photo."));
              } finally {
                setBusy(false);
              }
            }}
          >
            {t("common.delete")}
          </button>
          <Link className="button button--secondary" href="/change-password">
            {t("common.changePassword")}
          </Link>
        </div>
      </form>
    </section>
  );
}
