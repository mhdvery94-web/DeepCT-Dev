import { sha256 } from '@noble/hashes/sha2.js';
import { say } from './locale-text.ts';

export const CHUNK_BYTES = 4 * 1024 ** 2;
export const MAX_MODEL_BYTES = Number.MAX_SAFE_INTEGER;
export type ModelManifest = { schema_version: number; model_id: string; version: string; name: string; description: string;
  framework: string; adapter: string; weight_file: string; sha256: string; size_bytes: number;
  input: {width: number; height: number; dtype: string; time_scalar: number} };
export type ModelSession = { id: number; manifest: ModelManifest; state: string; offset: number; upload_url: string;
  token?: string; expires_at?: number; published: boolean; operation?: string; last_error?: string; compatibility?: string };
export type ModelControl = (path: string, method?: string, data?: Record<string, unknown>, signal?: AbortSignal) => Promise<ModelSession>;

export async function validateModelFile(file: File) {
  if (!/\.(h5|keras)$/i.test(file.name)) throw new Error(say('Pilih berkas bobot .h5 atau .keras.', 'Choose a .h5 or .keras weight file.'));
  if (!file.size) throw new Error(say('Berkas model kosong.', 'The model file is empty.'));
  const signature = new Uint8Array(await file.slice(0, 8).arrayBuffer());
  const valid = /\.h5$/i.test(file.name)
    ? [137, 72, 68, 70, 13, 10, 26, 10].every((n, i) => signature[i] === n)
    : signature[0] === 80 && signature[1] === 75 && signature[2] === 3 && signature[3] === 4;
  if (!valid) throw new Error(say('Isi berkas bukan format .h5 atau .keras.', 'The file is not a valid .h5 or .keras file.'));
}

export async function hashModelFile(file: File, progress: (value: number) => void, signal?: AbortSignal): Promise<string> {
  await validateModelFile(file);
  const hash = sha256.create();
  try {
    for (let offset = 0; offset < file.size; offset += CHUNK_BYTES) {
      signal?.throwIfAborted();
      hash.update(new Uint8Array(await file.slice(offset, Math.min(file.size, offset + CHUNK_BYTES)).arrayBuffer()));
      progress(Math.round(Math.min(file.size, offset + CHUNK_BYTES) / file.size * 100));
    }
    return Array.from(hash.digest(), value => value.toString(16).padStart(2, '0')).join('');
  } finally { hash.destroy(); }
}

function isTrustedPrivateHttpHost(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/^\[|\]$/g, '');
  if (host === 'localhost' || host === '::1') return true;
  const parts = host.split('.').map(Number);
  if (parts.length !== 4 || parts.some(n => !Number.isInteger(n) || n < 0 || n > 255)) return false;
  const [a, b] = parts;
  return (
    a === 127 ||
    a === 10 ||
    (a === 100 && b >= 64 && b <= 127) || // NetBird / CGNAT mesh (100.64.0.0/10)
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168)
  );
}

function secureUploadUrl(value: string) {
  const url = new URL(value);
  const protocolOk = url.protocol === 'https:' || (url.protocol === 'http:' && isTrustedPrivateHttpHost(url.hostname));
  if (!protocolOk || url.username || url.password || url.hash) throw new Error(say('Alamat unggahan harus memakai HTTPS.', 'The upload address must use HTTPS.'));
  return url.href;
}

export async function transferModel(file: File, original: ModelSession, options: {
  control: ModelControl; direct?: typeof fetch; progress: (value: number) => void;
  hashing?: (value: number) => void; signal?: AbortSignal;
}): Promise<ModelSession> {
  secureUploadUrl(original.upload_url);
  // Always rehash a newly selected file before resume; filenames are not identity.
  const digest = await hashModelFile(file, options.hashing ?? (() => {}), options.signal);
  if (digest !== original.manifest.sha256 || file.size !== original.manifest.size_bytes
      || !file.name.toLowerCase().endsWith(original.manifest.weight_file.slice(5))) throw new Error(say('Berkas ini berbeda dari berkas pada sesi unggahan (digest tidak sama).', 'This file differs from the one in the upload session (digest mismatch).'));
  const path = `/admin/model-uploads/${original.id}`;
  const checked = (session: ModelSession) => {
    if (session.id !== original.id || session.manifest.sha256 !== digest || session.manifest.size_bytes !== file.size
        || session.manifest.weight_file !== original.manifest.weight_file) throw new Error(say('Sesi unggahan berubah (digest tidak sama). Mulai ulang unggahan.', 'The upload session changed (digest mismatch). Please start the upload again.'));
    if (!Number.isSafeInteger(session.offset) || session.offset < 0 || session.offset > file.size) throw new Error(say('Posisi unggahan dari server tidak valid. Coba lagi.', 'The server returned an invalid upload position. Please try again.'));
    if (session.state !== 'uploading' && session.state !== 'uploaded') throw new Error(say('Sesi unggahan sudah ditutup.', 'The upload session is already closed.'));
    return session;
  };
  let session = checked(await options.control(path, 'GET', undefined, options.signal));
  if (session.offset < file.size) session = checked(await options.control(`${path}/renew`, 'POST', {}, options.signal));
  let retries = 0;
  while (session.offset < file.size) {
    options.signal?.throwIfAborted();
    const offset = session.offset;
    if (!Number.isSafeInteger(offset) || offset < 0 || !session.token) throw new Error(say('Sesi unggahan tidak valid. Mulai ulang unggahan.', 'The upload session is not valid. Please start the upload again.'));
    const chunk = file.slice(offset, Math.min(offset + CHUNK_BYTES, file.size));
    try {
      const response = await (options.direct ?? fetch)(secureUploadUrl(session.upload_url), {
        method: 'PUT', credentials: 'omit', redirect: 'error', signal: options.signal,
        headers: {'Authorization': `Bearer ${session.token}`, 'Upload-Offset': String(offset), 'Content-Type': 'application/octet-stream'}, body: chunk,
      });
      if (!response.ok) throw new Error(say(`Unggahan gagal (kode ${response.status}). Pilih berkas yang sama untuk melanjutkan.`, `The upload failed (code ${response.status}). Select the same file to resume.`));
      const data = await response.json();
      if (data.offset !== offset + chunk.size) throw new Error(say('Posisi unggahan dari server tidak valid. Coba lagi.', 'The server returned an invalid upload position. Please try again.'));
      session = {...session, offset: data.offset};
      retries = 0;
    } catch (error) {
      options.signal?.throwIfAborted();
      if (++retries > 3) throw error;
      // A lost response can mean bytes were committed. Ask Laravel/TUF before retry.
      session = checked(await options.control(path, 'GET', undefined, options.signal));
      if (session.offset < file.size) session = checked(await options.control(`${path}/renew`, 'POST', {}, options.signal));
    }
    options.progress(Math.round(session.offset / file.size * 100));
  }
  return {...session, state: 'uploaded'};
}
