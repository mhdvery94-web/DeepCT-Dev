<?php

namespace App\Services;

use App\Models\Model;
use App\Services\Notifier;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\Pool;
use Illuminate\Http\Client\Response;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Http;

/**
 * Determines whether a remotely deployed inference model is reachable.
 *
 * Models run as FastAPI apps on a remote GPU. Legacy workers expose one
 * `POST /predict`; multi-model workers expose `GET /models` and one
 * `POST /predict/{model_name}` per catalogue row.
 *
 * We therefore probe with a cheap GET instead of posting a fake body:
 *
 *  - Posting `{"health_check": true}` made FastAPI reply **422 Unprocessable
 *    Entity** (missing required fields). The old code treated any non-2xx as
 *    "offline", so a perfectly healthy server was permanently reported offline.
 *  - A 422/405 response actually *proves* the app is alive: only a running
 *    FastAPI instance can validate a request and reject it.
 *
 * The probe targets the worker root or catalogue rather than `/predict`, so
 * we never risk triggering a real GPU inference.
 */
class ModelHealthChecker
{
    /** Requests slower than this are reported as `trouble`. */
    public const SLOW_THRESHOLD_MS = 5000;

    /**
     * Hard timeout for the probe.
     *
     * Must stay under the ten-second schedule interval, or a probe against a
     * dead tunnel would still be running when the next one is due. Eight
     * seconds costs nothing in accuracy: anything past [SLOW_THRESHOLD_MS] is
     * already reported as `trouble`, so the extra seconds only ever confirmed
     * a verdict that had been reached at five.
     */
    public const TIMEOUT_SECONDS = 8;

    /**
     * Why a model is not usable, in a form the client can branch on.
     *
     * Kept separate from the message in `health_check_error`: the message is
     * written for whoever restarts the worker, and naming an ngrok error code
     * to a researcher tells them nothing they can act on.
     */
    public const REASON_NO_ENDPOINT = 'no_endpoint';
    public const REASON_TUNNEL_DOWN = 'tunnel_down';
    public const REASON_UNREACHABLE = 'unreachable';
    public const REASON_SLOW = 'slow';
    public const REASON_MODEL_MISSING = 'model_missing';

    /**
     * Probe the model endpoint and persist the resulting status.
     *
     * @return array{status:string, response_time_ms?:float, error?:string}
     */
    public function check(Model $model): array
    {
        if (empty($model->predictionUrl())) {
            return $this->persist(
                $model, 'offline', null, 'Endpoint URL is not set',
                self::REASON_NO_ENDPOINT
            );
        }

        // A model that is actively running a job is busy on the GPU. The
        // worker is single-threaded, so a GET probe that arrives while
        // inference is running gets no response and is reported as a failure
        // — and a "model offline" notification fires for something that is
        // plainly working. Skip the probe entirely while a job is in
        // progress; the status stays what it was, which was "online" (the
        // gate that allowed the job to start).
        if ($model->current_jobs_count > 0) {
            return [
                'status' => $model->status,
                'skipped' => true,
            ];
        }

        try {
            $startTime = microtime(true);
            $worker = app(WorkerRequest::class);

            $response = $worker->sendWithFallback(
                $this->healthUrl($model),
                fn (string $url) => $worker
                    ->for($model, self::TIMEOUT_SECONDS)
                    ->get($url)
            );

            return $this->interpret(
                $model,
                $response,
                round((microtime(true) - $startTime) * 1000, 2)
            );
        } catch (\Throwable $e) {
            // Connection refused, DNS failure or timeout: nothing is listening.
            return $this->persist(
                $model, 'offline', null,
                $this->cleanMessage($e->getMessage()),
                self::REASON_UNREACHABLE
            );
        }
    }

