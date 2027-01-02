import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fe/services/app_installer.dart';
import 'package:fe/services/app_language.dart';
import 'package:fe/services/app_update.dart';
import 'package:fe/widgets/app_update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _published(int code, {String name = '9.9.0'}) => {
  'available': true,
  'version_name': name,
  'version_code': code,
  'updated_at': '2027-01-01T18:30:00.000000Z',
  'download_url': '/api/mobile-app/latest/download',
};

/// What a server with patches publishes.
Map<String, dynamic> _checkable(int code, {int from = AppVersion.code}) => {
  ..._published(code),
  'size_bytes': 61700000,
  'sha256': 'a' * 64,
  'patches': [
    {
      'from_version_code': from,
      'from_sha256': 'b' * 64,
      'sha256': 'c' * 64,
      'size_bytes': 3949004,
      'download_url': '/api/mobile-app/latest/patch/$from',
    },
  ],
};

class _FakeInstaller extends AppInstaller {
  _FakeInstaller(this.steps)
    : super(fetch: (_) async => const Stream<Uint8List>.empty());

  /// Each call to [prepare] runs the next one.
  final List<Future<File?> Function(bool Function(double?) onProgress)> steps;
  int opened = 0;

  @override
  Future<File?> prepare(
    AppRelease release, {
    required bool Function(double? share) onProgress,
  }) => steps.removeAt(0)(onProgress);

  @override
  Future<void> open(File apk) async => opened++;
}

Future<void> _openDialog(WidgetTester tester, AppRelease release) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showAppUpdateDialog(context, release),
          child: const Text('buka'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('buka'));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    AppLanguage.code = 'id';
    AppInstaller.instance = AppInstaller();
  });

  test('the version in the app is the version in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('version: ${AppVersion.name}+${AppVersion.code}'));
  });

  test('reads a release, with its date in Jakarta time and the chosen language', () {
    final release = AppRelease.tryParse(_published(AppVersion.code + 1))!;
    expect(release.isNewer, isTrue);
    expect(release.releasedOn, '2 Januari 2027');
    expect('${release.downloadUrl}', 'https://api.deepct-ai.com/api/mobile-app/latest/download');
    AppLanguage.code = 'en';
    expect(release.releasedOn, '2 January 2027');
  });

  test('ignores unpublished, malformed and foreign releases', () {
    expect(AppRelease.tryParse(null), isNull);
    expect(AppRelease.tryParse({'available': false}), isNull);
    expect(AppRelease.tryParse({..._published(99), 'version_code': '99'}), isNull);
    expect(
      AppRelease.tryParse({..._published(99), 'download_url': 'https://evil.test/a.apk'}),
      isNull,
    );
    expect(AppRelease.tryParse(_published(AppVersion.code))!.isNewer, isFalse);
  });

  test('offers the patch for this build, or else the complete file', () {
    final small = AppRelease.tryParse(_checkable(AppVersion.code + 1))!;
    expect(small.installsInApp, isTrue);
    expect(small.downloadBytes, 3949004);
    expect('${small.patch!.downloadUrl}', endsWith('/latest/patch/${AppVersion.code}'));

    final other = AppRelease.tryParse(_checkable(AppVersion.code + 1, from: 3))!;
    expect(other.patch, isNull);
    expect(other.downloadBytes, 61700000);

    // Nothing to check the file against, so the browser handles it.
    final old = AppRelease.tryParse({
      ..._checkable(AppVersion.code + 1),
      'sha256': null,
    })!;
    expect(old.installsInApp, isFalse);
    expect(old.patch, isNull);
  });

  test('announces a newer version once and asks again only after six hours', () async {
    var asked = 0;
    final update = AppUpdate(
      fetch: () async {
        asked++;
        return {'data': _published(AppVersion.code + 1)};
      },
    );
    final start = DateTime(2027, 1, 1, 8);

    await update.check(now: start);
    expect(update.updateAvailable, isTrue);
    expect(update.takeAnnouncement()?.versionName, '9.9.0');
    expect(update.takeAnnouncement(), isNull);

    await update.check(now: start.add(const Duration(hours: 5)));
    expect(asked, 1);
    await update.check(now: start.add(const Duration(hours: 7)));
    expect(asked, 2);
    expect(update.takeAnnouncement(), isNull);
  });

  test('a failed check is silent and is retried', () async {
    var asked = 0;
    final update = AppUpdate(
      fetch: () async => asked++ == 0
          ? throw StateError('offline')
          : {'data': _published(AppVersion.code)},
    );
    await update.check();
    expect(update.latest, isNull);
    await update.check();
    expect(update.latest, isNotNull);
    expect(update.takeAnnouncement(), isNull);
  });

  testWidgets('the dialog shows both versions, the date and the download button', (tester) async {
    await _openDialog(tester, AppRelease.tryParse(_published(AppVersion.code + 1))!);
    expect(find.text('Versi baru tersedia'), findsOneWidget);
    expect(find.text('Versi terpasang: ${AppVersion.name}'), findsOneWidget);
    expect(find.text('Versi terbaru: 9.9.0'), findsOneWidget);
    expect(find.text('Terakhir diperbarui: 2 Januari 2027'), findsOneWidget);
    expect(find.text('Unduh'), findsOneWidget);
    await tester.tap(find.text('Nanti'));
    await tester.pumpAndSettle();

    await _openDialog(tester, AppRelease.tryParse(_published(AppVersion.code))!);
    expect(find.text('Aplikasi sudah terbaru'), findsOneWidget);
    expect(find.text('Unduh'), findsNothing);
    expect(find.text('Perbarui'), findsNothing);
  });

  testWidgets('updates inside the app: failure, retry, progress, install', (tester) async {
    late bool Function(double?) report;
    final done = Completer<File?>();
    final installer = _FakeInstaller([
      (_) async => throw const FileSystemException('No space left on device'),
      (onProgress) {
        report = onProgress;
        return done.future;
      },
    ]);
    AppInstaller.instance = installer;
    await _openDialog(tester, AppRelease.tryParse(_checkable(AppVersion.code + 1))!);
    expect(find.text('Ukuran unduhan: 3,9 MB'), findsOneWidget);

    await tester.tap(find.text('Perbarui'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Periksa ruang penyimpanan'), findsOneWidget);
    expect(find.textContaining('No space'), findsNothing);

    await tester.tap(find.text('Perbarui'));
    await tester.pump();
    expect(find.textContaining('Periksa ruang penyimpanan'), findsNothing);
    expect(report(0.42), isTrue);
    await tester.pump();
    expect(find.text('Mengunduh 42%'), findsOneWidget);
    expect(find.text('Batal'), findsOneWidget);
    report(1);
    await tester.pump();
    expect(find.text('Menyiapkan pembaruan…'), findsOneWidget);

    done.complete(File('deepct-ai.apk'));
    await tester.pumpAndSettle();
    expect(installer.opened, 1);
    await tester.tap(find.text('Pasang'));
    expect(installer.opened, 2);
  });

  testWidgets('cancelling stops the download', (tester) async {
    late bool Function(double?) report;
    AppInstaller.instance = _FakeInstaller([
      (onProgress) {
        report = onProgress;
        return Completer<File?>().future;
      },
    ]);
    await _openDialog(tester, AppRelease.tryParse(_checkable(AppVersion.code + 1))!);
    await tester.tap(find.text('Perbarui'));
    await tester.pump();
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(report(0.5), isFalse);
  });
}
