<?php

namespace Tests\Feature;

use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

class MobileReleaseTest extends TestCase
{
    private function publish(array $extra = []): void
    {
        Storage::fake('local');
        Storage::disk('local')->put('mobile-releases/deepct-ai-v2.4.0-build27.apk', 'apk baru');
        Storage::disk('local')->put('mobile-releases/deepct-ai-build26-to-27.patch', 'tambalan');
        Storage::disk('local')->put('mobile-releases/latest.json', json_encode([
            'filename' => 'deepct-ai-v2.4.0-build27.apk',
            'version_name' => '2.4.0',
            'version_code' => 27,
            'updated_at' => '2027-01-02T01:00:00.000000Z',
            ...$extra,
        ]));
    }

    private function listed(int $from, string $filename): array
    {
        return [
            'from_version_code' => $from,
            'from_sha256' => str_repeat('a', 64),
            'filename' => $filename,
            'size_bytes' => 1,
            'sha256' => str_repeat('b', 64),
        ];
    }

    public function test_the_latest_release_lists_the_patches_that_exist(): void
    {
        $this->publish([
            'sha256' => str_repeat('c', 64),
            'patches' => [
                $this->listed(26, 'deepct-ai-build26-to-27.patch'),
                $this->listed(25, 'deepct-ai-build25-to-27.patch'), // listed, but not on disk
                $this->listed(24, '../latest.json'),
            ],
        ]);

        $this->getJson('/api/mobile-app/latest')
            ->assertOk()
            ->assertJsonPath('data.sha256', str_repeat('c', 64))
            ->assertJsonPath('data.patches', [[
                'from_version_code' => 26,
                'from_sha256' => str_repeat('a', 64),
                'size_bytes' => 8,
                'sha256' => str_repeat('b', 64),
                'download_url' => '/api/mobile-app/latest/patch/26',
            ]]);

        $this->assertSame('tambalan', $this->get('/api/mobile-app/latest/patch/26')->assertOk()->streamedContent());
        $this->getJson('/api/mobile-app/latest/patch/25')->assertNotFound();
        $this->getJson('/api/mobile-app/latest/patch/24')->assertNotFound();
        $this->getJson('/api/mobile-app/latest/patch/..%2Flatest.json')->assertNotFound();
    }

    public function test_a_release_from_before_patches_still_works(): void
    {
        $this->publish();

        $this->getJson('/api/mobile-app/latest')
            ->assertOk()
            ->assertJsonPath('data.version_code', 27)
            ->assertJsonPath('data.sha256', null)
            ->assertJsonPath('data.patches', []);
        $this->getJson('/api/mobile-app/latest/patch/26')->assertNotFound();
    }

    public function test_the_missing_patch_message_exists_in_english(): void
    {
        Storage::fake('local');

        $this->getJson('/api/mobile-app/latest')->assertOk()->assertJsonPath('data.available', false);
        $this->getJson('/api/mobile-app/latest/patch/26', ['Accept-Language' => 'en'])
            ->assertNotFound()
            ->assertJsonPath('message', 'There is no update file for this version.');
    }
}