    /**
     * Probe every model at once.
     *
     * Sequentially, the cost of a round is the *sum* of the timeouts. The note
     * on [TIMEOUT_SECONDS] — that eight seconds stays under the ten-second
     * schedule interval — is only true for a single model: five dead endpoints
     * would take forty seconds, and the schedule would never catch up. Pooling
     * makes a round cost the slowest probe rather than all of them, so the
     * registry can grow without the cadence having to change.
     *
     * @param  Collection<int, Model>  $models
     * @return array<int, array{status:string, response_time_ms?:float, error?:string}>
     *         keyed by model id
     */
    public function checkMany(Collection $models): array
    {
        $results = [];
        $probeable = [];

        foreach ($models as $model) {
            if (empty($model->predictionUrl())) {
                $results[$model->id] = $this->persist(
                    $model, 'offline', null, 'Endpoint URL is not set',
                    self::REASON_NO_ENDPOINT
                );

                continue;
            }

            // Same guard as check(): a model busy with a job cannot answer
            // a probe, and failing it would send a spurious "offline"
            // notification for a model that is demonstrably working.
            if ($model->current_jobs_count > 0) {
                $results[$model->id] = [
                    'status' => $model->status,
                    'skipped' => true,
                ];

                continue;
            }

            $probeable[] = $model;
        }

        if ($probeable === []) {
            return $results;
        }

        $worker = app(WorkerRequest::class);
        $candidateUrls = [];
        foreach ($probeable as $model) {
            $candidateUrls[$model->id] = $worker->candidateUrls($this->healthUrl($model));
        }

        $pending = $probeable;
        $attempt = 0;

        while ($pending !== []) {
            $startTime = microtime(true);
            $responses = Http::pool(fn (Pool $pool) => array_map(
                fn (Model $model) => $worker
                    ->configure($pool->timeout(self::TIMEOUT_SECONDS), $model)
                    ->connectTimeout(3)
                    ->get($candidateUrls[$model->id][$attempt]),
                $pending
            ));

            // Use this round's wall clock only; fallback rounds are separate.
            $wallClockMs = round((microtime(true) - $startTime) * 1000, 2);
            $nextPending = [];

            foreach ($pending as $index => $model) {
                $response = $responses[$index] ?? null;

                if ($response instanceof ConnectionException
                    && $worker->isSafeToFailover($response)
                    && isset($candidateUrls[$model->id][$attempt + 1])) {
                    $nextPending[] = $model;

                    continue;
                }

                if ($response instanceof \Throwable) {
                    $results[$model->id] = $this->persist(
                        $model, 'offline', null,
                        $this->cleanMessage($response->getMessage()),
                        self::REASON_UNREACHABLE
                    );

                    continue;
                }

                if (! $response instanceof Response) {
                    $results[$model->id] = $this->persist(
                        $model, 'offline', null, 'No response from the probe',
                        self::REASON_UNREACHABLE
                    );

                    continue;
                }

                $results[$model->id] = $this->interpret(
                    $model, $response, $this->elapsedMs($response, $wallClockMs)
                );
            }

            $pending = $nextPending;
            $attempt++;
        }

        return $results;
    }

    /** Per-request timing when Guzzle reported it, wall clock otherwise. */
    private function elapsedMs(Response $response, float $fallback): float
    {
        $stats = $response->transferStats;

        return $stats && $stats->getTransferTime() !== null
            ? round($stats->getTransferTime() * 1000, 2)
            : $fallback;
    }

    /**
     * Turn one answered probe into a status, and persist it.
     *
     * @return array{status:string, response_time_ms?:float, error?:string}
     */
    private function interpret(Model $model, Response $response, float $responseTime): array
    {
        // The ngrok edge answers even when nothing is listening behind it.
        // ERR_NGROK_3200 = tunnel offline / agent disconnected.
        $ngrokError = $response->header('ngrok-error-code');
        if (! empty($ngrokError)) {
            return $this->persist(
                $model,
                'offline',
                $responseTime,
                "Tunnel is not running ({$ngrokError})",
                self::REASON_TUNNEL_DOWN
            );
        }

        // A catalogue response proves both the server and this particular
        // model are available. Unlike a legacy root probe, 404 here means the
        // required /models contract is missing and is not healthy.
        if ($model->usesModelCatalog()) {
            if (! $response->successful()) {
                return $this->persist(
                    $model,
                    'offline',
                    $responseTime,
                    "Model catalogue unreachable (HTTP {$response->status()})",
                    self::REASON_UNREACHABLE
                );
            }

            $payload = $response->json();
            $models = is_array($payload) ? ($payload['models'] ?? null) : null;
            if (! is_array($models)) {
                return $this->persist(
                    $model,
                    'offline',
                    $responseTime,
                    'Model catalogue returned invalid JSON',
                    self::REASON_UNREACHABLE
                );
            }

            $present = collect($models)->contains(function ($entry) use ($model) {
                if (! is_array($entry)) {
                    return false;
                }

                return ($entry['name'] ?? null) === $model->slug
                    || ($entry['endpoint'] ?? null) === $model->endpoint;
            });

            if (! $present) {
                return $this->persist(
                    $model,
                    'offline',
                    $responseTime,
                    'Model is absent from the AI server catalogue',
                    self::REASON_MODEL_MISSING
                );
            }

            $matched = collect($models)->first(fn ($entry) => is_array($entry)
                && (($entry['name'] ?? null) === $model->slug
                    || ($entry['endpoint'] ?? null) === $model->endpoint));
            $model->worker_active = (bool) ($matched['active'] ?? false);
        }

        // Any HTTP status served by the app itself means the process is up.
        // 404 on the root path is expected: FastAPI only defines /predict.
        if (! $this->isServedByApp($response->status())) {
            return $this->persist(
                $model,
                'offline',
                $responseTime,
                "Endpoint unreachable (HTTP {$response->status()})",
                self::REASON_UNREACHABLE
            );
        }

        if ($responseTime > self::SLOW_THRESHOLD_MS) {
            return $this->persist(
                $model,
                'trouble',
                $responseTime,
                "Slow response: {$responseTime}ms",
                self::REASON_SLOW
            );
        }

        return $this->persist($model, 'online', $responseTime, null);
    }

