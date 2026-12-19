<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use App\Models\NewsPost;
use Illuminate\Http\Request;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Symfony\Component\HttpFoundation\BinaryFileResponse;

/**
 * Research news for the landing page.
 *
 * Two audiences: the public sees published posts only, an administrator sees
 * and edits everything. The split is enforced by which method the route
 * reaches, not by a flag in the payload.
 */
class NewsController extends Controller
{
    /** Where uploaded photos live on the local disk. */
    private const IMAGE_DIR = 'news';

    /** Images heavier than this (or wider than MAX_IMAGE_WIDTH) get WebP-optimized when GD is available. */
    private const OPTIMIZE_MIN_BYTES = 100 * 1024;
    private const MAX_IMAGE_WIDTH = 1600;
    private const WEBP_QUALITY = 82;
    private const PUBLIC_CACHE_TTL_SECONDS = 300;

    private function mediaVersion(NewsPost $post): string
    {
        return substr(md5(($post->image_path ?? '') . '|' . ($post->video_path ?? '')), 0, 8);
    }

    private function serialise(NewsPost $post, bool $forAdmin = false): array
    {
        $data = [
            'id' => $post->id,
            'title' => $post->title,
            'summary' => $post->summary,
            'body' => $post->body,
            'has_image' => $post->hasImage(),
            // Relative to the API root; the client prefixes its base URL.
            'image_url' => $post->hasImage() ? "/news/{$post->id}/image" : null,
            'has_video' => $post->hasVideo(),
            'video_url' => $post->hasVideo() ? "/news/{$post->id}/video" : null,
            'media_version' => ($post->hasImage() || $post->hasVideo()) ? $this->mediaVersion($post) : null,
            // Shown beside the play button. 50 MB on a slow connection is
            // worth knowing about before you start it, which is why this has
            // no counterpart on the image.
            'video_size_bytes' => $post->video_size_bytes,
            'published_at' => $post->published_at?->toIso8601String(),
            'sort_order' => $post->sort_order,
        ];

        if ($forAdmin) {
            $data['is_published'] = $post->is_published;
            $data['created_at'] = $post->created_at?->toIso8601String();
            $data['updated_at'] = $post->updated_at?->toIso8601String();
            $data['author'] = $post->relationLoaded('author') && $post->author
                ? $post->author->name
                : null;
        }

        return $data;
    }

    // ------------------------------------------------------------- public

    /**
     * GET /api/news — published posts, in slideshow order.
     *
     * Not paginated: the landing page shows all of them in a carousel, and a
     * research group publishing enough news to need pages is a problem worth
     * having first.
     */
    public function index(Request $request)
    {
        $limit = max(1, min((int) $request->input('limit', 20), 50));
        $cacheKey = 'news:public:list:v' . NewsPost::publicCacheVersion() . ':limit' . $limit;

        $data = Cache::remember($cacheKey, self::PUBLIC_CACHE_TTL_SECONDS, function () use ($limit) {
            return NewsPost::published()
                ->inSlideOrder()
                ->limit($limit)
                ->get()
                ->map(fn($p) => $this->serialise($p))
                ->all();
        });

        return response()->json([
            'success' => true,
            'data' => $data,
        ])->header('Cache-Control', 'public, max-age=60, stale-while-revalidate=300');
    }

    /** A stable public article URL; drafts remain private even with a token. */
    public function publishedShow($id)
    {
        $cacheKey = 'news:public:show:v' . NewsPost::publicCacheVersion() . ':id' . (int) $id;

        $payload = Cache::remember($cacheKey, self::PUBLIC_CACHE_TTL_SECONDS, function () use ($id) {
            $post = NewsPost::published()->find($id);

            return $post ? $this->serialise($post) : null;
        });

        if ($payload === null) {
            abort(404);
        }

        return response()->json(['success' => true, 'data' => $payload])
            ->header('Cache-Control', 'public, max-age=60, stale-while-revalidate=300');
    }

