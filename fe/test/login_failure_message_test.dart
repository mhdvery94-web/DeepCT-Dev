import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fe/services/api_client.dart';
import 'package:fe/services/app_language.dart';
import 'package:fe/services/auth_provider.dart';
import 'package:fe/services/locale_provider.dart';
import 'package:fe/services/model_upload_service.dart';
import 'package:fe/services/secure_store.dart';

void main() {
  tearDown(() {
    AppLanguage.code = 'id';
    SecureStore.resetForTests();
  });

  test('a shape this build cannot read says so, and says what to do', () {
    // What a stale APK hits: the server stopped sending a field the old
    // UserModel read into a non-nullable String, so parsing a *successful*
    // login throws. "An unexpected error occurred" sent someone hunting
    // through the backend, the tunnel and the database for an hour when the
    // answer was to install a newer build.
    expect(loginFailureMessage(TypeError()), contains('Pasang versi terbaru'));
    AppLanguage.code = 'en';
    expect(loginFailureMessage(TypeError()), contains('latest version'));
  });

  test('anything else stays general', () {
    // Only the case we can actually name gets a named message. Guessing at
    // the rest would trade one misleading sentence for another.
    expect(loginFailureMessage(StateError('x')), AppLanguage.unexpected);
  });

  test('messages made outside a widget follow the ID/EN switch', () async {
    SecureStore.debugRead = (_) async => null;
    SecureStore.debugWrite = (_, _) async {};
    final locale = LocaleProvider();
    final lost = DioException.connectionError(
      requestOptions: RequestOptions(),
      reason: 'SocketException: refused',
    );

    expect(readableError(lost), startsWith('Koneksi ke server terputus'));
    await locale.setLocale(AppLocale.en);
    expect(readableError(lost), startsWith('The connection to the server was lost'));
    await locale.setLocale(AppLocale.id);
    expect(AppLanguage.code, 'id');
  });

  test('library wording never reaches the user', () {
    expect(readableError(ModelUploadError('Sesi ditutup.')), 'Sesi ditutup.');
    expect(readableError(const ApiException('Model sedang offline.')), 'Model sedang offline.');
    expect(readableError(const FormatException('Unexpected character')), AppLanguage.unexpected);
    expect('${ModelUploadError('Sesi ditutup.')}', 'Sesi ditutup.');
  });
}
