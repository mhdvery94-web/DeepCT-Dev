import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../services/api_client.dart';
import '../services/app_language.dart';

/// Test-only directory override so unit tests stay isolated in a temp folder.
@visibleForTesting
Directory? downloadDirectoryOverride;

const MethodChannel _androidDownloadsChannel = MethodChannel(
  'id.go.brin.neutronct/downloads',
);

String get _downloading =>
    AppLanguage.say(id: 'Mengunduh', en: 'Downloading');

String get _downloadFinished =>
    AppLanguage.say(id: 'Unduhan selesai', en: 'Download complete');

String _savedAs(String filename) => AppLanguage.say(
  id: 'Tersimpan di Download/$filename',
  en: 'Saved to Download/$filename',
);

int _nextNotificationId() =>
    (DateTime.now().microsecondsSinceEpoch & 0x3fffffff) + 1000;

/// Writes [bytes] to a file named [filename] in the platform's public download
/// location and returns a user-friendly location string.
///
/// On Android this publishes directly into the public `Download/` directory via
/// `MediaStore.Downloads` (never `Android/data/`) and posts a native Android
/// status-bar download notification.
Future<String> saveBytesFile({
  required String filename,
  required Uint8List bytes,
  String mimeType = 'application/octet-stream',
}) async {
  if (Platform.isAndroid) {
    final saved = await _saveViaAndroidPublicDownloads(
      filename: filename,
      mimeType: mimeType,
      writeTemp: (tempFile) => tempFile.writeAsBytes(bytes, flush: true),
    );
    if (saved != null) return saved;
  }

  final directory = await _downloadDirectory();
  final file = File('${directory.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

/// Write a response to a temporary file and publish it only after its digest
/// matches the server's header. A truncated download never replaces a good one.
///
/// On Android, displays live download progress in the system status bar and
/// publishes the verified archive directly into the public `Download/` folder.
Future<String> saveVerifiedStream({
  required String filename,
  required Stream<Uint8List> bytes,
  required String expectedMd5,
  void Function(int received)? onProgress,
  int? totalBytes,
  String mimeType = 'application/zip',
}) async {
  final useAndroidPublic = Platform.isAndroid;
  final notificationId = _nextNotificationId();

  Directory stagingDir;
  if (useAndroidPublic) {
    stagingDir = await getTemporaryDirectory();
    await _invokeAndroidQuiet('ensureNotificationPermission');
    await _invokeAndroidQuiet('updateProgress', {
      'id': notificationId,
      'title': _downloading,
      'filename': filename,
      'progress': 0,
      'max': 100,
      'indeterminate': totalBytes == null || totalBytes <= 0,
    });
  } else {
    stagingDir = await _downloadDirectory();
  }

  var target = File('${stagingDir.path}${Platform.pathSeparator}$filename');
  if (await target.exists()) {
    target = File(
      '${stagingDir.path}${Platform.pathSeparator}'
      '${DateTime.now().microsecondsSinceEpoch}_$filename',
    );
  }
  final partial = File('${target.path}.part');
  RandomAccessFile? handle;
  Digest? digest;
  final hash = md5.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback(
      (values) => digest = values.single,
    ),
  );
  var received = 0;
  var lastNotifPct = -1;
  var lastNotifAt = DateTime.fromMillisecondsSinceEpoch(0);

  try {
    handle = await partial.open(mode: FileMode.write);
    await for (final chunk in bytes) {
      await handle.writeFrom(chunk);
      hash.add(chunk);
      received += chunk.length;
      onProgress?.call(received);

      if (useAndroidPublic && totalBytes != null && totalBytes > 0) {
        final pct = ((received / totalBytes) * 100).round().clamp(0, 100);
        final now = DateTime.now();
        if (pct != lastNotifPct &&
            (pct == 100 ||
                (pct - lastNotifPct).abs() >= 2 ||
                now.difference(lastNotifAt).inMilliseconds >= 400)) {
          lastNotifPct = pct;
          lastNotifAt = now;
          await _invokeAndroidQuiet('updateProgress', {
            'id': notificationId,
            'title': _downloading,
            'filename': filename,
            'progress': pct,
            'max': 100,
            'indeterminate': false,
          });
        }
      }
    }
    hash.close();
    await handle.close();
    handle = null;

    if (digest?.toString() != expectedMd5.toLowerCase()) {
      throw StateError(
        AppLanguage.say(
          id: 'Berkas yang diunduh tidak utuh. Silakan unduh ulang.',
          en: 'The downloaded file is incomplete. Please download it again.',
        ),
      );
    }

    if (useAndroidPublic) {
      await _invokeAndroidQuiet('updateProgress', {
        'id': notificationId,
        'title': AppLanguage.say(
          id: 'Menyimpan ke folder Download…',
          en: 'Saving to the Download folder…',
        ),
        'filename': filename,
        'progress': 100,
        'max': 100,
        'indeterminate': true,
      });
      try {
        final result = await _androidDownloadsChannel
            .invokeMapMethod<String, dynamic>('saveToDownloads', {
              'sourcePath': partial.path,
              'filename': filename,
              'mimeType': mimeType,
              'notificationId': notificationId,
              'notifyTitle': _downloadFinished,
              'notifyBody': _savedAs(filename),
            });
        final displayPath = result?['displayPath']?.toString();
        if (displayPath != null && displayPath.isNotEmpty) {
          return displayPath;
        }
      } on MissingPluginException {
        // Fallback when running under unit tests without Android Activity channel.
      }
    }

    await partial.rename(target.path);
    return target.path;
  } catch (e) {
    if (handle != null) await handle.close();
    if (await partial.exists()) await partial.delete();
    if (useAndroidPublic) {
      await _invokeAndroidQuiet('showError', {
        'notificationId': notificationId,
        'title': AppLanguage.say(id: 'Unduhan gagal', en: 'Download failed'),
        'message': '$filename. ${transferError(e)}',
      });
    }
    rethrow;
  }
}

/// Convenience wrapper for text payloads such as the CSV export.
Future<String> saveTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/csv',
}) {
  return saveBytesFile(
    filename: filename,
    bytes: Uint8List.fromList(utf8.encode(content)),
    mimeType: mimeType,
  );
}

