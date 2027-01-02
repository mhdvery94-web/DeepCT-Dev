import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../config/api_config.dart';
import '../models/model_task.dart';
import '../models/pagination.dart';
import '../models/prediction.dart';
import '../models/prediction_frame.dart';
import '../utils/archive_source.dart';
import '../utils/file_download.dart';
import '../utils/frame_preview_cache.dart';
import 'api_client.dart';
import 'app_language.dart';
import 'secure_store.dart';
import 'transfer_guard.dart';
import 'upload_resume_store.dart';

/// Result of a completed download, already verified against the checksum the
/// server sent.
class DownloadedArchive {
  final String filename;
  final String location;

  const DownloadedArchive({required this.filename, required this.location});
}

/// Wraps the FASE 3 prediction endpoints.
///
/// Uploads go through whichever path fits: a single request for small
/// archives, and the resumable chunked flow for anything larger. PHP caps a
/// single request at `upload_max_filesize` (2 MB on the current dev machine),
/// and one 1024x1024 16-bit TIFF frame is already ~2 MB, so in practice the
/// chunked path is the normal one.
class PredictionService {
  final ApiClient _api = ApiClient.instance;
  final UploadResumeStore _store = UploadResumeStore();

  /// Anything at or above this goes through the chunked flow. Deliberately
  /// small: it must stay under the server's `upload_max_filesize`.
  static const int directUploadLimit = 1024 * 1024; // 1 MB

  /// How many times one chunk is retried before the upload gives up. Three is
  /// enough to ride out a lift or a Wi-Fi handover without hammering a server
  /// that is genuinely down.
  static const int _chunkAttempts = 3;
  static final FramePreviewCache _framePreviewCache = FramePreviewCache(
    maxBytes: 24 * 1024 * 1024,
  );

