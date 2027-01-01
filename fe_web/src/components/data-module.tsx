"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import {
  notifyDownloadComplete,
  notifyDownloadError,
  notifyDownloadStart,
} from "@/components/download-notifications";
import { ModelUploadForm } from "@/components/model-upload-form";
import { NewsMediaManager } from "@/components/news-media-manager";
import { Modal } from "@/components/modal";
import { asRow, asRows, backend, bytes, display, type ApiResult, type Row } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";
import { subscribeRealtime, useRealtimeState } from "@/lib/reverb-client";
import { modelTask } from "@/lib/sinogram";

type Field = { name: string; labelKey: string; type?: string; required?: boolean; max?: number; options?: string[] };
type Config = { path: string; columns: string[]; fields?: Field[]; updateMethod?: string; readOnly?: boolean; filters?: string[]; roleFilter?: boolean };

const nameField: Field = { name: "name", labelKey: "col.name", required: true, max: 255 };
const descField: Field = { name: "description", labelKey: "col.summary", type: "textarea", max: 2000 };
const registryFields: Field[] = [
  nameField,
  { name: "version", labelKey: "col.version", required: true, max: 50 },
  { name: "task", labelKey: "task", options: ["frame_interpolation", "sinogram_restoration"], required: true },
  { name: "endpoint_url", labelKey: "col.endpoint", type: "url", required: true, max: 500 },
  descField,
  { name: "auth_token", labelKey: "auth_token", type: "password", max: 500 },
  { name: "verify_tls", labelKey: "verify_tls", type: "checkbox" },
];

const configs: Record<string, Config> = {
  "User management": {
    path: "/admin/users",
    columns: ["first_name", "last_name", "email", "phone", "institution", "role", "is_active", "last_login_at"],
    fields: [
      { name: "first_name", labelKey: "col.firstName", required: true, max: 100 },
      { name: "last_name", labelKey: "col.lastName", required: false, max: 100 },
      { name: "email", labelKey: "col.email", type: "email", required: true, max: 255 },
      { name: "phone", labelKey: "col.phone", type: "tel", max: 30 },
      { name: "institution", labelKey: "col.institution", max: 255 },
      { name: "role", labelKey: "col.role", options: ["user", "admin"], required: true },
    ],
    filters: ["active", "inactive"],
    roleFilter: true,
  },
  "Model management": {
    path: "/admin/models",
    columns: ["name", "version", "task", "status", "is_active"],
    fields: registryFields,
    filters: ["online", "offline", "trouble"],
  },
  "Available models": {
    path: "/me/models",
    columns: ["name", "version", "task", "status", "last_health_check", "description"],
    readOnly: true,
  },
  "Access requests": {
    path: "/admin/access-requests",
    columns: ["first_name", "last_name", "email", "phone", "institution", "reason", "status", "created_at"],
    filters: ["pending", "approved", "rejected"],
  },
  "Research news": {
    path: "/admin/news",
    columns: ["title", "summary", "sort_order", "is_published", "published_at", "media"],
    updateMethod: "POST",
    fields: [
      { name: "title", labelKey: "col.title", required: true, max: 200 },
      { name: "summary", labelKey: "col.summary", type: "textarea", required: true, max: 500 },
      { name: "body", labelKey: "body", type: "textarea", max: 20000 },
      { name: "sort_order", labelKey: "col.sortOrder", type: "number" },
      { name: "is_published", labelKey: "common.published", type: "checkbox" },
    ],
    filters: ["published", "draft"],
  },
  "Activity logs": { path: "/admin/activities", columns: ["created_at", "user", "activity_type", "description"], readOnly: true },
  "My activity": { path: "/me/activities", columns: ["created_at", "activity_type", "description"], readOnly: true },
  "Notifications": { path: "/notifications", columns: ["created_at", "title", "body", "read"] },
};

const columnKeyMap: Record<string, string> = {
  first_name: "col.firstName",
  last_name: "col.lastName",
  email: "col.email",
  phone: "col.phone",
  institution: "col.institution",
  role: "col.role",
  is_active: "col.status",
  last_login_at: "col.lastLogin",
  reason: "col.reason",
  status: "col.status",
  created_at: "col.createdAt",
  title: "col.title",
  summary: "col.summary",
  sort_order: "col.sortOrder",
  is_published: "col.status",
  published_at: "col.publishedAt",
  media: "col.media",
  name: "col.name",
  version: "col.version",
  description: "col.summary",
  user: "col.user",
  activity_type: "col.activityType",
  read: "col.read",
  job_id: "col.jobId",
  model: "col.model",
  queue_position: "col.queuePosition",
  endpoint_url: "col.endpoint",
  last_health_check: "col.lastHealthCheck",
  health_check_reason: "col.healthReason",
  review_note: "col.reviewNote",
};

