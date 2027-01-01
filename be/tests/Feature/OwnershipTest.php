<?php

namespace Tests\Feature;

use App\Models\AnalysisRecord;
use App\Models\Conversation;
use App\Models\Message;
use App\Models\Model;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\Facades\Route;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Facades\URL;
use Illuminate\Support\Str;
use Tests\TestCase;

/**
 * Another signed-in researcher, holding a correct id, against every route that
 * takes one.
 *
 * The list is checked against the router, so a route added later fails here
 * until somebody decides who may use it.
 */
class OwnershipTest extends TestCase
{
    use RefreshDatabase;

    /** Any signed-in account may see a colleague's profile photo, by design. */
    private const SHARED = ['GET api/users/{id}/avatar'];

    private User $owner;
    private User $intruder;
    private AnalysisRecord $prediction;

    protected function setUp(): void
    {
        parent::setUp();
        Storage::fake('local');
        Queue::fake();

        [$this->owner, $this->intruder] = array_map(fn (string $name) => User::create([
            'name' => $name, 'email' => "{$name}@brin.go.id", 'password' => Hash::make('user12345'),
            'role' => 'user', 'is_active' => true,
        ]), ['owner', 'intruder']);

        $model = Model::create([
            'name' => 'STU-Net', 'version' => 'v1', 'endpoint_url' => 'http://10.10.10.1:8000/predict/x',
            'status' => 'online', 'is_active' => true,
        ]);
        $base = "predictions/{$this->owner->id}/job";
        Storage::put("{$base}/input/frame_0001.tif", 'rahasia');
        Storage::put("{$base}/output/frame_0002.tif", 'rahasia');
        $this->prediction = AnalysisRecord::create([
            'job_id' => (string) Str::uuid(), 'user_id' => $this->owner->id, 'model_id' => $model->id,
            'file_name' => 'arsip.zip', 'input_folder' => "{$base}/input", 'output_folder' => "{$base}/output",
            'input_files_count' => 1, 'output_files_count' => 1, 'status' => 'completed', 'expires_at' => now()->addDay(),
        ]);
    }

    /** @return array<string, array{string, array}> route signature => [url, body] */
    private function requests(): array
    {
        $p = "/api/predictions/{$this->prediction->id}";
        $uploadId = (string) Str::uuid();
        foreach (['json' => json_encode(['user_id' => $this->owner->id, 'total_size' => 10, 'received' => 0]), 'part' => ''] as $ext => $body) {
            Storage::put("temp/uploads/{$this->owner->id}/{$uploadId}.{$ext}", $body);
        }
        $u = "/api/predictions/uploads/{$uploadId}";
        $chunk = ['offset' => 0, 'chunk' => UploadedFile::fake()->createWithContent('chunk', 'asing')];

        $third = User::create(['name' => 'third', 'email' => 'third@brin.go.id', 'password' => Hash::make('user12345'), 'role' => 'user', 'is_active' => true]);
        $thread = Conversation::create([
            'type' => Conversation::TYPE_DIRECT, 'user_id' => $this->owner->id, 'recipient_id' => $third->id,
            'direct_pair_key' => Conversation::directPairKey($this->owner->id, $third->id), 'last_message_at' => now(),
        ]);
        $message = Message::create(['conversation_id' => $thread->id, 'user_id' => $this->owner->id, 'from_admin' => false, 'body' => 'rahasia']);
        $c = "/api/chat/threads/{$thread->id}";

        $noticeId = (string) Str::uuid();
        $this->owner->notifications()->create(['id' => $noticeId, 'type' => 'test', 'data' => ['title' => 'rahasia']]);

        return [
            'GET api/predictions/{id}' => [$p, []],
            'DELETE api/predictions/{id}' => [$p, []],
            'GET api/predictions/{id}/frames' => ["{$p}/frames", []],
            'POST api/predictions/{id}/start' => ["{$p}/start", []],
            'POST api/predictions/{id}/rerun' => ["{$p}/rerun", ['model_id' => $this->prediction->model_id]],
            'GET api/predictions/{id}/frames/{name}/preview' => ["{$p}/frames/frame_0001.tif/preview", []],
            'GET api/predictions/{id}/evidence/{name}' => ["{$p}/evidence/x.png", []],
            'GET api/predictions/{id}/download-link' => ["{$p}/download-link?kind=results", []],
            'GET api/predictions/{id}/download/results' => ["{$p}/download/results", []],
            'GET api/predictions/{id}/download/complete' => ["{$p}/download/complete", []],
            'GET api/predictions/uploads/{uploadId}' => [$u, []],
            'PATCH api/predictions/uploads/{uploadId}' => [$u, $chunk],
            'POST api/predictions/uploads/{uploadId}' => [$u, $chunk],
            'POST api/predictions/uploads/{uploadId}/finalize' => ["{$u}/finalize", []],
            'DELETE api/predictions/uploads/{uploadId}' => [$u, []],
            'GET api/chat/threads/{id}' => [$c, []],
            'DELETE api/chat/threads/{id}' => [$c, []],
            'POST api/chat/threads/{id}/messages' => ["{$c}/messages", ['body' => 'halo']],
            'DELETE api/chat/threads/{id}/messages/{messageId}' => ["{$c}/messages/{$message->id}", []],
            'POST api/chat/threads/{id}/read' => ["{$c}/read", []],
            'POST api/notifications/{id}/read' => ["/api/notifications/{$noticeId}/read", []],
            'DELETE api/notifications/{id}' => ["/api/notifications/{$noticeId}", []],
        ];
    }

