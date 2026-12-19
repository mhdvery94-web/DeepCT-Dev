"use client";

import { useEffect, useState } from "react";

export type RealtimeState = "idle" | "connecting" | "connected" | "reconnecting" | "unavailable";

type EventCallback = (payload: Record<string, unknown>) => void;

type Subscription = {
  channel: string;
  event: string;
  cb: EventCallback;
};

class DeepCtReverbClient {
  private ws: WebSocket | null = null;
  private socketId: string | null = null;
  private state: RealtimeState = "idle";
  private stateListeners = new Set<(s: RealtimeState) => void>();
  private subs = new Set<Subscription>();
  private subscribedChannels = new Set<string>();
  private pendingChannels = new Set<string>();
  private configPromise: Promise<{ enabled: boolean; key: string | null; path: string }> | null = null;
  private reconnectTimer: number | null = null;
  private pingTimer: number | null = null;
  private reconnectAttempt = 0;
  private disposed = false;

  getState(): RealtimeState {
    return this.state;
  }

  onStateChange(listener: (state: RealtimeState) => void): () => void {
    this.stateListeners.add(listener);
    listener(this.state);
    return () => {
      this.stateListeners.delete(listener);
    };
  }

  subscribe(channel: string, event: string, cb: EventCallback): () => void {
    const sub: Subscription = { channel, event, cb };
    this.subs.add(sub);
    this.ensureConnected();

    if (this.socketId && !this.subscribedChannels.has(channel) && !this.pendingChannels.has(channel)) {
      void this.authorizeAndSubscribe(channel);
    }

    return () => {
      this.subs.delete(sub);
      const stillUsed = Array.from(this.subs).some((s) => s.channel === channel);
      if (!stillUsed && this.subscribedChannels.has(channel)) {
        this.subscribedChannels.delete(channel);
        this.sendRaw({ event: "pusher:unsubscribe", data: { channel } });
      }
    };
  }

  private setState(next: RealtimeState) {
    if (this.state === next) return;
    this.state = next;
    for (const listener of this.stateListeners) {
      try { listener(next); } catch { /* ignore */ }
    }
  }

