<?php

namespace App\Services;

use App\Models\Model;
use App\Models\ModelUpload;
use App\Models\User;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;

/** Only configured worker identities and credentials enter this control plane. */
class ModelUploads
{
    public function configuration(): array
    {
        $config = config('model_uploads');
        foreach (['internal_url', 'management_token', 'inference_token'] as $key) {
            abort_unless(is_string($config[$key]) && $config[$key] !== '', 503, 'Model upload service is not configured.');
        }
        foreach (['internal_url', 'public_url'] as $key) {
            if ($key === 'public_url' && empty($config[$key])) {
                continue;
            }
            $parts = parse_url($config[$key]);
            abort_unless($parts && isset($parts['host']) && ! isset($parts['user']) && ! isset($parts['pass'])
                && ! isset($parts['query']) && ! isset($parts['fragment'])
                && in_array($parts['scheme'] ?? '', $key === 'public_url' ? ['https'] : ['http', 'https']), 503, 'Invalid worker configuration.');
            abort_if($key === 'internal_url' && ! empty($parts['path']) && $parts['path'] !== '/', 503, 'Internal worker URL must be root-only.');
        }
        abort_if(hash_equals($config['management_token'], $config['inference_token']), 503, 'Worker credentials must differ.');

        return $config;
    }

    public function request(string $method, string $path, array $body = [], array $headers = []): array
    {
        $config = $this->configuration();
        try {
            $response = Http::withToken($config['management_token'])->withHeaders($headers)->acceptJson()->timeout(15)
                ->withOptions(['allow_redirects' => false])->send($method, rtrim($config['internal_url'], '/').$path, $body ? ['json' => $body] : []);
        } catch (ConnectionException $e) {
            abort(503, 'Model upload worker unavailable; reconcile status before retrying.');
        }
        abort_unless($response->successful(), in_array($response->status(), [401, 404, 409, 413, 422, 503, 507]) ? $response->status() : 502,
            'Model upload operation rejected; reconcile session status.');
        $data = $response->json();
        abort_unless(is_array($data) && Str::isUuid($data['id'] ?? ''), 502, 'Invalid worker response.');

        return $data;
    }

    public function creationIntent(User $owner, string $key, array $manifest): ModelUpload
    {
        // Serialize with account deletion and competing requests for this owner.
        return DB::transaction(function () use ($owner, $key, $manifest) {
            User::whereKey($owner->id)->lockForUpdate()->firstOrFail();
            $upload = ModelUpload::where('user_id', $owner->id)->where('creation_key', $key)->first();
            if ($upload) {
                abort_unless($upload->manifest == $manifest, 409, 'Creation key belongs to a different manifest.');

                return $upload;
            }

            return ModelUpload::create(['user_id' => $owner->id, 'creation_key' => $key,
                'intent_id' => (string) Str::uuid(), 'manifest' => $manifest, 'state' => 'creating']);
        });
    }

    public function completeCreation(ModelUpload $upload): array
    {
        if ($upload->tuf_id) {
            return $this->request('GET', '/management/uploads/'.$upload->tuf_id);
        }
        $data = $this->request('POST', '/management/uploads', $upload->manifest, ['Idempotency-Key' => $upload->intent_id]);
        abort_unless(($data['manifest'] ?? null) == $upload->manifest, 502, 'Worker session manifest mismatch.');
        DB::transaction(function () use ($upload, $data) {
            $fresh = ModelUpload::whereKey($upload->id)->lockForUpdate()->firstOrFail();
            abort_if($fresh->tuf_id && $fresh->tuf_id !== $data['id'], 502, 'Worker session identity mismatch.');
            $fresh->update(['tuf_id' => $data['id'], 'state' => $data['state']]);
        });
        $upload->refresh();

        return $data;
    }

    public function present(ModelUpload $upload, array $data): array
    {
        abort_unless(($data['id'] ?? null) === $upload->tuf_id && ($data['manifest'] ?? null) == $upload->manifest, 502, 'Worker session identity mismatch.');
        $upload->update(['state' => $data['state']]);
        $safe = array_intersect_key($data, array_flip(['manifest', 'offset', 'state', 'published', 'compatibility', 'expires_at', 'operation', 'last_error']));

        if (filled($data['token'] ?? null)) {
            $grant = Str::random(64);
            $ttl = min(900, (int) ($data['expires_at'] ?? 0) - time());
            abort_if($ttl <= 0, 409, 'Renew the upload session.');
            Cache::put('model_upload:grant:'.hash('sha256', $grant), [
                'id' => $upload->id, 'owner' => $upload->user_id,
                'token' => encrypt($data['token']),
                'session' => request()->user()?->currentAccessToken()?->getKey(),
            ], $ttl);
            $safe['token'] = $grant;
        }
        return $safe + ['id' => $upload->id, 'upload_url' => rtrim(config('app.url'), '/')
            .route('api.model-upload-bytes', ['id' => $upload->id], false)];
    }

    public function synchronize(): array
    {
        $config = $this->configuration();

        return app(ModelCatalogSync::class)->sync($config['internal_url'], $config['inference_token'], true, true);
    }

    public function action(ModelUpload $upload, string $action): array
    {
        abort_unless($upload->tuf_id, 409, 'Recover creation by selecting this session first.');
        $body = [];
        if (in_array($action, ['activate', 'deactivate'])) {
            $body = DB::transaction(function () use ($upload, $action) {
                $model = Model::where('managed_model_id', $upload->manifest['model_id'])
                    ->where('version', $upload->manifest['version'])->lockForUpdate()->firstOrFail();
                $transition = $model->availability_transition;
                abort_if($transition && $transition['target_active'] !== ($action === 'activate'), 409, 'A conflicting availability target is reconciling.');
                app(ModelAdmission::class)->assertIdle($model);
                app(ManagedEndpointGuard::class)->assertNoAliases($model);
                $this->configuration();
                // Commit before the remote call. A lost response cannot roll
                // this admission barrier back while a delayed mutation runs.
                if (! $transition || ! isset($transition['revision'])) {
                    $fresh = ModelUpload::whereKey($upload->id)->lockForUpdate()->firstOrFail();
                    $fresh->increment('availability_revision');
                    $transition = ['id' => $transition['id'] ?? (string) Str::uuid(), 'target_active' => $action === 'activate',
                        'revision' => $fresh->availability_revision];
                    $model->update(['is_active' => false, 'availability_transition' => $transition]);
                }

                return ['revision' => $transition['revision']];
            });
        }
        $data = $this->request('POST', '/management/uploads/'.$upload->tuf_id.'/'.$action, $body);
        $safe = $this->present($upload, $data);
        if (in_array($action, ['publish', 'activate', 'deactivate'])) {
            $this->synchronize();
        }

        return $safe;
    }
}
