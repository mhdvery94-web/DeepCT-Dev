<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class ChatThreadRead implements ShouldBroadcastNow
{
    public function __construct(
        public readonly int $conversationId,
        public readonly int $readerId,
    ) {}

    public function broadcastOn(): array
    {
        return [
            new PrivateChannel("chat.{$this->conversationId}"),
            new PrivateChannel("user.{$this->readerId}"),
        ];
    }

    public function broadcastAs(): string
    {
        return 'chat.thread.read';
    }

    public function broadcastWith(): array
    {
        return [
            'conversation_id' => $this->conversationId,
            'reader_id' => $this->readerId,
            'ts' => now()->toIso8601String(),
        ];
    }
}
