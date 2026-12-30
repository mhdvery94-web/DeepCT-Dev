"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import { Modal } from "@/components/modal";
import { UiIcon } from "@/components/ui-icon";
import { backend } from "@/lib/client-api";
import { useLocale } from "@/lib/i18n";
import { subscribeRealtime, useRealtimeState } from "@/lib/reverb-client";
import { avatarBackendUrl } from "@/lib/types";

type AccountItem = {
  id: number;
  name: string;
  email: string;
  role: string;
  institution?: string | null;
  avatar_url?: string | null;
  avatar_version?: string | null;
};

type ChatMessage = {
  id: number;
  conversation_id: number;
  sender_id: number | null;
  sender_name: string;
  sender_role: string;
  sender_avatar_url?: string | null;
  body: string;
  is_mine: boolean;
  can_delete?: boolean;
  from_admin: boolean;
  read_at: string | null;
  created_at: string | null;
};

type ChatThread = {
  id: number;
  type: "direct" | "support";
  title: string;
  subtitle: string;
  is_guest: boolean;
  guest_email?: string | null;
  is_archived: boolean;
  counterpart?: AccountItem | null;
  preview: string;
  unread: number;
  last_message_at: string | null;
  can_manage?: boolean;
  can_delete?: boolean;
  messages?: ChatMessage[];
};

function initials(name: string): string {
  return name
    .split(/\s+/)
    .slice(0, 2)
    .map((p) => p[0] ?? "")
    .join("")
    .toUpperCase() || "?";
}

function formatTime(value?: string | null): string {
  if (!value) return "";
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return "";
  const now = new Date();
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  return sameDay
    ? d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
    : d.toLocaleDateString([], { day: "2-digit", month: "short" });
}

function formatBubbleTime(value?: string | null): string {
  if (!value) return "";
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return "";
  return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
}

function notifyShellBadgeRefresh() {
  if (typeof window !== "undefined") {
    window.dispatchEvent(new Event("deepct:unread-changed"));
  }
}

