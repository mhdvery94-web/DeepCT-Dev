import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_language.dart';

/// Keeps uploads and downloads running while the app is not on screen.
///
/// Android closes the connections of an app in the background, so a transfer
/// used to fail as soon as the screen went dark. While at least one transfer
/// runs inside [upload] or [download], a foreground service prevents that. Its
/// notification is what Android asks in return.
abstract final class TransferGuard {
  static const _channel = MethodChannel('id.go.brin.neutronct/transfer');

  static int _running = 0;

  static Future<T> upload<T>(Future<T> Function() transfer) => _keepAlive(
    AppLanguage.say(id: 'Mengunggah ke DeepCT', en: 'Uploading to DeepCT'),
    transfer,
  );

  static Future<T> download<T>(Future<T> Function() transfer) => _keepAlive(
    AppLanguage.say(id: 'Mengunduh dari DeepCT', en: 'Downloading from DeepCT'),
    transfer,
  );

  static Future<T> _keepAlive<T>(String title, Future<T> Function() transfer) async {
    if (_running++ == 0) unawaited(_call('start', {'title': title}));
    try {
      return await transfer();
    } finally {
      if (--_running == 0) unawaited(_call('stop'));
    }
  }

  /// A transfer without the service still works while the app is open, so a
  /// refusal is no reason to stop it.
  static Future<void> _call(String method, [Object? arguments]) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // Not allowed right now, for example started from the background.
    } on MissingPluginException {
      // Widget tests.
    }
  }
}
