<?php

namespace App\Http\Controllers;

use Illuminate\Support\Facades\Redis;

/**
 * GET /api/health — is the API answering at all?
 *
 * The one endpoint that needs no token, so it is what a client, a tunnel check
 * or a deployment script probes first. `docs/OPERATIONS.md` documents
 * `curl <API_BASE_URL>/health` as the first thing to try when the app cannot
 * reach the server.
 *
 * It is a controller rather than a closure for one unglamorous reason:
 * `php artisan route:cache` refuses to serialise closure routes, and without
 * that cache every console command — including the health check that runs six
 * times a minute — recompiles the whole route table before it can start.
 */
class HealthController extends Controller
{
    public function __invoke()
    {
        $cacheDriver = (string) config('cache.default');
        $redisStatus = 'disabled';

        if ($cacheDriver === 'redis' || config('queue.default') === 'redis' || config('session.driver') === 'redis') {
            try {
                Redis::ping();
                $redisStatus = 'ok';
            } catch (\Throwable) {
                $redisStatus = 'error';
            }
        }

        return response()->json([
            'success' => true,
            'message' => 'API is running',
            'cache_driver' => $cacheDriver,
            'redis' => $redisStatus,
            'timestamp' => now(),
        ]);
    }
}