function fallbackLabel(value: string) {
  return value.replaceAll("_", " ").replace(/^./, (letter) => letter.toUpperCase());
}

export function DataModule({ title }: { title: string }) {
  const { locale, t } = useLocale();
  const isId = locale === "id";
  const config = configs[title];
  const [result, setResult] = useState<ApiResult>();
  const [error, setError] = useState("");
  const [formError, setFormError] = useState("");
  const [notice, setNotice] = useState("");
  const [issuedPassword, setIssuedPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(true);
  const [query, setQuery] = useState("");
  const [search, setSearch] = useState("");
  const [status, setStatus] = useState("");
  const [roleFilter, setRoleFilter] = useState("");
  const [page, setPage] = useState(1);
  const [editing, setEditing] = useState<Row | null | undefined>();
  const [detail, setDetail] = useState<Row>();
  const [media, setMedia] = useState<Row>();
  const [modelTab, setModelTab] = useState<"registry" | "upload">("registry");
  const [reviewPrompt, setReviewPrompt] = useState<{ row: Row; decision: "approve" | "reject" }>();
  const [reviewNote, setReviewNote] = useState("");
  const pollInFlight = useRef(false);
  const realtimeState = useRealtimeState();

  const colLabel = (key: string) => {
    if (key === "created_at" && ["Activity logs", "My activity", "Notifications"].includes(title)) {
      return t("col.timestamp");
    }
    const mapped = columnKeyMap[key];
    if (mapped) return t(mapped);
    if (key === "body") return isId ? "Isi Artikel" : "Full Article";
    if (key === "auth_token") return isId ? "Token Worker (opsional)" : "Worker Token (optional)";
    if (key === "verify_tls") return isId ? "Verifikasi TLS" : "Verify TLS";
    if (key === "task") return isId ? "Jenis data" : "Data type";
    return fallbackLabel(key);
  };

  const taskLabel = (value: unknown) => modelTask({ task: value }) === "sinogram_restoration"
    ? (isId ? "Sinogram Gamma CT" : "Gamma CT sinograms")
    : (isId ? "Citra CT (sinar-X / neutron)" : "CT images (X-ray / neutron)");

  const fieldLabel = (field: Field) => {
    if (field.labelKey.includes(".")) return t(field.labelKey);
    return colLabel(field.name === "description" ? "description" : field.name);
  };

  const filterLabel = (value: string) => {
    const map: Record<string, string> = {
      active: t("common.active"),
      inactive: t("common.inactive"),
      online: "Online",
      offline: "Offline",
      trouble: isId ? "Lambat" : "Trouble",
      pending: t("common.pending"),
      approved: t("common.approved"),
      rejected: t("common.rejected"),
      published: t("common.published"),
      draft: t("common.draft"),
      processing: isId ? "Diproses" : "Processing",
      completed: isId ? "Selesai" : "Completed",
      failed: isId ? "Gagal" : "Failed",
      uploaded: isId ? "Diunggah" : "Uploaded",
    };
    return map[value.toLowerCase()] ?? value;
  };

  const refresh = useCallback(async (signal?: AbortSignal) => {
    if (!config) return;
    const params = new URLSearchParams({ page: String(page), per_page: "20" });
    if (search) params.set("search", search);
    if (status) params.set("status", status);
    if (roleFilter) params.set("role", roleFilter);
    try {
      const response = await backend(`${config.path}?${params}`, "GET", undefined, signal);
      if (signal?.aborted) return;
      setResult(response);
      setError("");
      setLoading(false);
    } catch (reason) {
      if (!signal?.aborted) {
        setError(reason instanceof Error ? reason.message : (isId ? "Gagal memuat data." : "Unable to load data."));
        setLoading(false);
      }
    }
  }, [config, page, search, status, roleFilter, isId]);

  const isUploadTabActive = title === "Model management" && modelTab === "upload";

  useEffect(() => {
    if (isUploadTabActive) return;
    const controller = new AbortController();
    void Promise.resolve().then(() => refresh(controller.signal));
    return () => controller.abort();
  }, [refresh, isUploadTabActive]);

  useEffect(() => {
    if (isUploadTabActive) return;
    const controller = new AbortController();
    const poll = async () => {
      if (pollInFlight.current || document.hidden || controller.signal.aborted) return;
      pollInFlight.current = true;
      try {
        await refresh(controller.signal);
      } finally {
        pollInFlight.current = false;
      }
    };
    const intervalMs = realtimeState === "connected" && (title === "Model management" || title === "Available models") ? 30000 : 15000;
    const timer = window.setInterval(() => { void poll(); }, intervalMs);
    const onVisible = () => { if (!document.hidden) void poll(); };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      controller.abort();
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [refresh, isUploadTabActive, realtimeState, title]);

  useEffect(() => {
    if (title !== "Model management" && title !== "Available models") return;
    return subscribeRealtime("private-models", "model.status.changed", () => {
      if (!isUploadTabActive) void refresh();
    });
  }, [title, isUploadTabActive, refresh]);

  useEffect(() => {
    if (title !== "Notifications") return;
    const onChanged = () => { void refresh(); };
    window.addEventListener("deepct:unread-changed", onChanged);
    return () => window.removeEventListener("deepct:unread-changed", onChanged);
  }, [title, refresh]);

  if (!config) return <p role="alert">{isId ? "Modul tidak dikenal." : "Unknown workspace module."}</p>;

  const rows = asRows(result?.data);

  async function action(
    path: string,
    method: string,
    body?: FormData | Record<string, unknown>,
    confirmation?: string,
    forForm = false,
    fallbackNotice?: string,
  ) {
    if (confirmation && !window.confirm(confirmation)) return;
    setBusy(true);
    setError("");
    setFormError("");
    setNotice("");
    setIssuedPassword("");
    try {
      const response = await backend(path, method, body);
      setNotice(response.message ?? fallbackNotice ?? (isId ? "Tersimpan." : "Saved."));
      const password = response.default_password ?? asRow(response.data).default_password;
      if (password) setIssuedPassword(String(password));
      if (title === "Notifications") {
        window.dispatchEvent(new CustomEvent("deepct:unread-changed"));
      }
      await refresh();
      return response;
    } catch (reason) {
      const msg = reason instanceof Error ? reason.message : (isId ? "Permintaan gagal." : "Request failed.");
      if (forForm) setFormError(msg);
      else setError(msg);
    } finally {
      setBusy(false);
    }
  }

  async function view(row: Row) {
    const canFetch = !config.readOnly && title !== "Access requests" && title !== "Notifications";
    try {
      setDetail(canFetch ? asRow((await backend(`${config.path}/${row.id}`)).data) : row);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : (isId ? "Gagal membuka detail." : "Unable to open details."));
    }
  }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    let payload: FormData | Record<string, unknown>;
    if (title === "Research news") {
      config.fields?.filter((f) => f.type === "checkbox").forEach((f) => data.set(f.name, data.has(f.name) ? "1" : "0"));
      payload = data;
    } else {
      payload = Object.fromEntries(data);
      for (const field of (editing?.managed_model_id ? [nameField, descField] : config.fields) ?? []) {
        if (field.type === "checkbox") payload[field.name] = data.has(field.name);
        if (field.type === "number") payload[field.name] = Number(data.get(field.name) || 0);
      }
      if (title === "User management") {
        const first = String(payload.first_name ?? "").trim();
        const last = String(payload.last_name ?? "").trim();
        payload.name = `${first} ${last}`.trim();
      }
      if (editing && payload.auth_token === "") delete payload.auth_token;
    }
    const response = await action(
      `${config.path}${editing ? `/${editing.id}` : ""}`,
      editing ? config.updateMethod ?? "PUT" : "POST",
      payload,
      undefined,
      true,
    );
    if (response) setEditing(undefined);
  }

  const closeDetail = () => setDetail(undefined);
  const isModelMgmt = title === "Model management";
  const isActivityLogs = title === "Activity logs";

  async function exportActivityCsv() {
    if (busy) return;
    setBusy(true);
    setError("");
    const stamp = new Date().toISOString().replace(/[-:T]/g, "").slice(0, 14);
    const filename = `activity_logs_${stamp}.csv`;
    const toastId = `csv-${Date.now()}`;
    notifyDownloadStart(
      toastId,
      filename,
      isId ? "Mengumpulkan data log aktivitas…" : "Collecting activity logs…",
    );
    try {
      const allRows: Row[] = [];
      let currentPage = 1;
      let lastPage = 1;
      do {
        const params = new URLSearchParams({ page: String(currentPage), per_page: "100" });
        if (search) params.set("search", search);
        const res = await backend(`${config.path}?${params.toString()}`);
        allRows.push(...asRows(res.data));
        lastPage = Number(res.pagination?.last_page ?? 1);
        currentPage += 1;
      } while (currentPage <= lastPage && currentPage <= 20);

      const csvEscape = (value: unknown) => {
        const text = String(value ?? "").replace(/\r?\n/g, " ");
        return /[",]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
      };
      const lines = [
        ["Timestamp", "User", "Email", "Activity Type", "Description", "IP Address"].join(","),
        ...allRows.map((row) => {
          const u = row.user && typeof row.user === "object" ? (row.user as Record<string, unknown>) : null;
          return [
            row.created_at ?? "",
            u?.name ?? "",
            u?.email ?? "",
            row.activity_type ?? "",
            row.description ?? "",
            row.ip_address ?? "",
          ]
            .map(csvEscape)
            .join(",");
        }),
      ];
      const blob = new Blob([`\uFEFF${lines.join("\r\n")}`], { type: "text/csv;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const anchor = document.createElement("a");
      anchor.href = url;
      anchor.download = filename;
      anchor.hidden = true;
      document.body.appendChild(anchor);
      anchor.click();
      anchor.remove();
      window.setTimeout(() => URL.revokeObjectURL(url), 10_000);

      notifyDownloadComplete(
        toastId,
        filename,
        isId ? `${allRows.length} baris diekspor ke folder Unduhan.` : `${allRows.length} rows exported to Downloads.`,
      );
    } catch (reason) {
      const message = reason instanceof Error ? reason.message : t("common.error");
      setError(message);
      notifyDownloadError(toastId, filename, message);
    } finally {
      setBusy(false);
    }
  }

  const formatTimestamp = (value: unknown) => {
    if (typeof value !== "string" || !value.trim()) return "—";
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime())
      ? value
      : parsed.toLocaleString(isId ? "id-ID" : "en-GB", { dateStyle: "medium", timeStyle: "short" });
  };

  const statusPillClass = (value: unknown) => {
    const s = String(value ?? "").toLowerCase();
    if (["online", "active", "approved", "published", "completed", "true"].includes(s)) {
      return "prediction-status prediction-status--completed";
    }
    if (["offline", "inactive", "rejected", "failed", "false"].includes(s)) {
      return "prediction-status prediction-status--failed";
    }
    if (["trouble", "pending", "draft"].includes(s)) {
      return "prediction-status prediction-status--pending";
    }
    return "prediction-status";
  };

  const renderCell = (row: Row, key: string) => {
    if (key === "size_bytes") return bytes(row[key]);
    if (key === "last_login_at" || key === "published_at" || key === "created_at" || key === "last_health_check") {
      return formatTimestamp(row[key]);
    }
    if (key === "user") {
      const u = row.user;
      if (u && typeof u === "object") {
        const rec = u as Record<string, unknown>;
        const name = typeof rec.name === "string" && rec.name.trim() ? rec.name.trim() : "";
        const email = typeof rec.email === "string" && rec.email.trim() ? rec.email.trim() : "";
        if (name && email) {
          return (
            <>
              <strong>{name}</strong>
              <div className="cell-subtext">{email}</div>
            </>
          );
        }
        return name || email || "—";
      }
      return display(u);
    }
    if (key === "is_active") {
      const ok = row.is_active !== false;
      return <span className={statusPillClass(ok)}>{ok ? t("common.active") : t("common.inactive")}</span>;
    }
    if (key === "is_published") {
      const ok = row.is_published === true;
      return <span className={statusPillClass(ok ? "published" : "draft")}>{ok ? t("common.published") : t("common.draft")}</span>;
    }
    if (key === "role") {
      return row.role === "admin" ? t("role.admin") : t("role.user");
    }
    if (key === "status") {
      const raw = String(row.status ?? "");
      return (
        <>
          <span className={statusPillClass(row.status)}>{filterLabel(raw)}</span>
          {title === "Available models" && typeof row.health_check_reason === "string" && row.health_check_reason && (
            <div className="cell-subtext">{row.health_check_reason}</div>
          )}
        </>
      );
    }
    if (key === "read") {
      return row.read === true ? (isId ? "Sudah" : "Yes") : (isId ? "Belum" : "No");
    }
    if (key === "media") {
      const parts: string[] = [];
      if (row.has_image === true) parts.push(isId ? "Foto" : "Photo");
      if (row.has_video === true) parts.push("Video");
      return parts.length ? parts.join(" · ") : "—";
    }
    if (key === "task") return taskLabel(row[key]);
    return display(row[key]);
  };

  return (
    <div className="data-module" aria-busy={loading || busy}>
      {isModelMgmt && (
        <div className="model-tabs" role="tablist" aria-label={t("nav.models")}>
          <button
            type="button"
            role="tab"
            aria-selected={modelTab === "registry"}
            className={modelTab === "registry" ? "model-tab model-tab--active" : "model-tab"}
            onClick={() => setModelTab("registry")}
          >
            {t("models.tabList")}
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={modelTab === "upload"}
            className={modelTab === "upload" ? "model-tab model-tab--active" : "model-tab"}
            onClick={() => setModelTab("upload")}
          >
            {t("models.tabUpload")}
          </button>
        </div>
      )}

      {isModelMgmt && modelTab === "upload" ? (
        <ModelUploadForm onChanged={() => refresh()} />
      ) : (
        <>
          <div className="module-toolbar">
            <form
              onSubmit={(event) => {
                event.preventDefault();
                setPage(1);
                setSearch(query);
              }}
            >
              <label className="sr-only" htmlFor="module-search">{t("common.search")}</label>
              <input
                id="module-search"
                placeholder={t("common.searchPlaceholder")}
                value={query}
                onChange={(event) => setQuery(event.target.value)}
              />
              <button className="button button--secondary" disabled={busy}>
                {t("common.search")}
              </button>
            </form>

            {config.roleFilter && (
              <select
                aria-label={t("col.role")}
                value={roleFilter}
                onChange={(event) => {
                  setPage(1);
                  setRoleFilter(event.target.value);
                }}
              >
                <option value="">{t("common.allRoles")}</option>
                <option value="admin">{t("role.admin")}</option>
                <option value="user">{t("role.user")}</option>
              </select>
            )}

            {config.filters && (
              <select
                aria-label={t("col.status")}
                value={status}
                onChange={(event) => {
                  setPage(1);
                  setStatus(event.target.value);
                }}
              >
                <option value="">{t("common.all")}</option>
                {config.filters.map((value) => (
                  <option key={value} value={value}>{filterLabel(value)}</option>
                ))}
              </select>
            )}

            <div className="module-actions">
              <button className="button button--secondary" disabled={busy} onClick={() => void refresh()}>
                {t("common.refresh")}
              </button>
              {isActivityLogs && (
                <button
                  type="button"
                  className="button button--primary"
                  disabled={busy}
                  onClick={() => void exportActivityCsv()}
                >
                  {isId ? "Ekspor CSV" : "Export CSV"}
                </button>
              )}
              {isModelMgmt && (
                <button
                  className="button button--teal"
                  disabled={busy}
                  onClick={() => void action("/admin/model-uploads/sync", "POST", {})}
                >
                  {t("models.syncGpu")}
                </button>
              )}
              {config.fields && (
                <button
                  className="button button--primary"
                  disabled={busy}
                  onClick={() => {
                    setFormError("");
                    setEditing(null);
                  }}
                >
                  + {isModelMgmt ? t("models.newManual") : t("common.create")}
                </button>
              )}
              {title === "Available models" && (
                <button
                  className="button button--primary"
                  disabled={busy}
                  onClick={() => void action("/me/models/refresh", "POST", {}, undefined, false, isId ? "Status model diperbarui." : "Model status updated.")}
                >
                  {t("common.health")}
                </button>
              )}
              {title === "Notifications" && (
                <button
                  className="button button--secondary"
                  disabled={busy}
                  onClick={() => void action("/notifications/read-all", "POST", {})}
                >
                  {t("common.markAllRead")}
                </button>
              )}
            </div>
          </div>

          {error && <p className="form-message form-message--error" role="alert">{error}</p>}
          {notice && <p className="form-message form-message--success" role="status">{notice}</p>}
          {issuedPassword && (
            <p className="issued-password" role="status">
              {isId ? "Kata sandi" : "Password"}: <code>{issuedPassword}</code>{" "}
              <button className="button button--secondary button--sm" onClick={() => setIssuedPassword("")}>
                {t("common.close")}
              </button>
            </p>
          )}
          {typeof result?.meta?.queue_message === "string" && (
            <p className="module-note">{result.meta.queue_message}</p>
          )}

          <div className="module-table-wrap">
            <table className="module-table">
              <thead>
                <tr>
                  {isModelMgmt ? (
                    <>
                      <th>{t("col.name")}</th>
                      <th>{t("col.status")}</th>
                      <th>{isId ? "Penggunaan" : "Usage"}</th>
                    </>
                  ) : (
                    config.columns.map((key) => <th key={key}>{colLabel(key)}</th>)
                  )}
                  <th>{t("col.actions")}</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row, index) => (
                  <tr key={row.id || index}>
                    {isModelMgmt ? (
                      <>
                        <td>
                          <strong>{display(row.name)}</strong>
                          <div className="cell-subtext">
                            v{display(row.version)}
                            {row.model_file ? ` · ${String(row.model_file)}` : row.slug ? ` · ${String(row.slug)}` : ""}
                          </div>
                          <div className="cell-subtext">{taskLabel(row.task)}</div>
                        </td>
                        <td>
                          <span className={statusPillClass(row.status)}>{filterLabel(String(row.status ?? ""))}</span>
                          <div className="cell-subtext">
                            {row.is_active === false ? t("common.inactive") : t("common.active")}
                          </div>
                        </td>
                        <td>
                          {Number(row.total_predictions ?? 0)}
                          <div className="cell-subtext">{formatTimestamp(row.last_health_check)}</div>
                        </td>
                      </>
                    ) : (
                      config.columns.map((key) => <td key={key}>{renderCell(row, key)}</td>)
                    )}
                    <td>
                      <div className="row-actions">
                        <button disabled={busy} onClick={() => void view(row)}>{t("common.details")}</button>
                        {isModelMgmt ? (
                          <>
                            {!row.managed_model_id && (
                              <button
                                disabled={busy}
                                onClick={() => void action(`${config.path}/${row.id}/health-check`, "POST", {})}
                              >
                                {t("common.health")}
                              </button>
                            )}
                            <details className="row-actions-more">
                              <summary>{t("common.more")}</summary>
                              <div className="row-actions-menu">
                                {!row.managed_model_id && (
                                  <button
                                    disabled={busy}
                                    onClick={() => void action(`${config.path}/${row.id}/test`, "POST", {}, isId ? "Jalankan uji GPU?" : "Run GPU test?")}
                                  >
                                    {t("common.test")}
                                  </button>
                                )}
                                <button disabled={busy} onClick={() => { setFormError(""); setEditing(row); }}>
                                  {t("common.edit")}
                                </button>
                                {!row.managed_model_id && (
                                  <button
                                    disabled={busy}
                                    onClick={() => void action(`${config.path}/${row.id}/toggle`, "PATCH", {})}
                                  >
                                    {row.is_active === false ? t("common.enable") : t("common.disable")}
                                  </button>
                                )}
                                {!row.managed_model_id && (
                                  <button
                                    className="danger-action"
                                    disabled={busy}
                                    onClick={() => void action(`${config.path}/${row.id}`, "DELETE", undefined, isId ? "Hapus permanen?" : "Delete permanently?")}
                                  >
                                    {t("common.delete")}
                                  </button>
                                )}
                              </div>
                            </details>
                          </>
                        ) : (
                          <>
                            {config.fields && (
                              <button disabled={busy} onClick={() => { setFormError(""); setEditing(row); }}>
                                {t("common.edit")}
                              </button>
                            )}
                            {title === "Research news" && (
                              <button
                                disabled={busy}
                                onClick={async () => {
                                  try {
                                    setMedia(asRow((await backend(`/admin/news/${row.id}`)).data));
                                  } catch (reason) {
                                    setError(reason instanceof Error ? reason.message : (isId ? "Gagal memuat media." : "Unable to load media."));
                                  }
                                }}
                              >
                                {t("common.media")}
                              </button>
                            )}
                            {["User management", "Research news"].includes(title) && !row.managed_model_id && (
                              <button
                                disabled={busy}
                                onClick={() => void action(`${config.path}/${row.id}/toggle`, "PATCH", {})}
                              >
                                {title === "Research news"
                                  ? row.is_published === false ? t("common.publish") : t("common.hide")
                                  : row.is_active === false ? t("common.enable") : t("common.disable")}
                              </button>
                            )}
                            {title === "User management" && (
                              <button
                                disabled={busy}
                                onClick={() => void action(`${config.path}/${row.id}/reset-password`, "POST", {}, isId ? "Reset kata sandi ke default?" : "Reset password to default?")}
                              >
                                {t("common.resetPassword")}
                              </button>
                            )}
                            {title === "Access requests" && row.status === "pending" && (
                              <>
                                <button
                                  disabled={busy}
                                  onClick={() => {
                                    setReviewNote("");
                                    setReviewPrompt({ row, decision: "approve" });
                                  }}
                                >
                                  {t("common.approve")}
                                </button>
                                <button
                                  disabled={busy}
                                  onClick={() => {
                                    setReviewNote("");
                                    setReviewPrompt({ row, decision: "reject" });
                                  }}
                                >
                                  {t("common.reject")}
                                </button>
                              </>
                            )}
                            {title === "Notifications" && row.read === false && (
                              <button disabled={busy} onClick={() => void action(`/notifications/${row.id}/read`, "POST", {})}>
                                {t("common.markRead")}
                              </button>
                            )}
                            {!config.readOnly && !row.managed_model_id && (
                              <button
                                className="danger-action"
                                disabled={busy}
                                onClick={() => void action(`${config.path}/${row.id}`, "DELETE", undefined, isId ? "Hapus permanen?" : "Delete permanently?")}
                              >
                                {t("common.delete")}
                              </button>
                            )}
                          </>
                        )}
                      </div>
                    </td>
                  </tr>
                ))}
                {!rows.length && (
                  <tr>
                    <td colSpan={(isModelMgmt ? 3 : config.columns.length) + 1}>
                      {loading ? t("common.loading") : t("common.noRecords")}
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>

          {result?.pagination && (
            <div className="module-pagination">
              <span>
                {result.pagination.total} · {result.pagination.current_page}/{result.pagination.last_page}
              </span>
              <button
                className="button button--secondary button--sm"
                disabled={busy || page <= 1}
                onClick={() => setPage(page - 1)}
              >
                {t("common.previous")}
              </button>
              <button
                className="button button--secondary button--sm"
                disabled={busy || page >= result.pagination.last_page}
                onClick={() => setPage(page + 1)}
              >
                {t("common.next")}
              </button>
            </div>
          )}
        </>
      )}

      {media && <NewsMediaManager post={media} onClose={() => setMedia(undefined)} onChanged={() => refresh()} />}

      {editing !== undefined && (
        <Modal labelledBy="edit-title" onClose={() => setEditing(undefined)} busy={busy}>
          <h2 id="edit-title" style={{ margin: "0 0 10px", fontSize: 18 }}>
            {editing ? t("common.edit") : t("common.create")}
          </h2>
          <form className="module-form" onSubmit={save}>
            {(editing?.managed_model_id ? [nameField, descField] : config.fields)?.map((field) => (
              <label key={field.name}>
                <span>{fieldLabel(field)}</span>
                {field.type === "textarea" ? (
                  <textarea
                    name={field.name}
                    rows={field.name === "body" ? 8 : 3}
                    defaultValue={editing ? String(editing[field.name] ?? "") : ""}
                    required={field.required}
                    maxLength={field.max}
                  />
                ) : field.options ? (
                  <select name={field.name} defaultValue={String(editing?.[field.name] ?? field.options[0])}>
                    {field.options.map((option) => (
                      <option key={option} value={option}>
                        {field.name === "task" ? taskLabel(option) : option === "admin" ? t("role.admin") : option === "user" ? t("role.user") : option}
                      </option>
                    ))}
                  </select>
                ) : field.type === "checkbox" ? (
                  <input
                    name={field.name}
                    type="checkbox"
                    defaultChecked={field.name === "verify_tls" ? editing?.verify_tls !== false : Boolean(editing?.[field.name])}
                  />
                ) : (
                  <input
                    name={field.name}
                    type={field.type ?? "text"}
                    defaultValue={field.type === "file" || field.type === "password" ? undefined : String(editing?.[field.name] ?? (field.type === "number" ? 0 : ""))}
                    maxLength={field.max}
                    required={field.required}
                    autoComplete={field.type === "password" ? "new-password" : undefined}
                  />
                )}
              </label>
            ))}
            {formError && <p className="form-message form-message--error" role="alert">{formError}</p>}
            <div className="module-actions">
              <button className="button button--primary" disabled={busy}>
                {busy ? t("common.saving") : t("common.save")}
              </button>
              <button
                className="button button--secondary"
                type="button"
                disabled={busy}
                onClick={() => {
                  setFormError("");
                  setEditing(undefined);
                }}
              >
                {t("common.cancel")}
              </button>
            </div>
          </form>
        </Modal>
      )}

      {detail && (
        <Modal labelledBy="detail-title" onClose={closeDetail} busy={busy}>
          <div className="module-actions" style={{ justifyContent: "space-between" }}>
            <h2 id="detail-title" style={{ margin: 0, fontSize: 18 }}>
              {isModelMgmt ? display(detail.name) : t("common.details")}
            </h2>
            <button className="button button--secondary button--sm" onClick={closeDetail}>
              {t("common.close")}
            </button>
          </div>

          {isModelMgmt ? (
            <>
              <dl className="record-details">
                <div><dt>{t("col.status")}</dt><dd><span className={statusPillClass(detail.status)}>{filterLabel(String(detail.status ?? ""))}</span> · {detail.is_active === false ? t("common.inactive") : t("common.active")}</dd></div>
                <div><dt>{t("col.version")}</dt><dd>{display(detail.version)}</dd></div>
                <div><dt>{colLabel("task")}</dt><dd>{taskLabel(detail.task)}</dd></div>
                <div><dt>{t("col.endpoint")}</dt><dd>{display(detail.endpoint_url ?? detail.full_endpoint_url ?? detail.base_url)}</dd></div>
                {Boolean(detail.model_file) && <div><dt>{isId ? "Berkas" : "File"}</dt><dd>{display(detail.model_file)}</dd></div>}
                <div><dt>{isId ? "Verifikasi TLS" : "Verify TLS"}</dt><dd>{detail.verify_tls === false ? (isId ? "Tidak" : "No") : (isId ? "Ya" : "Yes")}</dd></div>
                <div><dt>{isId ? "Total Prediksi" : "Total Predictions"}</dt><dd>{Number(detail.total_predictions ?? 0)} ({Number(detail.current_jobs_count ?? 0)} {isId ? "berjalan" : "running"})</dd></div>
                <div><dt>{t("col.health")}</dt><dd>{formatTimestamp(detail.last_health_check)}</dd></div>
                {Boolean(detail.health_check_error) && <div><dt>{isId ? "Galat" : "Error"}</dt><dd className="detail-error-text">{display(detail.health_check_error)}</dd></div>}
                {Boolean(detail.description) && <div><dt>{t("col.summary")}</dt><dd>{display(detail.description)}</dd></div>}
              </dl>
              <details className="prediction-metadata">
                <summary>{isId ? "Metadata Teknis" : "Metadata"}</summary>
                <dl className="record-details">
                  {(["id", "slug", "worker_active", "weight_sha256", "deployed_at", "created_at", "updated_at"] as const)
                    .filter((k) => detail[k] != null && detail[k] !== "")
                    .map((k) => (
                      <div key={k}>
                        <dt>{fallbackLabel(k)}</dt>
                        <dd>{k.endsWith("_at") ? formatTimestamp(detail[k]) : display(detail[k])}</dd>
                      </div>
                    ))}
                </dl>
              </details>
            </>
          ) : (
            <dl className="record-details">
              {Object.entries(detail)
                .filter(([key]) => !["messages", "rerun", "register"].includes(key))
                .map(([key, value]) => (
                  <div key={key}>
                    <dt>{colLabel(key)}</dt>
                    <dd>{key.endsWith("_at") ? formatTimestamp(value) : display(value)}</dd>
                  </div>
                ))}
            </dl>
          )}

          {title === "Research news" && (
            <div className="record-media">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              {detail.has_image === true && <img src={`/api/backend/news/${detail.id}/image?v=${encodeURIComponent(String(detail.media_version ?? detail.updated_at ?? ""))}`} alt={String(detail.title)} />}
              {detail.has_video === true && <video src={`/api/backend/news/${detail.id}/video?v=${encodeURIComponent(String(detail.media_version ?? detail.updated_at ?? ""))}`} controls playsInline preload="metadata" />}
            </div>
          )}

          {title === "User management" && (
            <form
              className="module-form"
              onSubmit={async (event) => {
                event.preventDefault();
                const data = new FormData(event.currentTarget);
                if (await action(`/admin/users/${detail.id}/avatar`, "POST", data)) await view(detail);
              }}
            >
              <label>
                <span>{t("common.photo")} (JPEG/PNG/WebP ≤ 2 MB)</span>
                <input name="avatar" type="file" required accept="image/jpeg,image/png,image/webp" />
              </label>
              <div className="module-actions">
                <button className="button button--primary button--sm" disabled={busy}>{t("common.save")}</button>
                <button
                  className="button button--danger button--sm"
                  type="button"
                  disabled={busy || !detail.avatar_url}
                  onClick={async () => {
                    if (await action(`/admin/users/${detail.id}/avatar`, "DELETE", undefined, isId ? "Hapus foto profil?" : "Remove profile photo?")) {
                      await view(detail);
                    }
                  }}
                >
                  {t("common.delete")}
                </button>
              </div>
            </form>
          )}

          {error && <p className="form-message form-message--error" role="alert">{error}</p>}
        </Modal>
      )}

      {reviewPrompt && (
        <Modal labelledBy="review-prompt-title" onClose={() => setReviewPrompt(undefined)} busy={busy}>
          <h2 id="review-prompt-title" style={{ margin: "0 0 10px", fontSize: 18 }}>
            {reviewPrompt.decision === "approve"
              ? (isId ? "Setujui permintaan akses?" : "Approve access request?")
              : (isId ? "Tolak permintaan akses?" : "Reject access request?")}
          </h2>
          <p className="module-note" style={{ marginBottom: 10 }}>
            {display(reviewPrompt.row.name || `${String(reviewPrompt.row.first_name ?? "")} ${String(reviewPrompt.row.last_name ?? "")}`.trim())} · {display(reviewPrompt.row.email)}
          </p>
          <form
            className="module-form"
            onSubmit={async (event) => {
              event.preventDefault();
              const note = reviewNote.trim();
              const res = await action(
                `${config.path}/${reviewPrompt.row.id}/${reviewPrompt.decision}`,
                "POST",
                note ? { note } : {},
              );
              if (res) {
                setReviewPrompt(undefined);
                setReviewNote("");
              }
            }}
          >
            <label>
              <span>
                {reviewPrompt.decision === "approve"
                  ? (isId ? "Catatan persetujuan (opsional)" : "Approval note (optional)")
                  : (isId ? "Alasan penolakan (opsional)" : "Rejection reason (optional)")}
              </span>
              <textarea
                rows={3}
                maxLength={500}
                value={reviewNote}
                disabled={busy}
                onChange={(event) => setReviewNote(event.target.value)}
              />
            </label>
            <div className="module-actions">
              <button
                className={reviewPrompt.decision === "approve" ? "button button--primary" : "button button--danger"}
                disabled={busy}
              >
                {busy ? t("common.saving") : reviewPrompt.decision === "approve" ? t("common.approve") : t("common.reject")}
              </button>
              <button
                type="button"
                className="button button--secondary"
                disabled={busy}
                onClick={() => setReviewPrompt(undefined)}
              >
                {t("common.cancel")}
              </button>
            </div>
          </form>
        </Modal>
      )}
    </div>
  );
}
