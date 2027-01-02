import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../config/api_config.dart';
import 'api_client.dart';
import 'app_language.dart';

/// The version this build reports about itself.
///
/// Kept equal to `version:` in pubspec.yaml by `test/app_update_test.dart`.
abstract final class AppVersion {
  static const String name = '2.3.0';
  static const int code = 26;
}

/// A small file that turns the installed build into the new one.
class AppPatch {
  final String fromSha256;
  final String sha256;
  final int sizeBytes;
  final Uri downloadUrl;

  const AppPatch({
    required this.fromSha256,
    required this.sha256,
    required this.sizeBytes,
    required this.downloadUrl,
  });
}

/// The Android app currently offered on the website.
class AppRelease {
  final String versionName;
  final int versionCode;
  final DateTime? updatedAt;
  final Uri downloadUrl;
  final int? sizeBytes;

  /// Null on servers that do not publish it. The app then cannot check the
  /// file, so it leaves the download to the browser.
  final String? sha256;

  /// Null when there is none for this build; the complete APK is used instead.
  final AppPatch? patch;

  const AppRelease({
    required this.versionName,
    required this.versionCode,
    required this.updatedAt,
    required this.downloadUrl,
    this.sizeBytes,
    this.sha256,
    this.patch,
  });

  /// Null when nothing is published or the answer cannot be read. A failed
  /// check must never get in the way of using the app.
  static AppRelease? tryParse(Object? data, {String baseUrl = ApiConfig.baseUrl}) {
    if (data is! Map || data['available'] != true) return null;
    final name = data['version_name'];
    final code = data['version_code'];
    final path = data['download_url'];
    if (name is! String || code is! int || path is! String) return null;

    final url = _resolve(baseUrl, path);
    if (url == null) return null;

    final sha256 = _sha256(data['sha256']);
    final size = data['size_bytes'];

    return AppRelease(
      versionName: name,
      versionCode: code,
      updatedAt: DateTime.tryParse('${data['updated_at']}'),
      downloadUrl: url,
      sizeBytes: size is int ? size : null,
      sha256: sha256,
      patch: sha256 == null ? null : _patch(data['patches'], baseUrl),
    );
  }

  /// The APK only ever comes from the API this build already talks to.
  static Uri? _resolve(String baseUrl, String path) {
    final base = Uri.parse(baseUrl);
    final url = base.resolve(path);
    return url.host == base.host && url.scheme == base.scheme ? url : null;
  }

  static String? _sha256(Object? value) =>
      value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value) ? value : null;

  /// The patch made for this very build, if the server lists one.
  static AppPatch? _patch(Object? listed, String baseUrl) {
    if (listed is! List) return null;
    for (final entry in listed) {
      if (entry is! Map || entry['from_version_code'] != AppVersion.code) continue;
      final from = _sha256(entry['from_sha256']);
      final sha256 = _sha256(entry['sha256']);
      final size = entry['size_bytes'];
      final path = entry['download_url'];
      if (from == null || sha256 == null || size is! int || path is! String) return null;
      final url = _resolve(baseUrl, path);
      if (url == null) return null;
      return AppPatch(
        fromSha256: from,
        sha256: sha256,
        sizeBytes: size,
        downloadUrl: url,
      );
    }
    return null;
  }

  /// Whether the app can fetch, check and install this version itself.
  bool get installsInApp => sha256 != null;

  /// What the user is about to download.
  int? get downloadBytes => patch?.sizeBytes ?? sizeBytes;

  bool get isNewer => versionCode > AppVersion.code;

  /// `1 Januari 2027` or `1 January 2027`, in Jakarta time like the website.
  String? get releasedOn {
    final at = updatedAt?.toUtc().add(const Duration(hours: 7));
    if (at == null) return null;
    const months = [
      'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', //
      'Agustus', 'September', 'Oktober', 'November', 'Desember',
    ];
    final month = AppLanguage.say(
      id: months[at.month - 1],
      en: DateFormat('MMMM').format(at),
    );
    return '${at.day} $month ${at.year}';
  }
}

/// Asks the server which Android version is current.
class AppUpdate extends ChangeNotifier {
  AppUpdate({Future<Map<String, dynamic>> Function()? fetch})
    : _fetch = fetch ?? (() => ApiClient.instance.get(ApiConfig.mobileAppLatest));

  /// The one the app uses. Tests replace it so they never reach the network.
  static AppUpdate instance = AppUpdate();

  /// How long an answer is good for when the app returns to the foreground.
  static const Duration recheckAfter = Duration(hours: 6);

  final Future<Map<String, dynamic>> Function() _fetch;

  AppRelease? _latest;
  DateTime? _checkedAt;
  int? _announced;

  AppRelease? get latest => _latest;
  bool get updateAvailable => _latest?.isNewer ?? false;

  /// The APK is an Android file; other builds have nothing to install.
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> check({bool force = false, DateTime? now}) async {
    final at = now ?? DateTime.now();
    final last = _checkedAt;
    if (!force && last != null && at.difference(last) < recheckAfter) return;

    try {
      final release = AppRelease.tryParse((await _fetch())['data']);
      _checkedAt = at;
      if (release != null) {
        _latest = release;
        notifyListeners();
      }
    } catch (_) {
      // Offline or an older server: ask again next time.
    }
  }

  /// The newer release to tell the user about, once per version per launch.
  AppRelease? takeAnnouncement() {
    final release = _latest;
    if (release == null || !release.isNewer) return null;
    if (_announced == release.versionCode) return null;
    _announced = release.versionCode;
    return release;
  }
}