    /**
     * Reduce a prediction URL to the worker root so the probe never triggers
     * an inference run.
     */
    public function probeUrl(string $endpointUrl): string
    {
        $parts = parse_url($endpointUrl);

        if ($parts === false || empty($parts['host'])) {
            return $endpointUrl;
        }

        $scheme = $parts['scheme'] ?? 'https';
        $port = isset($parts['port']) ? ':' . $parts['port'] : '';

        return "{$scheme}://{$parts['host']}{$port}/";
    }

    private function healthUrl(Model $model): string
    {
        return $model->usesModelCatalog()
            ? (string) $model->catalogUrl()
            : $this->probeUrl((string) $model->predictionUrl());
    }

    /**
     * True when the HTTP status was produced by the application itself.
     *
     * 2xx  - fine.
     * 404  - FastAPI is up but the root path is not registered (expected).
     * 405  - route exists but the method differs (e.g. GET on a POST route).
     * 422  - the app parsed and validated our request; it is definitely alive.
     * 5xx  - the app is reachable but failing, so it is not healthy.
     */
    private function isServedByApp(int $status): bool
    {
        return in_array($status, [200, 201, 204, 404, 405, 422], true);
    }

    /**
     * Persist the outcome and return it in the shape callers expect.
     *
     * @return array{status:string, response_time_ms?:float, error?:string}
     */
    private function persist(
        Model $model,
        string $status,
        ?float $responseTime,
        ?string $error,
        ?string $reason = null
    ): array {
        $previous = $model->status;

        $model->update([
            'status' => $status,
            'last_health_check' => now(),
            'health_check_error' => $error,
            // Always written, never merely left alone: a model coming back up
            // has to lose the reason it was down, or the client keeps
            // explaining a failure that is over.
            'health_check_reason' => $reason,
            'worker_active' => (bool) $model->worker_active,
        ]);

        // Only on a *transition*. This runs every ten seconds, so a model that
        // is down overnight would otherwise produce 8,640 identical
        // notifications in a day.
        if ($previous !== $status) {
            RealtimeBroadcaster::emit(new \App\Events\ModelStatusChanged($model->fresh() ?? $model));
            $cooldownKey = "model_notify_cooldown:{$model->id}:{$status}";
            if (\Illuminate\Support\Facades\Cache::add($cooldownKey, true, now()->addMinutes(15))) {
                if ($status === 'offline') {
                    Notifier::modelWentOffline($model, $error);
                } elseif ($previous === 'offline' && $status === 'online') {
                    Notifier::modelBackOnline($model);
                }
            }
        }

        $result = ['status' => $status];

        if ($responseTime !== null) {
            $result['response_time_ms'] = $responseTime;
        }

        if ($error !== null) {
            $result['error'] = $error;
        }

        return $result;
    }

    /** Guzzle messages include the full URL and stack noise; trim them. */
    private function cleanMessage(string $message): string
    {
        $message = strtok($message, "\n");

        return strlen($message) > 200 ? substr($message, 0, 200) . '...' : $message;
    }
}
