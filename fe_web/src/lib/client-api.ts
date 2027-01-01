import { connectionLost, languageHeader, requestFailed, say, serverUnreachable, sessionExpired } from "@/lib/locale-text";

export type Row = { id: number | string; [key: string]: unknown };
export type ApiResult = {
  success: boolean; message?: string; data: unknown; default_password?: string;
  pagination?: { current_page: number; last_page: number; total: number };
  meta?: Record<string, unknown>; dispatch_message?: string;
};

export class BackendError extends Error {
  constructor(message: string, public readonly status: number, public readonly errorCode?: string) { super(message); }
}

/** Laravel answers 503 with its own reason, such as an offline model. */
function ownReason(payload: { success?: unknown; message?: unknown } | null): string | undefined {
  return payload?.success === false && typeof payload.message === "string" ? payload.message : undefined;
}

export async function backend(path: string, method = "GET", body?: FormData | Record<string, unknown>, signal?: AbortSignal): Promise<ApiResult> {
  const multipart = body instanceof FormData;
  const transportMethod = multipart && method !== "POST" && method !== "GET" ? "POST" : method;
  if (multipart && transportMethod !== method) body.set("_method", method);
  let response: Response;
  try {
    response = await fetch(`/api/backend${path}`, {
      method: transportMethod, signal, cache: "no-store", headers: { Accept: "application/json", ...languageHeader(), ...(!multipart && body ? { "Content-Type": "application/json" } : {}) },
      body: body ? multipart ? body : JSON.stringify(body) : undefined,
    });
  } catch (error) {
    if (signal?.aborted) throw error;
    if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-error"));
    throw new BackendError(connectionLost(), 0, "network_error");
  }
  const payload = await response.json().catch(() => null);
  if (response.status === 502 || response.status === 503 || response.status === 504) {
    const reason = ownReason(payload);
    if (response.status === 503 && reason) throw new BackendError(reason, 503, payload?.error_code);
    if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-error"));
    throw new BackendError(reason ?? serverUnreachable(), response.status, "gateway_error");
  }
  if (response.status === 401) {
    if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:session-expired"));
    throw new BackendError(sessionExpired(), 401, "unauthenticated");
  }
  if (!response.ok || payload?.success === false) {
    const validation = payload?.errors ? Object.values(payload.errors).flat().find((value) => typeof value === "string") : undefined;
    throw new BackendError(String(validation ?? payload?.message ?? requestFailed(response.status)), response.status, payload?.error_code);
  }
  if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-restored"));
  return payload as ApiResult;
}

export function asRow(value: unknown): Row {
  return value && typeof value === "object" ? value as Row : { id: "" };
}
export function asRows(value: unknown): Row[] { return Array.isArray(value) ? value.map(asRow) : []; }
export function display(value: unknown): string {
  if (value == null) return "—";
  if (typeof value === "boolean") return value ? say("Ya", "Yes") : say("Tidak", "No");
  if (typeof value === "object") return Object.entries(value).map(([key, item]) => `${key.replaceAll("_", " ")}: ${display(item)}`).join(" · ");
  return String(value);
}
export function bytes(value: unknown): string {
  if (typeof value !== "number") return "—";
  const unit = Math.min(4, Math.floor(Math.log(Math.max(1, value)) / Math.log(1024)));
  return `${(value / 1024 ** unit).toFixed(unit ? 1 : 0)} ${["B", "KB", "MB", "GB", "TB"][unit]}`;
}

const MAX_CHUNK_ATTEMPTS = 5;
// Match the native uploader's 10-minute send and 5-minute response budgets.
const CHUNK_STALL_TIMEOUT_MS = 10 * 60_000;
const CHUNK_RESPONSE_TIMEOUT_MS = 5 * 60_000;
const CHUNK_HARD_TIMEOUT_MS = 15 * 60_000;

function isRetryableChunkError(error: unknown): boolean {
  if (!(error instanceof BackendError)) return true;
  return error.status === 0 || error.status >= 500 || error.status === 409;
}