  private async loadConfig(): Promise<{ enabled: boolean; key: string | null; path: string }> {
    if (this.configPromise) return this.configPromise;
    this.configPromise = fetch("/api/backend/realtime/config", {
      cache: "no-store",
      headers: { Accept: "application/json" },
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((json) => {
        const d = json?.data ?? {};
        return {
          enabled: d.enabled === true && typeof d.key === "string" && d.key.length > 0,
          key: typeof d.key === "string" ? d.key : null,
          path: typeof d.path === "string" ? d.path : "/app",
        };
      })
      .catch(() => ({ enabled: false, key: null, path: "/app" }));
    return this.configPromise;
  }

  private ensureConnected() {
    if (typeof window === "undefined" || this.disposed) return;
    if (this.ws && (this.ws.readyState === WebSocket.OPEN || this.ws.readyState === WebSocket.CONNECTING)) {
      return;
    }
    if (this.state === "unavailable") return;
    void this.connect();
  }

  private async connect() {
    if (typeof window === "undefined") return;
    const cfg = await this.loadConfig();
    if (!cfg.enabled || !cfg.key) {
      this.setState("unavailable");
      return;
    }

    this.setState(this.reconnectAttempt > 0 ? "reconnecting" : "connecting");
    const scheme = window.location.protocol === "https:" ? "wss:" : "ws:";
    const basePath = cfg.path.replace(/\/+$/, "");
    const url = `${scheme}//${window.location.host}${basePath}/${encodeURIComponent(cfg.key)}?protocol=7&client=deepct-web&version=1.0&flash=false`;

    try {
      const ws = new WebSocket(url);
      this.ws = ws;

      ws.onmessage = (msg) => {
        this.handleMessage(String(msg.data ?? ""));
      };

      ws.onerror = () => {
        // Let onclose drive reconnect backoff.
      };

      ws.onclose = () => {
        if (this.ws === ws) this.ws = null;
        this.socketId = null;
        this.subscribedChannels.clear();
        this.pendingChannels.clear();
        this.clearPing();
        if (this.subs.size > 0 && !this.disposed) {
          this.setState("reconnecting");
          this.scheduleReconnect();
        } else {
          this.setState("idle");
        }
      };
    } catch {
      this.setState("reconnecting");
      this.scheduleReconnect();
    }
  }

  private handleMessage(raw: string) {
    let envelope: { event?: string; channel?: string; data?: unknown };
    try {
      envelope = JSON.parse(raw);
    } catch {
      return;
    }

    const ev = envelope.event ?? "";
    let dataObj: Record<string, unknown> = {};
    if (typeof envelope.data === "string" && envelope.data.length > 0) {
      try {
        const parsed = JSON.parse(envelope.data);
        if (parsed && typeof parsed === "object") dataObj = parsed as Record<string, unknown>;
      } catch {
        dataObj = { raw: envelope.data };
      }
    } else if (envelope.data && typeof envelope.data === "object") {
      dataObj = envelope.data as Record<string, unknown>;
    }

    if (ev === "pusher:connection_established") {
      const sid = typeof dataObj.socket_id === "string" ? dataObj.socket_id : null;
      if (sid) {
        this.socketId = sid;
        this.reconnectAttempt = 0;
        this.setState("connected");
        this.startPing();
        const channels = new Set(Array.from(this.subs).map((s) => s.channel));
        for (const ch of channels) {
          void this.authorizeAndSubscribe(ch);
        }
      }
      return;
    }

    if (ev === "pusher:ping") {
      this.sendRaw({ event: "pusher:pong", data: {} });
      return;
    }

    if (ev === "pusher_internal:subscription_succeeded" && envelope.channel) {
      this.pendingChannels.delete(envelope.channel);
      this.subscribedChannels.add(envelope.channel);
      return;
    }

    if (envelope.channel) {
      for (const sub of this.subs) {
        if (sub.channel === envelope.channel && (sub.event === ev || sub.event === `.${ev}` || `.${sub.event}` === ev)) {
          try { sub.cb(dataObj); } catch { /* ignore */ }
        }
      }
    }
  }

  private async authorizeAndSubscribe(channel: string) {
    const sid = this.socketId;
    if (!sid || this.pendingChannels.has(channel) || this.subscribedChannels.has(channel)) return;

    if (!channel.startsWith("private-") && !channel.startsWith("presence-")) {
      this.sendRaw({ event: "pusher:subscribe", data: { channel } });
      return;
    }

    this.pendingChannels.add(channel);
    try {
      const res = await fetch("/api/backend/broadcasting/auth", {
        method: "POST",
        cache: "no-store",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({ socket_id: sid, channel_name: channel }),
      });
      if (!res.ok) {
        this.pendingChannels.delete(channel);
        return;
      }
      const authPayload = (await res.json()) as { auth?: string; channel_data?: string };
      if (authPayload.auth && this.socketId === sid) {
        this.sendRaw({
          event: "pusher:subscribe",
          data: {
            channel,
            auth: authPayload.auth,
            ...(authPayload.channel_data ? { channel_data: authPayload.channel_data } : {}),
          },
        });
      } else {
        this.pendingChannels.delete(channel);
      }
    } catch {
      this.pendingChannels.delete(channel);
    }
  }

  private sendRaw(payload: Record<string, unknown>) {
    if (this.ws && this.ws.readyState === WebSocket.OPEN) {
      try {
        this.ws.send(JSON.stringify(payload));
      } catch {
        // Ignore write error; onclose handles recovery.
      }
    }
  }

  private startPing() {
    this.clearPing();
    this.pingTimer = window.setInterval(() => {
      if (!document.hidden) {
        this.sendRaw({ event: "pusher:ping", data: {} });
      }
    }, 25_000);
  }

  private clearPing() {
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
  }

  private scheduleReconnect() {
    if (this.reconnectTimer !== null) return;
    const delay = Math.min(30_000, 1500 * Math.pow(1.6, this.reconnectAttempt));
    this.reconnectAttempt++;
    this.reconnectTimer = window.setTimeout(() => {
      this.reconnectTimer = null;
      if (this.subs.size > 0 && !this.disposed) {
        void this.connect();
      }
    }, delay);
  }
}

let singleton: DeepCtReverbClient | null = null;

export function getRealtimeClient(): DeepCtReverbClient {
  if (!singleton) singleton = new DeepCtReverbClient();
  return singleton;
}

export function subscribeRealtime(channel: string, event: string, cb: EventCallback): () => void {
  if (typeof window === "undefined") return () => {};
  return getRealtimeClient().subscribe(channel, event, cb);
}

export function useRealtimeState(): RealtimeState {
  const [state, setState] = useState<RealtimeState>("idle");
  useEffect(() => getRealtimeClient().onStateChange(setState), []);
  return state;
}
