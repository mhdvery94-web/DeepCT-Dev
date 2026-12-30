<?php

namespace Tests\Feature;

use App\Models\AnalysisRecord;
use App\Models\Model;
use App\Models\User;
use App\Services\ResultManifest;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\Request as WorkerCall;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Storage;
use Tests\TestCase;
use ZipArchive;

/**
 * One website, more than one kind of model.
 *
 * The model a researcher picks decides what the upload means. An
 * interpolation model reads numbered CT frames in pairs; a sinogram model
 * reads each file on its own and fills the projection rows missing from it.
 */
class SinogramRestorationTest extends TestCase
{
    use RefreshDatabase;

    private Model $sinogramModel;

    private Model $frameModel;

    private string $token;

    private string $adminToken;

    protected function setUp(): void
    {
        parent::setUp();
        Storage::fake('local');

        foreach (['user' => 'peneliti@brin.go.id', 'admin' => 'admin@brin.go.id'] as $role => $email) {
            User::create([
                'name' => $role,
                'email' => $email,
                'password' => Hash::make('password123'),
                'role' => $role,
                'is_active' => true,
            ]);
        }

        $this->frameModel = Model::create([
            'name' => 'STU-Net',
            'version' => 'v1',
            'endpoint_url' => 'https://worker.example/predict',
            'status' => 'online',
            'is_active' => true,
        ]);
        $this->sinogramModel = Model::create([
            'name' => 'NAFNet Sinogram',
            'version' => 'beta',
            'task' => 'sinogram_restoration',
            'endpoint_url' => 'https://sinogram.example/predict/nafnet32-sinogram',
            'status' => 'online',
            'is_active' => true,
        ]);

        $this->token = $this->tokenFor('peneliti@brin.go.id', 'password123');
        $this->adminToken = $this->tokenFor('admin@brin.go.id', 'password123');
    }

    // ------------------------------------------------------------- fixtures

    private function tif(int $width = 64, int $height = 8, int $seed = 0, int $bits = 16): string
    {
        $pixels = '';
        for ($y = 0; $y < $height; $y++) {
            for ($x = 0; $x < $width; $x++) {
                $value = ($x * 7 + $y * 13 + $seed * 31) % 65536;
                $pixels .= $bits === 16 ? pack('v', $value) : chr($value % 256);
            }
        }

        $ifd = pack('v', 8);
        foreach ([
            [256, 3, $width], [257, 3, $height], [258, 3, $bits], [259, 3, 1],
            [262, 3, 1], [273, 4, 8], [277, 3, 1], [279, 4, strlen($pixels)],
        ] as [$tag, $type, $value]) {
            $ifd .= pack('vvVV', $tag, $type, 1, $value);
        }

        return 'II' . pack('v', 42) . pack('V', 8 + strlen($pixels)) . $pixels . $ifd . pack('V', 0);
    }

    /** @param array<string, string> $files name => bytes */
    private function submit(Model $model, array $files)
    {
        $path = tempnam(sys_get_temp_dir(), 'sino') . '.zip';
        $zip = new ZipArchive;
        $zip->open($path, ZipArchive::CREATE | ZipArchive::OVERWRITE);
        foreach ($files as $name => $bytes) {
            $zip->addFromString($name, $bytes);
        }
        $zip->close();

        return $this->apiAs($this->token)->post('/api/predictions', [
            'model_id' => $model->id,
            'file' => new UploadedFile($path, 'data.zip', 'application/zip', null, true),
        ], ['Accept' => 'application/json']);
    }

    /** Upload, start (the queue is `sync` here) and return the finished record. */
    private function run_(array $files, array $options = []): AnalysisRecord
    {
        $id = $this->submit($this->sinogramModel, $files)->assertCreated()->json('data.id');
        $this->apiAs($this->token)->postJson("/api/predictions/{$id}/start", $options)->assertOk();

        return AnalysisRecord::findOrFail($id);
    }

