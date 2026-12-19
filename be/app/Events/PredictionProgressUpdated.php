<?php

namespace App\Events;

use App\Models\AnalysisRecord;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class PredictionProgressUpdated implements ShouldBroadcastNow
{
    public readonly int $userId;
    public readonly array $payload;

    public function __construct(AnalysisRecord $record)
    {
        $this->userId = (int) $record->user_id;
        $this->payload = [
            'id' => $record->id,
            'job_id' => $record->job_id,
            'status' => $record->status,
            'input_files_count' => $record->input_files_count,
            'output_files_count' => (int) ($record->output_files_count ?? 0),
            'expected_output_files_count' => $record->expected_output_files_count,
            'processing_time_seconds' => $record->processing_time_seconds,
            'processing_started_at' => $record->processing_started_at?->toIso8601String(),
            'queued_at' => $record->queued_at?->toIso8601String(),
            'error_message' => in_array($record->status, ['failed', 'pending'], true) ? $record->error_message : null,
            'ts' => now()->toIso8601String(),
        ];
    }

    public function broadcastOn(): array
    {
        $channels = [new PrivateChannel('admin.queue')];
        if ($this->userId > 0) {
            $channels[] = new PrivateChannel("user.{$this->userId}");
        }
        return $channels;
    }

    public function broadcastAs(): string
    {
        return 'prediction.updated';
    }

    public function broadcastWith(): array
    {
        return $this->payload;
    }
}
