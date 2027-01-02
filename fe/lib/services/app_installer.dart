import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'apk_patch.dart';
import 'app_language.dart';
import 'app_update.dart';
import 'transfer_guard.dart';

/// Gets a new version onto the phone without leaving the app.
///
/// Downloads the small patch for the installed build when the server has one,
/// and the complete APK otherwise. Either way the result must match the
/// SHA-256 the server announced before Android is asked to install it.
class AppInstaller {
  AppInstaller({
    Future<Stream<Uint8List>> Function(Uri url)? fetch,
    Future<Directory> Function()? cacheDirectory,
  }) : _fetch = fetch ?? _fetchFromApi,
       _cacheDirectory = cacheDirectory ?? getTemporaryDirectory;

  /// The one the app uses. Tests replace it.
  static AppInstaller instance = AppInstaller();

  static const _channel = MethodChannel('id.go.brin.neutronct/update');

  final Future<Stream<Uint8List>> Function(Uri url) _fetch;
  final Future<Directory> Function() _cacheDirectory;

  static Future<Stream<Uint8List>> _fetchFromApi(Uri url) async =>
      (await ApiClient.instance.getStream('$url')).bytes;

  /// Where the APK waits for Android's installer. `res/xml/update_paths.xml`
  /// shares this folder, and only this folder.
  Future<Directory> _folder() async =>
      Directory('${(await _cacheDirectory()).path}/updates');

  /// Returns the verified APK. [onProgress] gets the downloaded share from 0
  /// to 1, or null when the size is unknown. At 1 the file is being put
  /// together. Return false from it to stop; the result is then null.
  ///
  /// An APK that is already there and matches is used again: Android closes
  /// the app when the user first allows it to install, so they come back here.
  Future<File?> prepare(
    AppRelease release, {
    required bool Function(double? share) onProgress,
  }) => TransferGuard.download(() => _prepare(release, onProgress));

  Future<File?> _prepare(
    AppRelease release,
    bool Function(double? share) onProgress,
  ) async {
    final folder = await _folder();
    final apk = File('${folder.path}/deepct-ai.apk');
    if (await apk.exists() && await _sha256(apk.path) == release.sha256) return apk;

    if (await folder.exists()) await folder.delete(recursive: true);
    await folder.create(recursive: true);

    final patch = release.patch;
    if (patch != null) {
      final file = File('${folder.path}/patch');
      if (!await _download(patch.downloadUrl, patch.sizeBytes, file, onProgress)) {
        return null;
      }
      final installed = await _channel.invokeMethod<String>('installedApk');
      if (installed != null &&
          await _rebuild(installed, file.path, apk.path, patch, release.sha256!)) {
        return apk;
      }
      // Rare: for example an APK that did not come from the website. The
      // complete download below always works.
    }

    if (!await _download(release.downloadUrl, release.sizeBytes, apk, onProgress)) {
      return null;
    }
    if (await _sha256(apk.path) != release.sha256) {
      throw ApiException(
        AppLanguage.say(
          id: 'Berkas pembaruan tidak utuh. Silakan coba lagi.',
          en: 'The update file is incomplete. Please try again.',
        ),
      );
    }
    return apk;
  }

  /// Opens Android's own installer, which asks the user to confirm.
  Future<void> open(File apk) =>
      _channel.invokeMethod<void>('install', {'path': apk.path});

  /// Removes what an earlier update left behind.
  Future<void> cleanUp() async {
    try {
      final folder = await _folder();
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {
      // Android clears the cache by itself when it needs the space.
    }
  }

  Future<bool> _download(
    Uri url,
    int? size,
    File target,
    bool Function(double? share) onProgress,
  ) async {
    final source = await _fetch(url);
    final file = await target.open(mode: FileMode.write);
    var received = 0;
    try {
      await for (final chunk in source) {
        await file.writeFrom(chunk);
        received += chunk.length;
        final share = size == null ? null : math.min(received / size, 1.0);
        if (!onProgress(share)) return false;
      }
      return onProgress(1);
    } finally {
      await file.close();
    }
  }

  static Future<bool> _rebuild(
    String installed,
    String patchPath,
    String apkPath,
    AppPatch patch,
    String expected,
  ) => Isolate.run(() async {
    try {
      if (await _digest(patchPath) != patch.sha256) return false;
      if (await _digest(installed) != patch.fromSha256) return false;
      await applyApkPatch(
        oldPath: installed,
        patchPath: patchPath,
        newPath: apkPath,
      );
      return await _digest(apkPath) == expected;
    } on FormatException {
      return false;
    }
  });

  static Future<String> _sha256(String path) => Isolate.run(() => _digest(path));

  static Future<String> _digest(String path) async =>
      '${await sha256.bind(File(path).openRead()).first}';
}
