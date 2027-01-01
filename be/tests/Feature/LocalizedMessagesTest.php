<?php

namespace Tests\Feature;

use App\Models\AnalysisRecord;
use App\Models\Model;
use App\Models\User;
use App\Services\Notifier;
use App\Support\ApiMessages;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Storage;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/**
 * Messages follow the language chosen in the app's ID/EN switch.
 *
 * The clients send it as `Accept-Language`. What matters here: both languages
 * are complete, stored messages are covered, people's own words are not
 * touched, and a request without the header behaves as it always did.
 */
class LocalizedMessagesTest extends TestCase
{
    use RefreshDatabase;

    private function makeUser(string $email = 'peneliti@brin.go.id', string $role = 'user', bool $active = true): User
    {
        return User::create([
            'name' => 'Peneliti',
            'email' => $email,
            'password' => Hash::make('password123'),
            'role' => $role,
            'is_active' => $active,
        ]);
    }

    public function test_sign_in_error_follows_the_requested_language(): void
    {
        $this->makeUser();
        $attempt = fn (array $headers) => $this->postJson('/api/login', ['email' => 'peneliti@brin.go.id', 'password' => 'salah'], $headers);

        $attempt(['Accept-Language' => 'id'])
            ->assertStatus(422)
            ->assertHeader('Content-Language', 'id')
            ->assertJsonPath('message', 'Email atau kata sandi salah.')
            ->assertJsonPath('errors.email.0', 'Email atau kata sandi salah.');

        $attempt(['Accept-Language' => 'en'])->assertJsonPath('message', 'The provided credentials are incorrect.');
        $attempt([])->assertJsonPath('message', 'The provided credentials are incorrect.');
    }

    public function test_validation_messages_are_indonesian_with_readable_field_names(): void
    {
        $errors = $this->postJson('/api/login', [], ['Accept-Language' => 'id-ID,id;q=0.9,en;q=0.8'])->assertStatus(422);

        $errors->assertJsonPath('errors.email.0', 'Email wajib diisi.')
            ->assertJsonPath('errors.password.0', 'Kata sandi wajib diisi.')
            ->assertJsonPath('message', 'Email wajib diisi. (dan 1 kesalahan lain)');

        $this->postJson('/api/login', [], ['Accept-Language' => 'en'])
            ->assertJsonPath('errors.email.0', 'The email field is required.');
    }

    public function test_unknown_routes_and_missing_sessions_are_translated_too(): void
    {
        $this->getJson('/api/tidak-ada', ['Accept-Language' => 'id'])->assertNotFound()->assertJsonPath('message', 'Data tidak ditemukan.');
        $this->getJson('/api/user', ['Accept-Language' => 'id'])->assertUnauthorized()
            ->assertJsonPath('message', 'Anda belum masuk atau sesi sudah berakhir. Silakan masuk kembali.');
    }

    public function test_the_locale_does_not_leak_into_the_next_request(): void
    {
        $before = app()->getLocale();
        $this->postJson('/api/login', [], ['Accept-Language' => 'id']);

        $this->assertSame($before, app()->getLocale());
    }

    public function test_a_stored_prediction_error_is_translated_when_read(): void
    {
        $user = $this->makeUser();
        $model = Model::create(['name' => 'STU-Net', 'slug' => 'stu-net', 'version' => 'v1', 'endpoint_url' => 'http://127.0.0.1:1/predict', 'is_active' => true, 'status' => 'online']);
        $record = AnalysisRecord::create([
            'user_id' => $user->id, 'job_id' => 'job-1', 'model_id' => $model->id, 'task' => $model->task, 'file_name' => 'FeAl.zip',
            'input_folder' => 'predictions/1/job-1/input', 'output_folder' => 'predictions/1/job-1/output', 'status' => 'failed', 'input_files_count' => 2,
            'error_message' => 'Model returned HTTP 503 while generating FeAl_031.tif: busy', 'expires_at' => now()->addDay(),
        ]);
        $token = $this->tokenFor($user->email, 'password123');

        $show = fn (string $locale) => $this->withToken($token)->getJson("/api/predictions/{$record->id}", ['Accept-Language' => $locale])->assertOk();

        $show('id')->assertJsonPath('data.error_message', 'Model menjawab HTTP 503 saat membuat FeAl_031.tif: busy');
        $show('en')->assertJsonPath('data.error_message', 'Model returned HTTP 503 while generating FeAl_031.tif: busy');
    }

    public function test_notifications_are_translated_but_quoted_messages_are_not(): void
    {
        $user = $this->makeUser();
        $user->notify(new \App\Notifications\PlatformNotification('prediction.expiring', 'Results expire soon', 'The output of FeAl.zip is deleted in about 3 hour(s). Download it before then.'));
        $user->notify(new \App\Notifications\PlatformNotification('message.reply', 'Support replied', 'Forbidden.'));
        $token = $this->tokenFor($user->email, 'password123');

        $rows = collect($this->withToken($token)->getJson('/api/notifications', ['Accept-Language' => 'id'])->assertOk()->json('data'))->keyBy('type');

        $this->assertSame('Hasil segera dihapus', $rows['prediction.expiring']['title']);
        $this->assertSame('Hasil FeAl.zip akan dihapus sekitar 3 jam lagi. Unduh sebelum itu.', $rows['prediction.expiring']['body']);
        $this->assertSame('Balasan dari dukungan', $rows['message.reply']['title']);
        $this->assertSame('Forbidden.', $rows['message.reply']['body']);
    }

