<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

class ChatMessageSent implements ShouldBroadcastNow
{
    /** @param array<int, int> $notifyUserIds */
    public function __construct(
        public readonly int $conversationId,
        public readonly array $message,
        public readonly array $notifyUserIds = [],
    ) {}

    public function broadcastOn(): array
    {
        $channels = [new PrivateChannel("chat.{$this->conversationId}")];
        foreach (array_unique($this->notifyUserIds) as $uid) {
            if ($uid > 0) {
                $channels[] = new PrivateChannel("user.{$uid}");
            }
        }
        return $channels;
    }

    public function broadcastAs(): string
    {
        return 'chat.message.sent';
    }

    public function broadcastWith(): array
    {
        return [
            'conversation_id' => $this->conversationId,
            'message' => $this->message,
            'ts' => now()->toIso8601String(),
        ];
    }
}
