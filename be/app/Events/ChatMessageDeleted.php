<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class ChatMessageDeleted implements ShouldBroadcastNow
{
    public function __construct(
        public readonly int $conversationId,
        public readonly int $messageId,
        public readonly bool $threadDeleted = false,
    ) {}

    public function broadcastOn(): array
    {
        return [new PrivateChannel("chat.{$this->conversationId}")];
    }

    public function broadcastAs(): string
    {
        return 'chat.message.deleted';
    }

    public function broadcastWith(): array
    {
        return [
            'conversation_id' => $this->conversationId,
            'message_id' => $this->messageId,
            'thread_deleted' => $this->threadDeleted,
            'ts' => now()->toIso8601String(),
        ];
    }
}
