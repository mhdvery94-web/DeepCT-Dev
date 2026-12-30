import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/model_task.dart';
import '../../models/pagination.dart';
import '../../models/prediction.dart';
import '../../services/api_client.dart';
import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../services/prediction_service.dart';
import '../../services/reverb_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/pagination_bar.dart';
import '../../widgets/scale_tap_button.dart';
import '../../widgets/scan_type_picker.dart';
import 'frame_gallery_screen.dart';

/// The researcher's jobs: what is running, what finished, and what can still
/// be downloaded before the 24-hour window closes.
///
/// Polls while anything is pending or processing, and stops as soon as
/// everything has settled — there is no push channel, and a job takes ~20s per
/// generated frame.
class PredictionHistoryScreen extends StatefulWidget {
  /// Injectable so a widget test can drive the screen without a network
  /// client. Production builds pass nothing and get the real service.
  final PredictionService? service;

  const PredictionHistoryScreen({super.key, this.service});

  @override
  State<PredictionHistoryScreen> createState() =>
      _PredictionHistoryScreenState();
}

class _PredictionHistoryScreenState extends State<PredictionHistoryScreen>
    with WidgetsBindingObserver {
  late final PredictionService _service = widget.service ?? PredictionService();

  static const Duration _activePollFallback = Duration(seconds: 3);
  static const Duration _activePollConnected = Duration(seconds: 15);
  static const Duration _idlePollFallback = Duration(seconds: 15);
  static const Duration _idlePollConnected = Duration(seconds: 60);

  List<Prediction> _items = const [];
  Pagination _pagination = const Pagination.empty();

  bool _isLoading = true;
  bool _inFlight = false;
  bool _paused = false;
  String? _error;
  int _page = 1;

  /// Set when nothing is consuming the queue at all -- see
  /// `App\Services\QueueHealth` on the backend. Null once a worker picks
  /// jobs up again, so this clears itself on the next poll.
  String? _queueMessage;

  Timer? _poll;
  Duration? _currentPollPeriod;
  Timer? _clockTick;
  Timer? _searchDebounce;
  VoidCallback? _unsubPrediction;
  DateTime _now = DateTime.now();
  final Map<int, ({int baseRecorded, DateTime fetchedAt})> _processingAnchors = {};

  /// Job id currently downloading, with its 0..1 progress.
  int? _downloadingId;
  double _downloadProgress = 0;

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  int _filterIndex = 0; // 0: Semua, 1: Selesai, 2: Proses, 3: Gagal

  List<String> _filterLabels(BuildContext context) => [
        LocaleProvider.tr(context, id: 'Semua', en: 'All'),
        LocaleProvider.tr(context, id: 'Selesai', en: 'Completed'),
        LocaleProvider.tr(context, id: 'Proses', en: 'Running'),
        LocaleProvider.tr(context, id: 'Gagal', en: 'Failed'),
      ];

  String? get _serverStatusFilter {
    if (_filterIndex == 1) return 'completed';
    if (_filterIndex == 3) return 'failed';
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ReverbClient.instance.stateNotifier.addListener(_onRealtimeChanged);
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _wireRealtime());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ReverbClient.instance.stateNotifier.removeListener(_onRealtimeChanged);
    _unsubPrediction?.call();
    _poll?.cancel();
    _clockTick?.cancel();
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
      _poll?.cancel();
      _poll = null;
      _currentPollPeriod = null;
      _clockTick?.cancel();
      _clockTick = null;
    } else if (state == AppLifecycleState.resumed) {
      if (_paused) {
        _paused = false;
        _load(showSpinner: false);
      }
    }
  }

  void _onRealtimeChanged() {
    if (!mounted || _paused) return;
    _syncPolling();
  }

  void _wireRealtime() {
    if (!mounted || widget.service != null) return;
    final auth = Provider.of<AuthProvider?>(context, listen: false);
    final uid = auth?.user?.id;
    if (uid == null) return;
    _unsubPrediction?.call();
    _unsubPrediction = ReverbClient.instance.subscribe(
      'private-user.$uid',
      'prediction.updated',
      (_) {
        if (!_paused) _load(showSpinner: false);
      },
    );
  }

  List<Prediction> get _filteredItems {
    return _items.where((p) {
      if (_filterIndex == 1 && !p.isCompleted) return false;
      if (_filterIndex == 2 && !(p.isActive || p.isUploaded)) return false;
      if (_filterIndex == 3 && !p.isFailed) return false;

      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        final matchName = p.displayName.toLowerCase().contains(q);
        final matchModel = p.modelLabel.toLowerCase().contains(q);
        final matchJob = p.jobId.toLowerCase().contains(q);
        final matchId = '#brin-${p.id}'.contains(q) || '${p.id}'.contains(q);
        if (!matchName && !matchModel && !matchJob && !matchId) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _load({bool showSpinner = true}) async {
    if (_inFlight && !showSpinner) return;
    _inFlight = true;
    if (showSpinner) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final result = await _service.list(
        page: _page,
        status: _serverStatusFilter,
        search: _query.isNotEmpty ? _query : null,
      );

      if (!mounted) return;
      final fetchedAt = DateTime.now();
      setState(() {
        _items = result.items;
        _pagination = result.pagination;
        _queueMessage = result.queueMessage;
        _isLoading = false;
        _error = null;
        for (final p in result.items) {
          if (p.isProcessing) {
            final recorded = p.processingTimeSeconds ?? 0;
            final existing = _processingAnchors[p.id];
            if (existing == null || recorded > existing.baseRecorded) {
              _processingAnchors[p.id] = (
                baseRecorded: recorded,
                fetchedAt: fetchedAt,
              );
            }
          }
        }
      });

      _syncPolling();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        // A failed background refresh should not blank out a working list.
        if (showSpinner) _error = e.message;
        _isLoading = false;
      });
    } finally {
      _inFlight = false;
    }
  }

  /// Runs adaptive poll timer (Reverb-backed when connected) + 1s local clock while processing.
  void _syncPolling() {
    if (_paused) return;
    final hasActive = _items.any((p) => p.isActive);
    final hasProcessing = _items.any((p) => p.isProcessing);

    final activeProcessingIds = <int>{
      for (final p in _items)
        if (p.isProcessing) p.id,
    };
    _processingAnchors.removeWhere((id, _) => !activeProcessingIds.contains(id));

    // In injected-service unit tests, keep original poll behaviour (only poll while active)
    // so pumpAndSettle never hangs on idle timers.
    final Duration? desired;
    if (widget.service != null) {
      desired = hasActive ? _activePollFallback : null;
    } else if (hasActive) {
      desired = ReverbClient.instance.isConnected
          ? _activePollConnected
          : _activePollFallback;
    } else {
      desired = ReverbClient.instance.isConnected
          ? _idlePollConnected
          : _idlePollFallback;
    }

    if (desired == null) {
      _poll?.cancel();
      _poll = null;
      _currentPollPeriod = null;
    } else if (_currentPollPeriod != desired) {
      _poll?.cancel();
      _currentPollPeriod = desired;
      _poll = Timer.periodic(desired, (_) {
        if (!_paused) _load(showSpinner: false);
      });
    }

    if (hasProcessing && _clockTick == null) {
      _now = DateTime.now();
      _clockTick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && !_paused) setState(() => _now = DateTime.now());
      });
    } else if (!hasProcessing) {
      _clockTick?.cancel();
      _clockTick = null;
    }
  }

  Future<void> _download(Prediction prediction, String type) async {
    setState(() {
      _downloadingId = prediction.id;
      _downloadProgress = 0;
    });

    try {
      final archive = await _service.download(
        id: prediction.id,
        jobId: prediction.jobId,
        type: type,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );

      if (!mounted) return;
      setState(() => _downloadingId = null);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            LocaleProvider.trFallbackEn(
              context,
              id: 'Tersimpan di ${archive.location}',
              en: 'Saved to ${archive.location}',
              listen: false,
            ),
          ),
          backgroundColor: AppTheme.success,
          duration: const Duration(seconds: 5),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _downloadingId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  Future<void> _confirmDelete(Prediction prediction) async {
    String tr(String id, String en) =>
        LocaleProvider.trFallbackEn(context, id: id, en: en, listen: false);
    final confirmed = await showAppAlertDialog<bool>(
      context: context,
      title: tr('Hapus analisis', 'Delete analysis'),
      content: Text(
        tr(
          'Hapus "${prediction.displayName}" beserta berkasnya? Tindakan ini tidak dapat dibatalkan.',
          'Delete "${prediction.displayName}" and its files? This cannot be undone.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('BATAL', 'CANCEL')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error),
          child: Text(tr('HAPUS', 'DELETE')),
        ),
      ],
    );

    if (confirmed != true) return;

    try {
      await _service.delete(prediction.id);
      await _load(showSpinner: false);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    }
  }

  /// Queue an upload that was never started.
  ///
  /// The server answers 409 if something already started it — two tabs open on
  /// the same record, or a double tap — and 410 once the files have expired.
  /// Both are worth showing verbatim: they say why nothing happened.
  Future<void> _start(Prediction prediction) async {
    ScanType? scanType;
    if (prediction.isSinogram) {
      scanType = await askScanType(context);
      if (scanType == null || !mounted) return;
    }

    try {
      await _service.start(prediction.id, scanType: scanType);
      await _load(showSpinner: false);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
      // Whatever the reason, the record is no longer what this screen drew.
      await _load(showSpinner: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width < 600;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: EdgeInsets.all(isNarrow ? 16 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Riwayat Sesi Prediksi', 'Prediction History'),
                        style: Theme.of(context).textTheme.titleLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (_items.any((p) => p.isActive))
                        Text(
                          ReverbClient.instance.isConnected
                              ? tr(
                                  'Terhubung Live WebSocket · pembaruan otomatis',
                                  'Live WebSocket connected · real-time updates',
                                )
                              : tr(
                                  'Memperbarui otomatis tiap ${_activePollFallback.inSeconds} dtk saat proses berjalan',
                                  'Auto-refreshing every ${_activePollFallback.inSeconds}s while running',
                                ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tr('Segarkan', 'Refresh'),
                  onPressed: () => _load(),
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchController,
              onChanged: (v) {
                setState(() {
                  _query = v.trim();
                  _page = 1;
                });
                _searchDebounce?.cancel();
                _searchDebounce = Timer(
                  const Duration(milliseconds: 300),
                  () => _load(showSpinner: false),
                );
              },
              decoration: InputDecoration(
                hintText: tr(
                  'Cari ID sampel atau nama dataset…',
                  'Search sample ID or dataset name…',
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: AppColors.textMuted,
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _query = '';
                            _page = 1;
                          });
                          _load(showSpinner: false);
                        },
                      )
                    : null,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SlidingFilterPills(
              labels: _filterLabels(context),
              selectedIndex: _filterIndex,
              onChanged: (idx) {
                setState(() {
                  _filterIndex = idx;
                  _page = 1;
                });
                _load(showSpinner: false);
              },
            ),
            if (_queueMessage != null) ...[
              const SizedBox(height: 12),
              _QueueWarningBanner(message: _queueMessage!),
            ],
            const SizedBox(height: 14),
            Expanded(child: _buildBody(context, isNarrow)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool isNarrow) {
    if (_isLoading) {
      return LoadingView(
        message: LocaleProvider.trFallbackEn(
          context,
          id: 'Memuat riwayat analisis…',
          en: 'Loading your analyses...',
        ),
      );
    }

    if (_error != null) {
      return ErrorView(message: _error!, onRetry: () => _load());
    }

    if (_items.isEmpty) {
      return EmptyView(
        message: LocaleProvider.tr(
          context,
          id: 'Belum ada sesi prediksi — mulai dari menu Prediksi Citra',
          en: 'No prediction sessions yet — start from New Prediction',
        ),
        icon: Icons.radar_rounded,
      );
    }

    final visibleItems = _filteredItems;
    if (visibleItems.isEmpty) {
      return EmptyView(
        message: LocaleProvider.tr(
          context,
          id: 'Tidak ada sesi yang cocok dengan filter atau pencarian Anda',
          en: 'No sessions match your filter or search query',
        ),
        icon: Icons.filter_list_off_rounded,
      );
    }

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _load(showSpinner: false),
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: visibleItems.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final prediction = visibleItems[index];

                return _PredictionCard(
                  prediction: prediction,
                  isNarrow: isNarrow,
                  now: _now,
                  processingAnchor: _processingAnchors[prediction.id],
                  downloadProgress: _downloadingId == prediction.id
                      ? _downloadProgress
                      : null,
                  onPreview: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FrameGalleryScreen(prediction: prediction),
                    ),
                  ),
                  onDownloadResults: () => _download(prediction, 'results'),
                  onDownloadComplete: () => _download(prediction, 'complete'),
                  onDelete: () => _confirmDelete(prediction),
                  onStart: () => _start(prediction),
                );
              },
            ),
          ),
        ),
        PaginationBar(
          pagination: _pagination,
          onPageChanged: (p) {
            setState(() => _page = p);
            _load();
          },
        ),
      ],
    );
  }
}