    /** @return array<string, array{string, string, string}> */
    public static function sentences(): array
    {
        return [
            'nested reason' => ['id', 'Failed to process upload: The archive contains no .tif files.', 'Unggahan gagal diproses: Arsip tidak berisi berkas .tif.'],
            'several parts' => ['id', 'a.tif is 300 pixels wide. Sinograms must be 64 to 256 pixels wide.', 'Lebar a.tif adalah 300 piksel. Lebar sinogram harus 64 sampai 256 piksel.'],
            'worker wording' => ['en', 'Celah terlebar 20 dari 48 baris (41,7%). Batasnya 30%.', 'The widest gap is 20 of 48 rows (41,7%). The limit is 30%.'],
            'already in that language' => ['id', 'Model berhasil dihapus', 'Model berhasil dihapus'],
            'unknown' => ['id', 'SQLSTATE[HY000]', 'SQLSTATE[HY000]'],
        ];
    }

    #[DataProvider('sentences')]
    public function test_sentences_with_varying_parts(string $locale, string $source, string $expected): void
    {
        $this->assertSame($expected, ApiMessages::translate($source, $locale));
    }

    /**
     * Every fixed sentence the API can answer with exists in both languages.
     * A new one without a translation fails here instead of in front of a user.
     */
    public function test_every_literal_api_message_has_a_translation(): void
    {
        $id = json_decode(file_get_contents(lang_path('id.json')), true);
        $en = json_decode(file_get_contents(lang_path('en.json')), true);
        $missing = [];

        foreach (new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator(app_path(), \FilesystemIterator::SKIP_DOTS)) as $file) {
            if ($file->getExtension() !== 'php' || str_contains($file->getPathname(), 'Console')) {
                continue;
            }
            $code = file_get_contents($file->getPathname());
            preg_match_all("/(?:'message' => |abort(?:_if|_unless)?\([^;]*?\d{3},\s*|IntakeException\(\s*)((?:'(?:[^'\\\\]|\\\\.)*'(?:\s*\.\s*)?)+)/s", $code, $found);
            foreach ($found[1] as $literal) {
                preg_match_all("/'((?:[^'\\\\]|\\\\.)*)'/s", $literal, $parts);
                $sentence = stripslashes(implode('', $parts[1]));
                // A literal that continues with a variable is covered by its template.
                if (str_ends_with(rtrim($literal), '.') || $sentence === 'API is running') {
                    continue;
                }
                if (! isset($id[$sentence]) && ! isset($en[$sentence])) {
                    $missing[] = $sentence;
                }
            }
        }

        $this->assertSame([], array_values(array_unique($missing)));
    }

    public function test_translations_keep_every_placeholder(): void
    {
        foreach (['id', 'en'] as $locale) {
            foreach (json_decode(file_get_contents(lang_path("{$locale}.json")), true) as $source => $translation) {
                preg_match_all('/:[a-z_]+/', $source, $a);
                preg_match_all('/:[a-z_]+/', $translation, $b);
                $this->assertEqualsCanonicalizing(array_unique($a[0]), array_unique($b[0]), $source);
            }
        }
    }

    public function test_a_new_app_version_is_announced_once_to_every_active_account(): void
    {
        Storage::fake('local');
        $user = $this->makeUser();
        $this->makeUser('admin@brin.go.id', 'admin');
        $inactive = $this->makeUser('nonaktif@brin.go.id', 'user', false);
        $publish = fn (string $name, int $code) => Storage::put('mobile-releases/latest.json', json_encode([
            'filename' => "deepct-ai-v{$name}-build{$code}.apk", 'version_name' => $name, 'version_code' => $code, 'updated_at' => '2027-01-01T18:30:00Z',
        ]));

        $publish('2.2.0', 25);
        $this->artisan('mobile-app:announce')->expectsOutputToContain('Notified 2 account(s)')->assertSuccessful();
        $this->artisan('mobile-app:announce')->expectsOutputToContain('Notified 0 account(s)')->assertSuccessful();

        $this->assertSame(0, $inactive->notifications()->count());
        $notice = $user->notifications()->sole()->data;
        $this->assertSame('app.update', $notice['type']);
        $this->assertStringContainsString('02/01/2027', $notice['body']); // 01:30 WIB the next day
        $this->assertSame('New app version: 2.2.0', ApiMessages::translate($notice['title'], 'en'));
        $this->assertStringStartsWith('DeepCT for Android 2.2.0 was released on 02/01/2027.', ApiMessages::translate($notice['body'], 'en'));

        // The next version replaces the unread notice instead of piling up.
        $publish('2.3.0', 26);
        $this->artisan('mobile-app:announce')->assertSuccessful();
        $this->assertSame(26, $user->notifications()->sole()->data['meta']['version_code']);
    }

    public function test_announcing_without_a_release_fails_quietly(): void
    {
        Storage::fake('local');
        $this->artisan('mobile-app:announce')->assertFailed();
    }
}
