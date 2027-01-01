import 'dart:io';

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

void main() {
  tearDown(() => AppLanguage.code = 'id');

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
    Future<void> open(int code) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showAppUpdateDialog(context, AppRelease.tryParse(_published(code))!),
              child: const Text('buka'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();
    }

    await open(AppVersion.code + 1);
    expect(find.text('Versi baru tersedia'), findsOneWidget);
    expect(find.text('Versi terpasang: ${AppVersion.name}'), findsOneWidget);
    expect(find.text('Versi terbaru: 9.9.0'), findsOneWidget);
    expect(find.text('Terakhir diperbarui: 2 Januari 2027'), findsOneWidget);
    expect(find.text('Unduh'), findsOneWidget);
    await tester.tap(find.text('Nanti'));
    await tester.pumpAndSettle();

    await open(AppVersion.code);
    expect(find.text('Aplikasi sudah terbaru'), findsOneWidget);
    expect(find.text('Unduh'), findsNothing);
  });
}