    public function test_every_route_with_an_id_is_covered(): void
    {
        $routes = [];
        foreach (Route::getRoutes() as $route) {
            $middleware = $route->gatherMiddleware();
            if (! str_contains($route->uri(), '{') || ! in_array('auth:sanctum', $middleware, true) || in_array('role:admin', $middleware, true)) {
                continue;
            }
            foreach (array_diff($route->methods(), ['HEAD']) as $method) {
                $routes[] = "{$method} {$route->uri()}";
            }
        }

        $this->assertEqualsCanonicalizing($routes, [...array_keys($this->requests()), ...self::SHARED]);
    }

    public function test_another_account_is_refused_everywhere_and_changes_nothing(): void
    {
        $requests = $this->requests();
        $before = [AnalysisRecord::count(), Conversation::count(), Message::count(), $this->owner->notifications()->whereNull('read_at')->count(), count(Storage::allFiles())];

        $this->actingAs($this->intruder, 'sanctum');
        foreach ($requests as $signature => [$url, $body]) {
            $files = array_filter($body, fn ($value) => $value instanceof UploadedFile);
            $response = $this->call(strtok($signature, ' '), $url, array_diff_key($body, $files), [], $files, ['HTTP_ACCEPT' => 'application/json']);
            $this->assertContains($response->status(), [403, 404], "{$signature} answered {$response->status()}");
            $this->assertStringNotContainsString('rahasia', (string) $response->getContent(), $signature);
        }

        $this->assertSame($before, [AnalysisRecord::count(), Conversation::count(), Message::count(), $this->owner->notifications()->whereNull('read_at')->count(), count(Storage::allFiles())]);
        Queue::assertNothingPushed();
    }

    public function test_a_download_signed_for_one_account_cannot_name_another(): void
    {
        $link = fn (int $owner) => URL::temporarySignedRoute('api.downloads.predictions', now()->addMinutes(5),
            ['id' => $this->prediction->id, 'kind' => 'results', 'owner' => $owner], absolute: false);

        // A valid signature for the intruder still does not own the record,
        // and editing the owner breaks the signature.
        $this->getJson($link($this->intruder->id))->assertNotFound();
        $this->getJson(str_replace("owner={$this->intruder->id}", "owner={$this->owner->id}", $link($this->intruder->id)))->assertForbidden();
    }
}
