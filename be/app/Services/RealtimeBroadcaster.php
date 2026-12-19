<?php

namespace App\Services;

use Illuminate\Contracts\Broadcasting\ShouldBroadcast;
use Illuminate\Support\Facades\Log;

/**
 * Fail-soft broadcaster wrapper around Laravel Reverb.
 *
 * Realtime pushes are an enhancement on top of committed DB mutations — if the
 * WebSocket daemon is restarting or BROADCAST_CONNECTION is null/log (such as
 * in PHPUnit), API calls and GPU queue jobs must never throw or slow down.
 */
class RealtimeBroadcaster
{
    public static function emit(ShouldBroadcast $event): void
    {
        $driver = (string) config('broadcasting.default', 'null');
        if ($driver === '' || $driver === 'null' || $driver === 'log') {
            return;
        }

        try {
            broadcast($event);
        } catch (\Throwable $e) {
            Log::warning('Realtime broadcast skipped: ' . $e->getMessage());
        }
    }
}
