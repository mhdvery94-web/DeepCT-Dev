<?php

namespace Tests\Feature;

use App\Models\AnalysisRecord;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;

class SignedDownloadTest extends TestCase
{
    use RefreshDatabase;

    public function test_download_link_is_owner_scoped_and_expires(): void
    {
        Storage::fake('local');
        $owner = User::create(['name' => 'Owner', 'email' => 'owner@download.test', 'password' => bcrypt('password'), 'role' => 'user', 'is_active' => true]);
        $other = User::create(['name' => 'Other', 'email' => 'other@download.test', 'password' => bcrypt('password'), 'role' => 'user', 'is_active' => true]);
        $record = AnalysisRecord::create(['user_id' => $owner->id, 'job_id' => (string) \Illuminate\Support\Str::uuid(), 'status' => 'completed', 'expires_at' => now()->addDay()]);
        $record->update(['input_folder' => $record->storageDirectory() . '/input', 'output_folder' => $record->storageDirectory() . '/output']);
        Storage::put($record->output_folder . '/frame_002.tif', 'generated frame');
        $this->apiAs($other->createToken('test')->plainTextToken)->getJson("/api/predictions/{$record->id}/download-link?kind=results")->assertNotFound();
        $link = $this->apiAs($owner->createToken('test')->plainTextToken)->getJson("/api/predictions/{$record->id}/download-link?kind=results")->assertOk()->json('data.path');
        $this->apiAs(null)->get($link)->assertOk()->assertHeader('Content-Type', 'application/zip')->assertHeader('X-Checksum-MD5');
        $owner->update(['is_active' => false]);
        $this->apiAs(null)->getJson($link)->assertForbidden();
        $owner->update(['is_active' => true]);
        $this->apiAs(null)->getJson(str_replace('kind', 'other', $link) . 'tampered')->assertForbidden();
        $this->travel(6)->minutes();
        $this->apiAs(null)->getJson($link)->assertForbidden();
    }

    public function test_download_offloads_to_caddy_via_x_accel_redirect_when_enabled(): void
    {
        Storage::fake('local');
        config()->set('filesystems.download_accel_header', 'X-Accel-Redirect');

        $owner = User::create(['name' => 'Owner', 'email' => 'accel@download.test', 'password' => bcrypt('password'), 'role' => 'user', 'is_active' => true]);
        $record = AnalysisRecord::create(['user_id' => $owner->id, 'job_id' => (string) \Illuminate\Support\Str::uuid(), 'status' => 'completed', 'expires_at' => now()->addDay()]);
        $record->update(['input_folder' => $record->storageDirectory() . '/input', 'output_folder' => $record->storageDirectory() . '/output']);
        Storage::put($record->output_folder . '/frame_002.tif', str_repeat('T', 2048));

        $token = $owner->createToken('test')->plainTextToken;
        $link = $this->apiAs($token)->getJson("/api/predictions/{$record->id}/download-link?kind=results")->assertOk()->json('data.path');

        $resp = $this->apiAs(null)
            ->withHeaders(['X-DeepCT-Accel' => '1'])
            ->get($link)
            ->assertOk()
            ->assertHeader('Content-Type', 'application/zip')
            ->assertHeader('X-Checksum-MD5')
            ->assertHeader('X-Accel-Redirect', "/temp/downloads/{$owner->id}/results_{$record->job_id}.zip");

        $this->assertSame('', $resp->getContent(), 'X-Accel-Redirect must return empty PHP body (0 MB RAM streaming)');
        $expectedZip = "temp/downloads/{$owner->id}/results_{$record->job_id}.zip";
        $this->assertTrue(Storage::exists($expectedZip), 'ZIP remains on disk for Caddy sendfile');
        $this->assertTrue(Storage::exists($expectedZip . '.md5'), 'MD5 sidecar cached for instant resumes');

        // Deleting the prediction cleans up cached download archives immediately (BUG-DL-02)
        $this->apiAs($token)->deleteJson("/api/predictions/{$record->id}")->assertOk();
        $this->assertFalse(Storage::exists($expectedZip));
        $this->assertFalse(Storage::exists($expectedZip . '.md5'));
    }

}
