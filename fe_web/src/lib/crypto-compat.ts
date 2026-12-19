import { sha256 } from "@noble/hashes/sha2.js";

/**
 * SHA-256 digest that works identically on HTTPS (`crypto.subtle`) and plain
 * HTTP mesh origins such as NetBird (`http://100.85.94.74:8088`), where
 * browsers intentionally leave `window.crypto.subtle` undefined.
 */
export async function sha256Digest(data: Uint8Array): Promise<Uint8Array> {
  if (typeof globalThis.crypto?.subtle?.digest === "function") {
    const copy = new Uint8Array(data.byteLength);
    copy.set(data);
    return new Uint8Array(await globalThis.crypto.subtle.digest("SHA-256", copy));
  }
  return sha256(data);
}

/**
 * RFC-4122 v4 UUID safe on plain HTTP origins where `crypto.randomUUID` is absent.
 */
export function randomUuid(): string {
  if (typeof globalThis.crypto?.randomUUID === "function") {
    return globalThis.crypto.randomUUID();
  }
  const bytes = new Uint8Array(16);
  if (typeof globalThis.crypto?.getRandomValues === "function") {
    globalThis.crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < 16; i++) bytes[i] = Math.floor(Math.random() * 256);
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0"));
  return `${hex.slice(0, 4).join("")}-${hex.slice(4, 6).join("")}-${hex.slice(6, 8).join("")}-${hex.slice(8, 10).join("")}-${hex.slice(10, 16).join("")}`;
}