    /**
     * GET /api/news/{id}/image — the photo itself.
     *
     * Public for a published post. An unpublished one is only served to an
     * administrator, so a draft cannot be found by guessing ids — the route
     * carries no auth middleware, but the token is still resolved when one is
     * sent, which is what makes the admin preview work.
     */
    public function image(Request $request, $id)
    {
        $post = NewsPost::findOrFail($id);

        if (!$post->is_published) {
            $user = $request->user() ?? auth('sanctum')->user();

            if (!$user || !$user->is_active || $user->must_change_password || $user->role !== 'admin') {
                abort(404);
            }
        }

        if (!$post->hasImage() || !Storage::exists($post->image_path)) {
            abort(404);
        }

        return $this->streamMediaFile(
            $request,
            $post,
            $post->image_path,
            $post->image_mime ?? 'application/octet-stream',
        );
    }

    /**
     * GET /api/news/{id}/video — the clip itself.
     *
     * Same visibility rule as the photo: public for a published post, admin
     * only for a draft, so a draft cannot be found by guessing ids.
     *
     * `response()->file()` returns a Symfony BinaryFileResponse, which
     * answers Range requests on its own — verified: a `Range: bytes=0-99`
     * against the image endpoint returns 206 with a correct Content-Range.
     * That is what lets a player seek, and it is why there is no range
     * handling written here.
     */
    public function video(Request $request, $id)
    {
        $post = NewsPost::findOrFail($id);

        if (!$post->is_published) {
            $user = $request->user() ?? auth('sanctum')->user();

            if (!$user || !$user->is_active || $user->must_change_password || $user->role !== 'admin') {
                abort(404);
            }
        }

        if (!$post->hasVideo() || !Storage::exists($post->video_path)) {
            abort(404);
        }

        // Zero-copy offload to Caddy when behind self-hosted reverse proxy
        // so 50 MB video streams never occupy RoadRunner PHP RAM.
        if (
            $post->is_published
            && $request->header('X-DeepCT-Accel') === '1'
            && ($accelHeader = (string) env('DOWNLOAD_ACCEL_HEADER', '')) !== ''
        ) {
            $cacheControl = $request->query('v') === $this->mediaVersion($post)
                ? 'public, max-age=86400, s-maxage=604800, immutable'
                : 'public, max-age=3600, stale-while-revalidate=86400';

            return response('', 200, [
                $accelHeader => '/' . ltrim($post->video_path, '/'),
                'Content-Type' => $post->video_mime ?? 'application/octet-stream',
                'Cache-Control' => $cacheControl,
            ]);
        }

        return $this->streamMediaFile(
            $request,
            $post,
            $post->video_path,
            $post->video_mime ?? 'application/octet-stream',
        );
    }

    /**
     * Stream an image or video with O(1) ETag, Last-Modified, 304 support,
     * and safe Cache-Control (immutable when version-pinned, no-store for drafts).
     */
    private function streamMediaFile(
        Request $request,
        NewsPost $post,
        string $relativePath,
        string $mimeType,
    ): BinaryFileResponse {
        $fullPath = Storage::path($relativePath);
        $fileSize = @filesize($fullPath) ?: 0;
        $fileMtime = @filemtime($fullPath) ?: 0;
        $etag = md5($relativePath . ':' . $fileSize . ':' . $fileMtime);

        if (!$post->is_published) {
            $cacheControl = 'private, no-store';
        } elseif ($request->query('v') === $this->mediaVersion($post)) {
            $cacheControl = 'public, max-age=86400, s-maxage=604800, immutable';
        } else {
            $cacheControl = 'public, max-age=3600, stale-while-revalidate=86400';
        }

        $response = response()->file($fullPath, [
            'Content-Type' => $mimeType,
            'Cache-Control' => $cacheControl,
        ]);
        $response->setEtag($etag);
        $response->setAutoLastModified();

        if (!$request->headers->has('Range')) {
            $response->isNotModified($request);
        }

        return $response;
    }

