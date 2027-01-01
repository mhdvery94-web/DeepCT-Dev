<?php

namespace App\Console\Commands;

use App\Services\Notifier;
use Illuminate\Console\Command;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Storage;

/**
 * Tell every active account about the Android app that was just published.
 *
 * Run by the release workflow after `latest.json` is in place. Safe to run
 * again: an account hears about each version once.
 */
class AnnounceMobileApp extends Command
{
    protected $signature = 'mobile-app:announce';

    protected $description = 'Notify active accounts about the latest published Android app';

    public function handle(): int
    {
        $manifest = json_decode((string) Storage::get('mobile-releases/latest.json'), true);

        if (! is_array($manifest) || empty($manifest['version_name']) || empty($manifest['version_code'])) {
            $this->error('No published mobile release found.');

            return self::FAILURE;
        }

        $told = Notifier::mobileAppReleased(
            (string) $manifest['version_name'],
            (int) $manifest['version_code'],
            Carbon::parse($manifest['updated_at'] ?? 'now'),
        );

        $this->info("Notified {$told} account(s) about v{$manifest['version_name']}.");

        return self::SUCCESS;
    }
}