Future<String?> _saveViaAndroidPublicDownloads({
  required String filename,
  required String mimeType,
  required Future<void> Function(File tempFile) writeTemp,
}) async {
  final notificationId = _nextNotificationId();
  File? tempFile;
  try {
    await _invokeAndroidQuiet('ensureNotificationPermission');
    final tempDir = await getTemporaryDirectory();
    tempFile = File(
      '${tempDir.path}${Platform.pathSeparator}'
      '${DateTime.now().microsecondsSinceEpoch}_$filename',
    );
    await writeTemp(tempFile);

    final result = await _androidDownloadsChannel
        .invokeMapMethod<String, dynamic>('saveToDownloads', {
          'sourcePath': tempFile.path,
          'filename': filename,
          'mimeType': mimeType,
          'notificationId': notificationId,
          'notifyTitle': _downloadFinished,
          'notifyBody': _savedAs(filename),
        });
    final displayPath = result?['displayPath']?.toString();
    if (displayPath != null && displayPath.isNotEmpty) {
      return displayPath;
    }
    return null;
  } on MissingPluginException {
    if (tempFile != null && await tempFile.exists()) {
      await tempFile.delete();
    }
    return null;
  } catch (_) {
    if (tempFile != null && await tempFile.exists()) {
      await tempFile.delete();
    }
    rethrow;
  }
}

Future<void> _invokeAndroidQuiet(
  String method, [
  Map<String, dynamic>? args,
]) async {
  try {
    await _androidDownloadsChannel.invokeMethod<dynamic>(method, args);
  } on MissingPluginException {
    // Non-Android / unit test environment without native MethodChannel.
  } catch (_) {
    // Notification failures must never abort a valid file download.
  }
}

Future<Directory> _downloadDirectory() async {
  if (downloadDirectoryOverride != null) return downloadDirectoryOverride!;
  if (Platform.isAndroid) {
    final dirs = await getExternalStorageDirectories(
      type: StorageDirectory.downloads,
    );
    if (dirs != null && dirs.isNotEmpty) return dirs.first;
    return getApplicationDocumentsDirectory();
  }

  if (Platform.isIOS) {
    return getApplicationDocumentsDirectory();
  }

  // Desktop: a real Downloads folder exists, but it is not guaranteed.
  return await getDownloadsDirectory() ??
      await getApplicationDocumentsDirectory();
}
