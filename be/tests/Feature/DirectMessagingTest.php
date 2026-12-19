<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Laravel\Sanctum\Sanctum;
use Tests\TestCase;

class DirectMessagingTest extends TestCase
{
    use RefreshDatabase;

    private function makeUser(string $role = 'user', string $name = 'Researcher'): User
    {
        return User::factory()->create([
            'name' => $name,
            'role' => $role,
            'is_active' => true,
            'must_change_password' => false,
        ]);
    }

    public function test_researchers_can_list_accounts_and_message_each_other(): void
    {
        $alice = $this->makeUser('user', 'Alice BRIN');
        $bob = $this->makeUser('user', 'Bob BRIN');
        $admin = $this->makeUser('admin', 'Admin BRIN');

        Sanctum::actingAs($alice);

        $accountsRes = $this->getJson('/api/chat/accounts')->assertOk();
        $ids = collect($accountsRes->json('data'))->pluck('id')->all();
        $this->assertContains($bob->id, $ids);
        $this->assertContains($admin->id, $ids);
        $this->assertNotContains($alice->id, $ids);

        $threadRes = $this->postJson('/api/chat/threads', [
            'recipient_id' => $bob->id,
        ])->assertCreated();

        $threadId = $threadRes->json('data.id');
        $this->assertSame('direct', $threadRes->json('data.type'));
        $this->assertSame('Bob BRIN', $threadRes->json('data.title'));

        $this->postJson("/api/chat/threads/{$threadId}/messages", [
            'body' => 'Halo Bob, hasil CT sudah siap?',
        ])->assertCreated()
            ->assertJsonPath('data.is_mine', true)
            ->assertJsonPath('data.sender_name', 'Alice BRIN');

        // Re-opening from Bob's side returns the exact same thread.
        Sanctum::actingAs($bob);

        $reopened = $this->postJson('/api/chat/threads', [
            'recipient_id' => $alice->id,
        ])->assertCreated();
        $this->assertSame($threadId, $reopened->json('data.id'));
        $this->assertSame('Alice BRIN', $reopened->json('data.title'));
        $this->assertCount(1, $reopened->json('data.messages'));
        $this->assertFalse($reopened->json('data.messages.0.is_mine'));

        // Unread count reflects the direct message.
        $this->getJson('/api/notifications/unread-count')
            ->assertOk()
            ->assertJsonPath('data.messages', 1)
            ->assertJsonPath('data.notifications', 1);

        // Bob marks read -> unread messages becomes 0.
        $this->postJson("/api/chat/threads/{$threadId}/read")
            ->assertOk()
            ->assertJsonPath('data.marked', 1);

        $this->getJson('/api/notifications/unread-count')
            ->assertOk()
            ->assertJsonPath('data.messages', 0);

        // Third user cannot read Alice & Bob's direct thread.
        $charlie = $this->makeUser('user', 'Charlie BRIN');
        Sanctum::actingAs($charlie);
        $this->getJson("/api/chat/threads/{$threadId}")->assertForbidden();
        $this->postJson("/api/chat/threads/{$threadId}/messages", ['body' => 'nope'])->assertForbidden();
    }

    public function test_admin_and_researcher_can_use_unified_threads_for_direct_and_support(): void
    {
        $admin = $this->makeUser('admin', 'Admin One');
        $admin2 = $this->makeUser('admin', 'Admin Two');
        $researcher = $this->makeUser('user', 'Dr. Sari');

        // Researcher writes a legacy support message.
        Sanctum::actingAs($researcher);
        $this->postJson('/api/messages', ['body' => 'Butuh bantuan GPU'])->assertCreated();

        // Admin sees support thread AND can direct-message Admin Two.
        Sanctum::actingAs($admin);
        $direct = $this->postJson('/api/chat/threads', ['recipient_id' => $admin2->id])->assertCreated();
        $directId = $direct->json('data.id');
        $this->postJson("/api/chat/threads/{$directId}/messages", ['body' => 'Cek disk RPi'])->assertCreated();

        $inbox = $this->getJson('/api/chat/threads')->assertOk();
        $types = collect($inbox->json('data'))->pluck('type')->all();
        $this->assertContains('support', $types);
        $this->assertContains('direct', $types);
    }
}