function sendChunkWithProgress(
  path: string,
  body: FormData,
  onLoaded: (loaded: number, total: number) => void,
  signal?: AbortSignal,
): Promise<ApiResult> {
  if (typeof XMLHttpRequest === "undefined") {
    return backend(path, "POST", body, signal);
  }
  return new Promise<ApiResult>((resolve, reject) => {
    if (signal?.aborted) {
      reject(new DOMException("Upload aborted", "AbortError"));
      return;
    }
    const xhr = new XMLHttpRequest();
    let stallTimer: ReturnType<typeof setTimeout> | undefined;
    let settled = false;
    let lastLoaded = -1;
    const clearStallTimer = () => {
      if (stallTimer !== undefined) {
        clearTimeout(stallTimer);
        stallTimer = undefined;
      }
    };
    const cleanup = () => {
      clearStallTimer();
      signal?.removeEventListener("abort", onAbort);
    };
    const fail = (err: unknown) => {
      if (settled) return;
      settled = true;
      cleanup();
      reject(err);
    };
    const succeed = (val: ApiResult) => {
      if (settled) return;
      settled = true;
      cleanup();
      resolve(val);
    };
    const armStallTimer = (ms: number) => {
      clearStallTimer();
      stallTimer = setTimeout(() => {
        if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-error"));
        fail(new BackendError(say("Unggahan terhenti. Menyambungkan kembali…", "The upload stalled. Reconnecting…"), 0, "chunk_stall"));
        try { xhr.abort(); } catch { /* ignore */ }
      }, ms);
    };
    const onAbort = () => {
      fail(new DOMException("Upload aborted", "AbortError"));
      try { xhr.abort(); } catch { /* ignore */ }
    };
    signal?.addEventListener("abort", onAbort, { once: true });

    xhr.open("POST", `/api/backend${path}`);
    xhr.withCredentials = true;
    xhr.timeout = CHUNK_HARD_TIMEOUT_MS;
    xhr.setRequestHeader("Accept", "application/json");
    xhr.setRequestHeader("Accept-Language", languageHeader()["Accept-Language"]);
    armStallTimer(CHUNK_STALL_TIMEOUT_MS);
    xhr.upload.onprogress = (event) => {
      if (settled) return;
      if (event.lengthComputable && event.total > 0) {
        if (event.loaded > lastLoaded) {
          lastLoaded = event.loaded;
          armStallTimer(event.loaded >= event.total ? CHUNK_RESPONSE_TIMEOUT_MS : CHUNK_STALL_TIMEOUT_MS);
        }
        onLoaded(event.loaded, event.total);
      }
    };
    xhr.ontimeout = () => {
      if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-error"));
      fail(new BackendError(say("Unggahan melewati batas waktu. Menyambungkan kembali…", "The upload timed out. Reconnecting…"), 0, "chunk_timeout"));
    };
    xhr.onabort = () => {
      fail(new DOMException("Upload aborted", "AbortError"));
    };
    xhr.onerror = () => {
      if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-error"));
      fail(new BackendError(connectionLost(), 0, "network_error"));
    };
    xhr.onload = () => {
      let payload: ApiResult & { errors?: Record<string, unknown>; error_code?: string } | null = null;
      try { payload = JSON.parse(xhr.responseText); } catch { payload = null; }
      if (xhr.status === 502 || xhr.status === 503 || xhr.status === 504) {
        const reason = ownReason(payload);
        if (xhr.status === 503 && reason) { fail(new BackendError(reason, 503, payload?.error_code)); return; }
        if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-error"));
        fail(new BackendError(reason ?? serverUnreachable(), xhr.status, "gateway_error"));
        return;
      }
      if (xhr.status === 401) {
        if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:session-expired"));
        fail(new BackendError(sessionExpired(), 401, "unauthenticated"));
        return;
      }
      if (typeof window !== "undefined") window.dispatchEvent(new Event("deepct:connection-restored"));
      if (xhr.status < 200 || xhr.status >= 300 || payload?.success === false) {
        const validation = payload?.errors ? Object.values(payload.errors).flat().find((value) => typeof value === "string") : undefined;
        fail(new BackendError(String(validation ?? payload?.message ?? requestFailed(xhr.status)), xhr.status, payload?.error_code));
        return;
      }
      succeed(payload as ApiResult);
    };
    xhr.send(body);
  });
}

function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) { reject(new DOMException("Aborted", "AbortError")); return; }
    const timer = setTimeout(() => { signal?.removeEventListener("abort", onAbort); resolve(); }, ms);
    const onAbort = () => { clearTimeout(timer); reject(new DOMException("Aborted", "AbortError")); };
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

