import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Token storage that a broken keystore cannot take the whole app down with.
///
/// Every request in this app passes through a Dio `onRequest` interceptor that
/// reads the bearer token from here. On Android that read is not a map lookup:
/// the plugin decrypts the value with a key held in the Android Keystore, and
/// that key does not always survive. Installing a differently-built APK over
/// an existing one, or letting Android Auto Backup restore the encrypted
/// preferences onto a device whose keystore never held the key, leaves bytes
/// that can never be decrypted — the read throws, and it throws every time.
///
/// Furthermore, `flutter_secure_storage` 9.2.4 on Android catches
/// `FileNotFoundException` without resolving the platform `MethodChannel`
/// result, which can leave an un-timed `read()` hanging forever on splash.
/// We therefore:
/// 1. Pass `AndroidOptions(resetOnError: true)` so the native plugin resets
///    corrupted encrypted prefs safely.
/// 2. Serialize plugin operations through a FIFO queue so concurrent first-boot
///    reads (e.g. auth token + saved locale) never race Android Keystore init.
/// 3. Bound every plugin call with a strict timeout ([operationTimeout]) so a
///    stalled platform channel can never freeze app startup.
class SecureStore {
  const SecureStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );

  static const Duration operationTimeout = Duration(seconds: 3);

  /// Currently in-flight plugin call (if any), used to serialize real plugin
  /// operations on Android without adding an extra microtask hop when idle.
  static Future<void>? _inFlight;

  /// Replace the plugin. Tests only — production leaves every one of these
  /// null and talks to the real store.
  static Future<String?> Function(String key)? debugRead;
  static Future<void> Function(String key, String value)? debugWrite;
  static Future<void> Function(String key)? debugDelete;
  static Future<void> Function()? debugDeleteAll;
  static Duration? debugTimeout;

  static void resetForTests() {
    debugRead = null;
    debugWrite = null;
    debugDelete = null;
    debugDeleteAll = null;
    debugTimeout = null;
    _inFlight = null;
  }

  static Duration get _effectiveTimeout => debugTimeout ?? operationTimeout;

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final prev = _inFlight;
    final Future<T> run = prev == null
        ? action()
        : prev.catchError((_) {}).then((_) => action());

    final done = run.then<void>((_) {}, onError: (_) {});
    _inFlight = done;
    done.whenComplete(() {
      if (identical(_inFlight, done)) {
        _inFlight = null;
      }
    });
    return run;
  }

  /// The value, or `null` — never a throw and never an unbounded hang.
  static Future<String?> read(String key) async {
    final reader = debugRead;
    if (reader != null) {
      try {
        return await reader(key).timeout(_effectiveTimeout);
      } on TimeoutException {
        return null;
      } catch (_) {
        await _wipe();
        return null;
      }
    }

    return _serialized<String?>(() async {
      try {
        return await _storage.read(key: key).timeout(_effectiveTimeout);
      } on TimeoutException {
        // Platform channel stalled (e.g. FileNotFoundException / Keystore hang):
        // never block startup waiting on it.
        return null;
      } catch (_) {
        // Unreadable data stays unreadable, so it has to go: every later read
        // would throw on exactly the same bytes.
        await _wipeDirect();
        return null;
      }
    });
  }

  static Future<void> write(String key, String value) async {
    final writer = debugWrite;
    if (writer != null) {
      try {
        await writer(key, value).timeout(_effectiveTimeout);
      } catch (_) {}
      return;
    }

    await _serialized<void>(() async {
      try {
        await _storage
            .write(key: key, value: value)
            .timeout(_effectiveTimeout);
      } catch (_) {
        // Caching the token is a convenience; the sign-in already succeeded.
      }
    });
  }

  static Future<void> delete(String key) async {
    final deleter = debugDelete;
    if (deleter != null) {
      try {
        await deleter(key).timeout(_effectiveTimeout);
      } catch (_) {}
      return;
    }

    await _serialized<void>(() async {
      try {
        await _storage.delete(key: key).timeout(_effectiveTimeout);
      } catch (_) {
        // Signing out locally is what matters, and the caller does that itself.
      }
    });
  }

  static Future<void> _wipe() async {
    final wipe = debugDeleteAll;
    if (wipe != null) {
      try {
        await wipe().timeout(_effectiveTimeout);
      } catch (_) {}
      return;
    }
    await _serialized<void>(_wipeDirect);
  }

  static Future<void> _wipeDirect() async {
    try {
      await _storage.deleteAll().timeout(_effectiveTimeout);
    } catch (_) {
      // Nothing further to try. The read has already answered `null`, which is
      // the answer that keeps the request alive.
    }
  }
}