    // -------------------------------------------------------------- admin

    /** GET /api/admin/news — everything, drafts included. */
    public function adminIndex(Request $request)
    {
        $perPage = max(1, min((int) $request->input('per_page', 15), 100));

        $query = NewsPost::with('author:id,name');

        if ($request->filled('status')) {
            $query->where('is_published', $request->input('status') === 'published');
        }

        if ($search = $request->input('search')) {
            $query->where('title', 'like', "%{$search}%");
        }

        $posts = $query->inSlideOrder()->paginate($perPage);

        return response()->json([
            'success' => true,
            'data' => collect($posts->items())
                ->map(fn($p) => $this->serialise($p, forAdmin: true))
                ->all(),
            'pagination' => [
                'total' => $posts->total(),
                'per_page' => $posts->perPage(),
                'current_page' => $posts->currentPage(),
                'last_page' => $posts->lastPage(),
                'from' => $posts->firstItem(),
                'to' => $posts->lastItem(),
            ],
            'meta' => [
                'published_count' => NewsPost::published()->count(),
                'draft_count' => NewsPost::where('is_published', false)->count(),
            ],
        ]);
    }

    /** POST /api/admin/news — multipart, because it may carry a photo. */
    public function store(Request $request)
    {
        $validated = $this->validatePayload($request, creating: true);

        $post = new NewsPost([
            'title' => $validated['title'],
            'summary' => $validated['summary'],
            'body' => $validated['body'] ?? null,
            'sort_order' => (int) ($validated['sort_order'] ?? 0),
            'created_by' => $request->user()->id,
        ]);

        $this->applyPublishFlag($post, $request);
        $this->storeImage($post, $request);

        $post->save();

        \App\Models\UserActivity::create([
            'user_id' => $request->user()->id,
            'activity_type' => 'news_created',
            'description' => "Created research news: {$post->title}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => ['news_post_id' => $post->id],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Post created.',
            'data' => $this->serialise($post->fresh()->load('author'), forAdmin: true),
        ], 201);
    }

    /** GET /api/admin/news/{id} */
    public function show($id)
    {
        $post = NewsPost::with('author:id,name')->findOrFail($id);

        return response()->json([
            'success' => true,
            'data' => $this->serialise($post, forAdmin: true),
        ]);
    }

    /**
     * POST /api/admin/news/{id} — update.
     *
     * POST rather than PUT on purpose: a photo arrives as multipart, and PHP
     * does not populate `$_FILES` for PUT. `_method=PUT` would work too, but
     * only by round-tripping through the same POST.
     */
    public function update(Request $request, $id)
    {
        $post = NewsPost::findOrFail($id);
        $validated = $this->validatePayload($request, creating: false);

        foreach (['title', 'summary', 'body'] as $field) {
            if (array_key_exists($field, $validated)) {
                $post->{$field} = $validated[$field];
            }
        }

        if (array_key_exists('sort_order', $validated)) {
            $post->sort_order = (int) $validated['sort_order'];
        }

        $this->applyPublishFlag($post, $request);
        $this->storeImage($post, $request);

        if ($request->boolean('remove_image')) {
            $this->deleteImage($post);
            $post->image_path = null;
            $post->image_mime = null;
        }

        if ($request->boolean('remove_video')) {
            $this->deleteVideo($post);
            $post->video_path = null;
            $post->video_mime = null;
            $post->video_size_bytes = null;
        }

        $post->save();

        \App\Models\UserActivity::create([
            'user_id' => $request->user()->id,
            'activity_type' => 'news_updated',
            'description' => "Updated research news: {$post->title}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => ['news_post_id' => $post->id],
        ]);

        return response()->json([
            'success' => true,
            'message' => 'Post updated.',
            'data' => $this->serialise($post->fresh()->load('author'), forAdmin: true),
        ]);
    }