/** Self-hosted / Cloudflare Tunnel supports up to 100 MB per request; default 32 MiB chunks. */
export async function uploadArchive(file: File, fields: Record<string, unknown>, progress: (value: number) => void, signal?: AbortSignal): Promise<ApiResult> {
  if (!file.size) throw new Error(say("Berkas yang dipilih kosong.", "The selected file is empty."));
  const session = await fetch("/api/auth/session", { signal }).then((response) => response.json());
  if (!session.data?.user?.id) throw new Error(sessionExpired());
  const key = `deepct-upload:${session.data.user.id}:${JSON.stringify(fields)}:${file.name}:${file.size}:${file.lastModified}`;
  const saved = sessionStorage.getItem(key);
  let info: Row | undefined;
  if (saved) {
    try { info = asRow((await backend(`/predictions/uploads/${encodeURIComponent(saved)}`, "GET", undefined, signal)).data); }
    catch (error) { if (signal?.aborted) throw error; sessionStorage.removeItem(key); }
  }
  if (!info) info = asRow((await backend("/predictions/uploads", "POST", { ...fields, filename: file.name, total_size: file.size }, signal)).data);
  const uploadId = String(info.upload_id);
  sessionStorage.setItem(key, uploadId);
  const maxChunkBytes = Number(process.env.NEXT_PUBLIC_MAX_UPLOAD_CHUNK_BYTES) || 32 * 1024 * 1024;
  const chunkSize = Math.min(Number(info.chunk_size) || maxChunkBytes, maxChunkBytes);
  let offset = Number(info.received) || 0;
  if (offset > 0) progress(Math.round((offset / file.size) * 100));

  while (offset < file.size) {
    const slice = file.slice(offset, offset + chunkSize);
    let accepted = false;
    for (let attempt = 1; attempt <= MAX_CHUNK_ATTEMPTS; attempt++) {
      const data = new FormData();
      data.set("_method", "PATCH");
      data.set("offset", String(offset));
      data.set("chunk", slice, "chunk.bin");
      try {
        const result = await sendChunkWithProgress(
          `/predictions/uploads/${uploadId}`,
          data,
          (loaded, total) => {
            const done = offset + (loaded / total) * slice.size;
            progress(Math.min(99, Math.round((done / file.size) * 100)));
          },
          signal,
        );
        const received = Number(asRow(result.data).received);
        if (!Number.isFinite(received) || received <= offset) {
          throw new Error(say("Unggahan tidak bertambah. Coba lagi untuk melanjutkan.", "The upload did not advance. Try again to resume."));
        }
        offset = received;
        accepted = true;
        break;
      } catch (error) {
        if (signal?.aborted || attempt >= MAX_CHUNK_ATTEMPTS || !isRetryableChunkError(error)) {
          throw error;
        }
        await sleep(attempt * 1500, signal);
        // Re-sync authoritative server offset before retrying (a timed-out chunk may have landed).
        const syncController = new AbortController();
        const syncTimer = setTimeout(() => syncController.abort(), 30_000);
        const onParentAbort = () => syncController.abort();
        signal?.addEventListener("abort", onParentAbort, { once: true });
        try {
          const synced = asRow((await backend(`/predictions/uploads/${encodeURIComponent(uploadId)}`, "GET", undefined, syncController.signal)).data);
          const serverReceived = Number(synced.received);
          if (Number.isFinite(serverReceived) && serverReceived > offset) {
            offset = serverReceived;
            accepted = true;
            break;
          }
        } catch (syncError) {
          if (signal?.aborted) throw syncError;
        } finally {
          clearTimeout(syncTimer);
          signal?.removeEventListener("abort", onParentAbort);
        }
      }
    }
    if (!accepted) throw new Error(say("Unggahan gagal setelah beberapa kali dicoba. Pilih berkas yang sama untuk melanjutkan.", "The upload failed after several attempts. Select the same file to resume."));
    progress(Math.round((offset / file.size) * 100));
  }
  const result = await backend(`/predictions/uploads/${uploadId}/finalize`, "POST", {}, signal);
  sessionStorage.removeItem(key);
  return result;
}