    private function restored(int $gapRows = 2, float $gapPercent = 4.2, string $quality = 'normal')
    {
        return Http::response($this->tif(64, 8, 99), 200, [
            'Content-Type' => 'image/tiff',
            // Lower case, which is how uvicorn puts every header on the wire.
            'x-sinogram-info' => json_encode([
                'missing_rows' => 3, 'total_rows' => 48, 'width' => 64,
                'widest_gap_rows' => $gapRows, 'widest_gap_percent' => $gapPercent,
                'quality' => $quality, 'scan' => '180',
            ]),
        ]);
    }

    /** The scan type each call asked the model server to use. */
    private function scansSent(): array
    {
        return Http::recorded()->map(function (array $pair) {
            parse_str((string) parse_url($pair[0]->url(), PHP_URL_QUERY), $query);

            return $query['scan'] ?? null;
        })->all();
    }

    private function rejected(string $code, string $message)
    {
        return Http::response(['detail' => ['code' => $code, 'message' => $message]], 422);
    }

    // ------------------------------------------------------------- registry

    public function test_a_model_registered_without_a_task_interpolates_frames(): void
    {
        $this->assertSame('frame_interpolation', $this->frameModel->fresh()->task);
    }

    public function test_an_administrator_can_register_a_sinogram_model(): void
    {
        Http::fake();

        $this->apiAs($this->adminToken)->postJson('/api/admin/models', [
            'name' => 'NAFNet 48', 'version' => 'beta', 'task' => 'sinogram_restoration',
            'endpoint_url' => 'https://sinogram.example/predict/nafnet48-sinogram',
        ])->assertCreated()->assertJsonPath('data.task', 'sinogram_restoration');
    }

    public function test_an_unknown_task_is_refused(): void
    {
        $this->apiAs($this->adminToken)->postJson('/api/admin/models', [
            'name' => 'X', 'version' => '1', 'task' => 'segmentation',
            'endpoint_url' => 'https://sinogram.example/predict/x',
        ])->assertStatus(422)->assertJsonStructure(['errors' => ['task']]);
    }

    public function test_the_model_picker_is_told_what_each_model_does(): void
    {
        $tasks = collect($this->apiAs($this->token)->getJson('/api/me/models')->assertOk()->json('data'))
            ->pluck('task', 'name');

        $this->assertSame('frame_interpolation', $tasks['STU-Net']);
        $this->assertSame('sinogram_restoration', $tasks['NAFNet Sinogram']);
    }

    public function test_a_catalogue_can_declare_the_task_of_its_models(): void
    {
        Http::fake([
            'sino2.example/models' => Http::response(['models' => [
                ['name' => 'nafnet48-sinogram', 'endpoint' => '/predict/nafnet48-sinogram',
                    'active' => true, 'task' => 'sinogram_restoration'],
                ['name' => 'tanpa-keterangan', 'endpoint' => '/predict/tanpa-keterangan', 'active' => true],
            ]]),
            'sino2.example/' => Http::response(['status' => 'running']),
        ]);

        $this->apiAs($this->adminToken)
            ->postJson('/api/admin/models/sync', ['base_url' => 'https://sino2.example'])->assertOk();

        $this->assertSame('sinogram_restoration', Model::where('slug', 'nafnet48-sinogram')->value('task'));
        $this->assertSame('frame_interpolation', Model::where('slug', 'tanpa-keterangan')->value('task'));
    }

    public function test_the_task_cannot_change_while_uploads_are_waiting_for_the_model(): void
    {
        $this->submit($this->sinogramModel, ['a.tif' => $this->tif()])->assertCreated();

        $this->apiAs($this->adminToken)
            ->putJson("/api/admin/models/{$this->sinogramModel->id}", ['task' => 'frame_interpolation'])
            ->assertStatus(409);

        $this->assertSame('sinogram_restoration', $this->sinogramModel->fresh()->task);
    }

    // --------------------------------------------------------------- upload

