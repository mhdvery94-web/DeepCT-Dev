<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\Model;
use App\Models\UserActivity;
use App\Services\ModelCatalogSync;
use App\Services\ModelHealthChecker;
use App\Services\WorkerRequest;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Request;
use Illuminate\Support\Str;
use Illuminate\Support\Facades\Validator;
use Illuminate\Validation\Rule;

class ModelController extends Controller
{
    public function __construct(
        private readonly ModelHealthChecker $healthChecker,
        private readonly ModelCatalogSync $catalogSync,
    ) {
    }

    /**
     * Display a listing of models
     */
    public function index(Request $request)
    {
        $perPage = max(1, min((int) $request->input('per_page', 15), 100));
        $status = $request->input('status');
        $search = trim((string) $request->input('search', ''));

        $query = Model::query();

        // Filter by status
        if ($status) {
            $query->where('status', $status);
        }

        // Filter by search term across model metadata
        if ($search !== '') {
            $query->where(function ($q) use ($search) {
                $q->where('name', 'like', "%{$search}%")
                    ->orWhere('slug', 'like', "%{$search}%")
                    ->orWhere('version', 'like', "%{$search}%")
                    ->orWhere('description', 'like', "%{$search}%")
                    ->orWhere('endpoint_url', 'like', "%{$search}%")
                    ->orWhere('managed_model_id', 'like', "%{$search}%");
            });
        }

        $models = $query->orderBy('created_at', 'desc')->paginate($perPage);

        return response()->json([
            'success' => true,
            'data' => $models->items(),
            'pagination' => [
                'total' => $models->total(),
                'per_page' => $models->perPage(),
                'current_page' => $models->currentPage(),
                'last_page' => $models->lastPage(),
                'from' => $models->firstItem(),
                'to' => $models->lastItem(),
            ],
        ]);
    }

