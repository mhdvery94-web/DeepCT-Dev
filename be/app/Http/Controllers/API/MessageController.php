<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\Conversation;
use App\Models\Message;
use App\Models\User;
use App\Models\UserActivity;
use App\Services\Notifier;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/**
 * IT support, as messaging.
 *
 * A researcher has exactly one thread and simply writes in it; there is no
 * subject, no category, no priority and no status to pick before saying what
 * is wrong. An administrator sees every thread as an inbox.
 *
 * The researcher's side never takes a conversation id — it always means "my
 * thread". That removes the whole class of bug where one account reaches
 * another's messages, because there is no id to tamper with.
 */
class MessageController extends Controller
{
    // -------------------------------------------------------------- shaping

    private function serialiseMessage(Message $message, Conversation $conversation): array
    {
        return [
            'id' => $message->id,
            'body' => $message->body,
            'from_admin' => $message->from_admin,
            // A guest message has no author row, so fall back to the name they
            // gave — otherwise an administrator sees an unattributed message.
            'author' => $message->author?->name
                ?? ($message->from_admin ? 'Support' : $conversation->guest_name),
            'author_avatar_url' => $message->author?->avatarUrl(),
            'read_at' => $message->read_at?->toIso8601String(),
            'created_at' => $message->created_at?->toIso8601String(),
        ];
    }

    private function serialise(
        Conversation $conversation,
        bool $withMessages = false,
        bool $forAdmin = false,
    ): array {
        $data = [
            'id' => $conversation->id,
            'name' => $conversation->displayName(),
            'is_guest' => $conversation->isGuest(),
            'guest_email' => $conversation->guest_email,
            'is_archived' => $conversation->is_archived,
            'last_message_at' => $conversation->last_message_at?->toIso8601String(),
            'unread' => $forAdmin
                ? $conversation->unreadForAdmin()
                : $conversation->unreadForUser(),
            'user' => $conversation->relationLoaded('user') && $conversation->user
                ? [
                    'id' => $conversation->user->id,
                    'name' => $conversation->user->name,
                    'email' => $conversation->user->email,
                    'avatar_url' => $conversation->user->avatarUrl(),
                ]
                : null,
        ];

        if ($forAdmin) {
            $latest = $conversation->relationLoaded('latestMessage')
                ? $conversation->latestMessage
                : $conversation->messages()->latest('id')->first();

            $data['preview'] = $latest
                ? mb_strimwidth(trim(preg_replace('/\s+/', ' ', $latest->body) ?? ''), 0, 120, '...')
                : '';
            $data['last_from_admin'] = $latest?->from_admin;
        }

        if ($withMessages) {
            $data['messages'] = $conversation->messages
                ->map(fn($m) => $this->serialiseMessage($m, $conversation))
                ->all();
        }

        return $data;
    }

    // ------------------------------------------------------------ researcher

    /**
     * GET /api/messages — the caller's thread.
     *
     * Returns an empty thread rather than a 404 when they have never written:
     * "no messages yet" is a state the screen has to render anyway, and
     * creating a row for someone who has said nothing would fill the
     * administrator's inbox with silence.
     */
    public function index(Request $request)
    {
        $conversation = Conversation::with([
            'user:id,name,email,avatar_path',
            'messages.author:id,name,avatar_path',
        ])->where('type', Conversation::TYPE_SUPPORT)
            ->where('user_id', $request->user()->id)
            ->first();

        if (!$conversation) {
            return response()->json([
                'success' => true,
                'data' => [
                    'id' => null,
                    'messages' => [],
                    'unread' => 0,
                    'is_guest' => false,
                ],
            ]);
        }

        return response()->json([
            'success' => true,
            'data' => $this->serialise($conversation, withMessages: true),
        ]);
    }