    public function test_a_single_sinogram_without_a_number_is_accepted(): void
    {
        $id = $this->submit($this->sinogramModel, ['gigi.tif' => $this->tif()])
            ->assertCreated()->assertJsonPath('data.task', 'sinogram_restoration')->json('data.id');

        $record = AnalysisRecord::findOrFail($id);
        $this->assertSame('sinogram_restoration', $record->task);
        $this->assertSame(1, $record->expected_output_files_count);
        $this->apiAs($this->token)->getJson("/api/predictions/{$id}")
            ->assertOk()->assertJsonPath('data.task', 'sinogram_restoration');
    }

    public function test_an_upload_sent_in_pieces_also_says_what_it_holds(): void
    {
        $path = tempnam(sys_get_temp_dir(), 'sino') . '.zip';
        $zip = new ZipArchive;
        $zip->open($path, ZipArchive::CREATE | ZipArchive::OVERWRITE);
        $zip->addFromString('gigi.tif', $this->tif());
        $zip->close();
        $archive = file_get_contents($path);

        $upload = $this->apiAs($this->token)->postJson('/api/predictions/uploads', [
            'model_id' => $this->sinogramModel->id,
            'total_size' => strlen($archive),
            'filename' => 'sinogram.zip',
        ])->assertCreated()->json('data.upload_id');
        $this->apiAs($this->token)->post("/api/predictions/uploads/{$upload}", [
            '_method' => 'PATCH',
            'offset' => 0,
            'chunk' => UploadedFile::fake()->createWithContent('chunk', $archive),
        ], ['Accept' => 'application/json'])->assertOk();

        $this->apiAs($this->token)->postJson("/api/predictions/uploads/{$upload}/finalize")
            ->assertCreated()->assertJsonPath('data.task', 'sinogram_restoration');
    }

    public function test_a_frame_model_still_needs_two_numbered_frames(): void
    {
        $this->submit($this->frameModel, ['frame_001.tif' => $this->tif()])
            ->assertStatus(422)->assertJsonFragment(['message' => 'At least two frames are required to interpolate between.']);
    }

    public function test_a_sinogram_outside_the_supported_width_is_refused_by_name(): void
    {
        foreach ([63, 257] as $width) {
            $message = $this->submit($this->sinogramModel, ['ok.tif' => $this->tif(), 'salah.tif' => $this->tif($width)])
                ->assertStatus(422)->json('message');
            $this->assertStringContainsString('salah.tif', $message);
            $this->assertStringContainsString((string) $width, $message);
        }
        $this->assertSame(0, AnalysisRecord::count());
    }

    public function test_a_sinogram_that_is_not_sixteen_bit_is_refused(): void
    {
        $message = $this->submit($this->sinogramModel, ['delapan.tif' => $this->tif(64, 8, 0, 8)])
            ->assertStatus(422)->json('message');

        $this->assertStringContainsString('16-bit', $message);
    }

    // ------------------------------------------------------------------ run

    public function test_each_sinogram_is_sent_on_its_own_and_stored_beside_its_details(): void
    {
        Http::fake(['sinogram.example/*' => $this->restored()]);

        $record = $this->run_(['a.tif' => $this->tif(64, 8, 1), 'b.tif' => $this->tif(64, 8, 2)]);

        $this->assertSame('completed', $record->status);
        $this->assertSame(2, $record->output_files_count);
        Http::assertSentCount(2);
        Http::assertSent(fn (WorkerCall $call) => str_starts_with($call->url(), 'https://sinogram.example/predict/nafnet32-sinogram')
            && $call->hasFile('file', null, 'a.tif') && ! $call->hasFile('file_t0'));
        Storage::assertExists($record->output_folder . '/a_restored.tif');
        Storage::assertExists($record->output_folder . '/b_restored.tif');
        // assertEquals: MySQL does not keep the order of JSON keys.
        $this->assertEquals([
            'frame' => 'a_restored.tif', 'source' => 'a.tif', 'status' => 'restored',
            'missing_rows' => 3, 'total_rows' => 48, 'widest_gap_rows' => 2,
            'widest_gap_percent' => 4.2, 'quality' => 'normal', 'scan' => '180',
        ], $record->frame_provenance[0]);
        $this->assertSame(1, $this->sinogramModel->fresh()->total_predictions);
        $this->assertSame(0, $this->sinogramModel->fresh()->current_jobs_count);
    }

