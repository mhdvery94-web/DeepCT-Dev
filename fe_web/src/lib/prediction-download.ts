import { connectionLost, languageHeader, say } from "./locale-text.ts";

const DOWNLOAD_PATH = /^\/api\/backend\/predictions\/(\d+)\/download\/(results|complete)$/;
const START_TIMEOUT = 30_000;
const ARCHIVE_START_TIMEOUT = 5 * 60_000;

/** Accept only the relative, owner-scoped capability returned by Laravel. */
export function buildPredictionDownload(base: string, path: unknown, id: string, kind: string) {
  if (!/^\d+$/.test(id) || !/^(results|complete)$/.test(kind) || typeof path !== "string") throw new Error("Invalid download link.");
  const expected = `/api/downloads/predictions/${id}/${kind}`;
  const [pathname, query, extra] = path.split("?");
  const params = new URLSearchParams(query);
  if (pathname !== expected || extra !== undefined || !query ||
      params.size !== 3 || !/^\d+$/.test(params.get("owner") ?? "") || !/^\d+$/.test(params.get("expires") ?? "") ||
      !/^[a-f0-9]{64}$/.test(params.get("signature") ?? "") ||
      Number(params.get("expires")) * 1000 <= Date.now()) throw new Error("Invalid download link.");
  const api = new URL(base.replace(/\/+$/, ""));
  if (!/^https?:$/.test(api.protocol) || api.username || api.password || api.search || api.hash || !api.pathname.endsWith("/api")) throw new Error("Invalid API URL.");
  return { url: `${api.origin}${api.pathname.slice(0, -4)}${path}`, filename: `${kind}_${id}.zip` };
}

const workerFailed = () => say("Unduhan tidak dapat dimulai. Muat ulang halaman, lalu coba lagi.", "The download worker could not start. Reload the page, then try again.");
const invalidLink = () => say("Tautan unduhan tidak valid. Silakan coba lagi.", "Invalid download link. Please try again.");

/** The service worker has no access to the ID/EN switch, so it reports in English. */
function workerMessage(message: unknown): string {
  switch (message) {
    case "Download preparation was cancelled. Please try again.":
      return say("Persiapan unduhan dibatalkan. Silakan coba lagi.", message);
    case "Unable to download the ZIP archive. Please try again.":
      return say("Arsip ZIP gagal diunduh. Silakan coba lagi.", message);
    case "Invalid download client.":
    case "Invalid download URL.":
    case "Invalid signed download link.":
      return invalidLink();
    default:
      return typeof message === "string" && message ? message : say("Unduhan gagal dimulai.", "Unable to start download.");
  }
}

function bounded<T>(promise: Promise<T>, message: string): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(message)), START_TIMEOUT);
    promise.then(value => { clearTimeout(timer); resolve(value); }, error => { clearTimeout(timer); reject(error); });
  });
}

let workerReady: Promise<ServiceWorker> | undefined;
// Never evict a target that may still own an active browser transfer.
const activeDownloads = new Set<MessagePort>();
const MAX_ACTIVE_DOWNLOADS = 32;
function downloadWorker(): Promise<ServiceWorker> {
  if (!workerReady) {
    workerReady = bounded((async () => {
      const registration = await navigator.serviceWorker.register("/prediction-download-sw.js", { scope: "/" });
      await navigator.serviceWorker.ready;
      if (registration.active?.state !== "activated") {
        const worker = registration.installing ?? registration.waiting ?? registration.active;
        if (!worker) throw new Error(workerFailed());
        await new Promise<void>((resolve, reject) => {
          const changed = () => {
            if (worker.state === "activated") { worker.removeEventListener("statechange", changed); resolve(); }
            if (worker.state === "redundant") { worker.removeEventListener("statechange", changed); reject(new Error(workerFailed())); }
          };
          worker.addEventListener("statechange", changed); changed();
        });
      }
      if (!registration.active) throw new Error(workerFailed());
      // Activation and claim() are distinct: on a first visit the page may not
      // yet be controlled when the active worker becomes available.
      if (navigator.serviceWorker.controller !== registration.active) {
        await new Promise<void>(resolve => {
          const claimed = () => {
            if (navigator.serviceWorker.controller === registration.active) {
              navigator.serviceWorker.removeEventListener("controllerchange", claimed);
              resolve();
            }
          };
          navigator.serviceWorker.addEventListener("controllerchange", claimed); claimed();
        });
      }
      return registration.active;
    })(), workerFailed()).catch(error => { workerReady = undefined; throw error; });
  }
  return workerReady;
}

/** Direct browser attachment download fallback for non-HTTPS origins (e.g. HTTP NetBird Mesh). */
function triggerDirectSignedDownload(url: string, filename: string): void {
  const frameName = `prediction-direct-${Date.now()}-${Math.random().toString(16).slice(2, 10)}`;
  const downloadFrame = document.createElement("iframe");
  downloadFrame.name = frameName;
  downloadFrame.hidden = true;
  downloadFrame.title = "Prediction archive download";
  document.body.append(downloadFrame);
  const anchor = document.createElement("a");
  anchor.href = url;
  anchor.download = filename;
  anchor.target = frameName;
  anchor.hidden = true;
  document.body.append(anchor);
  anchor.click();
  anchor.remove();
  // Keep the hidden target briefly so the browser hands off the attachment stream, then remove it.
  setTimeout(() => downloadFrame.remove(), 60_000);
}