    /** PATCH /api/admin/news/{id}/toggle — the on/off switch. */
    public function toggle(Request $request, $id)
    {
        $post = NewsPost::findOrFail($id);

        $post->is_published = !$post->is_published;
        // Recorded on first publish only, so re-publishing an old post does
        // not push it to the front of the slideshow.
        $post->published_at ??= $post->is_published ? now() : null;
        $post->save();

        \App\Models\UserActivity::create([
            'user_id' => $request->user()->id,
            'activity_type' => 'news_toggled',
            'description' => ($post->is_published ? 'Published' : 'Unpublished') . " research news: {$post->title}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => ['news_post_id' => $post->id, 'is_published' => $post->is_published],
        ]);

        return response()->json([
            'success' => true,
            'message' => $post->is_published ? 'Post published.' : 'Post hidden.',
            'data' => $this->serialise($post->fresh()->load('author'), forAdmin: true),
        ]);
    }

    /** DELETE /api/admin/news/{id} */
    public function destroy(Request $request, $id)
    {
        $post = NewsPost::findOrFail($id);
        $title = $post->title;
        $postId = $post->id;

        $this->deleteImage($post);
        $this->deleteVideo($post);
        $post->delete();

        \App\Models\UserActivity::create([
            'user_id' => $request->user()->id,
            'activity_type' => 'news_deleted',
            'description' => "Deleted research news: {$title}",
            'ip_address' => $request->ip(),
            'user_agent' => $request->userAgent(),
            'metadata' => ['news_post_id' => $postId],
        ]);

        return response()->json(['success' => true, 'message' => 'Post deleted.']);
    }

    // ------------------------------------------------------------ helpers

    private function validatePayload(Request $request, bool $creating): array
    {
        return $request->validate([
            'title' => ($creating ? 'required' : 'sometimes|required') . '|string|max:200',
            'summary' => ($creating ? 'required' : 'sometimes|required') . '|string|max:500',
            'body' => 'nullable|string|max:20000',
            'sort_order' => 'nullable|integer|min:0|max:9999',
            'is_published' => 'nullable|boolean',
            'remove_image' => 'nullable|boolean',
            'remove_video' => 'nullable|boolean',
            'image' => [
                'nullable',
                'file',
                'max:' . (NewsPost::MAX_IMAGE_BYTES / 1024),
                'mimetypes:' . implode(',', NewsPost::IMAGE_MIMES),
            ],
        ]);
    }

    private function applyPublishFlag(NewsPost $post, Request $request): void
    {
        if (!$request->has('is_published')) {
            return;
        }

        $post->is_published = $request->boolean('is_published');
        $post->published_at ??= $post->is_published ? now() : null;
    }

    /**
     * Save an uploaded photo, replacing any previous one.
     *
     * When PHP GD with WebP support is available, heavy (>100 KB) or oversized
     * (>1600px wide) uploads are resized and compressed to WebP so landing-page
     * slides load quickly over mobile/tunnel connections. Tiny uploads or hosts
     * without GD fall back cleanly to byte-for-byte storage.
     */
    private function storeImage(NewsPost $post, Request $request): void
    {
        if (!$request->hasFile('image')) {
            return;
        }

        $this->deleteImage($post);

        $file = $request->file('image');
        $optimized = $this->tryOptimizeImageToWebp($file);

        if ($optimized !== null) {
            $post->image_path = $optimized['path'];
            $post->image_mime = 'image/webp';

            return;
        }

        $path = $file->store(self::IMAGE_DIR);

        $post->image_path = $path;
        $post->image_mime = $file->getMimeType();
    }

