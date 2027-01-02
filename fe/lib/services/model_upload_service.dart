import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import '../utils/archive_source.dart';
import 'api_client.dart';
import 'app_language.dart';
import 'transfer_guard.dart';

/// A model upload that cannot continue, worded for the person uploading.
class ModelUploadError extends StateError {
  ModelUploadError(super.message);

  @override
  String toString() => message;
}

typedef ModelControl =
    Future<Map<String, dynamic>> Function(
      String path,
      String method,
      Map<String, dynamic>? data,
    );
typedef ModelDirect =
    Future<int> Function(
      Uri url,
      String capability,
      int offset,
      Uint8List bytes,
      CancelToken? cancellation,
    );

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

/// The authenticated ApiClient carries JSON only. Byte transport is a fresh Dio
/// with no login interceptor/cookies and refuses redirects of the capability.
class ModelUploadService {
  ModelUploadService({ModelControl? control, ModelDirect? direct})
    : control = control ?? _control,
      direct = direct ?? _direct;
  static const chunkBytes = 4 * 1024 * 1024;
  static const maxBytes = 10 * 1024 * 1024 * 1024;
  final ModelControl control;
  final ModelDirect direct;

  static Future<Map<String, dynamic>> _control(
    String path,
    String method,
    Map<String, dynamic>? data,
  ) async {
    final response = method == 'GET'
        ? await ApiClient.instance.get(path)
        : await ApiClient.instance.post(path, data: data);
    return Map<String, dynamic>.from(response['data'] as Map);
  }

  int lastPage = 1;

  static String creationKey() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<List<Map<String, dynamic>>> list({
    int page = 1,
    String search = '',
  }) async {
    final response = await ApiClient.instance.get(
      '/admin/model-uploads?page=$page&search=${Uri.encodeQueryComponent(search)}',
    );
    lastPage = (response['pagination'] as Map)['last_page'] as int;
    return (response['data'] as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<int> _direct(
    Uri url,
    String capability,
    int offset,
    Uint8List bytes,
    CancelToken? cancellation,
  ) async {
    final client = Dio(
      BaseOptions(
        followRedirects: false,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 60),
        sendTimeout: const Duration(seconds: 60),
      ),
    );
    try {
      final response = await client.putUri<Map<String, dynamic>>(
        url,
        data: Stream.value(bytes),
        cancelToken: cancellation,
        options: Options(
          headers: {
            'Authorization': 'Bearer $capability',
            'Upload-Offset': '$offset',
            'Content-Type': 'application/octet-stream',
            'Content-Length': bytes.length,
          },
        ),
      );
      return response.data!['offset'] as int;
    } finally {
      client.close();
    }
  }

  void _checkCancel(CancelToken? cancellation) {
    if (cancellation?.isCancelled ?? false) {
      throw ModelUploadError(AppLanguage.say(id: 'Unggahan dijeda. Pilih ulang berkas yang sama untuk melanjutkan.', en: 'The upload is paused. Select the same file to resume.'));
    }
  }

  Future<String> hash(
    ArchiveSource source,
    void Function(int) progress, {
    CancelToken? cancellation,
  }) async {
    final name = source.filename.toLowerCase();
    if (!name.endsWith('.h5') && !name.endsWith('.keras')) {
      throw ModelUploadError(AppLanguage.say(id: 'Pilih berkas bobot .h5 atau .keras.', en: 'Choose a .h5 or .keras weight file.'));
    }
    if (source.length < 8) {
      throw ModelUploadError(AppLanguage.say(id: 'Berkas bobot model kosong atau tidak valid.', en: 'The model weight file is empty or not valid.'));
    }
    final signature = await source.read(0, 8);
    final expected = name.endsWith('.h5')
        ? [137, 72, 68, 70, 13, 10, 26, 10]
        : [80, 75, 3, 4];
    if (signature.length < expected.length ||
        !List.generate(
          expected.length,
          (i) => signature[i] == expected[i],
        ).every((v) => v)) {
      throw ModelUploadError(AppLanguage.say(id: 'Isi berkas bukan format .h5 atau .keras.', en: 'The file is not a valid .h5 or .keras file.'));
    }
    final output = _DigestSink();
    final sink = sha256.startChunkedConversion(output);
    try {
      for (var offset = 0; offset < source.length; offset += chunkBytes) {
        _checkCancel(cancellation);
        final end = min(offset + chunkBytes, source.length);
        final bytes = await source.read(offset, end);
        if (bytes.length != end - offset) {
          throw ModelUploadError(AppLanguage.say(id: 'Isi berkas berubah saat dibaca. Pilih ulang berkasnya.', en: 'The file changed while it was being read. Please select it again.'));
        }
        sink.add(bytes);
        progress((end * 100 / source.length).round());
      }
    } finally {
      sink.close();
    }
    return output.value.toString();
  }

  Uri _url(dynamic value) {
    final uri = Uri.parse(value as String);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      throw ModelUploadError(AppLanguage.say(id: 'Alamat unggahan harus memakai HTTPS.', en: 'The upload address must use HTTPS.'));
    }
    return uri;
  }

