import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/model_status_message.dart';
import '../../models/model_task.dart';
import '../../models/prediction.dart';
import '../../models/prediction_frame.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../services/me_service.dart';
import '../../services/prediction_service.dart';
import '../../services/transfer_guard.dart';
import '../../services/upload_resume_store.dart';
import '../../theme/app_theme.dart';
import '../../utils/archive_source.dart';
import '../../utils/file_archive.dart';
import '../../utils/file_extension.dart';
import '../../utils/frame_bundle.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/frame_stack_viewer.dart';
import '../../widgets/model_status_strip.dart';
import '../../widgets/scale_tap_button.dart';
import '../../widgets/scan_type_picker.dart';
import '../../widgets/scanning_laser_overlay.dart';

/// Start a new CT prediction job: pick a model, pick a ZIP or numbered TIFFs,
/// upload with resumable 32 MiB chunks (with animated scanning overlay & live
/// cancellation), preview landed frames, then start GPU inference.
class UploadScreen extends StatefulWidget {
  final void Function(Prediction queued)? onQueued;

  /// Replaced in tests only.
  final MeService? meService;
  final PredictionService? service;

  const UploadScreen({
    super.key,
    this.onQueued,
    this.meService,
    this.service,
  });

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen> {
  late final MeService _meService = widget.meService ?? MeService();
  late final PredictionService _service = widget.service ?? PredictionService();
  final ScrollController _scrollController = ScrollController();

  bool _loadingModels = true;
  bool _refreshingModels = false;
  String? _loadError;
  List<AvailableModel> _models = const [];
  AvailableModel? _selectedModel;

  /// Decides what may be uploaded and what the screen calls it.
  ModelTask get _task => _selectedModel?.task ?? ModelTask.frames;

  /// Use [model] from here on. Files picked for the other kind of model are
  /// dropped: numbered frames mean nothing to a sinogram model, and the
  /// reverse. Call inside `setState`.
  void _select(AvailableModel? model) {
    final before = _task;
    _selectedModel = model;
    if (_task == before || _uploading) return;

    _source?.close();
    _source = null;
    _fileName = null;
    _uploadError = null;
  }

  ArchiveSource? _source;
  String? _fileName;

  bool _uploading = false;
  bool _bundling = false;
  Prediction? _uploaded;
  List<PredictionFrame> _uploadedFrames = const [];
  bool _starting = false;
  ScanType _scanType = ScanType.auto;
  double _progress = 0;
  double? _resumeBaseProgress;
  String? _uploadError;
  CancelToken? _uploadCancelToken;
  DateTime? _uploadStartedAt;
  Duration _uploadElapsed = Duration.zero;
  Timer? _uploadClock;

  PendingUpload? _pending;

  @override
  void initState() {
    super.initState();
    _loadModels();
    _loadPending();
  }

  @override
  void dispose() {
    _uploadClock?.cancel();
    _scrollController.dispose();
    _uploadCancelToken?.cancel('Screen disposed');
    _source?.close();
    super.dispose();
  }

  void _startUploadClock() {
    _uploadClock?.cancel();
    _uploadStartedAt = DateTime.now();
    _uploadElapsed = Duration.zero;
    _uploadClock = Timer.periodic(const Duration(seconds: 1), (_) {
      final started = _uploadStartedAt;
      if (!mounted || started == null) return;
      setState(() => _uploadElapsed = DateTime.now().difference(started));
    });
  }

  void _stopUploadClock() {
    _uploadClock?.cancel();
    _uploadClock = null;
    _uploadStartedAt = null;
  }

  static String _formatClock(Duration d) {
    final totalSecs = d.inSeconds.clamp(0, 86400 * 7);
    final hrs = totalSecs ~/ 3600;
    final mins = (totalSecs % 3600) ~/ 60;
    final secs = totalSecs % 60;
    final mm = mins.toString().padLeft(2, '0');
    final ss = secs.toString().padLeft(2, '0');
    if (hrs > 0) {
      return '${hrs.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  String _uploadEtaLabel(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    if (_starting) return tr('Menjadwalkan GPU…', 'Scheduling GPU…');
    if (_progress >= 0.995) return tr('Validasi server…', 'Server validation…');
    final elapsedMs = _uploadStartedAt == null
        ? 0
        : DateTime.now().difference(_uploadStartedAt!).inMilliseconds;
    final base = _resumeBaseProgress ?? 0.0;
    final deltaProgress = (_progress - base).clamp(0.0, 1.0);
    if (deltaProgress < 0.015 || elapsedMs < 800) {
      return tr('Menghitung…', 'Calculating…');
    }
    final remainingProgress = (1.0 - _progress).clamp(0.0, 1.0);
    final remMs = ((remainingProgress / deltaProgress) * elapsedMs)
        .clamp(0, 86400000)
        .round();
    return '~${_formatClock(Duration(milliseconds: remMs))}';
  }

  String _uploadDetailLabel(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    if (_starting) {
      return tr(
        'Menyiapkan antrean GPU ASUS TUF…',
        'Preparing ASUS TUF GPU queue…',
      );
    }
    final total = _source?.length ?? 0;
    if (total <= 0) return tr('Mempersiapkan arsip…', 'Preparing archive…');
    if (_progress <= 0.001) {
      return tr(
        'Menghitung checksum & membuka sesi (${_mb(total)})…',
        'Computing checksum & opening session (${_mb(total)})…',
      );
    }
    if (_progress >= 0.995) {
      return tr(
        '100% terkirim (${_mb(total)}) · Mengekstrak & memvalidasi di server…',
        '100% uploaded (${_mb(total)}) · Extracting & validating on server…',
      );
    }
    final sent = (total * _progress).round();
    final baseSent = (total * (_resumeBaseProgress ?? 0.0)).round();
    final sessionSent = (sent - baseSent).clamp(0, total);
    final elapsedSec = _uploadStartedAt == null
        ? 0.0
        : DateTime.now().difference(_uploadStartedAt!).inMilliseconds / 1000.0;
    final speedMbs = elapsedSec > 0.3 && sessionSent > 0
        ? (sessionSent / (1024 * 1024)) / elapsedSec
        : 0.0;
    final speedPart = speedMbs > 0
        ? ' · ${speedMbs.toStringAsFixed(1)} MB/s'
        : '';
    return '${_mb(sent)} / ${_mb(total)}$speedPart';
  }

  void _cancelUpload() {
    _uploadCancelToken?.cancel('Dibatalkan pengguna');
  }

  Future<void> _loadPending() async {
    final pending = await _service.pendingUpload();
    if (!mounted) return;
    setState(() => _pending = pending);
  }

  Future<void> _discardPending() async {
    await _service.discardPending();
    if (!mounted) return;
    setState(() => _pending = null);
  }

  Future<void> _loadModels() async {
    setState(() {
      _loadingModels = true;
      _loadError = null;
    });

    try {
      final models = await _meService.models();

      if (!mounted) return;
      setState(() {
        _models = models;
        _select(
          models.where((m) => m.isAvailable).firstOrNull ?? models.firstOrNull,
        );
        _loadingModels = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.message;
        _loadingModels = false;
      });
    }
  }

  Future<void> _refreshModels() async {
    setState(() => _refreshingModels = true);

    try {
      final models = await _meService.refreshModels();
      if (!mounted) return;

      final currentId = _selectedModel?.id;
      setState(() {
        _models = models;
        _select(
          models.where((m) => m.id == currentId).firstOrNull ??
              models.where((m) => m.isAvailable).firstOrNull ??
              models.firstOrNull,
        );
        _refreshingModels = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _refreshingModels = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.any,
      allowMultiple: true,
      withData: kIsWeb,
    );

    final picked =
        result?.files
            .where((f) => f.bytes != null || f.path != null)
            .toList() ??
        [];
    if (picked.isEmpty) return;

    if (!mounted) return;

    final tiffs = picked
        .where((f) => hasExtension(f.name, const ['tif', 'tiff']))
        .toList();

    if (picked.length == 1 && hasExtension(picked.single.name, const ['zip'])) {
      final file = picked.single;
      final source = file.bytes != null
          ? BytesArchiveSource(file.bytes!, filename: file.name)
          : await openFileArchive(file.path!, filename: file.name);

      if (!mounted) {
        await source.close();
        return;
      }

      final previous = _source;
      setState(() {
        _source = source;
        _fileName = file.name;
        _uploadError = null;
      });
      await previous?.close();
      return;
    }

    if (tiffs.length == picked.length) {
      setState(() {
        _bundling = true;
        _uploadError = null;
      });
      try {
        final rawFrames = <({String name, Uint8List bytes})>[
          for (final f in tiffs) (name: f.name, bytes: await _bytesOf(f)),
        ];
        final task = _task;
        final bundle = await compute(_bundleFramesWorker, (
          files: rawFrames,
          filename: task.archiveName,
        ));

        if (!mounted) return;
        // The model was switched while the files were being packed.
        if (task != _task) {
          setState(() => _bundling = false);
          return;
        }

        final previous = _source;
        setState(() {
          _bundling = false;
          _source = BytesArchiveSource(bundle.bytes, filename: bundle.filename);
          _fileName = bundle.filename;
          _uploadError = null;
        });
        await previous?.close();
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _bundling = false;
          _uploadError = LocaleProvider.tr(
            context,
            id: 'Berkas TIFF tidak dapat dibaca. Pilih ulang berkasnya, lalu coba lagi.',
            en: 'The TIFF files could not be read. Select them again, then retry.',
            listen: false,
          );
        });
      }
      return;
    }

    final previous = _source;
    setState(() {
      _source = null;
      _fileName = null;
      _uploadError = LocaleProvider.tr(
        context,
        id: 'Pilih satu arsip .zip, atau satu atau lebih berkas .tif${_task.isSinogram ? '' : ' bernomor'} (bukan campuran format).',
        en: 'Select one .zip archive, or one or more ${_task.isSinogram ? '' : 'numbered '}.tif files (not mixed formats).',
        listen: false,
      );
    });
    await previous?.close();
  }

  Future<Uint8List> _bytesOf(PlatformFile file) async {
    if (file.bytes != null) return file.bytes!;

    final source = await openFileArchive(file.path!, filename: file.name);
    try {
      return await source.read(0, source.length);
    } finally {
      await source.close();
    }
  }

  Future<void> _loadUploadedFrames(int id) async {
    try {
      final frames = await _service.frames(id);
      if (mounted) setState(() => _uploadedFrames = frames);
    } on ApiException {
      if (mounted) setState(() => _uploadedFrames = const []);
    }
  }

  void _openUploadedPreview() {
    final id = _uploaded?.id;
    if (id == null || _uploadedFrames.isEmpty) return;

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FrameStackViewer(
          frames: _uploadedFrames,
          initialIndex: 0,
          loader: (name) => _service.framePreview(id: id, name: name, size: 160),
        ),
      ),
    );
  }