    /** POST /api/messages — say something. Creates the thread on first use. */
    public function store(Request $request)
    {
        $validated = $request->validate([
            'body' => 'required|string|max:5000',
        ]);

        $user = $request->user();

        // firstOrCreate, not create: the unique index on user_id is the real
        // guarantee, and two rapid taps must not become two threads.
        $conversation = Conversation::firstOrCreate(
            ['type' => Conversation::TYPE_SUPPORT, 'user_id' => $user->id],
            ['last_message_at' => now()],
        );

        $message = Message::create([
            'conversation_id' => $conversation->id,
            'user_id' => $user->id,
            'body' => $validated['body'],
            'from_admin' => false,
        ]);

        $conversation->update([
            'last_message_at' => now(),
            // Writing again pulls the thread back out of the archive; the
            // administrator filed away a conversation, not a person.
            'is_archived' => false,
        ]);

        UserActivity::create([
            'user_id' => $user->id,
            'activity_type' => 'support_message_sent',
            'description' => 'Sent a message to support',
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => ['conversation_id' => $conversation->id],
        ]);

        Notifier::messageFromUser($conversation->fresh()->load('user'), $message);

        return response()->json([
            'success' => true,
            'data' => $this->serialiseMessage($message->load('author'), $conversation),
        ], 201);
    }

    /** POST /api/messages/read — the caller has seen the replies. */
    public function markRead(Request $request)
    {
        $viewer = $request->user();
        $conversation = Conversation::where('type', Conversation::TYPE_SUPPORT)
            ->where('user_id', $viewer->id)
            ->first();

        $marked = $conversation
            ? $conversation->messages()
                ->where('from_admin', true)
                ->whereNull('read_at')
                ->update(['read_at' => now()])
            : 0;

        if ($conversation) {
            \App\Services\RealtimeBroadcaster::emit(new \App\Events\ChatThreadRead(
                conversationId: (int) $conversation->id,
                readerId: (int) $viewer->id,
            ));
        }
        \App\Services\RealtimeBroadcaster::emit(new \App\Events\UnreadCountsUpdated(
            userId: (int) $viewer->id,
            notifications: $viewer->unreadNotifications()->count(),
            messages: self::unreadTotalForUser($viewer),
        ));

        return response()->json(['success' => true, 'data' => ['marked' => $marked]]);
    }

    // ---------------------------------------------------------------- public

    /**
     * POST /api/messages/public — from the sign-in page.
     *
     * Someone who cannot sign in cannot use the authenticated endpoint, and
     * that is precisely the group most likely to need support. The message
     * lands in the same inbox as everyone else's, but there is no email
     * fallback for the reply — this platform sends none. Whoever wrote it can
     * only ever see the answer by getting an account (requesting one via
     * `/api/access-requests` if they do not already have one) and signing in
     * with this same address, at which point
     * `Conversation::adoptGuestThreadsFor()` merges this thread into theirs.
     *
     * Deliberately *not* attached to an existing account when the address
     * happens to match one: the address is unverified, so attaching it would
     * let anyone drop messages into another researcher's thread.
     */
    public function storePublic(Request $request)
    {
        $validated = $request->validate([
            'name' => 'required|string|max:100',
            'email' => 'required|email|max:150',
            'body' => 'required|string|max:5000',
        ]);

        $conversation = Conversation::create([
            'type' => Conversation::TYPE_SUPPORT,
            'user_id' => null,
            'guest_name' => $validated['name'],
            'guest_email' => $validated['email'],
            'last_message_at' => now(),
        ]);

        $message = Message::create([
            'conversation_id' => $conversation->id,
            'user_id' => null,
            'body' => $validated['body'],
            'from_admin' => false,
        ]);

        Notifier::messageFromGuest($conversation, $message);

        return response()->json([
            'success' => true,
            'message' => 'Message sent. There is no account to email a reply to yet — '
                . 'request access if you do not have one, then sign in with '
                . $validated['email'] . ' to see the reply here.',
            'data' => ['id' => $conversation->id],
        ], 201);
    }

    // ----------------------------------------------------------------- admin