    public function test_the_scan_type_chosen_at_the_start_reaches_the_model(): void
    {
        Http::fake(['sinogram.example/*' => $this->restored()]);

        $record = $this->run_(['a.tif' => $this->tif(64, 8, 1), 'b.tif' => $this->tif(64, 8, 2)], ['scan_type' => '180']);

        $this->assertSame('completed', $record->status);
        $this->assertSame(['180', '180'], $this->scansSent());
        $this->apiAs($this->token)->getJson("/api/predictions/{$record->id}")
            ->assertOk()->assertJsonPath('data.scan_type', '180');
    }

    public function test_an_app_that_does_not_ask_for_a_scan_type_leaves_it_to_the_model(): void
    {
        Http::fake(['sinogram.example/*' => $this->restored()]);

        $record = $this->run_(['a.tif' => $this->tif()]);

        $this->assertSame(['auto'], $this->scansSent());
        $this->assertSame('auto', $record->scan_type);
    }

    public function test_an_unknown_scan_type_is_refused_before_anything_starts(): void
    {
        Http::fake();
        $id = $this->submit($this->sinogramModel, ['a.tif' => $this->tif()])->json('data.id');

        $this->apiAs($this->token)->postJson("/api/predictions/{$id}/start", ['scan_type' => '270'])
            ->assertStatus(422)->assertJsonValidationErrors('scan_type');

        $this->assertSame('uploaded', AnalysisRecord::findOrFail($id)->status);
        Http::assertNothingSent();
    }

    public function test_one_refused_sinogram_does_not_cost_the_others(): void
    {
        Http::fake(fn (WorkerCall $call) => $call->hasFile('file', null, 'lebar.tif')
            ? $this->rejected('gap_too_wide', 'Celah terlebar 40% dari tinggi sinogram.')
            : $this->restored());

        $record = $this->run_(['a.tif' => $this->tif(64, 8, 1), 'lebar.tif' => $this->tif(64, 8, 2)]);

        $this->assertSame('completed', $record->status);
        $this->assertSame(1, $record->output_files_count);
        $refused = collect($record->frame_provenance)->firstWhere('source', 'lebar.tif');
        $this->assertSame('rejected', $refused['status']);
        $this->assertSame('gap_too_wide', $refused['reason_code']);
        $this->assertSame('Celah terlebar 40% dari tinggi sinogram.', $refused['reason']);
        $this->assertNull($refused['frame']);
    }

    public function test_a_run_where_every_sinogram_is_refused_fails_with_the_reason(): void
    {
        Http::fake(['sinogram.example/*' => $this->rejected('no_missing_rows', 'Tidak ada baris yang hilang.')]);

        $record = $this->run_(['utuh.tif' => $this->tif()]);

        $this->assertSame('failed', $record->status);
        $this->assertStringContainsString('utuh.tif', $record->error_message);
        $this->assertStringContainsString('Tidak ada baris yang hilang.', $record->error_message);
        $this->assertSame('no_missing_rows', $record->frame_provenance[0]['reason_code']);
    }

    public function test_a_server_failure_fails_the_run_instead_of_blaming_the_sinogram(): void
    {
        Http::fake(['sinogram.example/*' => Http::response(['detail' => 'boom'], 500)]);

        $record = $this->run_(['a.tif' => $this->tif()]);

        $this->assertSame('failed', $record->status);
        $this->assertStringContainsString('inference failed', $record->error_message);
        $this->assertNull($record->frame_provenance);
    }

    public function test_an_absent_worker_is_reported_the_same_way_as_for_frames(): void
    {
        Http::fake(fn () => throw new ConnectionException('cURL error 7'));

        $record = $this->run_(['a.tif' => $this->tif()]);

        $this->assertSame('failed', $record->status);
        $this->assertStringContainsString('The model is not responding', $record->error_message);
    }

    // -------------------------------------------------------------- results

