import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fe/services/api_client.dart';
import 'package:fe/services/apk_patch.dart';
import 'package:fe/services/app_installer.dart';
import 'package:fe/services/app_update.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// One patch: copy the old file with every byte changed by [add], insert
/// [extra], move the old position by [seek], repeat.
Uint8List _patch(int newSize, List<({List<int> add, List<int> extra, int seek})> records) {
  final out = BytesBuilder()..add('DCTPATCH1'.codeUnits);
  void number(int value, int bytes) => out.add([
    for (var i = 0; i < bytes; i++) (value >> (8 * i)) & 0xff,
  ]);
  number(newSize, 8);
  for (final record in records) {
    number(record.add.length, 4);
    number(record.extra.length, 4);
    number(record.seek, 8);
    out
      ..add(record.add)
      ..add(record.extra);
  }
  return Uint8List.fromList(gzip.encode(out.takeBytes()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('id.go.brin.neutronct/update');

  final old = Uint8List.fromList(List.generate(2000, (i) => i % 256));
  // Two changed bytes, an insertion, then a jump back to the start.
  final wanted = Uint8List.fromList([
    (old[0] + 255) % 256, old[1], (old[2] + 7) % 256, ...old.sublist(3, 1000), //
    ...'sisipan'.codeUnits, ...old.sublist(0, 500),
  ]);
  final patch = _patch(wanted.length, [
    (add: [255, 0, 7, ...List.filled(997, 0)], extra: 'sisipan'.codeUnits, seek: 50),
    (add: const [], extra: const [], seek: -1050),
    (add: List.filled(500, 0), extra: const [], seek: 0),
  ]);

  late Directory temp;
  late File installed;
  late List<String> asked;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('deepct_update_');
    installed = File('${temp.path}/base.apk')..writeAsBytesSync(old);
    asked = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => installed.path);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    temp.deleteSync(recursive: true);
  });

  AppRelease release() => AppRelease(
    versionName: '9.9.0',
    versionCode: 99,
    updatedAt: null,
    downloadUrl: Uri.parse('https://api.test/full'),
    sizeBytes: wanted.length,
    sha256: '${sha256.convert(wanted)}',
    patch: AppPatch(
      fromSha256: '${sha256.convert(old)}',
      sha256: '${sha256.convert(patch)}',
      sizeBytes: patch.length,
      downloadUrl: Uri.parse('https://api.test/patch'),
    ),
  );

  AppInstaller installer({Uint8List? full, Uint8List? small}) => AppInstaller(
    cacheDirectory: () async => temp,
    fetch: (url) async {
      asked.add(url.path);
      return Stream.value(url.path == '/patch' ? small ?? patch : full ?? wanted);
    },
  );

  test('rebuilds the new file from the old one', () async {
    final source = File('${temp.path}/p')..writeAsBytesSync(patch);
    final target = '${temp.path}/new';
    await applyApkPatch(oldPath: installed.path, patchPath: source.path, newPath: target);
    expect(File(target).readAsBytesSync(), wanted);
  });

  test('refuses foreign and shortened update files', () async {
    final whole = gzip.decode(patch);
    for (final bytes in [
      gzip.encode('BSDIFF40 something else'.codeUnits),
      gzip.encode(whole.sublist(0, whole.length - 10)),
      [1, 2, 3],
    ]) {
      final source = File('${temp.path}/p')..writeAsBytesSync(bytes);
      await expectLater(
        applyApkPatch(
          oldPath: installed.path,
          patchPath: source.path,
          newPath: '${temp.path}/new',
        ),
        throwsFormatException,
      );
    }
  });

  test('downloads only the patch, and reuses the finished file', () async {
    final shares = <double?>[];
    bool record(double? share) {
      shares.add(share);
      return true;
    }

    final apk = await installer().prepare(release(), onProgress: record);
    expect(apk!.readAsBytesSync(), wanted);
    expect(apk.path, endsWith('/updates/deepct-ai.apk'));
    expect(asked, ['/patch']);
    expect(shares.last, 1);

    await installer().prepare(release(), onProgress: record);
    expect(asked, ['/patch']);

    await installer().cleanUp();
    expect(apk.existsSync(), isFalse);
  });

  test('falls back to the complete file when the patch does not fit', () async {
    installed.writeAsBytesSync([...old, 0]);
    final apk = await installer().prepare(release(), onProgress: (_) => true);
    expect(apk!.readAsBytesSync(), wanted);
    expect(asked, ['/patch', '/full']);

    asked.clear();
    await installer().cleanUp();
    installed.writeAsBytesSync(old);
    final damaged = Uint8List.fromList(patch)..last ^= 1;
    await installer(small: damaged).prepare(release(), onProgress: (_) => true);
    expect(asked, ['/patch', '/full']);
  });

  test('never hands over a file that does not match', () async {
    installed.writeAsBytesSync(const []);
    await expectLater(
      installer(full: old).prepare(release(), onProgress: (_) => true),
      throwsA(isA<ApiException>()),
    );
  });

  test('stops when the user cancels', () async {
    expect(await installer().prepare(release(), onProgress: (_) => false), isNull);
    expect(asked, ['/patch']);
  });
}