    /** GET /api/admin/conversations — the inbox. */
    public function adminIndex(Request $request)
    {
        $perPage = max(1, min((int) $request->input('per_page', 20), 100));

        $query = Conversation::with([
            'user:id,name,email,avatar_path',
            'latestMessage',
        ])->where('type', Conversation::TYPE_SUPPORT);

        // Archived threads are out of the way by default but never deleted.
        if (!$request->boolean('archived')) {
            $query->where('is_archived', false);
        }

        if ($request->boolean('unread')) {
            $query->whereHas('messages', fn($q) => $q
                ->where('from_admin', false)
                ->whereNull('read_at'));
        }

        if ($search = $request->input('search')) {
            $query->where(function ($q) use ($search) {
                $q->where('guest_name', 'like', "%{$search}%")
                    ->orWhere('guest_email', 'like', "%{$search}%")
                    ->orWhereHas('user', fn($u) => $u
                        ->where('name', 'like', "%{$search}%")
                        ->orWhere('phone', 'like', "%{$search}%")
                        ->orWhere('email', 'like', "%{$search}%"));
            });
        }

        $conversations = $query->recentFirst()->paginate($perPage);

        return response()->json([
            'success' => true,
            'data' => collect($conversations->items())
                ->map(fn($c) => $this->serialise($c, forAdmin: true))
                ->all(),
            'pagination' => [
                'total' => $conversations->total(),
                'per_page' => $conversations->perPage(),
                'current_page' => $conversations->currentPage(),
                'last_page' => $conversations->lastPage(),
                'from' => $conversations->firstItem(),
                'to' => $conversations->lastItem(),
            ],
            'meta' => [
                'unread_conversations' => self::unreadConversationCount(),
                'unread_messages' => (int) DB::table('messages')
                    ->join('conversations', 'conversations.id', '=', 'messages.conversation_id')
                    ->where('conversations.type', Conversation::TYPE_SUPPORT)
                    ->where('conversations.is_archived', false)
                    ->where('messages.from_admin', false)
                    ->whereNull('messages.read_at')
                    ->count(),
            ],
        ]);
    }

    /** GET /api/admin/conversations/{id} — one support thread. */
    public function adminShow($id)
    {
        $conversation = Conversation::with([
            'user:id,name,email,avatar_path',
            'messages.author:id,name,avatar_path',
        ])->where('type', Conversation::TYPE_SUPPORT)->findOrFail($id);

        return response()->json([
            'success' => true,
            'data' => $this->serialise($conversation, withMessages: true, forAdmin: true),
        ]);
    }

    /** POST /api/admin/conversations/{id}/reply */
    public function adminReply(Request $request, $id)
    {
        $validated = $request->validate([
            'body' => 'required|string|max:5000',
        ]);

        $conversation = Conversation::with('user')
            ->where('type', Conversation::TYPE_SUPPORT)
            ->findOrFail($id);

        $message = Message::create([
            'conversation_id' => $conversation->id,
            'user_id' => $request->user()->id,
            'body' => $validated['body'],
            'from_admin' => true,
        ]);

        $conversation->update(['last_message_at' => now()]);

        // Answering is reading: nothing in this thread is still waiting on the
        // administrator once they have replied to it.
        $conversation->messages()
            ->where('from_admin', false)
            ->whereNull('read_at')
            ->update(['read_at' => now()]);

        Notifier::messageFromAdmin($conversation, $message);

        return response()->json([
            'success' => true,
            'data' => $this->serialiseMessage($message->load('author'), $conversation),
        ], 201);
    }

    /** POST /api/admin/conversations/{id}/read */
    public function adminMarkRead(Request $request, $id)
    {
        $viewer = $request->user();
        $conversation = Conversation::where('type', Conversation::TYPE_SUPPORT)->findOrFail($id);

        $marked = $conversation->messages()
            ->where('from_admin', false)
            ->whereNull('read_at')
            ->update(['read_at' => now()]);

        \App\Services\RealtimeBroadcaster::emit(new \App\Events\ChatThreadRead(
            conversationId: (int) $conversation->id,
            readerId: (int) $viewer->id,
        ));
        \App\Services\RealtimeBroadcaster::emit(new \App\Events\UnreadCountsUpdated(
            userId: (int) $viewer->id,
            notifications: $viewer->unreadNotifications()->count(),
            messages: self::unreadTotalForUser($viewer),
        ));

        return response()->json(['success' => true, 'data' => ['marked' => $marked]]);
    }

