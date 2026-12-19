"use client";

import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { backend, BackendError, bytes } from '@/lib/client-api';
import { useLocale } from '@/lib/i18n';
import { randomUuid } from '@/lib/crypto-compat';
import { hashModelFile, transferModel, type ModelControl, type ModelManifest, type ModelSession } from '@/lib/model-upload';

const control: ModelControl = async (path, method = 'GET', data, signal) => (await backend(path, method, data, signal)).data as ModelSession;

function toModelSlug(text: string): string {
  return text
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 80);
}

const TERMINAL_UPLOAD_STATES = new Set(['active', 'failed', 'cancelled', 'expired']);

export function ModelUploadForm({ onChanged }: { onChanged?: () => Promise<void> } = {}) {
  const { tr } = useLocale();
  const labels: Record<string, string> = {
    uploading: tr('Sedang diunggah', 'Uploading'),
    uploaded: tr('File diterima penuh — siap validasi', 'Upload complete — ready to validate'),
    validating: tr('Sedang memvalidasi format', 'Validating format'),
    ready_for_test: tr('Tervalidasi — siap uji GPU', 'Validated — ready for GPU test'),
    ready_for_activate: tr('Lulus uji GPU — siap tampil di Daftar Model', 'GPU test passed — ready to publish'),
    active: tr('Aktif di Daftar Model', 'Active in Model List'),
    cancelled: tr('Dibatalkan', 'Cancelled'),
    failed: tr('Validasi gagal', 'Validation failed'),
  };
  const [sessions, setSessions] = useState<ModelSession[]>([]);
  const [session, setSession] = useState<ModelSession>();
  const [file, setFile] = useState<File>();
  const [displayName, setDisplayName] = useState('');
  const [modelSlug, setModelSlug] = useState('');
  const [slugTouched, setSlugTouched] = useState(false);
  const [version, setVersion] = useState('1.0.0');
  const [description, setDescription] = useState('');
  const [busy, setBusy] = useState(false);
  const [transferring, setTransferring] = useState(false);
  const [phaseKey, setPhaseKey] = useState<'' | 'hash' | 'verify' | 'upload' | 'done'>('');
  const [progress, setProgress] = useState(0);
  const [error, setError] = useState('');
  const [unavailable, setUnavailable] = useState(false);
  const abort = useRef<AbortController | null>(null);
  const selectionRevision = useRef(0);
  const listRevision = useRef(0);
  const busyRef = useRef(false);
  const creation = useRef<{manifest: string; key: string} | null>(null);
  const [selectedId, setSelectedId] = useState<number>();
  const [selecting, setSelecting] = useState(false);
  const [page, setPage] = useState(1);
  const [pagination, setPagination] = useState({current_page: 1, last_page: 1});
  const [query, setQuery] = useState('');
  const [search, setSearch] = useState('');
  const [listing, setListing] = useState(false);

  const phase =
    phaseKey === 'hash'
      ? tr('Memeriksa integritas file (SHA-256)', 'Checking file integrity (SHA-256)')
      : phaseKey === 'verify'
        ? tr('Memverifikasi keaslian file', 'Verifying file integrity')
        : phaseKey === 'upload'
          ? tr('Mengunggah ke server GPU', 'Uploading to GPU server')
          : phaseKey === 'done'
            ? tr('Upload selesai — lanjutkan validasi di bawah', 'Upload complete — continue validation below')
            : '';

  const reload = useCallback(async (signal?: AbortSignal) => {
    const revision = ++listRevision.current;
    setListing(true);
    try {
      const result = await backend(`/admin/model-uploads?page=${page}&search=${encodeURIComponent(search)}`, 'GET', undefined, signal);
      if (revision === listRevision.current && !signal?.aborted) {
        setSessions(result.data as ModelSession[]);
        setPagination(result.pagination ?? {current_page: page, last_page: page});
        setUnavailable(false);
      }
    } catch (reason) {
      if (revision === listRevision.current && !signal?.aborted) {
        if (reason instanceof BackendError && reason.status === 404) {
          setUnavailable(true);
          setError('');
        } else {
          setError(tr('Daftar sesi upload belum dapat dimuat.', 'Unable to load upload sessions.'));
        }
      }
    } finally {
      if (revision === listRevision.current && !signal?.aborted) setListing(false);
    }
  }, [page, search, tr]);

  useEffect(() => {
    const controller = new AbortController();
    void Promise.resolve().then(() => reload(controller.signal));
    return () => controller.abort();
  }, [reload]);

  useEffect(() => {
    busyRef.current = busy;
  }, [busy]);

  useEffect(() => () => { abort.current?.abort(); selectionRevision.current++; }, []);

  const sessionId = session?.id;
  const sessionState = session?.state;
  const sessionOperation = session?.operation;
  const shouldPollSession = Boolean(
    sessionId && (!TERMINAL_UPLOAD_STATES.has(String(sessionState ?? '')) || Boolean(sessionOperation)),
  );

  useEffect(() => {
    if (!sessionId || !shouldPollSession) return;
    let cancelled = false;
    let inFlight = false;
    const revision = selectionRevision.current;
    const pollOnce = () => {
      if (cancelled || inFlight || document.hidden || busyRef.current) return;
      inFlight = true;
      void control(`/admin/model-uploads/${sessionId}`)
        .then(fresh => {
          if (!cancelled && revision === selectionRevision.current) {
            setSession(fresh);
            setError('');
            setSessions(prev => prev.map(item => (item.id === fresh.id ? fresh : item)));
          }
        })
        .catch(reason => {
          if (!cancelled && revision === selectionRevision.current) {
            setError(reason instanceof Error ? reason.message : String(reason));
          }
        })
        .finally(() => {
          inFlight = false;
        });
    };
    const timer = window.setInterval(pollOnce, 3000);
    const onVisible = () => { if (!document.hidden) pollOnce(); };
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      cancelled = true;
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [sessionId, shouldPollSession]);

  function selectSession(id?: number) {
    const revision = ++selectionRevision.current;
    setSelectedId(id);
    setSession(undefined);
    setSelecting(id !== undefined);
    setFile(undefined);
    setPhaseKey('');
    setError('');
    if (id === undefined) {
      setDisplayName('');
      setModelSlug('');
      setSlugTouched(false);
      setVersion('1.0.0');
      setDescription('');
      return;
    }
    void control(`/admin/model-uploads/${id}`).then(fresh => {
      if (revision === selectionRevision.current) {
        setSession(fresh);
        setDisplayName(fresh.manifest.name);
        setModelSlug(fresh.manifest.model_id);
        setSlugTouched(true);
        setVersion(fresh.manifest.version);
        setDescription(fresh.manifest.description);
      }
    }).catch(reason => {
      if (revision === selectionRevision.current) setError(reason.message);
    }).finally(() => {
      if (revision === selectionRevision.current) setSelecting(false);
    });
  }

  async function action(name: string) {
    if (!session) return;
    setBusy(true); setError('');
    try {
      const updated = await control(`/admin/model-uploads/${session.id}/${name}`, 'POST', {});
      setSession(updated);
      await reload();
      if (onChanged && ['publish', 'activate', 'deactivate', 'cancel'].includes(name)) {
        await onChanged();
      }
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : tr('Operasi gagal.', 'Operation failed.'));
    } finally {
      setBusy(false);
    }
  }

  async function upload(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!file) { setError(tr('Pilih file bobot (.h5 atau .keras) terlebih dahulu.', 'Select a weight file (.h5 or .keras) first.')); return; }
    const effectiveSlug = (slugTouched ? modelSlug : toModelSlug(displayName)).trim();
    if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(effectiveSlug)) {
      setError(tr('Nama/Kode Model harus menghasilkan huruf kecil & angka (contoh: ginet-tcd-v2).', 'Model ID must use lowercase letters, numbers, and hyphens (e.g. ginet-tcd-v2).'));
      return;
    }
    const controller = new AbortController(); abort.current = controller;
    setBusy(true); setTransferring(true); setError(''); setProgress(0); setPhaseKey('hash');
    try {
      let current = session;
      if (!current) {
        const digest = await hashModelFile(file, setProgress, controller.signal);
        const manifest: ModelManifest = {
          schema_version: 1,
          model_id: effectiveSlug,
          version: version.trim(),
          name: displayName.trim(),
          description: description.trim(),
          framework: 'tensorflow',
          adapter: 'ginet-tcd-v1',
          weight_file: /\.h5$/i.test(file.name) ? 'model.h5' : 'model.keras',
          sha256: digest,
          size_bytes: file.size,
          input: { width: 1024, height: 1024, dtype: 'uint16', time_scalar: 0.5 },
        };
        const identity = JSON.stringify(manifest);
        if (creation.current?.manifest !== identity) creation.current = { manifest: identity, key: randomUuid() };
        current = await control('/admin/model-uploads', 'POST', { ...manifest, creation_key: creation.current.key }, controller.signal);
        setSelectedId(current.id); setSession(current); await reload();
      }
      const completed = await transferModel(file, current, {
        control,
        signal: controller.signal,
        hashing: value => { setPhaseKey('verify'); setProgress(value); },
        progress: value => { setPhaseKey('upload'); setProgress(value); },
      });
      setSession(completed); setPhaseKey('done');
    } catch (reason) {
      setError(controller.signal.aborted
        ? tr('Upload dijeda. Anda dapat memilih ulang file yang sama kapan saja untuk melanjutkan.', 'Upload paused. Reselect the same file anytime to resume.')
        : reason instanceof Error ? reason.message : tr('Upload gagal.', 'Upload failed.'));
    } finally {
      setBusy(false); setTransferring(false); abort.current = null;
    }
  }

  const effectiveSlugPreview = slugTouched ? modelSlug : toModelSlug(displayName);
  const isLocked = Boolean(session || selecting || unavailable);

  return <section className="module-panel model-upload-panel" aria-labelledby="model-upload-title">
    <div className="model-upload-header">
      <h2 id="model-upload-title">{tr('Upload Model Baru ke Server GPU', 'Upload New Model to GPU Server')}</h2>
      <p className="module-note">{tr('Unggah file bobot model AI (.h5 / .keras) ke server GPU. Setelah lulus uji dan diaktifkan, model tampil di Daftar Model.', 'Upload AI model weight files (.h5 / .keras) to the GPU server. Once tested and activated, the model appears in Model List.')}</p>
    </div>

    <ol className="upload-steps-guide">
      <li><strong>{tr('1. Pilih File Bobot', '1. Select Weight File')}</strong><span>{tr('Format .h5 atau .keras', '.h5 or .keras format')}</span></li>
      <li><strong>{tr('2. Isi Nama & Versi', '2. Name & Version')}</strong><span>{tr('Kode ID dibuat otomatis', 'Slug generated automatically')}</span></li>
      <li><strong>{tr('3. Upload & Aktifkan', '3. Upload & Activate')}</strong><span>{tr('Validasi → Uji GPU → Daftar Model', 'Validate → GPU Test → Model List')}</span></li>
    </ol>

    {unavailable && (
      <p className="form-message form-message--error" role="alert">
        {tr('Layanan upload bobot otomatis belum aktif pada backend. Gunakan tab Daftar Model untuk mendaftarkan endpoint secara manual.', 'Automated weight upload is not enabled on this backend. Use Model List to register an endpoint manually.')}
      </p>
    )}

    <form className="module-form model-upload-form" onSubmit={upload}>
      {(!session || ['uploading', 'uploaded'].includes(session.state)) && (
        <label className="upload-file-box">
          <span>{session ? tr('1. Pilih ulang file bobot yang sama untuk melanjutkan upload', '1. Reselect the same weight file to resume upload') : tr('1. File Bobot Model (.h5 atau .keras)', '1. Model Weight File (.h5 or .keras)')}</span>
          <small className="field-hint">{tr('Mengikuti kapasitas penyimpanan server · Input standar CT 1024×1024 16-bit (GINet TC-D).', 'Limited by server storage capacity · Standard CT 1024×1024 16-bit input (GINet TC-D).')}</small>
          <input type="file" accept=".h5,.keras" disabled={busy || selecting || unavailable} onChange={event => {
            const picked = event.target.files?.[0];
            setFile(picked);
            if (picked && !displayName && !session) {
              const inferred = picked.name.replace(/\.(h5|keras)$/i, '').replace(/[_-]+/g, ' ').trim();
              setDisplayName(inferred);
            }
          }} />
          {file && <small className="field-selected">{tr('Dipilih', 'Selected')}: <strong>{file.name}</strong> ({bytes(file.size)})</small>}
        </label>
      )}

      <div className="form-grid-2">
        <label>
          <span>{tr('2. Nama Model', '2. Model Name')}</span>
          <input
            name="name"
            required
            maxLength={160}
            placeholder={tr('Contoh: Ginet TCD Revisi v2', 'Example: Ginet TCD Rev v2')}
            readOnly={isLocked}
            value={displayName}
            onChange={event => setDisplayName(event.target.value)}
          />
        </label>

        <label>
          <span>{tr('3. Nomor Versi', '3. Version Number')}</span>
          <input
            name="version"
            required
            placeholder="1.0.0"
            pattern="(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
            readOnly={isLocked}
            value={version}
            onChange={event => setVersion(event.target.value)}
          />
        </label>
      </div>

      <label>
        <span>{tr('4. Deskripsi / Catatan Model (Opsional)', '4. Description / Notes (Optional)')}</span>
        <textarea
          name="description"
          rows={2}
          maxLength={4000}
          placeholder={tr('Dataset pelatihan, akurasi, atau catatan model…', 'Training dataset, accuracy, or model notes…')}
          readOnly={isLocked}
          value={description}
          onChange={event => setDescription(event.target.value)}
        />
      </label>

      <details className="advanced-field-group">
        <summary>{tr('Opsi lanjutan · Kode ID Model', 'Advanced · Model ID')}: <code>{effectiveSlugPreview || tr('otomatis-dari-nama', 'auto-from-name')}</code></summary>
        <label>
          <span>{tr('Kode ID Model (Slug Teknis)', 'Model ID (Slug)')}</span>
          <input
            name="model_id"
            required
            pattern="[a-z0-9]+(-[a-z0-9]+)*"
            maxLength={80}
            placeholder="ginet-tcd-revisi-v2"
            readOnly={isLocked}
            value={effectiveSlugPreview}
            onChange={event => { setSlugTouched(true); setModelSlug(event.target.value); }}
          />
        </label>
      </details>

      {(!session || ['uploading', 'uploaded'].includes(session.state)) && (
        <div className="module-actions">
          <button className="button button--primary" disabled={busy || selecting || unavailable || !file}>
            {session ? tr('Verifikasi & Lanjutkan Upload', 'Verify & Resume Upload') : tr('Upload Model ke Server GPU', 'Upload Model to GPU Server')}
          </button>
          {transferring && (
            <button type="button" className="button button--secondary" onClick={() => abort.current?.abort()}>
              {tr('Jeda Upload', 'Pause Upload')}
            </button>
          )}
          {session && !transferring && (
            <button type="button" className="button button--secondary" disabled={busy} onClick={() => selectSession(undefined)}>
              {tr('+ Upload Model Lain', '+ Upload Another Model')}
            </button>
          )}
        </div>
      )}
    </form>

    {phase && (
      <div className="prediction-upload-progress" role="status">
        <span>{phase} · {progress}%</span>
        <progress max={100} value={progress} aria-label={phase} />
      </div>
    )}

    {session && (
      <div className="upload-session-box" role="status">
        <p><strong>{tr('Status sesi', 'Session status')}:</strong> {labels[session.state] ?? session.state}{session.operation ? ` · ${session.operation} ${tr('sedang berjalan', 'running')}` : ''} ({(session.offset / 1024 ** 2).toFixed(1)} MiB {tr('diterima', 'received')})</p>
        {session.last_error && <p className="detail-error-text">{tr('Kendala terakhir', 'Last error')}: {session.last_error}</p>}
        {!session.operation && (
          <div className="module-actions">
            {session.state === 'uploaded' && <button className="button button--primary" disabled={busy} onClick={() => void action('finalize')}>{tr('Validasi File', 'Validate File')}</button>}
            {session.state === 'ready_for_test' && <button className="button button--primary" disabled={busy} onClick={() => void action('test')}>{tr('Uji di GPU', 'Run GPU Test')}</button>}
            {session.state === 'ready_for_activate' && !session.published && <button className="button button--primary" disabled={busy} onClick={() => void action('publish')}>{tr('Simpan ke Daftar Model', 'Publish Inactive')}</button>}
            {session.state === 'ready_for_activate' && session.published && <button className="button button--primary" disabled={busy} onClick={() => void action('activate')}>{tr('Aktifkan untuk Peneliti', 'Activate Version')}</button>}
            {session.state === 'active' && <button className="button button--secondary" disabled={busy} onClick={() => void action('deactivate')}>{tr('Nonaktifkan Versi', 'Deactivate Version')}</button>}
            {!session.published && !['cancelled', 'failed'].includes(session.state) && <button className="button button--secondary" disabled={busy} onClick={() => void action('cancel')}>{tr('Batalkan Sesi', 'Cancel Session')}</button>}
          </div>
        )}
      </div>
    )}

    {error && <p className="form-message form-message--error" role="alert">{error}</p>}

    {!unavailable && (
      <details className="advanced-field-group" open={sessions.length > 0 && Boolean(session)}>
        <summary>{tr('Riwayat & Lanjutkan Sesi Upload', 'Upload Session History')} ({sessions.length})</summary>
        <div className="module-form" style={{ marginTop: 12 }}>
          <label>
            <span>{tr('Pilih sesi upload', 'Select upload session')}</span>
            <select disabled={busy} value={selectedId ?? ''} onChange={event => selectSession(event.target.value ? Number(event.target.value) : undefined)}>
              <option value="">{tr('— Buat upload model baru —', '— New model upload —')}</option>
              {[...sessions, ...(session && !sessions.some(item => item.id === session.id) ? [session] : [])].map(item => (
                <option value={item.id} key={item.id}>
                  {item.manifest.name} (v{item.manifest.version}) — {labels[item.state] ?? item.state}
                </option>
              ))}
            </select>
          </label>
          <div className="module-actions">
            <input maxLength={80} placeholder={tr('Cari nama/versi sesi...', 'Search session name/version...')} value={query} onChange={event => setQuery(event.target.value)} />
            <button type="button" className="button button--secondary" disabled={busy || listing} onClick={() => { setPage(1); setSearch(query); }}>{tr('Cari', 'Search')}</button>
            {pagination.last_page > 1 && <>
              <button type="button" className="button button--secondary" disabled={busy || listing || page <= 1} onClick={() => setPage(page - 1)}>{tr('Sebelumnya', 'Prev')}</button>
              <span>{tr('Hal.', 'Page')} {pagination.current_page}/{pagination.last_page}</span>
              <button type="button" className="button button--secondary" disabled={busy || listing || page >= pagination.last_page} onClick={() => setPage(page + 1)}>{tr('Berikutnya', 'Next')}</button>
            </>}
            <button type="button" className="button button--secondary" disabled={busy} onClick={async () => {
              try {
                await backend('/admin/model-uploads/sync', 'POST', {});
                await reload();
                if (onChanged) await onChanged();
              }
              catch (reason) { setError(reason instanceof Error ? reason.message : tr('Sinkronisasi gagal.', 'Sync failed.')); }
            }}>{tr('Sinkronkan Katalog GPU', 'Sync GPU Catalog')}</button>
          </div>
        </div>
      </details>
    )}
  </section>;
}