class _PredictionCard extends StatelessWidget {
  final Prediction prediction;
  final bool isNarrow;
  final DateTime now;
  final ({int baseRecorded, DateTime fetchedAt})? processingAnchor;

  /// Non-null while this card's archive is downloading.
  final double? downloadProgress;

  final VoidCallback onPreview;
  final VoidCallback onDownloadResults;
  final VoidCallback onDownloadComplete;
  final VoidCallback onDelete;
  final VoidCallback onStart;

  const _PredictionCard({
    required this.prediction,
    required this.isNarrow,
    required this.now,
    this.processingAnchor,
    this.downloadProgress,
    required this.onPreview,
    required this.onDownloadResults,
    required this.onDownloadComplete,
    required this.onDelete,
    required this.onStart,
  });

  (Color, IconData, String) _statusStyle(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.trFallbackEn(context, id: id, en: en);
    if (prediction.isCompleted) {
      return (
        AppTheme.success,
        Icons.check_circle_outline,
        tr('SELESAI', 'COMPLETED'),
      );
    }
    if (prediction.isFailed) {
      return (AppTheme.error, Icons.error_outline, tr('GAGAL', 'FAILED'));
    }
    if (prediction.isProcessing) {
      return (AppTheme.accent, Icons.autorenew, tr('MEMPROSES', 'PROCESSING'));
    }
    if (prediction.isUploaded) {
      return (
        AppTheme.warning,
        Icons.pause_circle_outline,
        tr('BELUM DIMULAI', 'NOT STARTED'),
      );
    }
    return (AppTheme.warning, Icons.schedule, tr('ANTREAN', 'QUEUED'));
  }