    /** PATCH /api/admin/conversations/{id} — archive or restore support thread. */
    public function adminUpdate(Request $request, $id)
    {
        $validated = $request->validate([
            'is_archived' => 'required|boolean',
        ]);

        $conversation = Conversation::with('user')
            ->where('type', Conversation::TYPE_SUPPORT)
            ->findOrFail($id);
        $conversation->update(['is_archived' => $validated['is_archived']]);

        return response()->json([
            'success' => true,
            'message' => $validated['is_archived'] ? 'Archived.' : 'Restored.',
            'data' => $this->serialise($conversation->fresh()->load('user'), forAdmin: true),
        ]);
    }

    /** DELETE /api/admin/conversations/{id} */
    public function adminDestroy($id)
    {
        Conversation::where('type', Conversation::TYPE_SUPPORT)->findOrFail($id)->delete();

        return response()->json(['success' => true, 'message' => 'Conversation deleted.']);
    }

    // --------------------------------------------------- unified cross-account chat

    private function serialiseUnifiedMessage(
        Message $message,
        Conversation $conversation,
        User $viewer,
    ): array {
        $isMine = $conversation->isDirect()
            ? ($message->user_id === $viewer->id)
            : ($viewer->role === 'admin'
                ? $message->from_admin
                : (!$message->from_admin && $message->user_id === $viewer->id));

        return [
            'id' => $message->id,
            'conversation_id' => $conversation->id,
            'sender_id' => $message->user_id,
            'sender_name' => $message->author?->name
                ?? ($message->from_admin ? 'Support' : ($conversation->guest_name ?: 'Guest')),
            'sender_role' => $message->author?->role
                ?? ($message->from_admin ? 'admin' : 'guest'),
            'sender_avatar_url' => $message->author?->avatarUrl(),
            'body' => $message->body,
            'is_mine' => $isMine,
            'can_delete' => $isMine || $viewer->role === 'admin',
            'from_admin' => $message->from_admin,
            'read_at' => $message->read_at?->toIso8601String(),
            'created_at' => $message->created_at?->toIso8601String(),
        ];
    }

    private function serialiseUnifiedThread(
        Conversation $conversation,
        User $viewer,
        bool $withMessages = false,
        ?int $precomputedUnread = null,
    ): array {
        $counterpart = $conversation->counterpartFor($viewer);
        if ($conversation->relationLoaded('latestMessage')) {
            $latest = $conversation->latestMessage;
        } elseif ($conversation->relationLoaded('messages')) {
            $latest = $conversation->messages->last();
        } else {
            $latest = $conversation->messages()->latest('id')->first();
        }

        $title = $conversation->displayName($viewer);
        if ($conversation->isDirect() && $counterpart) {
            $subtitle = $counterpart->institution ?: $counterpart->email;
        } elseif ($conversation->isGuest()) {
            $subtitle = $conversation->guest_email ?: 'Guest';
        } elseif ($viewer->role === 'admin' && $counterpart) {
            $subtitle = $counterpart->email;
        } else {
            $subtitle = 'BRIN Admin Support';
        }

        $data = [
            'id' => $conversation->id,
            'type' => $conversation->type ?? Conversation::TYPE_SUPPORT,
            'title' => $title,
            'subtitle' => $subtitle,
            'is_guest' => $conversation->isGuest(),
            'guest_email' => $conversation->guest_email,
            'is_archived' => $conversation->is_archived,
            'counterpart' => $counterpart ? [
                'id' => $counterpart->id,
                'name' => $counterpart->name,
                'email' => $counterpart->email,
                'role' => $counterpart->role,
                'institution' => $counterpart->institution,
                'avatar_url' => $counterpart->avatarUrl(),
                'avatar_version' => $counterpart->avatarVersion(),
            ] : null,
            'preview' => $latest
                ? mb_strimwidth(trim(preg_replace('/\s+/', ' ', $latest->body) ?? ''), 0, 120, '...')
                : '',
            'unread' => $precomputedUnread ?? $conversation->unreadCountFor($viewer),
            'last_message_at' => $conversation->last_message_at?->toIso8601String(),
            'last_sender_id' => $latest?->user_id,
            'can_manage' => $viewer->role === 'admin' && $conversation->isSupport(),
            'can_delete' => $conversation->canAccess($viewer),
        ];

        if ($withMessages) {
            $data['messages'] = $conversation->messages
                ->map(fn($m) => $this->serialiseUnifiedMessage($m, $conversation, $viewer))
                ->all();
        }

        return $data;
    }

