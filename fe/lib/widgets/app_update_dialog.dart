import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_language.dart';
import '../services/app_update.dart';
import 'app_dialog.dart';

/// Tells the user which version is installed, which one is current, and where
/// to get it.
Future<void> showAppUpdateDialog(BuildContext context, AppRelease release) {
  const say = AppLanguage.say;
  final date = release.releasedOn;
  final newer = release.isNewer;

  return showAppAlertDialog<void>(
    context: context,
    title: newer
        ? say(id: 'Versi baru tersedia', en: 'New version available')
        : say(id: 'Aplikasi sudah terbaru', en: 'The app is up to date'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          say(
            id: 'Versi terpasang: ${AppVersion.name}',
            en: 'Installed version: ${AppVersion.name}',
          ),
        ),
        const SizedBox(height: 4),
        Text(
          say(
            id: 'Versi terbaru: ${release.versionName}',
            en: 'Latest version: ${release.versionName}',
          ),
        ),
        if (date != null) ...[
          const SizedBox(height: 4),
          Text(say(id: 'Terakhir diperbarui: $date', en: 'Last updated: $date')),
        ],
        if (newer) ...[
          const SizedBox(height: 12),
          Text(
            say(
              id: 'Unduh berkasnya, lalu buka untuk memasang. Kalau Android menolak, hapus dulu aplikasi yang lama. Data Anda tetap tersimpan di server.',
              en: 'Download the file, then open it to install. If Android refuses, uninstall the old app first. Your data stays on the server.',
            ),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(
          newer ? say(id: 'Nanti', en: 'Later') : say(id: 'Tutup', en: 'Close'),
        ),
      ),
      if (newer)
        ElevatedButton(
          onPressed: () {
            Navigator.pop(context);
            launchUrl(release.downloadUrl, mode: LaunchMode.externalApplication);
          },
          child: Text(say(id: 'Unduh', en: 'Download')),
        ),
    ],
  );
}

/// Opens the dialog from a notification, asking the server first.
Future<void> openAppUpdate(BuildContext context) async {
  await AppUpdate.instance.check(force: true);
  if (!context.mounted) return;

  final release = AppUpdate.instance.latest;
  if (release != null) return showAppUpdateDialog(context, release);

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        AppLanguage.say(
          id: 'Versi terbaru belum dapat diperiksa. Coba beberapa saat lagi.',
          en: 'The latest version could not be checked. Please try again in a moment.',
        ),
      ),
    ),
  );
}
