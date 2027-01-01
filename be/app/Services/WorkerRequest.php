<?php

namespace App\Services;

use App\Models\Model;
use GuzzleHttp\Exception\ConnectException;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\PendingRequest;
use Illuminate\Http\Client\Response;
use Illuminate\Support\Facades\Http;

/**
 * Builds every outgoing call to a model worker, in one place.
 *
 * The interpolation job, single/pooled health checks, and administrator test
 * prediction share credential and TLS settings through this client.
 *
 * Two things a registered worker gets to decide for itself:
 *
 * - **Its secret.** Sent as `Authorization: Bearer`. Standard, and the header
 *   proxies and log scrubbers already know to redact — which a bespoke
 *   `X-Worker-Token` would sail through in plain text.
 * - **Whether its certificate is checked.** Off by default, matching the
 *   hardcoded `withoutVerifying()` this replaced; a tunnel or a self-signed
 *   LAN certificate needs it off, and a real one should turn it on.
 *
 * The ngrok header stays unconditional. It costs nothing against a worker
 * that is not behind ngrok, and forgetting it against one that is means
 * receiving an HTML interstitial with HTTP 200 where a TIFF was expected.
 */
class WorkerRequest
{
    private const CONNECT_TIMEOUT_SECONDS = 3;

    /**
     * A configured client for [$model], ready to be given a verb.
     *
     * ```php
     * app(WorkerRequest::class)->for($model, 600)->attach(...)->post($url);
     * ```
     *
     * A null model provides the existing unregistered-worker configuration.
     * Catalogue imports use forServer() with explicit credentials and TLS policy.
     */
    public function for(?Model $model, int $timeoutSeconds): PendingRequest
    {
        return $this->configure(
            Http::timeout($timeoutSeconds)->connectTimeout(
                min(self::CONNECT_TIMEOUT_SECONDS, $timeoutSeconds)
            ),
            $model
        );
    }

    /** Configure a server before any of its model rows exist locally. */
    public static function configuredToken(?string $url): ?string
    {
        $parts = parse_url($url ?? '');
        if (! isset($parts['scheme'], $parts['host'])) {
            return null;
        }
        $origin = strtolower($parts['scheme'].'://'.$parts['host'])
            .(isset($parts['port']) ? ':'.$parts['port'] : '');

        return config('services.ai_model_server.credentials')[$origin] ?? null;
    }

    public function forServer(
        ?string $authToken,
        bool $verifyTls,
        int $timeoutSeconds
    ): PendingRequest {
        return $this->configureCredentials(
            Http::timeout($timeoutSeconds)->connectTimeout(
                min(self::CONNECT_TIMEOUT_SECONDS, $timeoutSeconds)
            ),
            $authToken,
            $verifyTls
        );
    }

    /**
     * Send once per candidate, moving to the next path when no reply arrived:
     * the connection was refused, timed out, or closed without an answer.
     *
     * After a timeout the worker may already have done the work, so one frame
     * can be inferred twice. That is accepted on purpose. Inference is stateless
     * and results are stored by frame index, so the repeat changes nothing,
     * whereas giving up here sends the whole job back to its first frame.
     *
     * @param  callable(string): Response  $send
     */
    public function sendWithFallback(string $url, callable $send): Response
    {
        $lastConnectionException = null;

        foreach ($this->candidateUrls($url) as $candidate) {
            try {
                return $send($candidate);
            } catch (ConnectionException $exception) {
                if (! $this->isSafeToFailover($exception)) {
                    throw $exception;
                }

                $lastConnectionException = $exception;
            }
        }

        if ($lastConnectionException !== null) {
            throw $lastConnectionException;
        }

        throw new \LogicException('No model-server endpoint candidate was available.');
    }

    /**
     * Return the configured endpoint order only for this model server.
     *
     * @return list<string>
     */
    public function candidateUrls(string $url): array
    {
        $parts = parse_url($url);
        if ($parts === false || $this->origin($parts) === null) {
            return [$url];
        }

        $baseUrls = array_values(array_unique(array_filter(array_map(
            static fn ($baseUrl) => rtrim(trim((string) $baseUrl), '/'),
            array_merge(
                [config('services.ai_model_server.base_url')],
                (array) config('services.ai_model_server.fallback_base_urls', [])
            )
        ), static fn (string $baseUrl) => $baseUrl !== '')));

        $origins = array_filter(array_map(
            fn (string $baseUrl) => $this->origin(parse_url($baseUrl) ?: []),
            $baseUrls
        ));

        if (! in_array($this->origin($parts), $origins, true)) {
            return [$url];
        }

        $suffix = $parts['path'] ?? '';
        if (isset($parts['query'])) {
            $suffix .= '?' . $parts['query'];
        }

        return array_values(array_unique(array_map(
            static fn (string $baseUrl) => $baseUrl . $suffix,
            $baseUrls
        )));
    }

    /** Guzzle raises ConnectException for refusals, timeouts and empty replies. */
    public function isSafeToFailover(ConnectionException $exception): bool
    {
        return $exception->getPrevious() instanceof ConnectException;
    }

    /**
     * @param  array<string, mixed>  $parts
     */
    private function origin(array $parts): ?string
    {
        if (empty($parts['scheme']) || empty($parts['host'])) {
            return null;
        }

        $host = strtolower($parts['host']);
        if (str_contains($host, ':')) {
            $host = '[' . $host . ']';
        }

        return strtolower($parts['scheme']) . '://' . $host
            . (isset($parts['port']) ? ':' . $parts['port'] : '');
    }

    /**
     * The same configuration applied to a pooled request.
     *
     * `Http::pool()` hands out its own builder rather than the facade, so the
     * settings have to be applied to that instead of built from scratch.
     */
    public function configure(PendingRequest $request, ?Model $model): PendingRequest
    {
        return $this->configureCredentials(
            $request,
            config('services.ai_model_server.credentials') === null
                ? $model?->auth_token
                : ($model?->managed_model_id ? config('model_uploads.inference_token') : self::configuredToken($model?->predictionUrl())),
            (bool) $model?->verify_tls
        );
    }

    private function configureCredentials(
        PendingRequest $request,
        ?string $authToken,
        bool $verifyTls
    ): PendingRequest
    {
        $request = $request->withoutRedirecting()->withHeaders([
            'ngrok-skip-browser-warning' => 'true',
        ]);

        if (! $verifyTls) {
            $request = $request->withoutVerifying();
        }

        return filled($authToken) ? $request->withToken($authToken) : $request;
    }
}