    /**
     * Batch-compute unread counts for a collection of conversations in 1-2 SQL
     * queries (eliminates the 6+N polling SQL storm).
     *
     * @param  \Illuminate\Support\Collection<int, Conversation>  $threads
     * @return array<int, int>
     */
    private function batchUnreadCounts($threads, User $viewer): array
    {
        if ($threads->isEmpty()) {
            return [];
        }

        $directIds = $threads->where('type', Conversation::TYPE_DIRECT)->pluck('id')->all();
        $supportIds = $threads->where('type', '!=', Conversation::TYPE_DIRECT)->pluck('id')->all();
        $counts = [];

        if ($directIds !== []) {
            $rows = DB::table('messages')
                ->selectRaw('conversation_id, COUNT(*) as cnt')
                ->whereIn('conversation_id', $directIds)
                ->whereNull('read_at')
                ->where(function ($q) use ($viewer) {
                    $q->whereNull('user_id')->orWhere('user_id', '!=', $viewer->id);
                })
                ->groupBy('conversation_id')
                ->pluck('cnt', 'conversation_id');
            foreach ($rows as $cid => $cnt) {
                $counts[(int) $cid] = (int) $cnt;
            }
        }

        if ($supportIds !== []) {
            $rows = DB::table('messages')
                ->selectRaw('conversation_id, COUNT(*) as cnt')
                ->whereIn('conversation_id', $supportIds)
                ->where('from_admin', $viewer->role !== 'admin')
                ->whereNull('read_at')
                ->groupBy('conversation_id')
                ->pluck('cnt', 'conversation_id');
            foreach ($rows as $cid => $cnt) {
                $counts[(int) $cid] = (int) $cnt;
            }
        }

        return $counts;
    }

    /** GET /api/chat/accounts — active accounts available to message. */
    public function chatAccounts(Request $request)
    {
        $viewer = $request->user();
        $search = trim((string) $request->input('search', ''));

        $query = User::query()
            ->where('is_active', true)
            ->where('id', '!=', $viewer->id)
            ->orderBy('name');

        if ($search !== '') {
            $query->where(function ($q) use ($search) {
                $q->where('name', 'like', "%{$search}%")
                    ->orWhere('email', 'like', "%{$search}%")
                    ->orWhere('institution', 'like', "%{$search}%");
            });
        }

        $accounts = $query->limit(100)->get()->map(fn(User $u) => [
            'id' => $u->id,
            'name' => $u->name,
            'first_name' => $u->first_name,
            'last_name' => $u->last_name,
            'email' => $u->email,
            'role' => $u->role,
            'institution' => $u->institution,
            'avatar_url' => $u->avatarUrl(),
        ])->all();

        return response()->json([
            'success' => true,
            'data' => $accounts,
        ]);
    }

    /** GET /api/chat/threads — unified inbox for any authenticated role. */
    public function chatThreads(Request $request)
    {
        $viewer = $request->user();
        $type = $request->input('type', 'all');
        $search = trim((string) $request->input('search', ''));
        $includeArchived = $request->boolean('archived');

        $query = Conversation::with([
            'user:id,name,email,role,institution,avatar_path',
            'recipient:id,name,email,role,institution,avatar_path',
            'latestMessage',
        ]);

        $archivedParam = $request->input('archived');
        if ($archivedParam === 'all') {
            // No archive filter
        } elseif ($request->boolean('archived')) {
            $query->where('is_archived', true);
        } else {
            $query->where('is_archived', false);
        }

        $query->where(function ($q) use ($viewer, $type) {
            if ($type !== 'support') {
                $q->orWhere(function ($direct) use ($viewer) {
                    $direct->where('type', Conversation::TYPE_DIRECT)
                        ->where(function ($p) use ($viewer) {
                            $p->where('user_id', $viewer->id)
                                ->orWhere('recipient_id', $viewer->id);
                        });
                });
            }

            if ($type !== 'direct') {
                $q->orWhere(function ($support) use ($viewer) {
                    $support->where('type', Conversation::TYPE_SUPPORT);
                    if ($viewer->role !== 'admin') {
                        $support->where('user_id', $viewer->id);
                    }
                });
            }
        });

        if ($search !== '') {
            $query->where(function ($q) use ($search) {
                $q->where('guest_name', 'like', "%{$search}%")
                    ->orWhere('guest_email', 'like', "%{$search}%")
                    ->orWhereHas('user', fn($u) => $u
                        ->where('name', 'like', "%{$search}%")
                        ->orWhere('email', 'like', "%{$search}%")
                        ->orWhere('institution', 'like', "%{$search}%"))
                    ->orWhereHas('recipient', fn($u) => $u
                        ->where('name', 'like', "%{$search}%")
                        ->orWhere('email', 'like', "%{$search}%")
                        ->orWhere('institution', 'like', "%{$search}%"));
            });
        }

        $threads = $query->recentFirst()->limit(100)->get();
        $unreadMap = $this->batchUnreadCounts($threads, $viewer);

        return response()->json([
            'success' => true,
            'data' => $threads
                ->map(fn($c) => $this->serialiseUnifiedThread($c, $viewer, false, $unreadMap[$c->id] ?? 0))
                ->all(),
            'meta' => [
                'unread_total' => self::unreadTotalForUser($viewer),
            ],
        ]);
    }

