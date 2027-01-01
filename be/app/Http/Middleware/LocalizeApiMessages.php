<?php

namespace App\Http\Middleware;

use App\Support\ApiMessages;
use Closure;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Answers in the language chosen in the app's own ID/EN switch.
 *
 * The web and mobile clients send it as `Accept-Language: id` or `en`. A
 * request without one — an older app, a script — gets exactly what it got
 * before.
 */
class LocalizeApiMessages
{
    /** Stored sentences that appear inside `data`. */
    private const DATA_KEYS = ['error_message', 'queue_message', 'queue_stalled_message', 'health_check_error'];

    public function handle(Request $request, Closure $next): Response
    {
        $locale = $this->requestedLocale($request);

        if ($locale === null) {
            return $next($request);
        }

        // Octane keeps the application between requests, so the previous
        // locale is put back whatever happens below.
        $previous = app()->getLocale();
        app()->setLocale($locale);

        try {
            $response = $next($request);

            if ($response instanceof JsonResponse) {
                $this->localize($response, $locale, $this->dataKeys($request));
            }
        } finally {
            app()->setLocale($previous);
        }

        $response->headers->set('Content-Language', $locale);
        $response->setVary('Accept-Language', false);

        return $response;
    }

    private function requestedLocale(Request $request): ?string
    {
        if (! $request->is('api/*')) {
            return null;
        }

        $primary = strtolower(substr(trim((string) $request->header('Accept-Language')), 0, 2));

        return in_array($primary, ApiMessages::LOCALES, true) ? $primary : null;
    }

    /**
     * The activity log is written by the platform, so its `description` is
     * translated too. Elsewhere a description belongs to a person.
     *
     * @return list<string>
     */
    private function dataKeys(Request $request): array
    {
        return $request->is('api/*activities') ? [...self::DATA_KEYS, 'description'] : self::DATA_KEYS;
    }

    /** @param  list<string>  $dataKeys */
    private function localize(JsonResponse $response, string $locale, array $dataKeys): void
    {
        $json = (string) $response->getContent();
        $mentions = fn (string $key): bool => str_contains($json, "\"{$key}\":");

        if (! $mentions('message') && ! $mentions('errors') && ! array_filter($dataKeys, $mentions)) {
            return;
        }

        $payload = $response->getData();
        if (! is_object($payload)) {
            return;
        }

        $before = json_encode($payload);

        // Only the envelope's own `message`. Inside `data` that key is what a
        // person typed, and nobody's words are rewritten here.
        if (isset($payload->message) && is_string($payload->message)) {
            $payload->message = ApiMessages::translate($payload->message, $locale);
        }
        if (isset($payload->errors)) {
            $payload->errors = $this->translateLeaves($payload->errors, $locale);
        }
        if (isset($payload->data)) {
            $this->translateStored($payload->data, $locale, $dataKeys);
        }

        if (json_encode($payload) !== $before) {
            $response->setData($payload);
        }
    }

    private function translateLeaves(mixed $value, string $locale): mixed
    {
        if (is_string($value)) {
            return ApiMessages::translate($value, $locale);
        }
        if (is_array($value)) {
            return array_map(fn ($item) => $this->translateLeaves($item, $locale), $value);
        }
        if (is_object($value)) {
            foreach (get_object_vars($value) as $key => $item) {
                $value->{$key} = $this->translateLeaves($item, $locale);
            }
        }

        return $value;
    }

    /** @param  list<string>  $dataKeys */
    private function translateStored(mixed $value, string $locale, array $dataKeys): void
    {
        foreach (is_object($value) ? get_object_vars($value) : (is_array($value) ? $value : []) as $key => $item) {
            if (is_object($value) && is_string($item) && in_array($key, $dataKeys, true)) {
                $value->{$key} = ApiMessages::translate($item, $locale);
            } elseif (is_object($item) || is_array($item)) {
                $this->translateStored($item, $locale, $dataKeys);
            }
        }
    }
}
