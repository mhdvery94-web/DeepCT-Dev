<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\Model;
use App\Models\ModelUpload;
use App\Services\ModelUploads;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Str;

class ModelUploadController extends Controller
{
    private const SHOW_CACHE_TTL_SECONDS = 3;

    public function __construct(private readonly ModelUploads $uploads) {}

    public function index(Request $request)
    {
        $input = $request->validate(['page' => 'sometimes|integer|min:1', 'search' => 'sometimes|nullable|string|max:80']);
        $query = ModelUpload::where('user_id', $request->user()->id);
        if (($input['search'] ?? '') !== '') {
            $term = str_replace(['!', '%', '_'], ['!!', '!%', '!_'], $input['search']);
            $query->where(function ($q) use ($term) {
                $q->whereRaw("JSON_UNQUOTE(JSON_EXTRACT(manifest, '$.model_id')) LIKE ? ESCAPE '!'", ['%'.$term.'%'])
                    ->orWhereRaw("JSON_UNQUOTE(JSON_EXTRACT(manifest, '$.version')) LIKE ? ESCAPE '!'", ['%'.$term.'%']);
            });
        }
        $page = $query->latest('id')->paginate(50);

        return response()->json(['success' => true, 'data' => $page->items(), 'pagination' => [
            'current_page' => $page->currentPage(), 'last_page' => $page->lastPage(), 'total' => $page->total(), 'per_page' => 50,
        ]]);
    }

    public function store(Request $request)
    {
        $fields = ['creation_key', 'schema_version', 'model_id', 'version', 'name', 'description', 'framework', 'adapter', 'weight_file', 'sha256', 'size_bytes', 'input'];
        abort_if(array_diff(array_keys($request->all()), $fields), 422, 'Unknown manifest fields.');
        $manifest = $request->validate([
            'creation_key' => 'sometimes|uuid',
            'schema_version' => 'required|integer|in:1', 'model_id' => ['required', 'string', 'max:80', 'regex:/^[a-z0-9]+(?:-[a-z0-9]+)*$/D'],
            'version' => ['required', 'string', 'max:40', 'regex:/^(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)$/D'],
            'name' => 'required|string|max:160', 'description' => 'nullable|string|max:4000', 'framework' => 'required|in:tensorflow',
            'adapter' => 'required|in:ginet-tcd-v1', 'weight_file' => 'required|in:model.h5,model.keras',
            'sha256' => ['required', 'regex:/^[0-9a-f]{64}$/D'], 'size_bytes' => 'required|integer|min:1',
            'input' => 'required|array:width,height,dtype,time_scalar', 'input.width' => 'required|integer|in:1024',
            'input.height' => 'required|integer|in:1024', 'input.dtype' => 'required|in:uint16', 'input.time_scalar' => 'required|numeric|in:0.5',
        ]);
        $key = $manifest['creation_key'] ?? (string) Str::uuid();
        unset($manifest['creation_key']);
        $manifest['description'] ??= '';
        $upload = $this->uploads->creationIntent($request->user(), $key, $manifest);
        $data = $this->uploads->completeCreation($upload);

        return response()->json(['success' => true, 'data' => $this->uploads->present($upload, $data)], 201);
    }

    public function show(Request $request, int $id)
    {
        $upload = $this->owned($request, $id);
        $cacheKey = "model_upload:show:{$upload->id}";

        if (!$request->boolean('force')) {
            $cached = Cache::get($cacheKey);
            if (is_array($cached)) {
                return response()->json(['success' => true, 'data' => $cached]);
            }
        }

        $data = $upload->tuf_id
            ? $this->uploads->request('GET', '/management/uploads/'.$upload->tuf_id)
            : $this->uploads->completeCreation($upload);
        $safe = $this->uploads->present($upload, $data);
        if ($data['published'] ?? false) {
            $model = Model::where('managed_model_id', $upload->manifest['model_id'])
                ->where('version', $upload->manifest['version'])->first();
            if (! $model || $model->availability_transition) {
                $this->uploads->synchronize();
            }
        }

        $ttl = in_array($safe['state'] ?? '', ['active', 'failed', 'cancelled', 'expired'], true)
            ? 30
            : self::SHOW_CACHE_TTL_SECONDS;
        Cache::put($cacheKey, $safe, $ttl);

        return response()->json(['success' => true, 'data' => $safe]);
    }

    public function action(Request $request, int $id, string $action)
    {
        abort_unless(in_array($action, ['renew', 'finalize', 'cancel', 'test', 'publish', 'activate', 'deactivate']), 404);
        $upload = $this->owned($request, $id);
        Cache::forget("model_upload:show:{$upload->id}");

        return response()->json(['success' => true, 'data' => $this->uploads->action($upload, $action)]);
    }

    public function bytes(Request $request, int $id)
    {
        $token = $request->bearerToken();
        abort_unless(is_string($token) && strlen($token) === 64, 401);
        $grant = Cache::get('model_upload:grant:'.hash('sha256', $token));
        abort_unless($grant && (int) $grant['id'] === $id, 403);
        $owner = \App\Models\User::find($grant['owner']);
        abort_unless($owner && $owner->role === 'admin' && $owner->is_active && ! $owner->must_change_password, 403);
        abort_unless($grant['session'] && $owner->tokens()->whereKey($grant['session'])
            ->where(fn ($q) => $q->whereNull('expires_at')->orWhere('expires_at', '>', now()))->exists(), 403);
        $upload = ModelUpload::where('user_id', $owner->id)->findOrFail($id);
        $offset = filter_var($request->header('Upload-Offset'), FILTER_VALIDATE_INT);
        abort_unless($offset !== false && $offset >= 0, 422);
        abort_unless($request->header('Content-Type') === 'application/octet-stream', 415);
        $bytes = stream_get_contents($request->getContent(true), 4194305);
        abort_if($bytes === false || $bytes === '', 422);
        abort_if(strlen($bytes) > 4194304 || $offset + strlen($bytes) > $upload->manifest['size_bytes'], 413);
        $config = $this->uploads->configuration();
        $response = \Illuminate\Support\Facades\Http::withToken(decrypt($grant['token']))
            ->withoutRedirecting()->timeout(60)->withHeaders(['Upload-Offset' => (string) $offset])
            ->withBody($bytes, 'application/octet-stream')
            ->put(rtrim($config['internal_url'], '/').'/uploads/'.$upload->tuf_id);
        abort_unless($response->successful(), $response->clientError() ? $response->status() : 502);
        abort_unless($response->json('offset') === $offset + strlen($bytes), 502);
        Cache::forget("model_upload:show:{$id}");
        return response()->json(['offset' => $response->json('offset')]);
    }

    public function sync()
    {
        return response()->json(['success' => true, 'data' => $this->uploads->synchronize()]);
    }

    private function owned(Request $request, int $id): ModelUpload
    {
        return ModelUpload::where('user_id', $request->user()->id)->findOrFail($id);
    }
}
