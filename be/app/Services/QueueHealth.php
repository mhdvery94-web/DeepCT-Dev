<?php

namespace App\Services;

use App\Models\AnalysisRecord;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Redis;

/**
 * Answers "is anything actually consuming the queue?"
 *
 * The platform needs three processes and only one of them is obvious. Start
 * `octane` alone and an upload succeeds, the job row is written, the screen
 * says "queued" — and then nothing happens, for ever, with no error anywhere
 * because nothing failed. That is the single most confusing state this
 * application can be in, and it is invisible from the inside.
 *
 * There is no API that reports "a worker is running", so this infers it from
 * the queue itself: a job that has been available for longer than
 * [STALL_SECONDS] and has never been reserved means nobody picked it up.
 * Reserved-but-old is a different thing — that is a job being worked on, which
 * is normal, since one interpolation runs for minutes.
 */
class QueueHealth
{
    /**
     * How long an unreserved job may sit before we call the queue stalled.
     *
     * A worker claims a job within milliseconds of it appearing, so anything
     * beyond a minute means there is no worker rather than a slow one.
     */
    public const STALL_SECONDS = 60;

    /**
     * @return array{stalled: bool, waiting: int, oldest_wait_seconds: int}
     */
    public function inspect(): array
    {
        $defaultConnection = (string) config('queue.default', 'database');
        $driver = (string) config("queue.connections.{$defaultConnection}.driver", $defaultConnection);
        $queueName = (string) config("queue.connections.{$defaultConnection}.queue", 'default');

        if ($driver === 'redis') {
            return $this->inspectRedis($defaultConnection, $queueName);
        }

        // Database queue (and test environments using `sync` while seeding `jobs`
        // directly, as in QueueHealthTest) inspect the `jobs` table first.
        $table = (string) config("queue.connections.{$defaultConnection}.table", config('queue.connections.database.table', 'jobs'));
        $queueName = (string) config("queue.connections.{$defaultConnection}.queue", config('queue.connections.database.queue', 'default'));

        try {
            $waiting = DB::table($table)->where('queue', $queueName)->whereNull('reserved_at')->count();
            if ($waiting === 0) {
                return ['stalled' => false, 'waiting' => 0, 'oldest_wait_seconds' => 0];
            }

            $oldest = (int) DB::table($table)
                ->where('queue', $queueName)
                ->whereNull('reserved_at')
                ->min('available_at');

            $waited = max(0, time() - $oldest);

            $busy = DB::table($table)->where('queue', $queueName)->whereNotNull('reserved_at')->exists();

            return [
                'stalled' => !$busy && $waited >= self::STALL_SECONDS,
                'waiting' => $waiting,
                'oldest_wait_seconds' => $waited,
            ];
        } catch (\Throwable) {
            return $this->inspectFallbackRecords();
        }
    }

    /**
     * Inspect Redis queue lists (`queues:{q}` and `queues:{q}:reserved`) so
     * QueueHealth stays accurate when QUEUE_CONNECTION=redis.
     *
     * @return array{stalled: bool, waiting: int, oldest_wait_seconds: int}
     */
    private function inspectRedis(string $connectionName, string $queueName): array
    {
        try {
            $redisConn = (string) config("queue.connections.{$connectionName}.connection", 'default');
            $redis = Redis::connection($redisConn);
            $readyKey = "queues:{$queueName}";
            $reservedKey = "queues:{$queueName}:reserved";

            $waiting = (int) $redis->llen($readyKey);
            if ($waiting === 0) {
                return ['stalled' => false, 'waiting' => 0, 'oldest_wait_seconds' => 0];
            }

            $busy = (int) $redis->zcard($reservedKey) > 0
                || AnalysisRecord::where('status', 'processing')->exists();

            $waited = 0;
            $oldestRaw = $redis->lindex($readyKey, 0);
            if (is_string($oldestRaw) && $oldestRaw !== '') {
                $decoded = json_decode($oldestRaw, true);
                if (is_array($decoded) && isset($decoded['pushedAt'])) {
                    $waited = max(0, (int) floor(microtime(true) - (float) $decoded['pushedAt']));
                }
            }
            if ($waited === 0) {
                $oldestPending = AnalysisRecord::where('status', 'pending')
                    ->orderByRaw('COALESCE(queued_at, created_at) ASC')
                    ->first(['queued_at', 'created_at']);
                if ($oldestPending) {
                    $ref = $oldestPending->queued_at ?? $oldestPending->created_at;
                    $waited = $ref ? max(0, (int) now()->diffInSeconds($ref, absolute: true)) : 0;
                }
            }

            return [
                'stalled' => !$busy && $waited >= self::STALL_SECONDS,
                'waiting' => $waiting,
                'oldest_wait_seconds' => $waited,
            ];
        } catch (\Throwable) {
            return $this->inspectFallbackRecords();
        }
    }

    /** @return array{stalled: bool, waiting: int, oldest_wait_seconds: int} */
    private function inspectFallbackRecords(): array
    {
        $waiting = AnalysisRecord::where('status', 'pending')->count();
        if ($waiting === 0) {
            return ['stalled' => false, 'waiting' => 0, 'oldest_wait_seconds' => 0];
        }
        $busy = AnalysisRecord::where('status', 'processing')->exists();
        $oldest = AnalysisRecord::where('status', 'pending')
            ->orderByRaw('COALESCE(queued_at, created_at) ASC')
            ->first(['queued_at', 'created_at']);
        $ref = $oldest?->queued_at ?? $oldest?->created_at;
        $waited = $ref ? max(0, (int) now()->diffInSeconds($ref, absolute: true)) : 0;

        return [
            'stalled' => !$busy && $waited >= self::STALL_SECONDS,
            'waiting' => $waiting,
            'oldest_wait_seconds' => $waited,
        ];
    }

    /**
     * What to tell someone staring at a job that is not moving.
     *
     * Pass the state in when you already have it. Called bare, this repeats
     * [inspect()] — two more queries against `jobs` for an answer the caller
     * is usually holding already.
     *
     * @param  array{stalled: bool, waiting: int, oldest_wait_seconds: int}|null  $state
     */
    public function message(?array $state = null): ?string
    {
        $state ??= $this->inspect();

        if (!$state['stalled']) {
            return null;
        }

        $minutes = max(1, (int) round($state['oldest_wait_seconds'] / 60));

        return "Nothing has picked this job up for {$minutes} minute(s). "
            . 'The processing worker is probably not running — an administrator '
            . 'needs to restart the queue worker (e.g. `pm2 restart deepct-app` or `npm run serve:all`).';
    }

    /**
     * The same fact, for someone who cannot act on it.
     *
     * [message()] names a command and a folder, which is exactly right for the
     * administrator who has to type it and exactly wrong on a researcher's
     * screen: it reads as an error they caused, in a vocabulary they have no
     * use for, sitting above work they cannot get on with.
     *
     * The fact itself still has to be said. Silence here would put a researcher
     * back where this class exists to rescue them from — watching a clock icon
     * that is never going to change. So the wait is reported, the cause is
     * named as something on our side, and the instruction is not.
     *
     * @param  array{stalled: bool, waiting: int, oldest_wait_seconds: int}|null  $state
     */
    public function researcherMessage(?array $state = null): ?string
    {
        $state ??= $this->inspect();

        if (!$state['stalled']) {
            return null;
        }

        $minutes = max(1, (int) round($state['oldest_wait_seconds'] / 60));

        return "Processing has not started after {$minutes} minute(s). "
            . 'This is a problem on the platform rather than with your upload. '
            . 'Your frames are safe, and the run continues on its own once '
            . 'processing resumes.';
    }
}
