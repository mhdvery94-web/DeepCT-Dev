"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { backend } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";
import { subscribeRealtime, useRealtimeState } from "@/lib/reverb-client";

type QueueJob = {
  id: number;
  job_id?: string | null;
  file_name?: string | null;
  status: string;
  user?: { id: number; name: string; email?: string | null } | null;
  model?: { id: number; name: string; version?: string | null } | null;
  input_files_count?: number | null;
  output_files_count?: number | null;
  expected_output_files_count?: number | null;
  processing_time_seconds?: number | null;
  processing_started_at?: string | null;
  queued_at?: string | null;
  error_message?: string | null;
  elapsed_seconds?: number | null;
  queue_position?: number | null;
  estimated_wait_minutes?: number | null;
  created_at?: string | null;
};

type QueueBoardData = {
  running: QueueJob[];
  waiting: QueueJob[];
  minutes_per_job: number;
  busy: number;
  queued: number;
};

type QueueMeta = {
  stalled: boolean;
  waiting: number;
  oldest_wait_seconds: number;
  queue_message?: string | null;
};

function formatElapsed(seconds?: number | null, isId = true): string {
  const s = Math.max(0, Math.floor(Number(seconds ?? 0)));
  if (s < 60) return isId ? `${s} dtk` : `${s}s`;
  const m = Math.floor(s / 60);
  const rem = s % 60;
  if (m < 60) {
    if (isId) return rem > 0 ? `${m} mnt ${rem} dtk` : `${m} mnt`;
    return rem > 0 ? `${m}m ${rem}s` : `${m}m`;
  }
  const h = Math.floor(m / 60);
  const rm = m % 60;
  if (isId) return rm > 0 ? `${h} jam ${rm} mnt` : `${h} jam`;
  return rm > 0 ? `${h}h ${rm}m` : `${h}h`;
}

