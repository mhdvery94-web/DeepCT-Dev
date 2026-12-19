<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class UnreadCountsUpdated implements ShouldBroadcastNow
{
    public function __construct(
        public readonly int $userId,
        public readonly int $notifications,
        public readonly int $messages,
    ) {}

    public function broadcastOn(): array
    {
        return [new PrivateChannel("user.{$this->userId}")];
    }

    public function broadcastAs(): string
    {
        return 'unread.updated';
    }

    public function broadcastWith(): array
    {
        return [
            'notifications' => $this->notifications,
            'messages' => $this->messages,
            'ts' => now()->toIso8601String(),
        ];
    }
}