    /** POST /api/chat/threads — start or open a direct thread (or support thread). */
    public function startChatThread(Request $request)
    {
        $viewer = $request->user();
        $validated = $request->validate([
            'type' => 'nullable|in:direct,support',
            'recipient_id' => 'nullable|integer|exists:users,id',
        ]);

        $type = $validated['type'] ?? (!empty($validated['recipient_id']) ? Conversation::TYPE_DIRECT : Conversation::TYPE_SUPPORT);

        if ($type === Conversation::TYPE_SUPPORT) {
            $conversation = Conversation::firstOrCreate(
                ['type' => Conversation::TYPE_SUPPORT, 'user_id' => $viewer->id],
                ['last_message_at' => now()],
            );
        } else {
            $recipientId = (int) ($validated['recipient_id'] ?? 0);
            if ($recipientId <= 0 || $recipientId === $viewer->id) {
                return response()->json([
                    'success' => false,
                    'message' => 'Select another active account to message.',
                ], 422);
            }

            $recipient = User::where('id', $recipientId)->where('is_active', true)->first();
            if (!$recipient) {
                return response()->json([
                    'success' => false,
                    'message' => 'Recipient account is not active.',
                ], 404);
            }

            $pairKey = Conversation::directPairKey($viewer->id, $recipient->id);
            $conversation = Conversation::firstOrCreate(
                ['direct_pair_key' => $pairKey],
                [
                    'type' => Conversation::TYPE_DIRECT,
                    'user_id' => min($viewer->id, $recipient->id),
                    'recipient_id' => max($viewer->id, $recipient->id),
                    'last_message_at' => now(),
                ],
            );
        }

        $conversation->load([
            'user:id,name,email,role,institution,avatar_path',
            'recipient:id,name,email,role,institution,avatar_path',
            'messages.author:id,name,role,avatar_path',
        ]);

        return response()->json([
            'success' => true,
            'data' => $this->serialiseUnifiedThread($conversation, $viewer, withMessages: true),
        ], 201);
    }

    /** GET /api/chat/threads/{id} — load one thread with unified messages (supports ?after_id=). */
    public function showChatThread(Request $request, $id)
    {
        $viewer = $request->user();
        $afterId = (int) $request->input('after_id', 0);

        $conversation = Conversation::with([
            'user:id,name,email,role,institution,avatar_path',
            'recipient:id,name,email,role,institution,avatar_path',
            'messages' => function ($q) use ($afterId) {
                if ($afterId > 0) {
                    $q->where('id', '>', $afterId);
                }
                $q->with('author:id,name,role,avatar_path')->orderBy('id');
            },
        ])->findOrFail($id);

        if (!$conversation->canAccess($viewer)) {
            return response()->json(['success' => false, 'message' => 'Forbidden.'], 403);
        }

        $unreadMap = $this->batchUnreadCounts(collect([$conversation]), $viewer);

        return response()->json([
            'success' => true,
            'data' => $this->serialiseUnifiedThread($conversation, $viewer, true, $unreadMap[$conversation->id] ?? 0),
        ]);
    }

