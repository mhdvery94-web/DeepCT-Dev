import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../config/api_config.dart';
import 'api_client.dart';
import 'app_language.dart';

/// The version this build reports about itself.
///
/// Kept equal to `version:` in pubspec.yaml by `test/app_update_test.dart`.
abstract final class AppVersion {
  static const String name = '2.2.0';
  static const int code = 25;
}

/// The Android app currently offered on the website.
class AppRelease {
  final String versionName;
  final int versionCode;
  final DateTime? updatedAt;
  final Uri downloadUrl;

  const AppRelease({
    required this.versionName,
    required this.versionCode,
    required this.updatedAt,
    required this.downloadUrl,
  });

  /// Null when nothing is published or the answer cannot be read. A failed
  /// check must never get in the way of using the app.
  static AppRelease? tryParse(Object? data, {String baseUrl = ApiConfig.baseUrl}) {
    if (data is! Map || data['available'] != true) return null;
    final name = data['version_name'];
    final code = data['version_code'];
    final path = data['download_url'];
    if (name is! String || code is! int || path is! String) return null;

    final url = Uri.parse(baseUrl).resolve(path);
    // The APK only ever comes from the API this build already talks to.
    if (url.host != Uri.parse(baseUrl).host) return null;

    return AppRelease(
      versionName: name,
      versionCode: code,
      updatedAt: DateTime.tryParse('${data['updated_at']}'),
      downloadUrl: url,
    );
  }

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
