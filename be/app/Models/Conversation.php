<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model as EloquentModel;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Database\Eloquent\Relations\HasOne;

/**
 * One thread between a person and the administrators.
 *
 * There is exactly one per account — support here is a conversation, not a
 * queue of tickets, so a researcher with a second problem simply keeps typing
 * in the same thread. Someone who cannot sign in gets a thread of their own
 * carrying the name and address they gave.
 */
class Conversation extends EloquentModel
{
    public const TYPE_SUPPORT = 'support';
    public const TYPE_DIRECT = 'direct';

    protected $fillable = [
        'type',
        'user_id',
        'recipient_id',
        'direct_pair_key',
        'guest_name',
        'guest_email',
        'last_message_at',
        'is_archived',
    ];

    protected $casts = [
        'is_archived' => 'boolean',
        'last_message_at' => 'datetime',
        'created_at' => 'datetime',
        'updated_at' => 'datetime',
    ];

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function recipient(): BelongsTo
    {
        return $this->belongsTo(User::class, 'recipient_id');
    }

    public function messages(): HasMany
    {
        return $this->hasMany(Message::class)->orderBy('created_at')->orderBy('id');
    }

    /** Powers the inbox preview line without loading every message. */
    public function latestMessage(): HasOne
    {
        return $this->hasOne(Message::class)->latestOfMany();
    }

    public function isDirect(): bool
    {
        return $this->type === self::TYPE_DIRECT;
    }

    public function isSupport(): bool
    {
        return !$this->isDirect();
    }

    /** Deterministic unique key for any pair of users regardless of order. */
    public static function directPairKey(int $userA, int $userB): string
    {
        return min($userA, $userB) . ':' . max($userA, $userB);
    }

    /** Raised from the sign-in page, so there is nobody to reply to in-app. */
    public function isGuest(): bool
    {
        return $this->isSupport() && $this->user_id === null;
    }

    /** Whether the given account is allowed to read/reply in this thread. */
    public function canAccess(User $viewer): bool
    {
        if ($this->isDirect()) {
            return $this->user_id === $viewer->id || $this->recipient_id === $viewer->id;
        }

        return $viewer->role === 'admin' || $this->user_id === $viewer->id;
    }

    /** The other account in this conversation from $viewer's perspective. */
    public function counterpartFor(User $viewer): ?User
    {
        if ($this->isDirect()) {
            return $this->user_id === $viewer->id ? $this->recipient : $this->user;
        }

        if ($viewer->role === 'admin') {
            return $this->user;
        }

        return null;
    }

    /** Whoever is on the other end of this thread, as a name to show. */
    public function displayName(?User $viewer = null): string
    {
        if ($this->isDirect() && $viewer) {
            $other = $this->counterpartFor($viewer);
            if ($other) {
                return $other->name;
            }
        }

        if ($this->isGuest()) {
            return $this->guest_name ?: 'Guest';
        }

        if ($viewer && $this->isSupport() && $viewer->role !== 'admin') {
            return 'IT Support';
        }

        return $this->user?->name ?? "User #{$this->user_id}";
    }

    /** Messages from the person, still unread by an administrator. */
    public function unreadForAdmin(): int
    {
        return $this->messages()
            ->where('from_admin', false)
            ->whereNull('read_at')
            ->count();
    }

    /** Replies from an administrator, still unread by the person. */
    public function unreadForUser(): int
    {
        return $this->messages()
            ->where('from_admin', true)
            ->whereNull('read_at')
            ->count();
    }

    /** Unread messages awaiting $viewer across both direct & support threads. */
    public function unreadCountFor(User $viewer): int
    {
        if ($this->isDirect()) {
            return $this->messages()
                ->whereNull('read_at')
                ->where(function ($q) use ($viewer) {
                    $q->whereNull('user_id')->orWhere('user_id', '!=', $viewer->id);
                })
                ->count();
        }

        return $viewer->role === 'admin'
            ? $this->unreadForAdmin()
            : $this->unreadForUser();
    }

    /** Newest activity first — the only order an inbox is ever read in. */
    public function scopeRecentFirst(Builder $query): Builder
    {
        return $query->orderByDesc('last_message_at')->orderByDesc('id');
    }

    /**
     * Hand a signed-in account any threads it wrote before it could sign in.
     *
     * @return int how many threads were adopted
     */
    public static function adoptGuestThreadsFor(User $user): int
    {
        $guestThreads = static::where('type', self::TYPE_SUPPORT)
            ->whereNull('user_id')
            ->where('guest_email', $user->email)
            ->orderBy('id')
            ->get();

        if ($guestThreads->isEmpty()) {
            return 0;
        }

        $own = static::firstOrCreate(
            ['type' => self::TYPE_SUPPORT, 'user_id' => $user->id],
            ['last_message_at' => now()],
        );

        foreach ($guestThreads as $thread) {
            Message::where('conversation_id', $thread->id)
                ->update(['conversation_id' => $own->id]);

            $thread->delete();
        }

        $own->update([
            'last_message_at' => $own->messages()->max('created_at') ?? now(),
            'is_archived' => false,
        ]);

        return $guestThreads->count();
    }
}
