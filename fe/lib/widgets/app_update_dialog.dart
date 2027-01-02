import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_client.dart';
import '../services/app_installer.dart';
import '../services/app_language.dart';
import '../services/app_update.dart';
import 'app_dialog.dart';

/// Tells the user which version is installed and which one is current, and
/// installs the new one.
Future<void> showAppUpdateDialog(BuildContext context, AppRelease release) {
  return showAppDialog<void>(
    context: context,
    // A stray tap next to the dialog must not stop a running download.
    barrierDismissible: !release.isNewer,
    builder: (_) => _AppUpdateDialog(release),
  );
}

enum _Step { offer, download, ready }

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog(this.release);

  final AppRelease release;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  static const _say = AppLanguage.say;

  _Step _step = _Step.offer;
  double? _share;
  File? _apk;
  String? _error;

  Future<void> _update() async {
    setState(() {
      _step = _Step.download;
      _share = null;
      _error = null;
    });
    try {
      final apk = await AppInstaller.instance.prepare(
        widget.release,
        onProgress: (share) {
          // Closing the dialog is how the user cancels.
          if (mounted) setState(() => _share = share);
          return mounted;
        },
      );
      if (apk == null || !mounted) return;
      setState(() {
        _step = _Step.ready;
        _apk = apk;
      });
      await _install();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _step = _Step.offer;
        _error = transferError(error);
      });
    }
  }

  Future<void> _install() async {
    try {
      await AppInstaller.instance.open(_apk!);
    } catch (_) {
      if (mounted) setState(() => _error = AppLanguage.unexpected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final theme = Theme.of(context);
    final date = release.releasedOn;
    final error = _error;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            release.isNewer
                ? _say(id: 'Versi baru tersedia', en: 'New version available')
                : _say(id: 'Aplikasi sudah terbaru', en: 'The app is up to date'),
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Text(
            _say(
              id: 'Versi terpasang: ${AppVersion.name}',
              en: 'Installed version: ${AppVersion.name}',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _say(
              id: 'Versi terbaru: ${release.versionName}',
              en: 'Latest version: ${release.versionName}',
            ),
          ),
          if (date != null) ...[
            const SizedBox(height: 4),
            Text(_say(id: 'Terakhir diperbarui: $date', en: 'Last updated: $date')),
          ],
          if (release.isNewer) ...[const SizedBox(height: 12), ..._progress()],
          if (error != null) ...[
            const SizedBox(height: 12),
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(switch (_step) {
                  _Step.download => _say(id: 'Batal', en: 'Cancel'),
                  _Step.offer when release.isNewer => _say(id: 'Nanti', en: 'Later'),
                  _ => _say(id: 'Tutup', en: 'Close'),
                }),
              ),
              if (_action() case final action?) ...[const SizedBox(width: 8), action],
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _progress() {
    final release = widget.release;
    final share = _share;

    switch (_step) {
      case _Step.offer when !release.installsInApp:
        return [
          Text(
            _say(
              id: 'Unduh berkasnya, lalu buka untuk memasang. Kalau Android menolak, hapus dulu aplikasi yang lama. Data Anda tetap tersimpan di server.',
              en: 'Download the file, then open it to install. If Android refuses, uninstall the old app first. Your data stays on the server.',
            ),
          ),
        ];
      case _Step.offer:
        final size = release.downloadBytes;
        final megabytes = size == null ? null : (size / 1e6).toStringAsFixed(1);
        return [
          if (megabytes != null) ...[
            Text(
              _say(
                id: 'Ukuran unduhan: ${megabytes.replaceAll('.', ',')} MB',
                en: 'Download size: $megabytes MB',
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text(
            _say(
              id: 'Versi lama tidak perlu dihapus, dan Anda tidak perlu masuk lagi.',
              en: 'You do not need to uninstall the old version or sign in again.',
            ),
          ),
        ];
      case _Step.download:
        final assembling = share == 1;
        return [
          Text(
            assembling
                ? _say(id: 'Menyiapkan pembaruan…', en: 'Preparing the update…')
                : share == null
                ? _say(id: 'Mengunduh…', en: 'Downloading…')
                : _say(
                    id: 'Mengunduh ${(share * 100).floor()}%',
                    en: 'Downloading ${(share * 100).floor()}%',
                  ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: assembling ? null : share),
        ];
      case _Step.ready:
        return [
          Text(
            _say(
              id: 'Pembaruan siap dipasang. Kalau Android meminta izin, izinkan DeepCT memasang aplikasi.',
              en: 'The update is ready to install. If Android asks, allow DeepCT to install apps.',
            ),
          ),
        ];
    }
  }

  Widget? _action() {
    final release = widget.release;
    if (!release.isNewer) return null;

    return switch (_step) {
      _Step.download => null,
      _Step.ready => ElevatedButton(
        onPressed: _install,
        child: Text(_say(id: 'Pasang', en: 'Install')),
      ),
      _Step.offer when release.installsInApp => ElevatedButton(
        onPressed: _update,
        child: Text(_say(id: 'Perbarui', en: 'Update')),
      ),
      _Step.offer => ElevatedButton(
        onPressed: () {
          Navigator.pop(context);
          launchUrl(release.downloadUrl, mode: LaunchMode.externalApplication);
        },
        child: Text(_say(id: 'Unduh', en: 'Download')),
      ),
    };
  }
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