    /**
     * Convert heavy or oversized JPEG/PNG/WebP uploads into a resized WebP.
     * Returns ['path' => string] on improvement, or null to keep the original.
     */
    private function tryOptimizeImageToWebp(UploadedFile $file): ?array
    {
        if (!extension_loaded('gd') || !function_exists('imagewebp')) {
            return null;
        }

        $realPath = $file->getRealPath();
        if (!$realPath || !is_readable($realPath)) {
            return null;
        }

        $originalBytes = @filesize($realPath) ?: 0;
        $info = @getimagesize($realPath);
        if (!$info || empty($info[0]) || empty($info[1])) {
            return null;
        }

        [$width, $height] = [(int) $info[0], (int) $info[1]];
        $needsResize = $width > self::MAX_IMAGE_WIDTH;
        if (!$needsResize && $originalBytes < self::OPTIMIZE_MIN_BYTES) {
            return null;
        }

        $mime = $file->getMimeType();
        $source = match ($mime) {
            'image/jpeg' => @imagecreatefromjpeg($realPath),
            'image/png' => @imagecreatefrompng($realPath),
            'image/webp' => function_exists('imagecreatefromwebp') ? @imagecreatefromwebp($realPath) : false,
            default => false,
        };

        if (!$source) {
            return null;
        }

        // Respect camera EXIF orientation for JPEGs before resizing.
        if ($mime === 'image/jpeg' && function_exists('exif_read_data')) {
            $exif = @exif_read_data($realPath);
            $orientation = (int) ($exif['Orientation'] ?? 1);
            $rotated = match ($orientation) {
                3 => @imagerotate($source, 180, 0),
                6 => @imagerotate($source, -90, 0),
                8 => @imagerotate($source, 90, 0),
                default => false,
            };
            if ($rotated) {
                imagedestroy($source);
                $source = $rotated;
                $width = imagesx($source);
                $height = imagesy($source);
                $needsResize = $width > self::MAX_IMAGE_WIDTH;
            }
        }

        $target = $source;
        if ($needsResize) {
            $newWidth = self::MAX_IMAGE_WIDTH;
            $newHeight = max(1, (int) round($height * ($newWidth / $width)));
            $canvas = imagecreatetruecolor($newWidth, $newHeight);
            imagealphablending($canvas, false);
            imagesavealpha($canvas, true);
            $transparent = imagecolorallocatealpha($canvas, 0, 0, 0, 127);
            imagefilledrectangle($canvas, 0, 0, $newWidth, $newHeight, $transparent);
            imagecopyresampled($canvas, $source, 0, 0, 0, 0, $newWidth, $newHeight, $width, $height);
            imagedestroy($source);
            $target = $canvas;
        } elseif (!imageistruecolor($target)) {
            imagepalettetotruecolor($target);
            imagealphablending($target, true);
            imagesavealpha($target, true);
        }

        $tmpWebp = tempnam(sys_get_temp_dir(), 'newswebp');
        if (!$tmpWebp) {
            imagedestroy($target);

            return null;
        }

        $ok = @imagewebp($target, $tmpWebp, self::WEBP_QUALITY);
        imagedestroy($target);

        if (!$ok || !is_readable($tmpWebp)) {
            @unlink($tmpWebp);

            return null;
        }

        $webpBytes = @filesize($tmpWebp) ?: 0;
        if ($webpBytes <= 0 || (!$needsResize && $webpBytes >= $originalBytes)) {
            @unlink($tmpWebp);

            return null;
        }

        $relativePath = self::IMAGE_DIR . '/' . Str::random(40) . '.webp';
        $stored = Storage::put($relativePath, file_get_contents($tmpWebp));
        @unlink($tmpWebp);

        return $stored ? ['path' => $relativePath] : null;
    }

    private function deleteImage(NewsPost $post): void
    {
        if ($post->image_path && Storage::exists($post->image_path)) {
            Storage::delete($post->image_path);
        }
    }

    private function deleteVideo(NewsPost $post): void
    {
        if ($post->video_path && Storage::exists($post->video_path)) {
            Storage::delete($post->video_path);
        }
    }
}
