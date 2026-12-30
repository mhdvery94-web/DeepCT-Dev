import 'dart:io';

import 'package:fe/config/api_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// The published APK talks to the public domain and nothing else.
///
/// It once shipped pointing at a VPN address, and only people on the VPN could
/// sign in. The private addresses are for debug builds, so they live in the
/// debug source set, which a release build never merges.
void main() {
  const main = 'android/app/src/main/res/xml/network_security_config.xml';
  const debug = 'android/app/src/debug/res/xml/network_security_config.xml';

  test('defaults to the public API over HTTPS', () {
    expect(ApiConfig.baseUrl, 'https://api.deepct-ai.com/api');
  });

  test('a release build permits no cleartext address', () {
    final config = File(main).readAsStringSync();
    expect(config, contains('cleartextTrafficPermitted="false"'));
    expect(config, isNot(contains('cleartextTrafficPermitted="true"')));
    expect(config, isNot(contains('<domain ')));
  });

  test('a debug build can still reach a backend on the LAN or VPN', () {
    final config = File(debug).readAsStringSync();
    expect(config, contains('cleartextTrafficPermitted="true"'));
    expect(config, contains('>10.0.2.2</domain>'));
  });
}
