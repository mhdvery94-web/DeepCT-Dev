<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model as EloquentModel;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Support\Facades\Cache;

/**
 * One research news item, shown on the landing page slideshow.
 */
class NewsPost extends EloquentModel
{
    public const PUBLIC_CACHE_VERSION_KEY = 'news:public:version';

    protected static function booted(): void
    {
        static::saved(static fn () => self::bumpPublicCacheVersion());
        static::deleted(static fn () => self::bumpPublicCacheVersion());
    }

    public static function publicCacheVersion(): int
    {
        try {
            return (int) Cache::get(self::PUBLIC_CACHE_VERSION_KEY, 1);
        } catch (\Throwable) {
            return 1;
        }
    }

    public static function bumpPublicCacheVersion(): void
    {
        try {
            $next = self::publicCacheVersion() + 1;
            Cache::forever(self::PUBLIC_CACHE_VERSION_KEY, $next);
        } catch (\Throwable) {
            // Never block writes if cache backend is momentarily unreachable.
        }
    }
    protected $fillable = [
        'title',
        'summary',
        'body',
        'image_path',
        'image_mime',
        'video_path',
        'video_mime',
        'video_size_bytes',
        'is_published',
        'published_at',
        'sort_order',
        'created_by',
    ];

    protected $casts = [
        'is_published' => 'boolean',
        'published_at' => 'datetime',
        'sort_order' => 'integer',
    ];

    /** Image types accepted on upload. No GD or Imagick here, so nothing is
     * re-encoded — the file is stored exactly as it arrived, which is why the
     * list is narrow and the size limit matters. */
    public const IMAGE_MIMES = ['image/jpeg', 'image/png', 'image/webp'];

    /** 4 MB. A landing-page slide does not need more, and nothing on this
     * machine can shrink an oversized upload. */
    public const MAX_IMAGE_BYTES = 4 * 1024 * 1024;

    /**
     * Video types accepted on upload.
     *
     * Two, and `video/quicktime` deliberately not among them: Chrome on
     * Android will not play a `.mov` without transcoding, and nothing on this
     * machine can transcode. Same reason the image list is narrow.
     */
    public const VIDEO_MIMES = ['video/mp4', 'video/webm'];

    /** 50 MB. Roughly three to four minutes — long enough for an activity
     * clip, short enough that fifty viewers is 2.5 GB of VPS bandwidth
     * rather than five. */
    public const MAX_VIDEO_BYTES = 50 * 1024 * 1024;

    public function author(): BelongsTo
    {
        return $this->belongsTo(User::class, 'created_by');
    }

    /** What the public may see. */
    public function scopePublished(Builder $query): Builder
    {
        return $query->where('is_published', true);
    }

    /**
     * Slideshow order: manual `sort_order` first, newest publish date after.
     *
     * Applied identically in the public and admin lists so the admin sees the
     * order the visitor will get.
     */
    public function scopeInSlideOrder(Builder $query): Builder
    {
        return $query
            ->orderBy('sort_order')
            ->orderByDesc('published_at')
            ->orderByDesc('id');
    }

    public function hasImage(): bool
    {
        return $this->image_path !== null;
    }

    public function hasVideo(): bool
    {
        return $this->video_path !== null;
    }
}