  /// GET /predictions
  Future<PaginatedResult<Prediction>> list({
    int page = 1,
    int perPage = 15,
    String? status,
    String? search,
  }) async {
    final body = await _api.get(
      ApiConfig.predictions,
      query: {
        'page': page,
        'per_page': perPage,
        'status': status,
        'search': search,
      },
    );

    final items = (body['data'] as List? ?? [])
        .map((e) => Prediction.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    final meta = body['meta'];

    return PaginatedResult(
      items: items,
      pagination: body['pagination'] != null
          ? Pagination.fromJson(
              Map<String, dynamic>.from(body['pagination'] as Map),
            )
          : const Pagination.empty(),
      queueMessage: meta is Map ? meta['queue_message']?.toString() : null,
    );
  }

  /// GET /predictions/{id}
  Future<Prediction> show(int id) async {
    final body = await _api.get('${ApiConfig.predictions}/$id');
    return Prediction.fromJson(Map<String, dynamic>.from(body['data'] as Map));
  }

  /// DELETE /predictions/{id}
  /// POST /predictions/{id}/start — queue an upload that is waiting.
  ///
  /// Uploading no longer queues anything on its own: the frames land first so
  /// they can be looked at, and this is what commits them to a GPU slot.
  /// [scanType] only means something for sinograms.
  Future<void> start(int id, {ScanType? scanType}) async {
    await _api.post(
      '${ApiConfig.predictions}/$id/start',
      data: scanType == null ? null : {'scan_type': scanType.wireName},
    );
  }

  Future<void> delete(int id) async {
    await _api.delete('${ApiConfig.predictions}/$id');
  }

  /// POST /predictions/{id}/rerun — the same frames through another model.
  ///
  /// Returns the id of the new job. The frames are copied server-side, so the
  /// two runs can be deleted or expire independently without either losing
  /// what it was measured on.
  Future<int> rerun({required int id, required int modelId}) async {
    final body = await _api.post(
      '${ApiConfig.predictions}/$id/rerun',
      data: {'model_id': modelId},
    );

    return (body['data'] as Map)['id'] as int;
  }

  /// GET /predictions/{id}/evidence/{name} — a kept thumbnail, as PNG.
  ///
  /// These outlive the frames they were rendered from, so unlike
  /// [framePreview] this keeps working after the 24-hour window closes. That
  /// is the whole reason they are kept.
  Future<Uint8List> evidence({required int id, required String name}) async {
    final result = await _api.getBytes(
      '${ApiConfig.predictions}/$id/evidence/${Uri.encodeComponent(name)}',
    );

    return result.bytes;
  }

  /// GET /predictions/{id}/frames — what is on disk, inputs and outputs.
  Future<List<PredictionFrame>> frames(int id) async {
    final body = await _api.get('${ApiConfig.predictions}/$id/frames');

    return (body['data'] as List? ?? [])
        .map(
          (e) => PredictionFrame.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  /// GET /predictions/{id}/frames/{name}/preview — the frame as a PNG.
  ///
  /// The frames themselves are 16-bit TIFFs, which neither a browser nor
  /// Flutter can decode, so the server renders them. Bytes are fetched through
  /// the authenticated client rather than handed to `Image.network`, which has
  /// no way to carry the bearer token.
  Future<Uint8List> framePreview({
    required int id,
    required String name,
    int size = 160,
  }) async {
    final token = await SecureStore.read(ApiClient.tokenKey);
    final tokenScope = token == null
        ? 'anonymous'
        : sha256.convert(utf8.encode(token)).toString();
    final key =
        '${ApiConfig.baseUrl}:$tokenScope:$id:${Uri.encodeComponent(name)}:$size';
    return _framePreviewCache.fetch(key, () async {
      final result = await _api.getBytes(
        '${ApiConfig.predictions}/$id/frames/${Uri.encodeComponent(name)}/preview'
        '?size=$size',
      );
      return result.bytes;
    });
  }

  /// Uploads [source] for review, picking the transport that fits.
  ///
  /// [onProgress] reports 0.0-1.0 across the whole upload, whichever path is
  /// taken, so the UI does not need to know which one ran.
  Future<Prediction> upload({
    required ArchiveSource source,
    required int modelId,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (source.length < directUploadLimit) {
      return _uploadDirect(
        source: source,
        modelId: modelId,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    }

    return _uploadChunked(
      source: source,
      modelId: modelId,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  Future<Prediction> _uploadDirect({
    required ArchiveSource source,
    required int modelId,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final bytes = await source.read(0, source.length);
    final form = FormData.fromMap({
      'model_id': modelId,
      'file': MultipartFile.fromBytes(bytes, filename: source.filename),
    });

    final body = await _api.sendMultipart(
      ApiConfig.predictions,
      data: form,
      cancelToken: cancelToken,
      onSendProgress: (sent, total) {
        if (total > 0) onProgress?.call(sent / total);
      },
    );

    return Prediction.fromJson(Map<String, dynamic>.from(body['data'] as Map));
  }

  /// Start → repeated chunk → finalize.
  ///
  /// Chunks must arrive in order; the server rejects a gap with 409 rather
  /// than silently assembling a corrupt archive.
  Future<Prediction> _uploadChunked({
    required ArchiveSource source,
    required int modelId,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final start = await _api.post(
      ApiConfig.predictionUploads,
      cancelToken: cancelToken,
      data: {
        'model_id': modelId,
        'total_size': source.length,
        'filename': source.filename,
      },
    );

    final session = Map<String, dynamic>.from(start['data'] as Map);
    final uploadId = session['upload_id'].toString();
    final chunkSize = (session['chunk_size'] as num).toInt();

    // Remembered before the first chunk goes out, so an upload interrupted
    // ten seconds in is still resumable.
    await _store.save(
      PendingUpload(
        uploadId: uploadId,
        filename: source.filename,
        totalSize: source.length,
        digest: await digestOf(source),
        modelId: modelId,
        savedAt: DateTime.now(),
      ),
    );

    return _pushChunks(
      uploadId: uploadId,
      chunkSize: chunkSize,
      source: source,
      from: 0,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Continues an upload that was interrupted, from wherever the server got to.
  ///
  /// [source] must be the same archive: [PendingUpload.matches] is checked
  /// first, because splicing a different file into a half-written session
  /// produces a corrupt ZIP that only fails much later, inside the worker.
  Future<Prediction> resume({
    required PendingUpload pending,
    required ArchiveSource source,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (!pending.matches(size: source.length, digest: await digestOf(source))) {
      throw ApiException(
        AppLanguage.say(
          id: 'Berkas ini berbeda dari unggahan yang terputus. Pilih berkas yang sama, atau buang unggahan itu lalu mulai lagi.',
          en: 'This is not the file of the interrupted upload. Choose the same file, or discard that upload and start again.',
        ),
      );
    }

    final status = await _api.get(
      '${ApiConfig.predictionUploads}/${pending.uploadId}',
      cancelToken: cancelToken,
    );
    final data = Map<String, dynamic>.from(status['data'] as Map);

    final received = (data['received'] as num?)?.toInt() ?? 0;
    final chunkSize = (data['chunk_size'] as num?)?.toInt() ?? 1 << 20;

    onProgress?.call((received / source.length).clamp(0.0, 1.0));

    return _pushChunks(
      uploadId: pending.uploadId,
      chunkSize: chunkSize,
      source: source,
      from: received,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// The chunk loop, shared by a fresh upload and a resumed one.
  ///
  /// A failed chunk is retried [_chunkAttempts] times, re-reading the server's
  /// `received` first: a request that timed out may well have landed, and
  /// re-sending from a stale offset would earn a 409.
  Future<Prediction> _pushChunks({
    required String uploadId,
    required int chunkSize,
    required ArchiveSource source,
    required int from,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final total = source.length;
    var offset = from;

    try {
      while (offset < total) {
        if (cancelToken?.isCancelled == true) {
          throw ApiException(
            AppLanguage.say(id: 'Unggahan dibatalkan.', en: 'The upload was cancelled.'),
            errorCode: 'cancelled',
          );
        }
        final end = (offset + chunkSize).clamp(0, total);
        final slice = await source.read(offset, end);

        // Whether the server took this chunk. On the other path — a retry that
        // discovered the server is further along than we thought — `offset`
        // has already been moved to wherever that is, and assuming `end` here
        // would skip whatever sits in between.
        var accepted = false;

        for (var attempt = 1; ; attempt++) {
          try {
            await _api.sendMultipart(
              '${ApiConfig.predictionUploads}/$uploadId',
              method: 'PATCH',
              cancelToken: cancelToken,
              data: FormData.fromMap({
                'offset': offset,
                'chunk': MultipartFile.fromBytes(slice, filename: 'chunk'),
              }),
              onSendProgress: (sent, requestTotal) {
                if (requestTotal <= 0) return;
                // Blend this chunk's progress into the overall figure.
                final done = offset + (sent / requestTotal) * slice.length;
                onProgress?.call((done / total).clamp(0.0, 1.0));
              },
            );
            accepted = true;
            break;
          } on ApiException catch (e) {
            if (e.errorCode == 'cancelled' ||
                attempt >= _chunkAttempts ||
                !_isRetryable(e)) {
              rethrow;
            }

            await Future<void>.delayed(Duration(seconds: attempt));

            // The failed request may have been received anyway, and a 409 says
            // outright that our offset is wrong. Either way the server is the
            // authority on how much it holds.
            final synced = await _receivedSoFar(uploadId);
            if (synced != null && synced != offset) {
              offset = synced;
              break;
            }
          }
        }

        if (accepted) offset = end;
        onProgress?.call(offset / total);
      }

      final body = await _api.post(
        '${ApiConfig.predictionUploads}/$uploadId/finalize',
        receiveTimeout: const Duration(minutes: 5),
        cancelToken: cancelToken,
      );

      await _store.clear();

      return Prediction.fromJson(
        Map<String, dynamic>.from(body['data'] as Map),
      );
    } on ApiException catch (e) {
      // A dropped connection or user cancellation keeps the resumable session;
      // server refusals (4xx) discard it immediately.
      if (e.errorCode != 'cancelled' && !_isTransient(e)) {
        await discardPending();
      }
      rethrow;
    }
  }

  /// How many bytes the server has, or null if even that call failed.
  Future<int?> _receivedSoFar(String uploadId) async {
    try {
      final status = await _api.get('${ApiConfig.predictionUploads}/$uploadId');
      final data = Map<String, dynamic>.from(status['data'] as Map);
      return (data['received'] as num?)?.toInt();
    } on ApiException {
      return null;
    }
  }

  /// Network trouble rather than a refusal.
  ///
  /// Decides whether the *session* survives a failure: a dropped connection is
  /// worth resuming, a rejection is not.
  bool _isTransient(ApiException e) =>
      e.statusCode == null || e.statusCode! >= 500;

  /// Worth sending again after re-syncing the offset.
  ///
  /// Transient failures, plus **409** — which is the server saying our offset
  /// is wrong, and re-reading `received` is exactly the cure. A 422 will be a
  /// 422 however many times it is sent.
  bool _isRetryable(ApiException e) => _isTransient(e) || e.statusCode == 409;

  /// The unfinished upload from a previous run, if there is one.
  Future<PendingUpload?> pendingUpload() => _store.read();

  /// Abandon it, on the server and locally.
  Future<void> discardPending() async {
    final pending = await _store.read();
    await _store.clear();

    if (pending == null) return;

    try {
      await _api.delete('${ApiConfig.predictionUploads}/${pending.uploadId}');
    } on ApiException {
      // Best effort; `predictions:cleanup` sweeps abandoned sessions anyway.
    }
  }

  /// Downloads a results archive and verifies it against `X-Checksum-MD5`.
  ///
  /// [type] is `results` (generated frames only) or `complete` (inputs,
  /// outputs and metadata.json).
  Future<DownloadedArchive> download({
    required int id,
    required String jobId,
    String type = 'results',
    void Function(double progress)? onProgress,
  }) => TransferGuard.download(
    () => _download(id: id, jobId: jobId, type: type, onProgress: onProgress),
  );

  Future<DownloadedArchive> _download({
    required int id,
    required String jobId,
    required String type,
    void Function(double progress)? onProgress,
  }) async {
    final result = await _api.getStream(
      '${ApiConfig.predictions}/$id/download/$type',
    );

    final expected = result.headers.value('x-checksum-md5');
    if (expected == null || !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(expected)) {
      await result.bytes.listen((_) {}).cancel();
      throw ApiException(AppLanguage.serverError);
    }

    final shortJob = jobId.split('-').first;
    final filename = '${type}_$shortJob.zip';
    final total = int.tryParse(result.headers.value('content-length') ?? '');

    try {
      final location = await saveVerifiedStream(
        filename: filename,
        bytes: result.bytes,
        expectedMd5: expected,
        totalBytes: total,
        onProgress: (received) {
          if (total != null && total > 0) {
            onProgress?.call((received / total).clamp(0.0, 1.0));
          }
        },
      );

      return DownloadedArchive(filename: filename, location: location);
    } catch (e) {
      throw ApiException(transferError(e));
    }
  }
}
