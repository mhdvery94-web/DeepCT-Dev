import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fe/utils/file_download_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('deepct_dl_test_');
    downloadDirectoryOverride = tempDir;
  });

  tearDown(() async {
    downloadDirectoryOverride = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('saveTextFile writes CSV content cleanly', () async {
    const csv = 'Timestamp,User,Type\r\n2026-12-19,Admin,login\r\n';
    final path = await saveTextFile(
      filename: 'activity_logs_test.csv',
      content: csv,
    );

    final file = File(path);
    expect(await file.exists(), isTrue);
    expect(await file.readAsString(), csv);
  });

  test('saveVerifiedStream rejects corrupt MD5 and removes partial file', () async {
    final payload = Uint8List.fromList(utf8.encode('deepct-test-payload'));
    const badMd5 = '00000000000000000000000000000000';

    await expectLater(
      saveVerifiedStream(
        filename: 'corrupt_check.zip',
        bytes: Stream<Uint8List>.fromIterable([payload]),
        expectedMd5: badMd5,
        totalBytes: payload.length,
      ),
      throwsA(isA<StateError>()),
    );

    final leftover = tempDir.listSync();
    expect(leftover, isEmpty);
  });

  test('saveVerifiedStream verifies exact MD5 and reports progress', () async {
    final payload = Uint8List.fromList(utf8.encode('deepct-verified-stream-bytes'));
    final goodMd5 = md5.convert(payload).toString();
    final progressEvents = <int>[];

    final savedPath = await saveVerifiedStream(
      filename: 'verified_check.zip',
      bytes: Stream<Uint8List>.fromIterable([
        payload.sublist(0, 10),
        payload.sublist(10),
      ]),
      expectedMd5: goodMd5,
      totalBytes: payload.length,
      onProgress: progressEvents.add,
    );

    expect(progressEvents, [10, payload.length]);
    final savedFile = File(savedPath);
    expect(await savedFile.exists(), isTrue);
    expect(await savedFile.readAsBytes(), payload);
  });
}