    /**
     * Store a newly created model
     */
    public function store(Request $request)
    {
        $validator = Validator::make($request->all(), [
            'name' => 'required|string|max:255',
            'version' => 'required|string|max:50',
            // Older inference clients send this field; it is no longer stored.
            'kind' => 'sometimes|in:inference',
            'task' => ['sometimes', Rule::in(Model::TASKS)],
            'endpoint_url' => 'required|url|max:500',
            'description' => 'nullable|string',
            'file_path' => 'nullable|string|max:255',
            // Sent to the worker as `Authorization: Bearer`. Write-only: it
            // goes in here and is never returned by any endpoint.
            'auth_token' => config('services.ai_model_server.credentials') === null ? 'nullable|string|max:500' : 'prohibited',
            'verify_tls' => 'nullable|boolean',
        ]);

        if ($validator->fails()) {
            return response()->json([
                'success' => false,
                'errors' => $validator->errors(),
            ], 422);
        }

        app(\App\Services\ManagedEndpointGuard::class)->assertManualTarget($request->endpoint_url);
        $model = Model::create([
            'name' => $request->name,
            'slug' => $this->uniqueSlug($request->name),
            'version' => $request->version,
            'task' => $request->input('task', Model::TASK_FRAMES),
            ...$this->endpointFields($request->endpoint_url),
            'endpoint_url' => $request->endpoint_url,
            'auth_token' => $request->input('auth_token') ?: null,
            // Defaults false to match every worker registered before this
            // existed; the admin form offers it checked when creating, so a
            // new endpoint gets the secure answer without an old one changing
            // behaviour underneath it.
            'verify_tls' => $request->boolean('verify_tls'),
            'description' => $request->description,
            // Models are deployed remotely (Kaggle/Colab) and reached via
            // endpoint_url, so there is no local weights file to reference.
            'file_path' => $request->input('file_path'),
            'model_file' => $request->filled('file_path')
                ? basename($request->input('file_path'))
                : null,
            'is_active' => true,
            'status' => 'offline',
            'current_jobs_count' => 0,
            'total_predictions' => 0,
            'deployed_at' => now(),
        ]);

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'model_id' => $model->id,
            'activity_type' => 'create_model',
            'description' => "Menambahkan model baru: {$model->name} {$model->version}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'model_id' => $model->id,
                'endpoint_url' => $model->endpoint_url,
            ],
        ]);

        // Auto health check
        $this->performHealthCheck($model);

        return response()->json([
            'success' => true,
            'message' => 'Model berhasil ditambahkan',
            'data' => $model->fresh(),
        ], 201);
    }

    /** Import every inference model exposed by one FastAPI server. */
    public function sync(Request $request)
    {
        $validator = Validator::make($request->all(), [
            'base_url' => 'nullable|url|max:500',
            'auth_token' => config('services.ai_model_server.credentials') === null ? 'nullable|string|max:500' : 'prohibited',
            'verify_tls' => 'nullable|boolean',
        ]);

        if ($validator->fails()) {
            return response()->json([
                'success' => false,
                'errors' => $validator->errors(),
            ], 422);
        }

        $baseUrl = $request->input(
            'base_url',
            config('services.ai_model_server.base_url')
        );

        if (! filled($baseUrl)) {
            return response()->json([
                'success' => false,
                'message' => 'AI model server base URL is not configured.',
            ], 422);
        }

        app(\App\Services\ManagedEndpointGuard::class)->assertManualTarget($baseUrl, true);
        try {
            $result = $this->catalogSync->sync(
                $baseUrl,
                $request->input('auth_token'),
                $request->has('verify_tls')
                    ? $request->boolean('verify_tls')
                    : true
            );
        } catch (\Throwable $e) {
            return response()->json([
                'success' => false,
                'message' => 'Model synchronization failed.',
                'error' => $e->getMessage(),
            ], 502);
        }

        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'update_model',
            'description' => "Menyinkronkan model dari server AI: {$baseUrl}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'base_url' => $baseUrl,
                'created' => $result['created'],
                'updated' => $result['updated'],
                'missing' => $result['missing'],
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Models synchronized successfully.',
            'data' => $result,
        ]);
    }

    /**
     * Display the specified model
     */
    public function show($id)
    {
        $model = Model::findOrFail($id);

        return response()->json([
            'success' => true,
            'data' => $model,
        ]);
    }

    /**
     * Update the specified model
     */
    public function update(Request $request, $id)
    {
        $model = Model::findOrFail($id);

        $validator = Validator::make($request->all(), [
            'name' => 'sometimes|required|string|max:255',
            'version' => 'sometimes|required|string|max:50',
            'task' => ['sometimes', Rule::in(Model::TASKS)],
            'endpoint_url' => 'sometimes|required|url|max:500',
            'description' => 'nullable|string',
            // Omitted leaves the stored secret alone; an empty string clears
            // it. Those are different intentions and a form that cannot tell
            // them apart would wipe the credential every time somebody fixed
            // a typo in the description.
            'auth_token' => config('services.ai_model_server.credentials') === null ? 'sometimes|nullable|string|max:500' : 'prohibited',
            'verify_tls' => 'sometimes|boolean',
        ]);

        if ($validator->fails()) {
            return response()->json([
                'success' => false,
                'errors' => $validator->errors(),
            ], 422);
        }

        abort_if($model->managed_model_id && array_diff(array_keys($request->all()), ['name', 'description']), 422, 'Managed identity is immutable; only display metadata may be edited.');
        if ($request->has('endpoint_url')) {
            app(\App\Services\ManagedEndpointGuard::class)->assertManualTarget($request->endpoint_url);
        }

        // Files already uploaded were checked against the current task.
        if ($request->has('task') && $request->task !== $model->task) {
            abort_if(
                $model->analysisRecords()->whereIn('status', ['uploaded', 'pending', 'processing'])->exists(),
                409,
                'This model has uploads waiting or running. Finish or delete them before changing its task.'
            );
            $model->update(['task' => $request->task]);
        }

        $oldData = $model->only(['name', 'version', 'endpoint_url']);
        $model->update($request->only(['name', 'version', 'description']));

        if ($request->has('endpoint_url')) {
            $model->update([
                ...$this->endpointFields($request->endpoint_url),
                'endpoint_url' => $request->endpoint_url,
            ]);
        }

        // Handled apart from the mass update so "not sent" and "sent empty"
        // stay distinguishable. `only()` would collapse both to absent.
        if ($request->has('auth_token')) {
            $model->update(['auth_token' => $request->input('auth_token') ?: null]);
        }

        if ($request->has('verify_tls')) {
            $model->update(['verify_tls' => $request->boolean('verify_tls')]);
        }

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'model_id' => $model->id,
            'activity_type' => 'update_model',
            'description' => "Mengupdate model: {$model->name}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'model_id' => $model->id,
                'old_data' => $oldData,
                'new_data' => $model->only(['name', 'version', 'endpoint_url']),
            ],
        ]);

        // If endpoint changed, check health
        if ($request->has('endpoint_url') && $oldData['endpoint_url'] !== $model->endpoint_url) {
            $this->performHealthCheck($model);
        }

        return response()->json([
            'success' => true,
            'message' => 'Model berhasil diupdate',
            'data' => $model->fresh(),
        ]);
    }

    /**
     * Remove the specified model
     */
    public function destroy(Request $request, $id)
    {
        $model = Model::findOrFail($id);

        abort_if($model->managed_model_id, 409, 'Managed versions are retained for provenance and rollback.');

        // Check if model has active jobs
        if ($model->current_jobs_count > 0) {
            return response()->json([
                'success' => false,
                'message' => 'Tidak dapat menghapus model yang sedang memproses job',
            ], 403);
        }

        $modelName = $model->name;
        app(\App\Services\ModelAdmission::class)->delete($model);

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'activity_type' => 'delete_model',
            'description' => "Menghapus model: {$modelName}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'deleted_model_id' => $id,
                'model_name' => $modelName,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Model berhasil dihapus',
        ]);
    }

    /**
     * Toggle model active status
     */
    public function toggleStatus(Request $request, $id)
    {
        $model = Model::findOrFail($id);

        abort_if($model->managed_model_id, 409, 'Use managed activation controls.');

        // Check if has active jobs
        if ($model->is_active && $model->current_jobs_count > 0) {
            return response()->json([
                'success' => false,
                'message' => 'Tidak dapat menonaktifkan model yang sedang memproses job',
            ], 403);
        }

        $model = app(\App\Services\ModelAdmission::class)->toggle($model);

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'model_id' => $model->id,
            'activity_type' => 'toggle_model_status',
            'description' => "Mengubah status model {$model->name} menjadi " . ($model->is_active ? 'aktif' : 'nonaktif'),
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'model_id' => $model->id,
                'new_status' => $model->is_active,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Status model berhasil diupdate',
            'data' => [
                'id' => $model->id,
                'is_active' => $model->is_active,
            ],
        ]);
    }

    /**
     * Check model health (manual)
     */
    public function healthCheck(Request $request, $id)
    {
        $model = Model::findOrFail($id);

        $result = $this->performHealthCheck($model);

        // Log activity
        UserActivity::create([
            'user_id' => auth()->id(),
            'model_id' => $model->id,
            'activity_type' => 'health_check',
            'description' => "Melakukan health check pada model: {$model->name}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => [
                'model_id' => $model->id,
                'status' => $result['status'],
                'response_time_ms' => $result['response_time_ms'] ?? null,
            ],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Health check selesai',
            'data' => [
                'model_id' => $model->id,
                'status' => $result['status'],
                'response_time_ms' => $result['response_time_ms'] ?? null,
                'checked_at' => $model->fresh()->last_health_check,
                'error' => $result['error'] ?? null,
            ],
        ]);
    }

    /**
     * Test prediction with sample data
     */
    public function testPrediction(Request $request, $id)
    {
        $model = Model::findOrFail($id);

        if (!$model->is_active) {
            return response()->json([
                'success' => false,
                'message' => 'Model tidak aktif',
            ], 403);
        }

        if (!in_array($model->status, ['online', 'trouble'], true)) {
            return response()->json([
                'success' => false,
                'message' => "Model sedang {$model->status}, tidak dapat melakukan test prediksi",
            ], 503);
        }

        try {
            $startTime = microtime(true);

            // The worker exposes `POST /predict` as multipart/form-data with
            // two 16-bit TIFF frames plus the interpolation position. Sending
            // JSON here returns 422, so we upload two small generated frames —
            // or, for a sinogram model, one sinogram with rows to fill.
            $sinogram = $model->task === Model::TASK_SINOGRAM;
            $sampleTif = $sinogram ? $this->makeSampleSinogram() : $this->makeSampleTif();

            $worker = app(WorkerRequest::class);
            $response = $worker->sendWithFallback(
                (string) $model->predictionUrl(),
                fn (string $url) => $sinogram
                    ? $worker
                        ->for($model, 120)
                        ->attach('file', $sampleTif, 'test_sinogram.tif', ['Content-Type' => 'image/tiff'])
                        ->post($url)
                    : $worker
                        ->for($model, 120)
                        ->attach('file_t0', $sampleTif, 'test_t0.tif', ['Content-Type' => 'image/tiff'])
                        ->attach('file_t2', $sampleTif, 'test_t2.tif', ['Content-Type' => 'image/tiff'])
                        ->post($url, [
                            'time_scalar' => '0.5',
                        ])
            );

            $responseTime = round((microtime(true) - $startTime) * 1000, 2);

            if ($response->failed()) {
                throw new \Exception($this->predictionHttpError(
                    $response->status(),
                    $response->body(),
                    $model
                ));
            }

            // A successful run streams back a TIFF; a handled failure returns
            // JSON shaped as {"error": "..."} with HTTP 200.
            $contentType = strtolower((string) $response->header('Content-Type'));
            $isImage = str_contains($contentType, 'image/tiff');

            if (! $isImage) {
                $payload = $response->json();

                if (is_array($payload) && isset($payload['error'])) {
                    throw new \Exception('Worker error: ' . $payload['error']);
                }

                throw new \Exception(
                    'Unexpected response type "' . $contentType . '": ' . $this->summarise($response->body())
                );
            }

            $bytes = strlen($response->body());

            // Log activity
            UserActivity::create([
                'user_id' => auth()->id(),
                'model_id' => $model->id,
                'activity_type' => 'test_prediction',
                'description' => "Melakukan test prediksi pada model: {$model->name}",
                'ip_address' => $request->ip(),
                'user_agent' => $request->userAgent(),
                'metadata' => [
                    'model_id' => $model->id,
                    'response_time_ms' => $responseTime,
                    'result_bytes' => $bytes,
                    'success' => true,
                ],
            ]);

            return response()->json([
                'success' => true,
                'message' => 'Test prediksi berhasil',
                'data' => [
                    'response_time_ms' => $responseTime,
                    'model_response' => [
                        'content_type' => $contentType,
                        'result_bytes' => $bytes,
                    ],
                ],
            ]);

        } catch (\Throwable $e) {
            $error = $e instanceof ConnectionException
                ? $this->connectionError($e)
                : $e->getMessage();

            // Log activity
            UserActivity::create([
                'user_id' => auth()->id(),
                'model_id' => $model->id,
                'activity_type' => 'test_prediction',
                'description' => "Test prediksi gagal pada model: {$model->name}",
                'ip_address' => $request->ip(),
                'user_agent' => $request->userAgent(),
                'metadata' => [
                    'model_id' => $model->id,
                    'success' => false,
                    'error' => $error,
                ],
            ]);

            return response()->json([
                'success' => false,
                'message' => 'Test prediksi gagal',
                'error' => $error,
            ], $e instanceof ConnectionException
                ? (str_contains(strtolower($e->getMessage()), 'timed out') ? 504 : 503)
                : 500);
        }
    }

    /**
     * Perform health check on a model.
     *
     * Delegates to {@see ModelHealthChecker} so the scheduled command and this
     * controller cannot drift apart.
     *
     * @internal
     */
    private function performHealthCheck(Model $model)
    {
        return $this->healthChecker->check($model);
    }

    /**
     * Build a minimal uncompressed 16-bit grayscale TIFF in memory.
     *
     * The worker resizes whatever it receives to 1024x1024, so a tiny frame is
     * enough to exercise the full request path without shipping a fixture file.
     *
     * @internal
     */
    private function makeSampleTif(int $size = 8): string
    {
        $pixels = '';
        for ($y = 0; $y < $size; $y++) {
            for ($x = 0; $x < $size; $x++) {
                // Simple gradient so the frame is not uniformly black.
                $pixels .= pack('v', (int) (($x + $y) / (2 * max($size - 1, 1)) * 65535));
            }
        }

        return $this->wrapTif($pixels, $size, $size);
    }

    /**
     * One object circling the axis, with two projection rows blanked out.
     *
     * Small enough to answer quickly, and shaped like the real thing: the
     * worker refuses a sinogram with nothing missing.
     */
    private function makeSampleSinogram(int $width = 64, int $height = 48): string
    {
        $pixels = '';
        for ($y = 0; $y < $height; $y++) {
            $centre = $width / 2 + $width / 6 * cos(2 * M_PI * $y / $height);
            for ($x = 0; $x < $width; $x++) {
                $value = $y === 20 || $y === 21
                    ? 50000
                    : 50000 - 30000 * exp(-(($x - $centre) ** 2) / 80);
                $pixels .= pack('v', (int) round($value));
            }
        }

        return $this->wrapTif($pixels, $width, $height);
    }

    private function wrapTif(string $pixels, int $width, int $height): string
    {
        $entryCount = 8;
        $headerSize = 8;
        $pixelOffset = $headerSize;
        $ifdOffset = $pixelOffset + strlen($pixels);

        // Little-endian TIFF header pointing at the IFD placed after the data.
        $tif = "II" . pack('v', 42) . pack('V', $ifdOffset);
        $tif .= $pixels;

        // Each IFD entry: tag, type (3=SHORT, 4=LONG), count, value.
        $ifd = pack('v', $entryCount);
        $ifd .= pack('vvVV', 256, 3, 1, $width);        // ImageWidth
        $ifd .= pack('vvVV', 257, 3, 1, $height);       // ImageLength
        $ifd .= pack('vvVV', 258, 3, 1, 16);            // BitsPerSample
        $ifd .= pack('vvVV', 259, 3, 1, 1);             // Compression = none
        $ifd .= pack('vvVV', 262, 3, 1, 1);             // BlackIsZero
        $ifd .= pack('vvVV', 273, 4, 1, $pixelOffset);  // StripOffsets
        $ifd .= pack('vvVV', 277, 3, 1, 1);             // SamplesPerPixel
        $ifd .= pack('vvVV', 279, 4, 1, strlen($pixels)); // StripByteCounts
        $ifd .= pack('V', 0);                           // No further IFD

        return $tif . $ifd;
    }

    /** Trim a worker response body for safe inclusion in an error message. */
    private function summarise(string $body): string
    {
        $body = trim(preg_replace('/\s+/', ' ', $body) ?? '');

        return strlen($body) > 200 ? substr($body, 0, 200) . '...' : $body;
    }

    /** @return array{base_url:?string,endpoint:?string,full_endpoint_url:string} */
    private function endpointFields(string $url): array
    {
        $parts = parse_url($url);
        $baseUrl = null;
        $endpoint = null;

        if (is_array($parts) && ! empty($parts['host'])) {
            $scheme = $parts['scheme'] ?? 'https';
            $port = isset($parts['port']) ? ':' . $parts['port'] : '';
            $baseUrl = "{$scheme}://{$parts['host']}{$port}";
            $endpoint = $parts['path'] ?? '/';
            if (isset($parts['query'])) {
                $endpoint .= '?' . $parts['query'];
            }
        }

        return [
            'base_url' => $baseUrl,
            'endpoint' => $endpoint,
            'full_endpoint_url' => $url,
        ];
    }

    private function uniqueSlug(string $name): string
    {
        $base = Str::slug($name) ?: 'model';
        $slug = $base;
        $suffix = 2;

        while (Model::where('slug', $slug)->exists()) {
            $slug = "{$base}-{$suffix}";
            $suffix++;
        }

        return $slug;
    }

    private function predictionHttpError(int $status, string $body, Model $model): string
    {
        $detail = $this->summarise($body);

        return match ($status) {
            404 => "Model {$model->slug} was not found on the AI server.",
            422 => "The AI server rejected the prediction inputs: {$detail}",
            500 => "The AI server could not load the model or complete inference: {$detail}",
            default => "AI server returned HTTP {$status}: {$detail}",
        };
    }

    private function connectionError(ConnectionException $e): string
    {
        $message = strtolower($e->getMessage());

        return str_contains($message, 'timed out') || str_contains($message, 'curl error 28')
            ? 'AI server timed out while running the test prediction.'
            : 'AI server is offline or its tunnel cannot be reached.';
    }
}
