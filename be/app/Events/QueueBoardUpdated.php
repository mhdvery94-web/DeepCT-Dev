<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class QueueBoardUpdated implements ShouldBroadcastNow
{
    public function __construct(public readonly array $summary = []) {}

    public function broadcastOn(): array
    {
        return [new PrivateChannel('admin.queue')];
    }

    public function broadcastAs(): string
    {
        return 'queue.updated';
    }

    public function broadcastWith(): array
    {
        return $this->summary + ['ts' => now()->toIso8601String()];
    }
}