  @override
  Widget build(BuildContext context) {
    final (color, icon, label) = _statusStyle(context);
    final downloading = downloadProgress != null;
    String trEn(String id, String en) =>
        LocaleProvider.trFallbackEn(context, id: id, en: en);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: AppColors.navyPrimary.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Hero(
                tag: 'prediction-hero-${prediction.id}',
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.viewerDark,
                      borderRadius: AppRadius.inputBorder,
                      border: Border.all(
                        color: color.withValues(alpha: 0.55),
                        width: 1.4,
                      ),
                    ),
                    child: Icon(icon, size: 20, color: color),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: const BoxDecoration(
                            color: AppColors.navySoft,
                            borderRadius: AppRadius.pillBorder,
                          ),
                          child: Text(
                            '#BRIN-${prediction.id}',
                            style: AppTextStyles.tabular(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.navyPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            prediction.displayName,
                            style: Theme.of(context).textTheme.titleSmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      prediction.modelLabel,
                      style: Theme.of(context).textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: AppRadius.pillBorder,
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              _fact(
                context,
                trEn(
                  '${prediction.inputFilesCount} ${prediction.isSinogram ? 'sinogram' : 'frame'} masuk',
                  '${prediction.inputFilesCount} ${prediction.isSinogram ? 'sinograms' : 'frames'} in',
                ),
              ),
              if (prediction.isUploaded)
                _fact(context, trEn('Siap dianalisis', 'Ready to analyse')),
              if (prediction.isProcessing && prediction.outputFilesCount > 0)
                _fact(
                  context,
                  trEn(
                    '${prediction.outputFilesCount} ${prediction.isSinogram ? 'sinogram dipulihkan' : 'frame dibuat'}',
                    '${prediction.outputFilesCount} ${prediction.isSinogram ? 'restored' : 'generated'}',
                  ),
                ),
              if (prediction.isCompleted)
                _fact(
                  context,
                  trEn(
                    '${prediction.outputFilesCount} ${prediction.isSinogram ? 'sinogram dipulihkan' : 'frame dibuat'}',
                    '${prediction.outputFilesCount} ${prediction.isSinogram ? 'restored' : 'generated'}',
                  ),
                ),
              if (prediction.isCompleted &&
                  (prediction.processingTimeSeconds ?? 0) > 0)
                _fact(
                  context,
                  '${LocaleProvider.tr(context, id: 'Durasi', en: 'Duration')} ${_formatDuration(context, prediction.processingTimeSeconds!)}',
                ),
              if (prediction.isCompleted)
                _fact(
                  context,
                  prediction.expiryLabel(
                    isId: LocaleProvider.isIndonesian(context),
                  ),
                ),
            ],
          ),

          if (prediction.isPending) _queuePlace(context, prediction),

          // The hold-out measurement is no longer shown on its own here. It
          // answers "is this model any good", which is a question about a
          // model rather than about one researcher's run, and on a finished
          // prediction it read as a grade on work they had already accepted.
          //
          // The numbers themselves are not gone: `_comparison` still uses them
          // to rank two runs over the same frames, which is where an error
          // figure earns its place, and the prediction details report the same
          // family of metrics per epoch.
          _comparison(context, prediction),
          _evidence(context, prediction),

          if (prediction.isFailed && prediction.errorMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              color: AppTheme.errorLight,
              child: Text(
                prediction.errorMessage!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],

          if (prediction.isProcessing) ...[
            const SizedBox(height: 12),
            _buildProcessingProgress(context),
          ] else if (prediction.isPending) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(minHeight: 3),
          ],

          if (downloading) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    value: downloadProgress == 0 ? null : downloadProgress,
                    minHeight: 4,
                    backgroundColor: AppTheme.border,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${(downloadProgress! * 100).toStringAsFixed(0)}%',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
            ),
          ],

          if (prediction.canDownload && !downloading) ...[
            const SizedBox(height: 12),
            // Wrap, not Row: compact pill controls fit neatly on phone widths.
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ElevatedButton.icon(
                  onPressed: onPreview,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.image_outlined, size: 15),
                  label: Text(
                    trEn('PRATINJAU', 'PREVIEW'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onDownloadResults,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.download, size: 15),
                  label: Text(
                    trEn('HASIL', 'RESULTS'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onDownloadComplete,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.folder_zip_outlined, size: 15),
                  label: Text(
                    trEn('LENGKAP', 'COMPLETE'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                TextButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: Text(
                    trEn('HAPUS', 'DELETE'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.error,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ] else if (!prediction.isActive && !downloading) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (prediction.isUploaded)
                  ElevatedButton.icon(
                    key: Key('prediction-start-${prediction.id}'),
                    onPressed: onStart,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.play_arrow, size: 15),
                    label: Text(
                      trEn('MULAI ANALISIS', 'START ANALYSIS'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                TextButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: Text(
                    trEn('HAPUS', 'DELETE'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.error,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _fact(BuildContext context, String text) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);

  /// Measured on 28 December 2026: 949 frames in 707 s over direct Ethernet.
  static const _defaultSecondsPerFrame = 0.75;

  static String _formatDuration(BuildContext context, int totalSeconds) {
    final isId = LocaleProvider.isIndonesian(context);
    final s = totalSeconds < 0 ? 0 : totalSeconds;
    final hrs = s ~/ 3600;
    final mins = (s % 3600) ~/ 60;
    final secs = s % 60;
    if (hrs > 0) {
      return isId
          ? '${hrs}j ${mins.toString().padLeft(2, '0')}m ${secs.toString().padLeft(2, '0')}d'
          : '${hrs}h ${mins.toString().padLeft(2, '0')}m ${secs.toString().padLeft(2, '0')}s';
    }
    if (mins > 0) {
      return isId
          ? '${mins}m ${secs.toString().padLeft(2, '0')}d'
          : '${mins}m ${secs.toString().padLeft(2, '0')}s';
    }
    return isId ? '$secs dtk' : '${secs}s';
  }

  Widget _buildProcessingProgress(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final expected = prediction.expectedOutputFilesCount;
    final generated = prediction.outputFilesCount;
    final progress = prediction.processingProgress;

    final recorded = prediction.processingTimeSeconds ?? 0;
    final anchor = processingAnchor;
    final deltaSinceFetch = anchor != null
        ? now.difference(anchor.fetchedAt).inSeconds.clamp(0, 86400)
        : 0;
    final anchoredElapsed = (anchor?.baseRecorded ?? recorded) + deltaSinceFetch;
    final serverStartElapsed = prediction.processingStartedAt != null
        ? now.difference(prediction.processingStartedAt!.toLocal()).inSeconds
        : 0;
    // Prefer clock-skew-free anchored elapsed when server already recorded time;
    // fall back to processingStartedAt when still at 0.
    final elapsedSec = recorded > 0
        ? anchoredElapsed
        : (serverStartElapsed > 0 ? serverStartElapsed : anchoredElapsed);

    String etaText;
    if (expected != null && expected > 0 && generated >= expected) {
      etaText = tr('Menyelesaikan validasi…', 'Finalizing validation…');
    } else if (expected != null &&
        expected > 0 &&
        generated > 0 &&
        recorded > 0) {
      // Rate derived from server-recorded time at last frame completion so ETA
      // counts down steadily every second between frames instead of drifting up.
      final secPerFrame = recorded / generated;
      final remainingBase = (expected - generated) * secPerFrame;
      final remainingSec = (remainingBase - deltaSinceFetch)
          .clamp(1.0, 86400.0)
          .round();
      etaText =
          '~${_formatDuration(context, remainingSec)} (${secPerFrame.toStringAsFixed(1)} ${tr('dtk/f', 's/f')})';
    } else if (expected != null && expected > 0) {
      final estimatedTotalSec = expected * _defaultSecondsPerFrame;
      final remainingSec = (estimatedTotalSec - elapsedSec)
          .clamp(1.0, 86400.0)
          .round();
      etaText = '~${_formatDuration(context, remainingSec)}';
    } else {
      etaText = tr('Menghitung…', 'Calculating…');
    }

    final pctLabel = progress != null
        ? '${(progress * 100).toStringAsFixed(0)}%'
        : tr('Memproses…', 'Processing…');
    final countLabel = expected != null && expected > 0
        ? '$generated / $expected ${prediction.isSinogram ? tr('sinogram', 'sinograms') : tr('frame', 'frames')}'
        : tr(
            '$generated ${prediction.isSinogram ? 'sinogram' : 'frame'} selesai',
            '$generated ${prediction.isSinogram ? 'sinograms' : 'frames'} done',
          );

    return Container(
      key: Key('prediction-progress-${prediction.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.navySoft,
        borderRadius: AppRadius.inputBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.memory_rounded,
                size: 15,
                color: AppColors.navyPrimary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${tr('Inferensi GPU', 'GPU Inference')} · $countLabel',
                  style: AppTextStyles.tabular(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.navyPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                pctLabel,
                style: AppTextStyles.tabular(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.crimsonAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: AppRadius.pillBorder,
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: Colors.white,
              valueColor: const AlwaysStoppedAnimation(AppColors.crimsonAccent),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.timer_outlined,
                    size: 13,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${tr('Berjalan', 'Elapsed')}: ${_formatDuration(context, elapsedSec)}',
                    style: AppTextStyles.tabular(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    size: 13,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${tr('Estimasi sisa', 'Estimated left')}: $etaText',
                    style: AppTextStyles.tabular(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _queuePlace(BuildContext context, Prediction prediction) {
    String trEn(String id, String en) =>
        LocaleProvider.trFallbackEn(context, id: id, en: en);
    final place = prediction.queuePosition;
    final wait = prediction.estimatedWaitMinutes;
    final theme = Theme.of(context);

    return Container(
      key: const Key('prediction-queue-place'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.background,
        border: Border(left: BorderSide(color: AppTheme.accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule, size: 16, color: AppTheme.accent),
              const SizedBox(width: 8),
              Text(
                place == null
                    ? trEn('Menunggu diproses', 'Waiting to start')
                    : (place == 1
                          ? trEn('Antrean berikutnya', 'Next to run')
                          : trEn(
                              'Urutan ke-$place di antrean',
                              'Number $place in the queue',
                            )),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (wait != null) ...[
            const SizedBox(height: 4),
            Text(
              place == 1
                  ? trEn(
                      'Perkiraan sekitar $wait menit setelah dimulai.',
                      'Usually about $wait minute(s) once it starts.',
                    )
                  : trEn(
                      'Perkiraan sekitar $wait menit dari sekarang.',
                      'Usually about $wait minute(s) from now.',
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppTheme.textMuted,
              ),
            ),
          ],
          if (prediction.queueStalledMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              prediction.queueStalledMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppTheme.warning,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Every run made on these same frames, side by side.
  ///
  /// The registry could always hold several inference endpoints; until there
  /// was a way to put two of them on one set of frames it was plumbing rather
  /// than an instrument. Lower MAE is better, and the winner is marked so
  /// nobody has to squint at four decimal places to find it.
  Widget _comparison(BuildContext context, Prediction prediction) {
    final runs = prediction.comparison;
    if (runs.length < 2) return const SizedBox.shrink();

    final theme = Theme.of(context);

    final measured = runs.where((r) => r.isMeasured).toList()
      ..sort((a, b) => a.mae!.compareTo(b.mae!));
    final best = measured.isEmpty ? null : measured.first;

    return Container(
      key: const Key('prediction-comparison'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: AppTheme.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            LocaleProvider.trFallbackEn(
              context,
              id: 'PERBANDINGAN MODEL PADA FRAME INI',
              en: 'RUNS ON THESE FRAMES',
            ),
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: AppTheme.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          for (final run in runs)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  if (run.isCurrent)
                    Container(width: 3, height: 14, color: AppTheme.primary)
                  else
                    const SizedBox(width: 3),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      run.modelLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: run.isCurrent
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    run.status != 'completed'
                        ? run.status
                        : (run.isMeasured
                              ? 'MAE ${run.mae!.toStringAsFixed(1)}'
                              : LocaleProvider.trFallbackEn(
                                  context,
                                  id: 'tidak diukur',
                                  en: 'not measured',
                                )),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: best != null && run.id == best.id
                          ? AppTheme.success
                          : AppTheme.textMuted,
                      fontWeight: best != null && run.id == best.id
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          if (best != null && measured.length > 1) ...[
            const SizedBox(height: 6),
            Text(
              LocaleProvider.trFallbackEn(
                context,
                id: 'Galat terendah: ${best.modelLabel}. Indikator pada satu frame sampel.',
                en: 'Lowest error: ${best.modelLabel}. One frame on one archive — a direction, not a verdict.',
              ),
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Thumbnails kept after the frames themselves were deleted.
  ///
  /// Shown only once the files are gone. While they are still there the
  /// gallery is better in every way; this exists for the week afterwards,
  /// when the record used to say a job had completed and offer nothing at all
  /// to look at.
  Widget _evidence(BuildContext context, Prediction prediction) {
    if (prediction.evidence.isEmpty || prediction.canDownload) {
      return const SizedBox.shrink();
    }

    return Container(
      key: const Key('prediction-evidence'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            LocaleProvider.trFallbackEn(
              context,
              id: 'THUMBNAIL TERSIMPAN',
              en: 'KEPT AFTER EXPIRY',
            ),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: AppTheme.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: prediction.evidence.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => _EvidenceThumb(
                predictionId: prediction.id,
                name: prediction.evidence[i],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One kept thumbnail. Caches its Future & decoded bytes so 1-second timer
/// ticks on sibling running jobs NEVER re-trigger HTTP requests.
class _EvidenceThumb extends StatefulWidget {
  final int predictionId;
  final String name;

  const _EvidenceThumb({required this.predictionId, required this.name});

  @override
  State<_EvidenceThumb> createState() => _EvidenceThumbState();
}

class _EvidenceThumbState extends State<_EvidenceThumb> {
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};
  static const int _maxCacheEntries = 60;

  late Future<Uint8List> _future;

  String get _cacheKey => '${widget.predictionId}:${widget.name}';

  @override
  void initState() {
    super.initState();
    _future = _loadBytes();
  }

  @override
  void didUpdateWidget(covariant _EvidenceThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.predictionId != widget.predictionId ||
        oldWidget.name != widget.name) {
      _future = _loadBytes();
    }
  }

  Future<Uint8List> _loadBytes() async {
    final cached = _cache[_cacheKey];
    if (cached != null) return cached;
    final bytes = await PredictionService().evidence(
      id: widget.predictionId,
      name: widget.name,
    );
    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[_cacheKey] = bytes;
    return bytes;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 84,
      height: 84,
      decoration: const BoxDecoration(
        color: AppTheme.textPrimary,
        borderRadius: BorderRadius.all(Radius.circular(10)),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<Uint8List>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Icon(
                Icons.broken_image_outlined,
                size: 18,
                color: AppTheme.borderDark,
              ),
            );
          }

          if (!snapshot.hasData) {
            return const Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }

          return SizedBox.expand(
            child: Image.memory(
              snapshot.data!,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          );
        },
      ),
    );
  }
}

/// Nothing is consuming the queue -- a stuck clock icon with no explanation
/// is the most confusing state this screen has, so say so plainly instead of
/// leaving a "QUEUED" job to sit there indefinitely.
class _QueueWarningBanner extends StatelessWidget {
  final String message;

  const _QueueWarningBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.warningLight,
        border: Border.all(color: AppTheme.warning),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_outlined,
            size: 18,
            color: AppTheme.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