    /** POST /api/chat/threads/{id}/messages — send a message in any accessible thread. */
    public function sendChatMessage(Request $request, $id)
    {
        $validated = $request->validate([
            'body' => 'required|string|max:5000',
        ]);

        $viewer = $request->user();
        $conversation = Conversation::with(['user', 'recipient'])->findOrFail($id);

        if (!$conversation->canAccess($viewer)) {
            return response()->json(['success' => false, 'message' => 'Forbidden.'], 403);
        }

        $fromAdmin = $conversation->isDirect()
            ? ($viewer->role === 'admin')
            : ($viewer->role === 'admin');

        $message = Message::create([
            'conversation_id' => $conversation->id,
            'user_id' => $viewer->id,
            'body' => $validated['body'],
            'from_admin' => $fromAdmin,
        ]);

        $conversation->update([
            'last_message_at' => now(),
            'is_archived' => false,
        ]);

        if ($conversation->isDirect()) {
            $conversation->messages()
                ->whereNull('read_at')
                ->where(function ($q) use ($viewer) {
                    $q->whereNull('user_id')->orWhere('user_id', '!=', $viewer->id);
                })
                ->update(['read_at' => now()]);

            $recipient = $conversation->counterpartFor($viewer);
            if ($recipient) {
                Notifier::directMessage($recipient, $viewer, $conversation, $message);
            }
        } elseif ($viewer->role === 'admin') {
            $conversation->messages()
                ->where('from_admin', false)
                ->whereNull('read_at')
                ->update(['read_at' => now()]);

            Notifier::messageFromAdmin($conversation, $message);
        } else {
            Notifier::messageFromUser($conversation->fresh()->load('user'), $message);
        }

        $payload = $this->serialiseUnifiedMessage(
            $message->load('author:id,name,role,avatar_path'),
            $conversation,
            $viewer,
        );

        $notifyIds = [];
        if ($conversation->isDirect()) {
            $notifyIds = array_filter([(int) $conversation->user_id, (int) $conversation->recipient_id]);
        } else {
            if ($conversation->user_id) {
                $notifyIds[] = (int) $conversation->user_id;
            }
            foreach (User::where('role', 'admin')->where('is_active', true)->pluck('id') as $aid) {
                $notifyIds[] = (int) $aid;
            }
        }
        \App\Services\RealtimeBroadcaster::emit(new \App\Events\ChatMessageSent(
            conversationId: (int) $conversation->id,
            message: $payload,
            notifyUserIds: $notifyIds,
        ));

        return response()->json([
            'success' => true,
            'data' => $payload,
        ], 201);
    }

    /** POST /api/chat/threads/{id}/read — mark other side's messages as read. */
    public function markChatThreadRead(Request $request, $id)
    {
        $viewer = $request->user();
        $conversation = Conversation::findOrFail($id);

        if (!$conversation->canAccess($viewer)) {
            return response()->json(['success' => false, 'message' => 'Forbidden.'], 403);
        }

        if ($conversation->isDirect()) {
            $marked = $conversation->messages()
                ->whereNull('read_at')
                ->where(function ($q) use ($viewer) {
                    $q->whereNull('user_id')->orWhere('user_id', '!=', $viewer->id);
                })
                ->update(['read_at' => now()]);
        } else {
            $marked = $conversation->messages()
                ->where('from_admin', $viewer->role !== 'admin')
                ->whereNull('read_at')
                ->update(['read_at' => now()]);
        }

        \App\Services\RealtimeBroadcaster::emit(new \App\Events\ChatThreadRead(
            conversationId: (int) $conversation->id,
            readerId: (int) $viewer->id,
        ));
        \App\Services\RealtimeBroadcaster::emit(new \App\Events\UnreadCountsUpdated(
            userId: (int) $viewer->id,
            notifications: $viewer->unreadNotifications()->count(),
            messages: self::unreadTotalForUser($viewer),
        ));

        return response()->json(['success' => true, 'data' => ['marked' => $marked]]);
    }

