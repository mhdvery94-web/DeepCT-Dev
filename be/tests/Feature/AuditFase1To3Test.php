<?php

namespace Tests\Feature;

use App\Models\AnalysisRecord;
use App\Models\Conversation;
use App\Models\Message;
use App\Models\Model;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Broadcast;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class AuditFase1To3Test extends TestCase
{
    use RefreshDatabase;

    private User $admin;
    private User $alice;
    private User $bob;
    private string $adminToken;
    private string $aliceToken;
    private string $bobToken;

    protected function setUp(): void
    {
        parent::setUp();

        $this->admin = User::create([
            'name' => 'Admin BRIN',
            'email' => 'admin@brin.go.id',
            'password' => Hash::make('password123'),
            'role' => 'admin',
            'is_active' => true,
        ]);

        $this->alice = User::create([
            'name' => 'Alice Researcher',
            'email' => 'alice@brin.go.id',
            'password' => Hash::make('password123'),
            'role' => 'user',
            'is_active' => true,
        ]);

        $this->bob = User::create([
            'name' => 'Bob Researcher',
            'email' => 'bob@brin.go.id',
            'password' => Hash::make('password123'),
            'role' => 'user',
            'is_active' => true,
        ]);

        $this->adminToken = $this->tokenFor('admin@brin.go.id', 'password123');
        $this->aliceToken = $this->tokenFor('alice@brin.go.id', 'password123');
        $this->bobToken = $this->tokenFor('bob@brin.go.id', 'password123');
    }

    public function test_admin_legacy_routes_cannot_access_private_direct_conversations(): void
    {
        $thread = $this->apiAs($this->aliceToken)
            ->postJson('/api/chat/threads', ['recipient_id' => $this->bob->id])
            ->assertCreated()
            ->json('data');

        $convId = $thread['id'];

        $this->apiAs($this->aliceToken)
            ->postJson("/api/chat/threads/{$convId}/messages", ['body' => 'Private DM'])
            ->assertCreated();

        $this->apiAs($this->adminToken)
            ->getJson("/api/admin/conversations/{$convId}")
            ->assertStatus(404);

        $this->apiAs($this->adminToken)
            ->postJson("/api/admin/conversations/{$convId}/reply", ['body' => 'Snooping'])
            ->assertStatus(404);

        $this->apiAs($this->adminToken)
            ->postJson("/api/admin/conversations/{$convId}/read")
            ->assertStatus(404);

        $this->apiAs($this->adminToken)
            ->patchJson("/api/admin/conversations/{$convId}", ['is_archived' => true])
            ->assertStatus(404);

        $this->apiAs($this->adminToken)
            ->deleteJson("/api/admin/conversations/{$convId}")
            ->assertStatus(404);

        $this->assertDatabaseHas('conversations', ['id' => $convId, 'type' => 'direct']);
    }

    public function test_chat_thread_supports_after_id_cursor(): void
    {
        $thread = $this->apiAs($this->aliceToken)
            ->postJson('/api/chat/threads', ['recipient_id' => $this->bob->id])
            ->assertCreated()
            ->json('data');

        $convId = $thread['id'];
        $m1 = $this->apiAs($this->aliceToken)
            ->postJson("/api/chat/threads/{$convId}/messages", ['body' => 'First'])
            ->assertCreated()
            ->json('data.id');
        $m2 = $this->apiAs($this->bobToken)
            ->postJson("/api/chat/threads/{$convId}/messages", ['body' => 'Second'])
            ->assertCreated()
            ->json('data.id');

        $delta = $this->apiAs($this->aliceToken)
            ->getJson("/api/chat/threads/{$convId}?after_id={$m1}")
            ->assertOk()
            ->json('data.messages');

        $this->assertCount(1, $delta);
        $this->assertSame($m2, $delta[0]['id']);
        $this->assertSame('Second', $delta[0]['body']);
    }

    public function test_predictions_index_hides_heavy_json_supports_search_and_refuses_delete_while_processing(): void
    {
        $model = Model::create([
            'name' => 'GINet TCD Alpha',
            'version' => '1.0.0',
            'endpoint_url' => 'https://worker.example/predict',
            'status' => 'online',
            'is_active' => true,
        ]);

        $completed = AnalysisRecord::create([
            'user_id' => $this->alice->id,
            'model_id' => $model->id,
            'job_id' => 'job-search-hit',
            'file_name' => 'ct_phantom_01.zip',
            'input_files_count' => 10,
            'output_files_count' => 9,
            'status' => 'completed',
            'frame_provenance' => [['frame' => 'f2.tif', 'index' => 2]],
            'interpolated_frames' => ['f2.tif'],
            'validation' => ['mae' => 1.5],
            'expires_at' => now()->addDay(),
        ]);

        $processing = AnalysisRecord::create([
            'user_id' => $this->alice->id,
            'model_id' => $model->id,
            'job_id' => 'job-running',
            'file_name' => 'active_scan.zip',
            'input_files_count' => 10,
            'status' => 'processing',
            'expires_at' => now()->addDay(),
        ]);

        $indexResp = $this->apiAs($this->aliceToken)
            ->getJson('/api/predictions?search=phantom')
            ->assertOk();

        $rows = $indexResp->json('data');
        $this->assertCount(1, $rows);
        $this->assertSame($completed->id, $rows[0]['id']);
        $this->assertArrayNotHasKey('frame_provenance', $rows[0]);
        $this->assertArrayNotHasKey('interpolated_frames', $rows[0]);
        $this->assertArrayNotHasKey('validation', $rows[0]);

        $this->apiAs($this->aliceToken)
            ->deleteJson("/api/predictions/{$processing->id}")
            ->assertStatus(409);
    }

    public function test_admin_models_search_and_enriched_stats(): void
    {
        Model::create([
            'name' => 'GINet Alpha',
            'version' => '1.0.0',
            'endpoint_url' => 'https://worker.example/a',
            'status' => 'online',
            'is_active' => true,
        ]);
        Model::create([
            'name' => 'Beta Slow Model',
            'version' => '2.0.0',
            'endpoint_url' => 'https://worker.example/b',
            'status' => 'trouble',
            'is_active' => true,
        ]);

        $search = $this->apiAs($this->adminToken)
            ->getJson('/api/admin/models?search=Beta')
            ->assertOk()
            ->json('data');

        $this->assertCount(1, $search);
        $this->assertSame('Beta Slow Model', $search[0]['name']);

        $stats = $this->apiAs($this->adminToken)
            ->getJson('/api/admin/stats')
            ->assertOk()
            ->json('data');

        $this->assertSame(3, $stats['users_total']);
        $this->assertSame(3, $stats['users_active']);
        $this->assertSame(0, $stats['users_inactive']);
        $this->assertSame(2, $stats['models_total']);
        $this->assertSame(2, $stats['models_online']);
        $this->assertSame(1, $stats['models_healthy']);
        $this->assertSame(1, $stats['models_trouble']);
        $this->assertSame(0, $stats['models_offline']);
        $this->assertArrayHasKey('recent_activities', $stats);
    }

    public function test_realtime_config_and_private_channel_authorization(): void
    {
        config([
            'broadcasting.default' => 'reverb',
            'broadcasting.connections.reverb.key' => 'test-reverb-key',
            'broadcasting.connections.reverb.secret' => 'test-reverb-secret',
            'broadcasting.connections.reverb.app_id' => '123456',
        ]);
        Broadcast::forgetDrivers();
        require base_path('routes/channels.php');

        $this->getJson('/api/realtime/config')
            ->assertOk()
            ->assertJsonPath('data.enabled', true)
            ->assertJsonPath('data.key', 'test-reverb-key')
            ->assertJsonPath('data.path', '/app');

        $this->postJson('/api/broadcasting/auth', [
            'socket_id' => '1234.5678',
            'channel_name' => 'private-admin.queue',
        ])->assertStatus(401);

        // Researcher cannot subscribe to admin queue or another user's channel.
        $this->apiAs($this->aliceToken)
            ->postJson('/api/broadcasting/auth', [
                'socket_id' => '1234.5678',
                'channel_name' => 'private-admin.queue',
            ])->assertStatus(403);

        $this->apiAs($this->aliceToken)
            ->postJson('/api/broadcasting/auth', [
                'socket_id' => '1234.5678',
                'channel_name' => "private-user.{$this->bob->id}",
            ])->assertStatus(403);

        // Admin CAN subscribe to admin.queue, and Alice CAN subscribe to her own channel.
        $this->apiAs($this->adminToken)
            ->postJson('/api/broadcasting/auth', [
                'socket_id' => '1234.5678',
                'channel_name' => 'private-admin.queue',
            ])
            ->assertOk()
            ->assertJsonStructure(['auth']);

        $this->apiAs($this->aliceToken)
            ->postJson('/api/broadcasting/auth', [
                'socket_id' => '1234.5678',
                'channel_name' => "private-user.{$this->alice->id}",
            ])
            ->assertOk()
            ->assertJsonStructure(['auth']);

        // User has avatar_version field while keeping exact avatar_url contract.
        $me = $this->apiAs($this->aliceToken)
            ->getJson('/api/user')
            ->assertOk()
            ->json('data');

        $this->assertArrayHasKey('avatar_version', $me);
    }
}
