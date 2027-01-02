/// The language picked in the ID/EN switch, for code without a
/// [BuildContext]: API clients, file checks and background services.
///
/// `LocaleProvider` keeps it in step. Widgets should keep using
/// `LocaleProvider`, which also rebuilds them when the switch moves.
abstract final class AppLanguage {
  static String code = 'id';

  static String say({required String id, required String en}) =>
      code == 'en' ? en : id;

  static String get connectionLost => say(
    id: 'Koneksi ke server terputus. Periksa jaringan internet Anda, lalu coba lagi.',
    en: 'The connection to the server was lost. Check your internet connection, then try again.',
  );

  static String get connectionTimedOut => say(
    id: 'Koneksi ke server melewati batas waktu. Periksa jaringan internet Anda, lalu coba lagi.',
    en: 'The connection to the server timed out. Check your internet connection, then try again.',
  );

  static String get storageProblem => say(
    id: 'Berkas tidak dapat disimpan. Periksa ruang penyimpanan perangkat, lalu coba lagi.',
    en: 'The file could not be saved. Check the free space on your device, then try again.',
  );

  static String get serverUnreachable => say(
    id: 'Server sedang tidak dapat dijangkau. Coba beberapa saat lagi.',
    en: 'The server cannot be reached right now. Please try again in a moment.',
  );

  static String get serverError => say(
    id: 'Terjadi kesalahan di server. Coba beberapa saat lagi.',
    en: 'Something went wrong on the server. Please try again later.',
  );

  static String get unexpected => say(
    id: 'Terjadi kesalahan. Silakan coba lagi.',
    en: 'Something went wrong. Please try again.',
  );

  static String requestFailed(int? status) {
    final suffix = status == null
        ? ''
        : say(id: ' (kode $status)', en: ' (code $status)');
    return say(
      id: 'Permintaan gagal diproses$suffix.',
      en: 'The request could not be processed$suffix.',
    );
  }
}