    /** DELETE /api/chat/threads/{id} — delete an accessible conversation thread. */
    public function deleteChatThread(Request $request, $id)
    {
        $viewer = $request->user();
        $conversation = Conversation::findOrFail($id);

        if (!$conversation->canAccess($viewer)) {
            return response()->json(['success' => false, 'message' => 'Forbidden.'], 403);
        }

        $conversation->messages()->delete();
        $conversation->delete();

        \App\Services\RealtimeBroadcaster::emit(new \App\Events\ChatMessageDeleted(
            conversationId: (int) $id,
            messageId: 0,
            threadDeleted: true,
        ));

        return response()->json([
            'success' => true,
            'message' => 'Conversation deleted.',
            'data' => ['id' => (int) $id],
        ]);
    }

    /** DELETE /api/chat/threads/{id}/messages/{messageId} — delete a single message. */
    public function deleteChatMessage(Request $request, $id, $messageId)
    {
        $viewer = $request->user();
        $conversation = Conversation::findOrFail($id);

        if (!$conversation->canAccess($viewer)) {
            return response()->json(['success' => false, 'message' => 'Forbidden.'], 403);
        }

        $message = $conversation->messages()->where('id', $messageId)->firstOrFail();

        $isMine = $conversation->isDirect()
            ? ($message->user_id === $viewer->id)
            : ($viewer->role === 'admin'
                ? $message->from_admin
                : (!$message->from_admin && $message->user_id === $viewer->id));

        if (!$isMine && $viewer->role !== 'admin') {
            return response()->json(['success' => false, 'message' => 'Forbidden.'], 403);
        }

        $message->delete();

        $latestAt = $conversation->messages()->max('created_at');
        $conversation->update([
            'last_message_at' => $latestAt ?? $conversation->created_at,
        ]);

        \App\Services\RealtimeBroadcaster::emit(new \App\Events\ChatMessageDeleted(
            conversationId: (int) $conversation->id,
            messageId: (int) $messageId,
            threadDeleted: false,
        ));

        return response()->json([
            'success' => true,
            'message' => 'Message deleted.',
            'data' => [
                'id' => (int) $messageId,
                'conversation_id' => $conversation->id,
            ],
        ]);
    }

    // --------------------------------------------------------------- helpers

    /**
     * Support threads holding at least one message an administrator has not read.
     */
    public static function unreadConversationCount(): int
    {
        return (int) DB::table('messages')
            ->join('conversations', 'conversations.id', '=', 'messages.conversation_id')
            ->where('conversations.type', Conversation::TYPE_SUPPORT)
            ->where('conversations.is_archived', false)
            ->where('messages.from_admin', false)
            ->whereNull('messages.read_at')
            ->distinct()
            ->count('messages.conversation_id');
    }

    /**
     * Combined unread message count (direct + support) for the authenticated user,
     * consistently counted in messages across all roles and excluding archived threads.
     */
    public static function unreadTotalForUser(User $user): int
    {
        $directUnread = (int) DB::table('messages')
            ->join('conversations', 'conversations.id', '=', 'messages.conversation_id')
            ->where('conversations.type', Conversation::TYPE_DIRECT)
            ->where('conversations.is_archived', false)
            ->where(function ($q) use ($user) {
                $q->where('conversations.user_id', $user->id)
                    ->orWhere('conversations.recipient_id', $user->id);
            })
            ->whereNull('messages.read_at')
            ->where(function ($q) use ($user) {
                $q->whereNull('messages.user_id')
                    ->orWhere('messages.user_id', '!=', $user->id);
            })
            ->count();

        if ($user->role === 'admin') {
            $supportUnread = (int) DB::table('messages')
                ->join('conversations', 'conversations.id', '=', 'messages.conversation_id')
                ->where('conversations.type', Conversation::TYPE_SUPPORT)
                ->where('conversations.is_archived', false)
                ->where('messages.from_admin', false)
                ->whereNull('messages.read_at')
                ->count();

            return $directUnread + $supportUnread;
        }

        $supportUnread = (int) Message::whereNull('read_at')
            ->where('from_admin', true)
            ->whereIn(
                'conversation_id',
                Conversation::where('type', Conversation::TYPE_SUPPORT)
                    ->where('is_archived', false)
                    ->where('user_id', $user->id)
                    ->select('id'),
            )
            ->count();

        return $directUnread + $supportUnread;
    }
}