    public function test_the_archive_manifest_lists_what_happened_to_each_sinogram(): void
    {
        Http::fake(fn (WorkerCall $call) => $call->hasFile('file', null, 'lebar.tif')
            ? $this->rejected('gap_too_wide', 'Celah 40%, terlalu lebar.')
            : $this->restored(8, 16.7, 'warning'));
        $record = $this->run_(['a.tif' => $this->tif(64, 8, 1), 'lebar.tif' => $this->tif(64, 8, 2)]);

        $csv = app(ResultManifest::class)->csv(
            $record,
            Storage::files($record->input_folder),
            Storage::files($record->output_folder)
        );

        $this->assertSame(implode("\n", [
            'source,restored,status,missing_rows,total_rows,widest_gap_rows,widest_gap_percent,scan,note',
            'a.tif,a_restored.tif,restored,3,48,8,16.7,180,warning',
            'lebar.tif,,rejected,,,,,,"Celah 40%, terlalu lebar."',
            '',
        ]), $csv);
        $this->apiAs($this->token)->get("/api/predictions/{$record->id}/download/complete")->assertOk();
    }

    public function test_a_sinogram_run_cannot_be_repeated_on_a_frame_model(): void
    {
        Http::fake(['sinogram.example/*' => $this->restored()]);
        $record = $this->run_(['a.tif' => $this->tif()]);

        $this->apiAs($this->token)
            ->postJson("/api/predictions/{$record->id}/rerun", ['model_id' => $this->frameModel->id])
            ->assertStatus(422);
        $this->assertSame(1, AnalysisRecord::count());
    }

    public function test_a_sinogram_run_can_be_repeated_on_another_sinogram_model(): void
    {
        Http::fake(['*sinogram.example/*' => $this->restored()]);
        $record = $this->run_(['a.tif' => $this->tif()]);
        $other = Model::create([
            'name' => 'NAFNet 48', 'version' => 'beta', 'task' => 'sinogram_restoration',
            'endpoint_url' => 'https://sinogram.example/predict/nafnet48-sinogram',
            'status' => 'online', 'is_active' => true,
        ]);

        $id = $this->apiAs($this->token)
            ->postJson("/api/predictions/{$record->id}/rerun", ['model_id' => $other->id])
            ->assertCreated()->json('data.id');

        $rerun = AnalysisRecord::findOrFail($id);
        $this->assertSame('sinogram_restoration', $rerun->task);
        $this->assertSame('completed', $rerun->status);
        $this->assertSame(1, $rerun->output_files_count);
    }

    public function test_a_repeated_run_keeps_the_scan_type_unless_another_is_chosen(): void
    {
        Http::fake(['sinogram.example/*' => $this->restored()]);
        $record = $this->run_(['a.tif' => $this->tif()], ['scan_type' => '180']);

        $rerun = fn (array $options) => $this->apiAs($this->token)->postJson(
            "/api/predictions/{$record->id}/rerun",
            ['model_id' => $this->sinogramModel->id] + $options
        );
        $rerun([])->assertCreated();
        $rerun(['scan_type' => '360'])->assertCreated();
        $rerun(['scan_type' => 'miring'])->assertStatus(422);

        $this->assertSame(['180', '180', '360'], $this->scansSent());
    }

    public function test_the_administrator_test_sends_a_sinogram_with_missing_rows(): void
    {
        Http::fake(['sinogram.example/*' => $this->restored()]);

        $this->apiAs($this->adminToken)
            ->postJson("/api/admin/models/{$this->sinogramModel->id}/test")->assertOk();

        Http::assertSent(function (WorkerCall $call) {
            $tiff = collect($call->data())->firstWhere('name', 'file')['contents'] ?? '';
            $image = app(\App\Services\TiffPreview::class)->decode((string) $tiff);
            $rows = str_split($image['samples'] ?? '', $image['width'] * 2);
            $constant = count(array_filter($rows, fn ($row) => count(array_unique(str_split($row, 2))) === 1));

            return $image['width'] === 64 && $constant > 0 && $constant < count($rows) * 0.15;
        });
    }
}
