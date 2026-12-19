import 'package:flutter_test/flutter_test.dart';

import 'package:fe/services/locale_provider.dart';
import 'package:fe/services/secure_store.dart';

void main() {
  tearDown(SecureStore.resetForTests);

  test('LocaleProvider toggles between ID and EN and persists via SecureStore', () async {
    final store = <String, String>{};
    SecureStore.debugRead = (k) async => store[k];
    SecureStore.debugWrite = (k, v) async => store[k] = v;

    final provider = LocaleProvider();
    expect(provider.locale, AppLocale.id);
    expect(provider.t('nav.messages'), 'Pesan');

    await provider.setLocale(AppLocale.en);
    expect(provider.locale, AppLocale.en);
    expect(provider.t('nav.messages'), 'Messages');
    expect(store['deepct_locale'], 'en');

    final reloaded = LocaleProvider();
    await reloaded.load();
    expect(reloaded.locale, AppLocale.en);
  });
}
