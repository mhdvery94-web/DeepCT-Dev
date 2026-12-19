<?php

use App\Models\Conversation;
use App\Models\User;
use Illuminate\Support\Facades\Broadcast;

Broadcast::channel('admin.queue', function (User $user): bool {
    return $user->role === 'admin' && $user->is_active;
});

Broadcast::channel('user.{id}', function (User $user, int $id): bool {
    return $user->is_active && (int) $user->id === $id;
});

Broadcast::channel('chat.{conversationId}', function (User $user, int $conversationId): bool {
    if (!$user->is_active) {
        return false;
    }

    $conversation = Conversation::find($conversationId);

    return $conversation !== null && $conversation->canAccess($user);
});

Broadcast::channel('models', function (User $user): bool {
    return $user->is_active;
});
