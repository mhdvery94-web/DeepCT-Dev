<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\Conversation;
use App\Models\Message;
use App\Support\ApiMessages;
use Illuminate\Http\Request;
use Illuminate\Notifications\DatabaseNotification;

/**
 * The bell.
 *
 * Everything here is scoped through `$request->user()->notifications()`, so
 * there is no id that could reach somebody else's row — the relation is the
 * authorisation.
 */
class NotificationController extends Controller
{
    private function serialise(DatabaseNotification $notification): array
    {
        $data = $notification->data;
        $type = $data['type'] ?? 'general';
        $body = $data['body'] ?? '';

        return [
            'id' => $notification->id,
            'type' => $type,
            'title' => ApiMessages::translate($data['title'] ?? ''),
            // A message notification quotes what somebody wrote; leave it alone.
            'body' => str_starts_with($type, 'message.') ? $body : ApiMessages::translate($body),
            // Where tapping it should go, in the client's own vocabulary.
            'link' => $data['link'] ?? null,
            'meta' => $data['meta'] ?? [],
            'read' => $notification->read_at !== null,
            'created_at' => $notification->created_at?->toIso8601String(),
        ];
    }

    /** GET /api/notifications */
    public function index(Request $request)
    {
        $perPage = max(1, min((int) $request->input('per_page', 20), 100));

        $query = $request->user()->notifications();

        if ($request->boolean('unread')) {
            $query->whereNull('read_at');
        }

        if ($search = trim((string) $request->input('search', ''))) {
            $query->where('data', 'like', "%{$search}%");
        }

        $notifications = $query->paginate($perPage);

        return response()->json([
            'success' => true,
            'data' => collect($notifications->items())
                ->map(fn($n) => $this->serialise($n))
                ->all(),
            'pagination' => [
                'total' => $notifications->total(),
                'per_page' => $notifications->perPage(),
                'current_page' => $notifications->currentPage(),
                'last_page' => $notifications->lastPage(),
                'from' => $notifications->firstItem(),
                'to' => $notifications->lastItem(),
            ],
            'meta' => ['unread' => $request->user()->unreadNotifications()->count()],
        ]);
    }

    /**
     * GET /api/notifications/unread-count — what the client polls.
     *
     * Carries the unread *message* count as well, so the bell and the Messages
     * badge cost one request between them rather than one each. The client
     * polls this every 45 seconds rather than holding sockets open.
     * See docs/ARCHITECTURE.md for platform context.
     */
    public function unreadCount(Request $request)
    {
        $user = $request->user();

        $messages = MessageController::unreadTotalForUser($user);

        return response()->json([
            'success' => true,
            'data' => [
                'notifications' => $user->unreadNotifications()->count(),
                'messages' => $messages,
            ],
        ]);
    }

    /** POST /api/notifications/{id}/read */
    public function markRead(Request $request, string $id)
    {
        $notification = $request->user()->notifications()->findOrFail($id);
        $notification->markAsRead();
        $this->broadcastUnread($request->user());

        return response()->json([
            'success' => true,
            'data' => $this->serialise($notification->fresh()),
        ]);
    }

    /** POST /api/notifications/read-all */
    public function markAllRead(Request $request)
    {
        $marked = $request->user()->unreadNotifications()->update(['read_at' => now()]);
        $this->broadcastUnread($request->user());

        return response()->json([
            'success' => true,
            'message' => 'All caught up.',
            'data' => ['marked' => $marked],
        ]);
    }

    /** DELETE /api/notifications/{id} */
    public function destroy(Request $request, string $id)
    {
        $request->user()->notifications()->findOrFail($id)->delete();
        $this->broadcastUnread($request->user());

        return response()->json(['success' => true, 'message' => 'Notification removed.']);
    }

    /** DELETE /api/notifications — clear the list. */
    public function clear(Request $request)
    {
        $count = $request->user()->notifications()->count();
        $request->user()->notifications()->delete();
        $this->broadcastUnread($request->user());

        return response()->json([
            'success' => true,
            'message' => 'Notifications cleared.',
            'data' => ['deleted' => $count],
        ]);
    }

    private function broadcastUnread(\App\Models\User $user): void
    {
        \App\Services\RealtimeBroadcaster::emit(new \App\Events\UnreadCountsUpdated(
            userId: (int) $user->id,
            notifications: $user->unreadNotifications()->count(),
            messages: MessageController::unreadTotalForUser($user),
        ));
    }
}
