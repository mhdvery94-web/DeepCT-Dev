<?php

namespace App\Http\Controllers\API;

use App\Http\Controllers\Controller;
use Illuminate\Support\Facades\Storage;

/**
 * Public endpoints for discovering and downloading the latest Android APK
 * release directly from the web portal.
 *
 * Releases live under `storage/app/private/mobile-releases/` as versioned
 * `.apk` files (never overwriting older APKs) with an optional `latest.json`
 * manifest. When a newer APK is placed in that directory, the website serves
 * it automatically without code changes.
 */
class MobileReleaseController extends Controller
{
    private const RELEASE_DIR = 'mobile-releases';

    /** GET /api/mobile-app/latest */
    public function latest()
    {
        $release = $this->resolveLatest();

        if ($release === null) {
            return response()->json([
                'success' => true,
                'data' => [
                    'available' => false,
                    'version_name' => null,
                    'version_code' => null,
                    'filename' => null,
                    'size_bytes' => null,
                    'updated_at' => null,
                    'release_notes' => null,
                    'download_url' => null,
                    'sha256' => null,
                    'patches' => [],
                ],
            ]);
        }

        return response()->json([
            'success' => true,
            'data' => [
                'available' => true,
                'version_name' => $release['version_name'],
                'version_code' => $release['version_code'],
                'filename' => $release['filename'],
                'size_bytes' => $release['size_bytes'],
                'updated_at' => $release['updated_at'],
                'release_notes' => $release['release_notes'],
                'download_url' => '/api/mobile-app/latest/download',
                'sha256' => $release['sha256'],
                // Small files that turn an older APK into this one. The app
                // picks the one made for its own build, if there is one.
                'patches' => array_map(static fn (array $patch): array => [
                    'from_version_code' => $patch['from_version_code'],
                    'from_sha256' => $patch['from_sha256'],
                    'size_bytes' => $patch['size_bytes'],
                    'sha256' => $patch['sha256'],
                    'download_url' => '/api/mobile-app/latest/patch/' . $patch['from_version_code'],
                ], $release['patches']),
            ],
        ])->header('Cache-Control', 'public, max-age=60, stale-while-revalidate=300');
    }

    /** GET /api/mobile-app/latest/download */
    public function download()
    {
        $release = $this->resolveLatest();

        if ($release === null || !is_file($release['full_path'])) {
            return response()->json([
                'success' => false,
                'message' => 'File aplikasi mobile terbaru belum tersedia.',
            ], 404);
        }

        return response()->download(
            $release['full_path'],
            $release['filename'],
            [
                'Content-Type' => 'application/vnd.android.package-archive',
                'Cache-Control' => 'no-cache, must-revalidate',
            ],
        );
    }

    /** GET /api/mobile-app/latest/patch/{from} */
    public function patch(int $from)
    {
        foreach ($this->resolveLatest()['patches'] ?? [] as $patch) {
            if ($patch['from_version_code'] === $from) {
                return response()->download($patch['full_path'], $patch['filename'], [
                    'Content-Type' => 'application/octet-stream',
                    'Cache-Control' => 'no-cache, must-revalidate',
                ]);
            }
        }

        return response()->json([
            'success' => false,
            'message' => 'Berkas pembaruan untuk versi ini tidak tersedia.',
        ], 404);
    }

    /**
     * The patches listed in latest.json whose files are really there.
     *
     * @return list<array{from_version_code: int, from_sha256: string, filename: string, size_bytes: int, sha256: string, full_path: string}>
     */
    private function patches(string $dir, mixed $listed): array
    {
        $patches = [];
        foreach (is_array($listed) ? $listed : [] as $patch) {
            $name = basename((string) ($patch['filename'] ?? ''));
            $path = $dir . DIRECTORY_SEPARATOR . $name;
            if (!str_ends_with($name, '.patch') || !is_file($path)
                || !isset($patch['from_version_code'], $patch['from_sha256'], $patch['sha256'])) {
                continue;
            }
            $patches[] = [
                'from_version_code' => (int) $patch['from_version_code'],
                'from_sha256' => (string) $patch['from_sha256'],
                'filename' => $name,
                'size_bytes' => (int) filesize($path),
                'sha256' => (string) $patch['sha256'],
                'full_path' => $path,
            ];
        }

        return $patches;
    }

    /**
     * @return array{
     *     version_name: string,
     *     version_code: ?int,
     *     filename: string,
     *     size_bytes: int,
     *     updated_at: string,
     *     release_notes: ?string,
     *     full_path: string,
     *     sha256: ?string,
     *     patches: list<array<string, mixed>>,
     * }|null
     */
    private function resolveLatest(): ?array
    {
        $dir = Storage::path(self::RELEASE_DIR);
        if (!is_dir($dir)) {
            return null;
        }

        $manifestPath = $dir . DIRECTORY_SEPARATOR . 'latest.json';
        if (is_file($manifestPath)) {
            $decoded = json_decode((string) file_get_contents($manifestPath), true);
            if (is_array($decoded) && !empty($decoded['filename'])) {
                $safeName = basename((string) $decoded['filename']);
                $fullPath = $dir . DIRECTORY_SEPARATOR . $safeName;
                if (is_file($fullPath) && str_ends_with(strtolower($safeName), '.apk')) {
                    return [
                        'version_name' => (string) ($decoded['version_name'] ?? $this->extractVersion($safeName)),
                        'version_code' => isset($decoded['version_code']) ? (int) $decoded['version_code'] : null,
                        'filename' => $safeName,
                        'size_bytes' => (int) filesize($fullPath),
                        'updated_at' => (string) ($decoded['updated_at'] ?? gmdate('c', (int) filemtime($fullPath))),
                        'release_notes' => isset($decoded['release_notes']) ? (string) $decoded['release_notes'] : null,
                        'full_path' => $fullPath,
                        'sha256' => isset($decoded['sha256']) ? (string) $decoded['sha256'] : null,
                        'patches' => $this->patches($dir, $decoded['patches'] ?? []),
                    ];
                }
            }
        }

        // Fallback: pick the newest `.apk` automatically by semver then mtime.
        $apks = glob($dir . DIRECTORY_SEPARATOR . '*.apk') ?: [];
        if ($apks === []) {
            return null;
        }

        usort($apks, function (string $a, string $b): int {
            $va = $this->extractVersion(basename($a));
            $vb = $this->extractVersion(basename($b));
            $cmp = version_compare($vb, $va);
            if ($cmp !== 0) {
                return $cmp;
            }

            return (int) filemtime($b) <=> (int) filemtime($a);
        });

        $chosen = $apks[0];
        $name = basename($chosen);

        return [
            'version_name' => $this->extractVersion($name),
            'version_code' => null,
            'filename' => $name,
            'size_bytes' => (int) filesize($chosen),
            'updated_at' => gmdate('c', (int) filemtime($chosen)),
            'release_notes' => null,
            'full_path' => $chosen,
            'sha256' => null,
            'patches' => [],
        ];
    }

    private function extractVersion(string $filename): string
    {
        if (preg_match('/v?(\d+\.\d+\.\d+)/i', $filename, $m)) {
            return $m[1];
        }

        return '1.0.0';
    }
}
