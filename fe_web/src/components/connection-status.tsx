"use client";

import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { useLocale } from "@/lib/i18n";
import { useRealtimeState } from "@/lib/reverb-client";

export type ConnectionIndicatorState = "connected" | "reconnecting" | "disconnected";

/**
 * Shared client-side connectivity monitor combining browser online/offline
 * events, API request health events, Laravel Reverb WebSocket state, and a
 * lightweight `/api/health` heartbeat.
 */
function useConnectionIndicator(): {
  state: ConnectionIndicatorState;
  probeNow: () => void;
} {
  const realtimeState = useRealtimeState();
  const [state, setState] = useState<ConnectionIndicatorState>("reconnecting");
  const stateRef = useRef<ConnectionIndicatorState>("reconnecting");
  const probingRef = useRef(false);
  const timerRef = useRef<number | null>(null);
  const realtimeRef = useRef(realtimeState);

  useEffect(() => {
    stateRef.current = state;
  }, [state]);

  useEffect(() => {
    realtimeRef.current = realtimeState;
    const timer = window.setTimeout(() => {
      if (realtimeState === "connected") {
        setState("connected");
      } else if (
        (realtimeState === "connecting" || realtimeState === "reconnecting") &&
        stateRef.current !== "disconnected"
      ) {
        setState("reconnecting");
      }
    }, 0);
    return () => window.clearTimeout(timer);
  }, [realtimeState]);

  const probe = useCallback(async (showYellow = false) => {
    if (typeof navigator !== "undefined" && !navigator.onLine) {
      setState("disconnected");
      return;
    }
    if (probingRef.current) return;
    probingRef.current = true;

    if (showYellow || stateRef.current !== "connected") {
      setState("reconnecting");
    }

    const controller = new AbortController();
    const abortTimer = window.setTimeout(() => controller.abort(), 5000);
    try {
      const response = await fetch("/api/backend/health", {
        cache: "no-store",
        signal: controller.signal,
      });
      setState(response.ok ? "connected" : "disconnected");
    } catch {
      setState("disconnected");
    } finally {
      window.clearTimeout(abortTimer);
      probingRef.current = false;
    }
  }, []);

  useEffect(() => {
    const schedule = () => {
      if (timerRef.current !== null) window.clearTimeout(timerRef.current);
      const delay = stateRef.current === "disconnected" ? 5000 : 25000;
      timerRef.current = window.setTimeout(() => {
        if (document.hidden) {
          schedule();
          return;
        }
        if (stateRef.current === "connected" && realtimeRef.current === "connected") {
          schedule();
          return;
        }
        void probe(stateRef.current === "disconnected").finally(schedule);
      }, delay);
    };

    const onOffline = () => {
      setState("disconnected");
      schedule();
    };
    const onOnline = () => {
      void probe(true).finally(schedule);
    };
    const onConnError = () => {
      setState("disconnected");
      schedule();
    };
    const onConnRestored = () => {
      setState("connected");
      schedule();
    };
    const onVisible = () => {
      if (!document.hidden) {
        void probe(stateRef.current !== "connected").finally(schedule);
      }
    };

    const initialProbe = window.setTimeout(() => {
      void probe(true).finally(schedule);
    }, 0);

    window.addEventListener("offline", onOffline);
    window.addEventListener("online", onOnline);
    window.addEventListener("deepct:connection-error", onConnError);
    window.addEventListener("deepct:connection-restored", onConnRestored);
    document.addEventListener("visibilitychange", onVisible);

    return () => {
      window.clearTimeout(initialProbe);
      if (timerRef.current !== null) window.clearTimeout(timerRef.current);
      window.removeEventListener("offline", onOffline);
      window.removeEventListener("online", onOnline);
      window.removeEventListener("deepct:connection-error", onConnError);
      window.removeEventListener("deepct:connection-restored", onConnRestored);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [probe]);

  return {
    state,
    probeNow: () => void probe(true),
  };
}

/**
 * Minimalist color-only connection status indicator:
 * - Green: connected
 * - Yellow (pulsing): reconnecting / checking
 * - Red: disconnected
 *
 * Clicking triggers an immediate reachability check.
 */
export function ConnectionStatusDot({ light = false }: { light?: boolean }) {
  const { tr } = useLocale();
  const { state, probeNow } = useConnectionIndicator();

  const label =
    state === "connected"
      ? tr("Terkoneksi ke server", "Connected to server")
      : state === "reconnecting"
        ? tr("Menghubungkan ulang…", "Reconnecting…")
        : tr("Koneksi terputus (klik untuk coba lagi)", "Disconnected (click to retry)");

  return (
    <button
      type="button"
      className={`conn-dot-btn${light ? " conn-dot-btn--light" : ""}`}
      title={label}
      aria-label={label}
      onClick={probeNow}
    >
      <span className={`conn-dot conn-dot--${state}`} aria-hidden="true" />
    </button>
  );
}

/**
 * Global session-expiry alert banner (network connectivity is displayed cleanly
 * via the color-only `ConnectionStatusDot` in the headers).
 */
export function ConnectionStatus() {
  const { tr } = useLocale();
  const [expired, setExpired] = useState(false);

  useEffect(() => {
    const onExpired = () => setExpired(true);
    window.addEventListener("deepct:session-expired", onExpired);
    return () => {
      window.removeEventListener("deepct:session-expired", onExpired);
    };
  }, []);

  if (!expired) return null;

  return (
    <div className="conn-banner conn-banner--expired" role="alert" aria-live="assertive">
      <div className="conn-banner__inner">
        <span className="conn-banner__dot" aria-hidden="true" />
        <span>
          {tr(
            "Sesi login Anda telah berakhir. Silakan masuk kembali.",
            "Your session has expired. Please sign in again.",
          )}
        </span>
        <Link className="conn-banner__action" href="/login" onClick={() => setExpired(false)}>
          {tr("Masuk kembali", "Sign in again")}
        </Link>
      </div>
    </div>
  );
}
