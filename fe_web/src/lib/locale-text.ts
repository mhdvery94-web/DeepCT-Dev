/**
 * The language picked in the ID/EN switch, for code outside React: API
 * clients, file checks and route handlers. Components use `useLocale()`.
 */
export type Locale = "id" | "en";

export const LOCALE_STORAGE_KEY = "deepct_locale";

export function currentLocale(): Locale {
  if (typeof window === "undefined") return "id";
  try {
    return window.localStorage.getItem(LOCALE_STORAGE_KEY) === "en" ? "en" : "id";
  } catch {
    return "id";
  }
}

export function say(idText: string, enText: string): string {
  return currentLocale() === "en" ? enText : idText;
}

/** Tells the backend which language to answer in. */
export function languageHeader(): { "Accept-Language": Locale } {
  return { "Accept-Language": currentLocale() };
}

/** For route handlers, which only know the language the browser sent. */
export function requestLocale(request: { headers: Headers }): Locale {
  return request.headers.get("accept-language")?.trim().toLowerCase().startsWith("en") ? "en" : "id";
}

export function sayTo(request: { headers: Headers }, idText: string, enText: string): string {
  return requestLocale(request) === "en" ? enText : idText;
}

export const connectionLost = () => say(
  "Koneksi ke server terputus. Periksa jaringan internet Anda, lalu coba lagi.",
  "The connection to the server was lost. Check your internet connection, then try again.",
);
export const serverUnreachable = () => say(
  "Server sedang tidak dapat dijangkau. Coba beberapa saat lagi.",
  "The server cannot be reached right now. Please try again in a moment.",
);
export const sessionExpired = () => say(
  "Sesi login Anda telah berakhir. Silakan login kembali.",
  "Your session has expired. Please sign in again.",
);
export const requestFailed = (status: number) => say(
  `Permintaan gagal diproses (kode ${status}).`,
  `The request could not be processed (code ${status}).`,
);

/** Readable text for anything thrown; the browser's own wording is replaced. */
export function errorText(reason: unknown, fallback: string): string {
  if (reason instanceof TypeError) return connectionLost();
  if (reason instanceof DOMException && reason.name === "AbortError") {
    return say("Waktu tunggu habis. Silakan coba lagi.", "The request timed out. Please try again.");
  }
  return reason instanceof Error && reason.message ? reason.message : fallback;
}