export function QueueMonitor() {
  const { locale, t, tr } = useLocale();
  const isId = locale === "id";
  const rtState = useRealtimeState();
  const [board, setBoard] = useState<QueueBoardData>({
    running: [],
    waiting: [],
    minutes_per_job: 5,
    busy: 0,
    queued: 0,
  });
  const [meta, setMeta] = useState<QueueMeta>({
    stalled: false,
    waiting: 0,
    oldest_wait_seconds: 0,
    queue_message: null,
  });
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [error, setError] = useState("");
  const [syncedAt, setSyncedAt] = useState<number>(0);
  const [tickDelta, setTickDelta] = useState<number>(0);

  const inFlight = useRef(false);
  const controllerRef = useRef<AbortController | null>(null);

  const load = useCallback(async (silent = false) => {
    if (inFlight.current) return;
    inFlight.current = true;
    if (!silent) setRefreshing(true);
    controllerRef.current?.abort();
    const controller = new AbortController();
    controllerRef.current = controller;

    try {
      const res = await backend("/admin/queue", "GET", undefined, controller.signal);
      if (controller.signal.aborted) return;
      const data = (res.data ?? {}) as Partial<QueueBoardData>;
      const rawMeta = (res.meta ?? {}) as Partial<QueueMeta>;
      const running = Array.isArray(data.running) ? data.running : [];
      const waiting = Array.isArray(data.waiting) ? data.waiting : [];
      setBoard({
        running,
        waiting,
        minutes_per_job: Number(data.minutes_per_job ?? 5),
        busy: Number(data.busy ?? running.length),
        queued: Number(data.queued ?? waiting.length),
      });
      setMeta({
        stalled: rawMeta.stalled === true,
        waiting: Number(rawMeta.waiting ?? waiting.length),
        oldest_wait_seconds: Number(rawMeta.oldest_wait_seconds ?? 0),
        queue_message: typeof rawMeta.queue_message === "string" ? rawMeta.queue_message : null,
      });
      setSyncedAt(Date.now());
      setTickDelta(0);
      setError("");
    } catch (reason) {
      if (!controller.signal.aborted) {
        setError(reason instanceof Error ? reason.message : tr("Gagal memuat antrean.", "Failed to load queue."));
      }
    } finally {
      inFlight.current = false;
      setLoading(false);
      setRefreshing(false);
    }
  }, [tr]);

  // Adaptive polling: 60s safety-net when WebSocket is connected, 5s fallback otherwise.
  useEffect(() => {
    let active = true;
    void Promise.resolve().then(() => {
      if (active) void load(false);
    });
    const intervalMs = rtState === "connected" ? 60_000 : 5_000;
    const timer = window.setInterval(() => {
      if (!document.hidden) void load(true);
    }, intervalMs);
    const onVisible = () => {
      if (!document.hidden) void load(true);
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      active = false;
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
      controllerRef.current?.abort();
    };
  }, [load, rtState]);

  // True realtime subscriptions via Laravel Reverb WebSocket.
  useEffect(() => {
    const offBoard = subscribeRealtime("private-admin.queue", "queue.updated", () => {
      void load(true);
    });
    const offProgress = subscribeRealtime("private-admin.queue", "prediction.updated", (payload) => {
      const id = Number(payload.id);
      const status = String(payload.status ?? "");
      if (!id) return;
      if (status !== "processing") {
        void load(true);
        return;
      }
      setBoard((prev) => {
        const exists = prev.running.some((j) => j.id === id);
        if (!exists) {
          void load(true);
          return prev;
        }
        return {
          ...prev,
          running: prev.running.map((j) =>
            j.id === id
              ? {
                  ...j,
                  output_files_count: Number(payload.output_files_count ?? j.output_files_count ?? 0),
                  expected_output_files_count:
                    payload.expected_output_files_count != null
                      ? Number(payload.expected_output_files_count)
                      : j.expected_output_files_count,
                  processing_time_seconds:
                    payload.processing_time_seconds != null
                      ? Number(payload.processing_time_seconds)
                      : j.processing_time_seconds,
                }
              : j,
          ),
        };
      });
    });
    return () => {
      offBoard();
      offProgress();
    };
  }, [load]);

  const totalJobs = board.running.length + board.waiting.length;

  // 1-second local elapsed ticker while there are active jobs.
  useEffect(() => {
    if (totalJobs === 0) return;
    const ticker = window.setInterval(() => {
      if (!document.hidden) {
        setTickDelta(Math.max(0, Math.floor((Date.now() - syncedAt) / 1000)));
      }
    }, 1000);
    return () => window.clearInterval(ticker);
  }, [totalJobs, syncedAt]);

  const syncedLabel = syncedAt > 0
    ? new Date(syncedAt).toLocaleTimeString(isId ? "id-ID" : "en-GB", {
        hour: "2-digit",
        minute: "2-digit",
        second: "2-digit",
      })
    : tr("Belum diperbarui", "Not updated yet");

  const liveSubtitle =
    rtState === "connected"
      ? `${t("queue.live")} · ${t("queue.lastUpdated")} ${syncedLabel}`
      : rtState === "reconnecting"
        ? `${t("queue.reconnecting")} · ${t("queue.lastUpdated")} ${syncedLabel}`
        : `${tr("Pembaruan otomatis 5 dtk", "Auto-refresh every 5s")} · ${t("queue.lastUpdated")} ${syncedLabel}`;

  return (
    <div className="data-module" aria-busy={loading || refreshing}>
      <div className={`queue-health-banner${meta.stalled ? " queue-health-banner--stalled" : ""}`}>
        <div className="queue-health-banner__main">
          <span className={`queue-dot${meta.stalled ? " queue-dot--danger" : " queue-dot--ok"}`} />
          <div>
            <strong>
              {meta.queue_message ?? (meta.stalled ? t("queue.stalled") : t("queue.healthy"))}
            </strong>
            <small>{liveSubtitle}</small>
          </div>
        </div>
        <button
          type="button"
          className="button button--secondary button--sm"
          disabled={refreshing}
          onClick={() => void load(false)}
        >
          {t("common.refresh")}
        </button>
      </div>

      {error && <p className="form-message form-message--error" role="alert">{error}</p>}

      <section className="queue-summary" aria-label={t("nav.queue")}>
        <article className="queue-counter">
          <span className="queue-counter__label">
            <i className="queue-dot queue-dot--info" />
            {t("queue.running")}
          </span>
          <strong>{board.running.length}</strong>
        </article>
        <article className="queue-counter">
          <span className="queue-counter__label">
            <i className="queue-dot queue-dot--warn" />
            {t("queue.waiting")}
          </span>
          <strong>{board.waiting.length}</strong>
        </article>
        <article className="queue-counter">
          <span className="queue-counter__label">
            <i className="queue-dot queue-dot--ok" />
            {tr("Est. / Tugas", "Est. / Job")}
          </span>
          <strong>{board.minutes_per_job} {isId ? "mnt" : "min"}</strong>
        </article>
      </section>

      {loading ? (
        <div className="module-panel queue-empty">{t("common.loading")}</div>
      ) : totalJobs === 0 ? (
        <div className="module-panel queue-empty">{t("queue.empty")}</div>
      ) : (
        <>
          {board.running.length > 0 && (
            <section className="module-panel">
              <div className="queue-section-head">
                <h2>{t("queue.running")}</h2>
                <span className="prediction-status prediction-status--processing">
                  {board.running.length}
                </span>
              </div>
              <div className="queue-job-list">
                {board.running.map((job) => {
                  const done = Number(job.output_files_count ?? 0);
                  const expected = Number(job.expected_output_files_count ?? 0);
                  const pct = expected > 0 ? Math.min(100, Math.round((done / expected) * 100)) : null;
                  const liveElapsed = (job.elapsed_seconds ?? 0) + tickDelta;
                  return (
                    <article key={job.id} className="queue-job-card">
                      <div className="queue-job-card__icon queue-job-card__icon--running">▶</div>
                      <div className="queue-job-card__body">
                        <div className="queue-job-card__top">
                          <strong>
                            {job.file_name || job.job_id || `#${job.id}`} · {job.model?.name || "—"}
                            {job.model?.version ? ` v${job.model.version}` : ""}
                          </strong>
                          <span className="prediction-status prediction-status--processing">
                            {pct !== null ? `${pct}%` : tr("Diproses", "Processing")}
                          </span>
                        </div>
                        <div className="queue-job-card__meta">
                          <span>{job.user?.name || job.user?.email || "—"}</span>
                          {expected > 0 ? (
                            <span>· {done} / {expected} {tr("frame", "frames")}</span>
                          ) : job.input_files_count != null ? (
                            <span>· {job.input_files_count} {tr("frame", "frames")}</span>
                          ) : null}
                          <span>· {formatElapsed(liveElapsed, isId)}</span>
                        </div>
                        {expected > 0 && (
                          <progress
                            style={{ width: "100%", marginTop: 6 }}
                            value={done}
                            max={expected}
                            aria-label={tr("Progres frame", "Frame progress")}
                          />
                        )}
                      </div>
                    </article>
                  );
                })}
              </div>
            </section>
          )}

          {board.waiting.length > 0 && (
            <section className="module-panel">
              <div className="queue-section-head">
                <h2>{t("queue.waiting")}</h2>
                <span className="prediction-status prediction-status--pending">
                  {board.waiting.length}
                </span>
              </div>
              <div className="queue-job-list">
                {board.waiting.map((job) => {
                  const liveWait = (job.elapsed_seconds ?? 0) + tickDelta;
                  return (
                    <article key={job.id} className="queue-job-card">
                      <div className="queue-job-card__icon queue-job-card__icon--waiting">
                        #{job.queue_position ?? "–"}
                      </div>
                      <div className="queue-job-card__body">
                        <div className="queue-job-card__top">
                          <strong>
                            {job.file_name || job.job_id || `#${job.id}`} · {job.model?.name || "—"}
                            {job.model?.version ? ` v${job.model.version}` : ""}
                          </strong>
                          <span className="prediction-status prediction-status--pending">
                            {tr("Menunggu", "Waiting")}
                          </span>
                        </div>
                        <div className="queue-job-card__meta">
                          <span>{job.user?.name || job.user?.email || "—"}</span>
                          {job.input_files_count != null && (
                            <span>· {job.input_files_count} {tr("frame", "frames")}</span>
                          )}
                          <span>· {formatElapsed(liveWait, isId)}</span>
                          {job.estimated_wait_minutes != null && (
                            <span>· ~{job.estimated_wait_minutes} {isId ? "mnt" : "min"}</span>
                          )}
                        </div>
                        {job.error_message && (
                          <small className="module-note" style={{ display: "block", marginTop: 4 }}>
                            {job.error_message}
                          </small>
                        )}
                      </div>
                    </article>
                  );
                })}
              </div>
            </section>
          )}
        </>
      )}
    </div>
  );
}