  Future<Map<String, dynamic>> upload(
    ArchiveSource source,
    Map<String, dynamic> original,
    void Function(int) hashing,
    void Function(int) progress, {
    CancelToken? cancellation,
  }) => TransferGuard.upload(
    () => _upload(source, original, hashing, progress, cancellation),
  );

  Future<Map<String, dynamic>> _upload(
    ArchiveSource source,
    Map<String, dynamic> original,
    void Function(int) hashing,
    void Function(int) progress,
    CancelToken? cancellation,
  ) async {
    _url(original['upload_url']);
    final digest = await hash(source, hashing, cancellation: cancellation);
    final manifest = original['manifest'] as Map;
    if (manifest['sha256'] != digest ||
        manifest['size_bytes'] != source.length ||
        !source.filename.toLowerCase().endsWith(
          (manifest['weight_file'] as String).substring(5),
        )) {
      throw ModelUploadError(AppLanguage.say(id: 'Berkas ini berbeda dari berkas pada sesi unggahan.', en: 'This file differs from the one in the upload session.'));
    }
    final path = '/admin/model-uploads/${original['id']}';
    Map<String, dynamic> checked(Map<String, dynamic> session) {
      final current = session['manifest'] as Map;
      if (session['id'] != original['id'] ||
          current['sha256'] != digest ||
          current['size_bytes'] != source.length ||
          current['weight_file'] != manifest['weight_file']) {
        throw ModelUploadError(AppLanguage.say(id: 'Sesi unggahan berubah. Mulai ulang unggahan.', en: 'The upload session changed. Please start the upload again.'));
      }
      final offset = session['offset'];
      if (offset is! int || offset < 0 || offset > source.length) {
        throw ModelUploadError(AppLanguage.say(id: 'Posisi unggahan dari server tidak valid. Coba lagi.', en: 'The server returned an invalid upload position. Please try again.'));
      }
      if (!['uploading', 'uploaded'].contains(session['state'])) {
        throw ModelUploadError(AppLanguage.say(id: 'Sesi unggahan sudah ditutup.', en: 'The upload session is already closed.'));
      }
      return session;
    }

    var session = checked(await control(path, 'GET', null));
    if ((session['offset'] as int) < source.length) {
      session = checked(await control('$path/renew', 'POST', {}));
    }
    var retries = 0;
    while ((session['offset'] as int) < source.length) {
      _checkCancel(cancellation);
      final offset = session['offset'] as int;
      if (offset < 0) throw ModelUploadError(AppLanguage.say(id: 'Posisi unggahan dari server tidak valid. Coba lagi.', en: 'The server returned an invalid upload position. Please try again.'));
      final end = min(offset + chunkBytes, source.length);
      final bytes = await source.read(offset, end);
      if (bytes.length != end - offset) {
        throw ModelUploadError(AppLanguage.say(id: 'Isi berkas berubah saat dibaca. Pilih ulang berkasnya.', en: 'The file changed while it was being read. Please select it again.'));
      }
      try {
        final received = await direct(
          _url(session['upload_url']),
          session['token'] as String,
          offset,
          bytes,
          cancellation,
        );
        if (received != end) throw ModelUploadError(AppLanguage.say(id: 'Posisi unggahan dari server tidak valid. Coba lagi.', en: 'The server returned an invalid upload position. Please try again.'));
        session = {...session, 'offset': received};
        retries = 0;
      } catch (_) {
        _checkCancel(cancellation);
        if (++retries > 3) rethrow;
        session = checked(await control(path, 'GET', null));
        if ((session['offset'] as int) < source.length) {
          session = checked(await control('$path/renew', 'POST', {}));
        }
      }
      progress(((session['offset'] as int) * 100 / source.length).round());
    }
    return {...session, 'state': 'uploaded'};
  }
}