  /// Run [prediction]. The upload is kept when the server refuses, and offered
  /// again with its own button.
  Future<void> _startAnalysis(Prediction prediction) async {
    if (_starting) return;

    setState(() {
      _starting = true;
      _uploadError = null;
    });

    try {
      await _service.start(
        prediction.id,
        scanType: prediction.isSinogram ? _scanType : null,
      );
      if (!mounted) return;

      setState(() {
        _starting = false;
        _uploaded = null;
        _uploadedFrames = const [];
      });

      widget.onQueued?.call(prediction);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _uploaded = prediction;
        _uploadError = e.message;
      });
      await _loadUploadedFrames(prediction.id);
    }
  }

  Future<void> _discardUpload() async {
    final prediction = _uploaded;
    if (prediction == null) return;

    final isId = LocaleProvider.isIndonesian(context, listen: false);
    final confirmed = await showAppAlertDialog<bool>(
      context: context,
      title: isId ? 'Batalkan Unggahan' : 'Discard Upload',
      content: Text(
        isId
            ? '${prediction.isSinogram ? 'Sinogram' : 'Frame'} yang baru saja diunggah akan dihapus dan tidak akan dianalisis.'
            : 'The uploaded ${prediction.isSinogram ? 'sinograms' : 'frames'} will be removed and will not be analyzed.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(isId ? 'Pertahankan' : 'Keep'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.crimsonAccent,
          ),
          child: Text(isId ? 'Hapus' : 'Delete'),
        ),
      ],
    );

    if (confirmed != true) return;

    try {
      await _service.delete(prediction.id);
    } on ApiException {
      // Best effort cleanup.
    }

    if (!mounted) return;
    setState(() {
      _uploaded = null;
      _uploadedFrames = const [];
    });
  }

  /// Uploads, then runs the model. Both belong to one transfer, so the run
  /// still starts when the upload finishes with the screen off.
  Future<void> _submit({bool resuming = false}) =>
      TransferGuard.upload(() => _uploadAndRun(resuming: resuming));

  Future<void> _uploadAndRun({required bool resuming}) async {
    final source = _source;
    final model = _selectedModel;
    final pending = _pending;

    if (source == null) return;
    if (!resuming && model == null) return;

    final cancelToken = CancelToken();
    _startUploadClock();
    setState(() {
      _uploading = true;
      _progress = 0;
      _resumeBaseProgress = resuming ? null : 0.0;
      _uploadError = null;
      _uploadCancelToken = cancelToken;
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }

    try {
      final uploaded = resuming && pending != null
          ? await _service.resume(
              pending: pending,
              source: source,
              cancelToken: cancelToken,
              onProgress: (p) {
                if (mounted) {
                  setState(() {
                    _resumeBaseProgress ??= p;
                    _progress = p;
                  });
                }
              },
            )
          : await _service.upload(
              source: source,
              modelId: model!.id,
              cancelToken: cancelToken,
              onProgress: (p) {
                if (mounted) setState(() => _progress = p);
              },
            );

      _stopUploadClock();
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _uploadCancelToken = null;
        _source = null;
        _fileName = null;
        _progress = 0;
        _pending = null;
      });
      await source.close();

      // Choosing the model and the files was the whole question, so run it.
      await _startAnalysis(uploaded);
    } on ApiException catch (e) {
      _stopUploadClock();
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _uploadCancelToken = null;
        _uploadError = e.message;
      });

      await _loadPending();
    } catch (e) {
      _stopUploadClock();
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _uploadCancelToken = null;
        _uploadError = LocaleProvider.tr(
          context,
          id: 'Berkas yang dipilih tidak dapat dibaca. Pilih ulang berkasnya, lalu coba lagi.',
          en: 'The selected file could not be read. Select it again, then retry.',
          listen: false,
        );
      });
    }
  }

  bool get _isResume =>
      _pending != null && _source?.length == _pending!.totalSize;

  /// A resumed upload belongs to the model it was started for, not to the one
  /// picked now.
  bool get _asksScanType {
    if (!_isResume) return _task.isSinogram;
    return _models.any((m) => m.id == _pending!.modelId && m.task.isSinogram);
  }

  bool get _canSubmit {
    if (_uploading || _starting || _bundling || _source == null) return false;
    if (_isResume) return true;
    return _selectedModel != null && _selectedModel!.isAvailable;
  }

  static String _mb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Widget _buildResumeBanner(BuildContext context, PendingUpload pending) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.statusWarningLight,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.statusWarning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.restore_rounded,
                size: 20,
                color: AppColors.statusWarning,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Unggahan Belum Selesai', 'Unfinished Upload'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr(
                        '${pending.filename} (${_mb(pending.totalSize)}) terhenti sebelumnya. Pilih berkas yang sama di bawah untuk melanjutkan otomatis dari potongan terakhir.',
                        '${pending.filename} (${_mb(pending.totalSize)}) was interrupted earlier. Select the same file below to automatically resume from the last chunk.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _discardPending,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.crimsonAccent,
              ),
              child: Text(tr('Hapus Sesi Tertunda', 'Discard Pending Session')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    if (_loadingModels) {
      return LoadingView(
        message: tr('Memuat daftar model AI…', 'Loading AI models…'),
      );
    }

    if (_loadError != null) {
      return ErrorView(message: _loadError!, onRetry: _loadModels);
    }

    final isNarrow = MediaQuery.of(context).size.width < 600;

    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        isNarrow ? 16 : 24,
        isNarrow ? 16 : 24,
        isNarrow ? 16 : 24,
        isNarrow ? 104 : 24,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Prediksi Citra Baru', 'New Image Prediction'),
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              Text(
                _task.isSinogram
                    ? tr(
                        'Unggah sinogram Gamma CT yang baris proyeksinya hilang untuk dipulihkan pada server GPU BRIN.',
                        'Upload Gamma CT sinograms with missing projection rows to restore them on the BRIN GPU server.',
                      )
                    : tr(
                        'Unggah arsip .zip atau kumpulan frame .tif tomografi CT untuk diproses pada server GPU BRIN.',
                        'Upload a .zip archive or numbered .tif CT tomography frames for processing on the BRIN GPU server.',
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 20),

              if (_bundling) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.navySoft,
                    borderRadius: AppRadius.inputBorder,
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          tr(
                            'Menyiapkan arsip TIFF (mode cepat tanpa kompresi)…',
                            'Preparing TIFF archive (fast uncompressed mode)…',
                          ),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.navyPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              if (_uploading || _starting) ...[
                ScanningLaserOverlay(
                  progress: _starting ? 0.96 : _progress,
                  activeStep: _starting ? 1 : (_progress >= 0.995 ? 1 : 0),
                  title: _fileName ?? _uploaded?.displayName ?? 'Dataset CT',
                  subtitle: _starting
                      ? tr(
                          'Mengirim pekerjaan ke antrean inferensi GPU…',
                          'Submitting job to GPU inference queue…',
                        )
                      : (_progress >= 0.995
                            ? tr(
                                'Memvalidasi dan mengekstrak arsip di server…',
                                'Validating and extracting archive on server…',
                              )
                            : tr(
                                'Mengunggah dataset secara terfragmentasi (32 MiB/chunk)…',
                                'Uploading chunked dataset (32 MiB/chunk)…',
                              )),
                  elapsedLabel: _formatClock(_uploadElapsed),
                  etaLabel: _uploadEtaLabel(context),
                  detailLabel: _uploadDetailLabel(context),
                  onCancel: _uploading ? _cancelUpload : null,
                ),
                const SizedBox(height: 20),
              ],

              if (_pending != null && !_uploading) ...[
                _buildResumeBanner(context, _pending!),
                const SizedBox(height: 18),
              ],

              ModelStatusStrip(
                onChanged: (models) {
                  if (!mounted) return;
                  setState(() {
                    _models = models;
                    final selected = _selectedModel;
                    _select(
                      (selected != null
                              ? models
                                    .where((m) => m.id == selected.id)
                                    .firstOrNull
                              : null) ??
                          models.where((m) => m.isAvailable).firstOrNull ??
                          models.firstOrNull,
                    );
                  });
                },
              ),
              const SizedBox(height: 18),

              Row(
                children: [
                  Expanded(
                    child: _section(
                      context,
                      tr('1. Pilih Model AI', '1. Select AI Model'),
                    ),
                  ),
                  IconButton(
                    tooltip: tr(
                      'Segarkan status model',
                      'Refresh model status',
                    ),
                    onPressed: _refreshingModels ? null : _refreshModels,
                    icon: _refreshingModels
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _buildModelPicker(context),
              const SizedBox(height: 20),

              _section(
                context,
                _task.isSinogram
                    ? tr('2. Pilih Sinogram', '2. Select Sinograms')
                    : tr('2. Pilih Dataset Citra', '2. Select Image Dataset'),
              ),
              const SizedBox(height: 8),
              _RequirementsCard(task: _task),
              const SizedBox(height: 12),
              _buildFilePicker(context),
              if (_asksScanType && _uploaded == null) ...[
                const SizedBox(height: 16),
                ScanTypePicker(
                  value: _scanType,
                  onChanged: _uploading || _starting
                      ? null
                      : (type) => setState(() => _scanType = type),
                ),
              ],
              const SizedBox(height: 20),

              if (_uploadError != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.statusErrorLight,
                    borderRadius: AppRadius.inputBorder,
                    border: Border.all(
                      color: AppColors.statusError.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: AppColors.statusError,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _uploadError!,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.statusError,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              if (_uploaded != null) ...[
                _buildUploadedPanel(context),
                const SizedBox(height: 16),
              ],

              SizedBox(
                width: double.infinity,
                child: ScaleTapButton(
                  onTap: (_canSubmit && _uploaded == null)
                      ? () => _submit(resuming: _isResume)
                      : null,
                  child: ElevatedButton.icon(
                    onPressed: (_canSubmit && _uploaded == null)
                        ? () => _submit(resuming: _isResume)
                        : null,
                    icon: Icon(
                      _isResume
                          ? Icons.play_circle_outline_rounded
                          : Icons.play_arrow_rounded,
                      size: 19,
                    ),
                    label: Text(
                      _uploading
                          ? tr('Sedang Mengunggah…', 'Uploading…')
                          : _starting
                          ? tr('Memulai…', 'Starting…')
                          : _isResume
                          ? tr('Lanjutkan Unggahan', 'Resume Upload')
                          : tr('Jalankan Prediksi', 'Run Prediction'),
                    ),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 17),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'Berkas diunggah lalu prediksi langsung berjalan dengan model yang dipilih. Hasilnya otomatis dihapus setelah 24 jam, jadi unduh sebelum batas waktu tersebut.',
                  'The files are uploaded and the prediction starts right away with the chosen model. Its output is deleted after 24 hours, so download it before then.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String label) =>
      Text(label, style: Theme.of(context).textTheme.titleMedium);

  Widget _buildModelPicker(BuildContext context) {
    if (_models.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.statusWarningLight,
          borderRadius: AppRadius.cardBorder,
          border: Border.all(color: AppColors.statusWarning),
        ),
        child: Text(
          LocaleProvider.tr(
            context,
            id: 'Belum ada model aktif terdaftar. Hubungi Administrator BRIN.',
            en: 'No active models registered yet. Contact the BRIN Administrator.',
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final model in _models)
          _ModelOption(
            model: model,
            selected: _selectedModel?.id == model.id,
            onTap: model.isAvailable
                ? () => setState(() => _select(model))
                : null,
          ),
      ],
    );
  }

  Widget _buildFilePicker(BuildContext context) {
    final hasFile = _source != null;

    return ScaleTapButton(
      onTap: _uploading ? null : _pickFile,
      borderRadius: AppRadius.cardBorder,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: hasFile
              ? AppColors.statusSuccessLight.withValues(alpha: 0.45)
              : AppColors.viewerDark,
          borderRadius: AppRadius.cardBorder,
          border: Border.all(
            color: hasFile ? AppColors.statusSuccess : AppColors.navySurface,
            width: 1.4,
          ),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: hasFile
                    ? AppColors.statusSuccess.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                hasFile
                    ? Icons.check_circle_outline_rounded
                    : Icons.upload_file_rounded,
                size: 32,
                color: hasFile ? AppColors.statusSuccess : Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              hasFile
                  ? _fileName!
                  : LocaleProvider.tr(
                      context,
                      id: _task.isSinogram
                          ? 'Ketuk untuk Memilih Sinogram'
                          : 'Ketuk untuk Memilih Dataset Citra',
                      en: _task.isSinogram
                          ? 'Tap to Choose Sinograms'
                          : 'Tap to Choose Image Dataset',
                    ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: hasFile ? AppColors.textPrimary : Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              hasFile
                  ? _formatBytes(_source!.length)
                  : LocaleProvider.tr(
                      context,
                      id: _task.isSinogram
                          ? 'Satu atau beberapa berkas .tif, atau satu arsip .zip'
                          : 'Satu arsip .zip atau beberapa frame .tif bernomor',
                      en: _task.isSinogram
                          ? 'One or more .tif files, or one .zip archive'
                          : 'One .zip archive or multiple numbered .tif frames',
                    ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: hasFile
                    ? AppColors.textMuted
                    : Colors.white.withValues(alpha: 0.72),
              ),
            ),
            if (hasFile && !_uploading) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _pickFile,
                child: Text(
                  LocaleProvider.tr(
                    context,
                    id: 'Ganti Berkas',
                    en: 'Change File',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1073741824) {
      return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1073741824).toStringAsFixed(2)} GB';
  }

  Widget _buildUploadedPanel(BuildContext context) {
    final prediction = _uploaded!;
    final count = _uploadedFrames.length;
    final nounId = prediction.isSinogram ? 'sinogram' : 'frame';
    final nounEn = prediction.isSinogram ? 'sinograms' : 'frames';
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.statusSuccessLight.withValues(alpha: 0.55),
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.statusSuccess),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle_outline_rounded,
                color: AppColors.statusSuccess,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr(
                    '${prediction.inputFilesCount} $nounId berhasil diunggah',
                    '${prediction.inputFilesCount} $nounEn uploaded',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'Prediksinya belum berjalan. Berkas tidak perlu diunggah ulang, cukup tekan Jalankan Prediksi.',
              'The prediction has not started. There is no need to upload again; just tap Run Prediction.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (count > 0)
            OutlinedButton.icon(
              onPressed: _openUploadedPreview,
              icon: const Icon(Icons.image_outlined, size: 18),
              label: Text(
                prediction.isSinogram
                    ? tr('Pratinjau $count Sinogram', 'Preview $count Sinograms')
                    : tr('Pratinjau $count Frame', 'Preview $count Frames'),
              ),
            ),
          if (prediction.isSinogram) ...[
            const SizedBox(height: 12),
            ScanTypePicker(
              value: _scanType,
              onChanged: _starting
                  ? null
                  : (type) => setState(() => _scanType = type),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ScaleTapButton(
                  onTap: _starting ? null : () => _startAnalysis(prediction),
                  child: ElevatedButton.icon(
                    onPressed: _starting
                        ? null
                        : () => _startAnalysis(prediction),
                    icon: _starting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 19),
                    label: Text(
                      _starting
                          ? tr('Memulai…', 'Starting…')
                          : tr('Jalankan Prediksi', 'Run Prediction'),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _starting ? null : _discardUpload,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.crimsonAccent,
                ),
                child: Text(tr('Buang', 'Discard')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RequirementsCard extends StatelessWidget {
  final ModelTask task;

  const _RequirementsCard({required this.task});

  @override
  Widget build(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final rules = task.rules(isId: LocaleProvider.isIndonesian(context));

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.navySoft,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.checklist_rounded,
                size: 18,
                color: AppColors.navyPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                tr('Ketentuan Dataset', 'Dataset Requirements'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final rule in rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '•  ',
                    style: TextStyle(color: AppColors.crimsonAccent),
                  ),
                  Expanded(
                    child: Text(
                      rule,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ModelOption extends StatelessWidget {
  final AvailableModel model;
  final bool selected;
  final VoidCallback? onTap;

  const _ModelOption({required this.model, required this.selected, this.onTap});

  Color get _statusColor {
    if (model.isOnline) return AppColors.statusSuccess;
    if (model.isAvailable) return AppColors.statusWarning;
    return AppColors.crimsonAccent;
  }

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final status = _statusColor;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: AppRadius.cardBorder,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: selected
                ? status.withValues(alpha: 0.06)
                : AppColors.surfaceCard,
            borderRadius: AppRadius.cardBorder,
            border: Border.all(
              color: selected ? status : AppColors.borderSubtle,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 19,
                color: disabled
                    ? AppColors.borderStrong
                    : (selected ? status : AppColors.textMuted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.label,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: disabled ? AppColors.textMuted : null,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      model.task.label(
                        isId: LocaleProvider.isIndonesian(context),
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                    if (model.accuracy != null)
                      Text(
                        '${LocaleProvider.tr(context, id: 'Akurasi', en: 'Accuracy')} ${model.accuracy!.toStringAsFixed(1)}%',
                        style: AppTextStyles.tabular(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textMuted,
                        ),
                      ),
                    if (!model.isOnline) ...[
                      const SizedBox(height: 4),
                      Text(
                        modelStatusMessage(model.healthCheckReason),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: model.isAvailable
                              ? AppColors.statusWarning
                              : AppColors.crimsonAccent,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: model.isOnline
                      ? AppColors.statusSuccessLight
                      : (model.isAvailable
                            ? AppColors.statusWarningLight
                            : AppColors.crimsonSoft),
                  borderRadius: AppRadius.pillBorder,
                ),
                child: Text(
                  modelStatusLabel(model.status),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: status,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Top-level entrypoint for [compute] so bundling TIFF frames into an
/// uncompressed ZIP archive runs off the UI isolate.
Future<({Uint8List bytes, String filename})> _bundleFramesWorker(
  ({List<({String name, Uint8List bytes})> files, String filename}) job,
) => bundleFrames(job.files, filename: job.filename);