export function UnifiedMessages({ isAdmin = false }: { isAdmin?: boolean }) {
  const { locale, t, tr } = useLocale();
  const rtState = useRealtimeState();
  const [threads, setThreads] = useState<ChatThread[]>([]);
  const [activeId, setActiveId] = useState<number | null>(null);
  const [activeThread, setActiveThread] = useState<ChatThread | null>(null);
  const [filterType, setFilterType] = useState<"all" | "direct" | "support">("all");
  const [showArchived, setShowArchived] = useState(false);
  const [searchInput, setSearchInput] = useState("");
  const [debouncedSearch, setDebouncedSearch] = useState("");
  const [draftsByThread, setDraftsByThread] = useState<Record<number, string>>({});
  const [loading, setLoading] = useState(true);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState("");
  const [pickerOpen, setPickerOpen] = useState(false);
  const [accounts, setAccounts] = useState<AccountItem[]>([]);
  const [accountQuery, setAccountQuery] = useState("");
  const [loadingAccounts, setLoadingAccounts] = useState(false);
  const [currentUserId, setCurrentUserId] = useState<number | null>(null);

  const messagesBoxRef = useRef<HTMLDivElement>(null);
  const bottomRef = useRef<HTMLDivElement>(null);
  const activeIdRef = useRef<number | null>(null);
  const detailControllerRef = useRef<AbortController | null>(null);
  const detailSeqRef = useRef(0);
  const threadsControllerRef = useRef<AbortController | null>(null);
  const threadsInFlightRef = useRef(false);
  const sendingRef = useRef(false);
  const shouldScrollRef = useRef(true);

  const draft = activeId !== null ? (draftsByThread[activeId] ?? "") : "";
  const setDraftForActive = (value: string) => {
    const id = activeIdRef.current;
    if (id === null) return;
    setDraftsByThread((prev) => ({ ...prev, [id]: value }));
  };

  useEffect(() => {
    activeIdRef.current = activeId;
  }, [activeId]);

  // Debounce search input (300ms) so typing never floods /chat/threads.
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSearch(searchInput.trim()), 300);
    return () => window.clearTimeout(timer);
  }, [searchInput]);

  // Discover current user ID once for private-user.{id} WebSocket subscription.
  useEffect(() => {
    fetch("/api/auth/session", { cache: "no-store" })
      .then((r) => (r.ok ? r.json() : null))
      .then((j) => {
        const uid = Number(j?.data?.user?.id);
        if (Number.isFinite(uid) && uid > 0) setCurrentUserId(uid);
      })
      .catch(() => null);
  }, []);

  const isNearBottom = () => {
    const box = messagesBoxRef.current;
    if (!box) return true;
    return box.scrollHeight - box.scrollTop - box.clientHeight < 120;
  };

  const loadThreads = useCallback(async (silent = false) => {
    if (threadsInFlightRef.current && silent) return;
    threadsInFlightRef.current = true;
    threadsControllerRef.current?.abort();
    const controller = new AbortController();
    threadsControllerRef.current = controller;

    const params = new URLSearchParams();
    if (filterType !== "all") params.set("type", filterType);
    if (showArchived) params.set("archived", "1");
    if (debouncedSearch) params.set("search", debouncedSearch);

    try {
      const res = await backend(`/chat/threads?${params.toString()}`, "GET", undefined, controller.signal);
      if (controller.signal.aborted) return;
      const list = Array.isArray(res.data) ? (res.data as ChatThread[]) : [];
      setThreads(list);
      setError("");
    } catch (reason) {
      if (!controller.signal.aborted && !silent) {
        setError(reason instanceof Error ? reason.message : tr("Gagal memuat pesan.", "Failed to load messages."));
      }
    } finally {
      threadsInFlightRef.current = false;
      setLoading(false);
    }
  }, [filterType, showArchived, debouncedSearch, tr]);

  const loadThreadDetail = useCallback(async (id: number, markRead = true, incremental = false) => {
    // Guard against race condition when switching Thread A -> B rapidly!
    if (activeIdRef.current !== id) return;
    detailControllerRef.current?.abort();
    const controller = new AbortController();
    detailControllerRef.current = controller;
    const seq = ++detailSeqRef.current;

    const existingMsgs = incremental && activeThread?.id === id ? (activeThread.messages ?? []) : [];
    const lastId = existingMsgs.length > 0 ? existingMsgs[existingMsgs.length - 1].id : 0;
    const query = incremental && lastId > 0 ? `?after_id=${lastId}` : "";

    try {
      const res = await backend(`/chat/threads/${id}${query}`, "GET", undefined, controller.signal);
      if (controller.signal.aborted || seq !== detailSeqRef.current || activeIdRef.current !== id) return;
      const incoming = res.data as ChatThread;

      const wasNearBottom = isNearBottom();
      setActiveThread((prev) => {
        if (activeIdRef.current !== id) return prev;
        if (incremental && prev && prev.id === id) {
          const seen = new Set((prev.messages ?? []).map((m) => m.id));
          const fresh = (incoming.messages ?? []).filter((m) => !seen.has(m.id));
          if (fresh.length > 0 && wasNearBottom) shouldScrollRef.current = true;
          return {
            ...incoming,
            messages: [...(prev.messages ?? []), ...fresh],
          };
        }
        // Full load: preserve any optimistic/just-sent message if send is still in flight
        if (sendingRef.current && prev && prev.id === id) {
          const byId = new Map<number, ChatMessage>();
          for (const m of incoming.messages ?? []) byId.set(m.id, m);
          for (const m of prev.messages ?? []) if (!byId.has(m.id)) byId.set(m.id, m);
          const merged = Array.from(byId.values()).sort((a, b) => a.id - b.id);
          return { ...incoming, messages: merged };
        }
        if (wasNearBottom) shouldScrollRef.current = true;
        return incoming;
      });

      if (markRead && incoming.unread > 0) {
        await backend(`/chat/threads/${id}/read`, "POST", {}).catch(() => null);
        if (activeIdRef.current === id) {
          setThreads((prev) =>
            prev.map((item) => (item.id === id ? { ...item, unread: 0 } : item)),
          );
          notifyShellBadgeRefresh();
        }
      }
    } catch (reason) {
      if (!controller.signal.aborted && seq === detailSeqRef.current && !incremental) {
        setError(reason instanceof Error ? reason.message : tr("Gagal memuat percakapan.", "Failed to load conversation."));
      }
    }
  }, [activeThread, tr]);

  // Thread list load & adaptive polling (NO activeId in deps to avoid duplicate fetches on click!).
  useEffect(() => {
    let active = true;
    void Promise.resolve().then(() => {
      if (active) void loadThreads(false);
    });
    const intervalMs = rtState === "connected" ? 60_000 : 5_000;
    const timer = window.setInterval(() => {
      if (!document.hidden) {
        void loadThreads(true);
        if (activeIdRef.current !== null && !sendingRef.current) {
          void loadThreadDetail(activeIdRef.current, true, true);
        }
      }
    }, intervalMs);
    const onVisible = () => {
      if (!document.hidden) {
        void loadThreads(true);
        if (activeIdRef.current !== null) void loadThreadDetail(activeIdRef.current, true, true);
      }
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      active = false;
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
      threadsControllerRef.current?.abort();
    };
  }, [loadThreads, loadThreadDetail, rtState]);

  // Select thread -> abort previous thread load immediately and fetch fresh detail.
  const selectThread = useCallback((id: number | null) => {
    detailControllerRef.current?.abort();
    detailSeqRef.current++;
    activeIdRef.current = id;
    setActiveId(id);
    if (id === null) {
      setActiveThread(null);
      return;
    }
    shouldScrollRef.current = true;
    void loadThreadDetail(id, true, false);
  }, [loadThreadDetail]);

  // Reverb realtime subscriptions for active conversation + user inbox.
  useEffect(() => {
    const cleanups: Array<() => void> = [];
    if (activeId !== null) {
      cleanups.push(
        subscribeRealtime(`private-chat.${activeId}`, "chat.message.sent", () => {
          if (activeIdRef.current === activeId && !sendingRef.current) {
            void loadThreadDetail(activeId, true, true);
          }
          void loadThreads(true);
        }),
      );
      cleanups.push(
        subscribeRealtime(`private-chat.${activeId}`, "chat.message.deleted", (payload) => {
          if (payload.thread_deleted) {
            if (activeIdRef.current === activeId) selectThread(null);
          } else {
            const msgId = Number(payload.message_id);
            if (msgId) {
              setActiveThread((prev) =>
                prev && prev.id === activeId
                  ? { ...prev, messages: (prev.messages ?? []).filter((m) => m.id !== msgId) }
                  : prev,
              );
            }
          }
          void loadThreads(true);
        }),
      );
      cleanups.push(
        subscribeRealtime(`private-chat.${activeId}`, "chat.thread.read", () => {
          if (activeIdRef.current === activeId) {
            void loadThreadDetail(activeId, false, false);
          }
        }),
      );
    }
    if (currentUserId) {
      cleanups.push(
        subscribeRealtime(`private-user.${currentUserId}`, "chat.message.sent", () => {
          void loadThreads(true);
        }),
      );
    }
    return () => {
      for (const fn of cleanups) fn();
    };
  }, [activeId, currentUserId, loadThreadDetail, loadThreads, selectThread]);

  // Only scroll to bottom when near bottom, on thread open, or right after sending.
  useEffect(() => {
    if (shouldScrollRef.current) {
      shouldScrollRef.current = false;
      bottomRef.current?.scrollIntoView({ behavior: "smooth" });
    }
  }, [activeThread?.messages?.length, activeId]);

  async function openAccountPicker() {
    setPickerOpen(true);
    setAccountQuery("");
    setLoadingAccounts(true);
    try {
      const res = await backend("/chat/accounts");
      setAccounts(Array.isArray(res.data) ? (res.data as AccountItem[]) : []);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal memuat daftar akun.", "Failed to load accounts."));
    } finally {
      setLoadingAccounts(false);
    }
  }

  async function startDirectChat(recipientId: number) {
    setPickerOpen(false);
    setError("");
    try {
      const res = await backend("/chat/threads", "POST", { recipient_id: recipientId });
      const thread = res.data as ChatThread;
      activeIdRef.current = thread.id;
      setActiveId(thread.id);
      setActiveThread(thread);
      shouldScrollRef.current = true;
      await loadThreads(true);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal memulai percakapan.", "Failed to start conversation."));
    }
  }

  async function openSupportChat() {
    setError("");
    try {
      const res = await backend("/chat/threads", "POST", { type: "support" });
      const thread = res.data as ChatThread;
      activeIdRef.current = thread.id;
      setActiveId(thread.id);
      setActiveThread(thread);
      shouldScrollRef.current = true;
      await loadThreads(true);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal membuka Dukungan IT.", "Failed to open IT Support."));
    }
  }

  async function sendMessage(event: FormEvent) {
    event.preventDefault();
    const targetId = activeIdRef.current;
    const body = draft.trim();
    if (!body || !targetId || sendingRef.current) return;
    if (activeThread && activeThread.id !== targetId) return;

    sendingRef.current = true;
    setSending(true);
    setError("");
    try {
      const res = await backend(`/chat/threads/${targetId}/messages`, "POST", { body });
      const sent = res.data as ChatMessage;
      setDraftsByThread((prev) => ({ ...prev, [targetId]: "" }));
      shouldScrollRef.current = true;
      setActiveThread((prev) => {
        if (!prev || prev.id !== targetId) return prev;
        const exists = (prev.messages ?? []).some((m) => m.id === sent.id);
        return exists ? prev : { ...prev, messages: [...(prev.messages ?? []), sent] };
      });
      await loadThreads(true);
      notifyShellBadgeRefresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal mengirim pesan.", "Failed to send message."));
    } finally {
      sendingRef.current = false;
      setSending(false);
    }
  }

  async function toggleArchive(thread: ChatThread) {
    setError("");
    try {
      await backend(`/admin/conversations/${thread.id}`, "PATCH", {
        is_archived: !thread.is_archived,
      });
      await loadThreads(false);
      if (activeIdRef.current === thread.id) await loadThreadDetail(thread.id, false, false);
      notifyShellBadgeRefresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal memperbarui arsip percakapan.", "Failed to update archive state."));
    }
  }

  async function deleteThread(thread: ChatThread) {
    const confirmText =
      locale === "id" ? "Hapus percakapan ini secara permanen?" : "Permanently delete this conversation?";
    if (!window.confirm(confirmText)) return;
    setError("");
    try {
      await backend(`/chat/threads/${thread.id}`, "DELETE");
      if (activeIdRef.current === thread.id) {
        selectThread(null);
      }
      await loadThreads(false);
      notifyShellBadgeRefresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal menghapus percakapan.", "Failed to delete conversation."));
    }
  }

  async function deleteMessage(threadId: number, messageId: number) {
    const confirmText =
      locale === "id" ? "Hapus pesan ini?" : "Delete this message?";
    if (!window.confirm(confirmText)) return;
    setError("");
    try {
      await backend(`/chat/threads/${threadId}/messages/${messageId}`, "DELETE");
      setActiveThread((prev) =>
        prev && prev.id === threadId
          ? { ...prev, messages: (prev.messages ?? []).filter((m) => m.id !== messageId) }
          : prev,
      );
      await loadThreads(true);
      notifyShellBadgeRefresh();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr("Gagal menghapus pesan.", "Failed to delete message."));
    }
  }

  const filteredAccounts = accounts.filter((acc) => {
    const q = accountQuery.trim().toLowerCase();
    if (!q) return true;
    return (
      acc.name.toLowerCase().includes(q) ||
      acc.email.toLowerCase().includes(q) ||
      (acc.institution ?? "").toLowerCase().includes(q)
    );
  });

  const roleLabel = (role?: string) => {
    if (role === "admin") return t("role.admin");
    if (role === "guest") return t("chat.guest");
    return t("role.user");
  };

  return (
    <div className="data-module">
      {error && <p className="form-message form-message--error" role="alert">{error}</p>}

      <div className="chat-shell">
        <aside className={`chat-sidebar${activeId ? " is-hidden-mobile" : ""}`}>
          <div className="chat-sidebar__head">
            <div className="chat-sidebar__top">
              <strong>
                {t("chat.title")}
                {rtState === "connected" && (
                  <small style={{ marginLeft: 8, fontWeight: 500, color: "#0D9488" }}>● Live</small>
                )}
              </strong>
              <div className="module-actions">
                {!isAdmin && (
                  <button
                    type="button"
                    className="button button--secondary button--sm"
                    onClick={() => void openSupportChat()}
                  >
                    {t("chat.supportThread")}
                  </button>
                )}
                <button
                  type="button"
                  className="button button--primary button--sm"
                  onClick={() => void openAccountPicker()}
                >
                  <UiIcon name="plus" size={13} />
                  {t("chat.newMessage")}
                </button>
              </div>
            </div>

            <input
              type="search"
              placeholder={t("chat.searchThreads")}
              value={searchInput}
              onChange={(e) => setSearchInput(e.target.value)}
            />

            <div className="chat-filter-pills">
              {(["all", "direct", "support"] as const).map((kind) => (
                <button
                  key={kind}
                  type="button"
                  className={filterType === kind && !showArchived ? "is-active" : ""}
                  onClick={() => {
                    setFilterType(kind);
                    setShowArchived(false);
                  }}
                >
                  {kind === "all" ? t("chat.all") : kind === "direct" ? t("chat.direct") : t("chat.support")}
                </button>
              ))}
              {isAdmin && (
                <button
                  type="button"
                  className={showArchived ? "is-active" : ""}
                  onClick={() => setShowArchived((v) => !v)}
                >
                  {t("chat.archived")}
                </button>
              )}
            </div>
          </div>

          <div className="chat-thread-list">
            {loading ? (
              <div className="chat-empty">{t("common.loading")}</div>
            ) : threads.length === 0 ? (
              <div className="chat-empty">
                <span>{t("chat.emptyInbox")}</span>
                <button
                  type="button"
                  className="button button--teal button--sm"
                  onClick={() => void openAccountPicker()}
                >
                  <UiIcon name="plus" size={13} />
                  {t("chat.newMessage")}
                </button>
              </div>
            ) : (
              threads.map((thread) => (
                <div
                  key={thread.id}
                  className={`chat-thread-row${activeId === thread.id ? " is-active" : ""}`}
                >
                  <button
                    type="button"
                    className={`chat-thread-item${activeId === thread.id ? " is-active" : ""}`}
                    onClick={() => selectThread(thread.id)}
                  >
                    <span className="chat-avatar">
                      {thread.counterpart?.avatar_url ? (
                        // eslint-disable-next-line @next/next/no-img-element
                        <img src={avatarBackendUrl(thread.counterpart.id, thread.counterpart.avatar_version)} alt="" />
                      ) : (
                        initials(thread.title)
                      )}
                    </span>
                    <span className="chat-thread-item__body">
                      <span className="chat-thread-item__row">
                        <strong>{thread.title}</strong>
                        <small>{formatTime(thread.last_message_at)}</small>
                      </span>
                      <span className="chat-thread-item__row">
                        <span className="chat-thread-item__preview">
                          {thread.preview || thread.subtitle}
                        </span>
                        {thread.unread > 0 && (
                          <span className="chat-unread-pill">{thread.unread}</span>
                        )}
                      </span>
                      <span>
                        <span
                          className={`chat-role-badge${thread.type === "support" ? " chat-role-badge--support" : ""}`}
                        >
                          {thread.type === "support"
                            ? thread.is_guest
                              ? t("chat.guest")
                              : t("chat.support")
                            : roleLabel(thread.counterpart?.role)}
                        </span>
                      </span>
                    </span>
                  </button>
                  {thread.can_delete !== false && (
                    <button
                      type="button"
                      className="chat-thread-delete"
                      title={t("common.delete")}
                      aria-label={t("common.delete")}
                      onClick={() => void deleteThread(thread)}
                    >
                      ×
                    </button>
                  )}
                </div>
              ))
            )}
          </div>
        </aside>

        <section className={`chat-stage${!activeId ? " is-hidden-mobile" : ""}`}>
          {activeThread && activeThread.id === activeId ? (
            <>
              <header className="chat-stage__head">
                <div className="chat-stage__peer">
                  <button
                    type="button"
                    className="button button--secondary button--sm"
                    onClick={() => selectThread(null)}
                  >
                    ←
                  </button>
                  <span className="chat-avatar">
                    {activeThread.counterpart?.avatar_url ? (
                      // eslint-disable-next-line @next/next/no-img-element
                      <img src={avatarBackendUrl(activeThread.counterpart.id, activeThread.counterpart.avatar_version)} alt="" />
                    ) : (
                      initials(activeThread.title)
                    )}
                  </span>
                  <div>
                    <strong>{activeThread.title}</strong>
                    <small>{activeThread.subtitle}</small>
                  </div>
                </div>
                {(activeThread.can_manage || activeThread.can_delete !== false) && (
                  <div className="module-actions">
                    {activeThread.can_manage && (
                      <button
                        type="button"
                        className="button button--secondary button--sm"
                        onClick={() => void toggleArchive(activeThread)}
                      >
                        {activeThread.is_archived ? t("chat.restore") : t("chat.archive")}
                      </button>
                    )}
                    {activeThread.can_delete !== false && (
                      <button
                        type="button"
                        className="button button--danger button--sm"
                        onClick={() => void deleteThread(activeThread)}
                      >
                        {t("common.delete")}
                      </button>
                    )}
                  </div>
                )}
              </header>

              <div className="chat-stage__messages" ref={messagesBoxRef}>
                {(activeThread.messages ?? []).length === 0 ? (
                  <div className="chat-empty">{t("chat.placeholder")}</div>
                ) : (
                  (activeThread.messages ?? []).map((msg) => (
                    <div
                      key={msg.id}
                      className={`chat-bubble-row ${msg.is_mine ? "chat-bubble-row--mine" : "chat-bubble-row--theirs"}`}
                    >
                      <div className="chat-bubble-meta">
                        <span>{msg.is_mine ? t("chat.you") : msg.sender_name}</span>
                        <span className="chat-role-badge">{roleLabel(msg.sender_role)}</span>
                      </div>
                      <div className="chat-bubble">{msg.body}</div>
                      <div className="chat-bubble-foot">
                        <span>{formatBubbleTime(msg.created_at)}</span>
                        {msg.is_mine && (
                          <span title={msg.read_at ? t("chat.read") : t("chat.sent")}>
                            {msg.read_at ? "✓✓" : "✓"}
                          </span>
                        )}
                        {(msg.can_delete ?? msg.is_mine) && (
                          <button
                            type="button"
                            className="chat-msg-delete"
                            title={tr("Hapus pesan", "Delete message")}
                            onClick={() => void deleteMessage(activeThread.id, msg.id)}
                          >
                            {t("common.delete")}
                          </button>
                        )}
                      </div>
                    </div>
                  ))
                )}
                <div ref={bottomRef} />
              </div>

              <form className="chat-composer" onSubmit={sendMessage}>
                <textarea
                  rows={1}
                  maxLength={5000}
                  placeholder={t("chat.placeholder")}
                  value={draft}
                  onChange={(e) => setDraftForActive(e.target.value)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter" && !e.shiftKey) {
                      e.preventDefault();
                      void sendMessage(e);
                    }
                  }}
                />
                <button
                  type="submit"
                  className="button button--primary"
                  disabled={sending || !draft.trim()}
                >
                  <UiIcon name="send" size={14} />
                  {t("chat.send")}
                </button>
              </form>
            </>
          ) : activeId !== null ? (
            <div className="chat-empty">{t("common.loading")}</div>
          ) : (
            <div className="chat-empty">
              <span>{t("chat.selectThread")}</span>
              <button
                type="button"
                className="button button--primary button--sm"
                onClick={() => void openAccountPicker()}
              >
                <UiIcon name="plus" size={13} />
                {t("chat.newMessage")}
              </button>
            </div>
          )}
        </section>
      </div>

      {pickerOpen && (
        <Modal labelledBy="pick-account-title" onClose={() => setPickerOpen(false)}>
          <div className="module-actions" style={{ justifyContent: "space-between" }}>
            <h2 id="pick-account-title" style={{ margin: 0, fontSize: 17 }}>
              {t("chat.pickAccount")}
            </h2>
            <button
              type="button"
              className="button button--secondary button--sm"
              onClick={() => setPickerOpen(false)}
            >
              {t("common.close")}
            </button>
          </div>
          <div style={{ marginTop: 12 }}>
            <input
              type="search"
              autoFocus
              placeholder={t("chat.searchAccounts")}
              value={accountQuery}
              onChange={(e) => setAccountQuery(e.target.value)}
            />
          </div>
          <div className="account-picker-list">
            {loadingAccounts ? (
              <p className="module-note">{t("common.loading")}</p>
            ) : filteredAccounts.length === 0 ? (
              <p className="module-note">{t("chat.noAccounts")}</p>
            ) : (
              filteredAccounts.map((acc) => (
                <button
                  key={acc.id}
                  type="button"
                  className="account-picker-item"
                  onClick={() => void startDirectChat(acc.id)}
                >
                  <span className="chat-avatar">
                    {acc.avatar_url ? (
                      // eslint-disable-next-line @next/next/no-img-element
                      <img src={avatarBackendUrl(acc.id, acc.avatar_version)} alt="" />
                    ) : (
                      initials(acc.name)
                    )}
                  </span>
                  <span className="chat-thread-item__body">
                    <span className="chat-thread-item__row">
                      <strong>{acc.name}</strong>
                      <span className="chat-role-badge">{roleLabel(acc.role)}</span>
                    </span>
                    <span className="chat-thread-item__preview">
                      {acc.email}
                      {acc.institution ? ` · ${acc.institution}` : ""}
                    </span>
                  </span>
                </button>
              ))
            )}
          </div>
        </Modal>
      )}
    </div>
  );
}