/** Resolve when the browser begins receiving a validated archive stream. */
export async function startPredictionDownload(path: string): Promise<void> {
  const match = DOWNLOAD_PATH.exec(path);
  if (!match) throw new Error(say("Alamat unduhan prediksi tidak valid.", "Invalid prediction download path."));
  const hasServiceWorker =
    typeof navigator !== "undefined" &&
    "serviceWorker" in navigator &&
    typeof MessageChannel !== "undefined";
  const canDirectFallback =
    !hasServiceWorker &&
    typeof window !== "undefined" &&
    typeof document !== "undefined" &&
    window.isSecureContext === false;
  if (!hasServiceWorker && !canDirectFallback) {
    throw new Error(say("Peramban ini tidak mendukung unduhan. Gunakan versi terbaru Chrome, Edge, atau Firefox.", "This browser cannot start the download. Use a recent version of Chrome, Edge or Firefox."));
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), START_TIMEOUT);
  let payload;
  try {
    const response = await fetch(`${path}?prepare=1`, { credentials: "same-origin", cache: "no-store", signal: controller.signal, headers: { accept: "application/json", ...languageHeader() } }).catch(() => { throw new Error(connectionLost()); });
    payload = await response.json();
    if (!response.ok || payload?.success !== true) throw new Error(payload?.message || say("Unduhan gagal disiapkan.", "Unable to prepare download."));
  } finally { clearTimeout(timer); }
  const { url, filename } = payload?.data ?? {};
  if (typeof url !== "string" || filename !== `${match[2]}_${match[1]}.zip`) throw new Error(say("Jawaban server untuk unduhan tidak valid.", "Invalid download response."));
  // On non-HTTPS LAN/NetBird origins (`window.isSecureContext === false`), browsers disable
  // Service Workers. Fall back to a direct signed attachment navigation served by Caddy/Laravel.
  if (canDirectFallback) {
    let parsed: URL;
    try { parsed = new URL(url); } catch { throw new Error(invalidLink()); }
    if (!/^https?:$/.test(parsed.protocol) || parsed.username || parsed.password) {
      throw new Error(invalidLink());
    }
    triggerDirectSignedDownload(url, filename);
    return;
  }
  const worker = await downloadWorker();
  if (activeDownloads.size >= MAX_ACTIVE_DOWNLOADS) throw new Error(say("Terlalu banyak unduhan berjalan. Tunggu sampai salah satunya selesai.", "Too many active downloads. Please wait for one to finish."));
  const channel = new MessageChannel();
  activeDownloads.add(channel.port1);
  let downloadFrame: HTMLIFrameElement | undefined;
  const cleanup = () => {
    downloadFrame?.remove();
    activeDownloads.delete(channel.port1);
    channel.port1.close();
  };
  try {
    await new Promise<void>((resolve, reject) => {
      let registered = false;
      const timedOut = (message: string) => {
        if (downloadFrame) channel.port1.postMessage({ type: "cancel" });
        else cleanup();
        reject(new Error(message));
      };
      let waitTimer = setTimeout(() => timedOut(workerFailed()), START_TIMEOUT);
      channel.port1.onmessage = ({ data }) => {
        if (data?.type === "error") { clearTimeout(waitTimer); cleanup(); reject(new Error(workerMessage(data.message))); return; }
        if (data?.type === "complete" && registered) { clearTimeout(waitTimer); cleanup(); return; }
        if (data?.type === "started" && registered) { clearTimeout(waitTimer); resolve(); return; }
        if (data?.type !== "registered" || registered || typeof data.path !== "string" || !/^\/__prediction-download\/[a-f0-9]{64}$/.test(data.path)) return;
        registered = true;
        clearTimeout(waitTimer);
        // Laravel builds the archive before sending headers. This preparation
        // has its own deadline; started streams have no duration limit.
        waitTimer = setTimeout(() => timedOut(say("Server terlalu lama menyiapkan arsip. Silakan coba lagi.", "The archive server took too long to start. Please try again.")), ARCHIVE_START_TIMEOUT);
        // Each navigation owns its browsing context until the worker observes
        // EOF, failure or cancellation. A later download cannot replace it.
        downloadFrame = document.createElement("iframe");
        downloadFrame.name = `prediction-download-${data.path.slice(data.path.lastIndexOf("/") + 1)}`;
        downloadFrame.hidden = true;
        downloadFrame.title = "Prediction archive download";
        document.body.append(downloadFrame);
        const anchor = document.createElement("a");
        // Let the worker's attachment header trigger the browser download.
        // Chromium can bypass fetch interception for anchors with download=.
        anchor.href = data.path; anchor.target = downloadFrame.name; anchor.hidden = true;
        document.body.append(anchor); anchor.click(); anchor.remove();
      };
      worker.postMessage({ type: "REGISTER_PREDICTION_DOWNLOAD", url, filename }, [channel.port2]);
    });
  } catch (error) {
    // A timeout after navigation does not prove that the transfer has stopped.
    // Keep its bounded slot/target until the worker sends a terminal signal.
    if (!downloadFrame) cleanup();
    throw error;
  }
}
