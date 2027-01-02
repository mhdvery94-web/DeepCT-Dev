import 'dart:async';
import 'package:flutter/material.dart';

import '../../config/api_config.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../services/reverb_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/async_state_views.dart';

/// Admin Queue Monitor screen — 100% aligned with Website `/admin/queue`,
/// backed by Laravel Reverb live push + 1s local elapsed ticker + adaptive fallback polling.
class QueueMonitorScreen extends StatefulWidget {
  const QueueMonitorScreen({super.key});

  @override
  State<QueueMonitorScreen> createState() => _QueueMonitorScreenState();
}

class _QueueMonitorScreenState extends State<QueueMonitorScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _refreshing = false;
  bool _inFlight = false;
  bool _paused = false;
  String? _error;
  String? _bgError;
  DateTime? _lastFetchedAt;
  int _tickOffsetSeconds = 0;
  List<Map<String, dynamic>> _running = [];
  List<Map<String, dynamic>> _waiting = [];
  int _minutesPerJob = 5;
  bool _stalled = false;
  String? _queueMessage;
  Timer? _pollTimer;
  Timer? _clockTimer;
  VoidCallback? _unsubQueue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ReverbClient.instance.stateNotifier.addListener(_onRealtimeChanged);
    _unsubQueue = ReverbClient.instance.subscribe(
      'private-admin.queue',
      'queue.updated',
      (_) {
        if (!_paused) _load(silent: true);
      },
    );
    _load();
    _restartPollTimer();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _paused || (_running.isEmpty && _waiting.isEmpty)) return;
      setState(() => _tickOffsetSeconds++);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ReverbClient.instance.stateNotifier.removeListener(_onRealtimeChanged);
    _unsubQueue?.call();
    _pollTimer?.cancel();
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
      _pollTimer?.cancel();
      _pollTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      if (_paused) {
        _paused = false;
        _load(silent: true);
        _restartPollTimer();
      }
    }
  }

  void _onRealtimeChanged() {
    if (!mounted) return;
    _restartPollTimer();
    setState(() {});
  }

  void _restartPollTimer() {
    _pollTimer?.cancel();
    if (_paused) return;
    final interval = ReverbClient.instance.isConnected
        ? const Duration(seconds: 60)
        : const Duration(seconds: 5);
    _pollTimer = Timer.periodic(interval, (_) {
      if (!_paused) _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (_inFlight) return;
    _inFlight = true;
    if (!silent) {
      setState(() {
        if (_running.isEmpty && _waiting.isEmpty && _error == null) {
          _loading = true;
        }
        _refreshing = true;
        _error = null;
      });
    }
    try {
      final res = await ApiClient.instance.get(ApiConfig.adminQueue);
      final data = Map<String, dynamic>.from(res['data'] as Map? ?? {});
      final meta = Map<String, dynamic>.from(res['meta'] as Map? ?? {});
      if (!mounted) return;
      setState(() {
        _running = (data['running'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _waiting = (data['waiting'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _minutesPerJob = (data['minutes_per_job'] as num?)?.toInt() ?? 5;
        _stalled = meta['stalled'] == true;
        _queueMessage = meta['queue_message']?.toString();
        _lastFetchedAt = DateTime.now();
        _tickOffsetSeconds = 0;
        _loading = false;
        _refreshing = false;
        _error = null;
        _bgError = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent && _lastFetchedAt == null) {
          _error = e.message;
        } else {
          _bgError = e.message;
        }
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = LocaleProvider.tr(
        context,
        id: 'Gagal memuat antrean. Silakan coba lagi.',
        en: 'Failed to load queue. Please try again.',
        listen: false,
      );
      setState(() {
        if (!silent && _lastFetchedAt == null) {
          _error = msg;
        } else {
          _bgError = msg;
        }
        _loading = false;
        _refreshing = false;
      });
    } finally {
      _inFlight = false;
    }
  }

  String _formatClock(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    String t(String k) => LocaleProvider.of(context, k);
    final isId = LocaleProvider.isIndonesian(context);

    if (_loading) return LoadingView(message: t('common.loading'));
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);

    final isLive = ReverbClient.instance.isConnected;

    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 108),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _stalled ? AppColors.statusErrorLight : AppColors.tealSoft,
              borderRadius: AppRadius.inputBorder,
              border: Border.all(
                color: _stalled
                    ? AppColors.statusError.withValues(alpha: 0.4)
                    : AppColors.tealAccent.withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _stalled
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_outline_rounded,
                  color: _stalled ? AppColors.statusError : AppColors.tealAccent,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _queueMessage ??
                            (_stalled ? t('queue.stalled') : t('queue.healthy')),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _stalled
                              ? AppColors.statusError
                              : AppColors.navyPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${isLive ? (isId ? 'Live WebSocket' : 'Live WebSocket') : (isId ? 'Auto-refresh 5 dtk' : 'Auto-refresh 5s')}'
                        '${_lastFetchedAt != null ? ' · ${isId ? 'Diperbarui' : 'Updated'} ${_formatClock(_lastFetchedAt!)}' : ''}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: t('common.refresh'),
                  onPressed: _refreshing ? null : () => _load(),
                  constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.refresh_rounded, size: 19),
                ),
              ],
            ),
          ),
          if (_bgError != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.statusWarningLight,
                borderRadius: AppRadius.inputBorder,
              ),
              child: Text(
                _bgError!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.statusWarning,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _QueueCounter(
                  label: t('queue.running'),
                  value: '${_running.length}',
                  color: AppColors.infoAccent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QueueCounter(
                  label: t('queue.waiting'),
                  value: '${_waiting.length}',
                  color: AppColors.statusWarning,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QueueCounter(
                  label: isId ? 'Est. / Tugas' : 'Est. / Job',
                  value: '$_minutesPerJob ${isId ? 'mnt' : 'min'}',
                  color: AppColors.tealAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_running.isEmpty && _waiting.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: EmptyView(message: t('queue.empty')),
              ),
            )
          else ...[
            if (_running.isNotEmpty) ...[
              _SectionHeader(
                title: t('queue.running'),
                count: _running.length,
                color: AppColors.infoAccent,
              ),
              const SizedBox(height: 8),
              for (final job in _running)
                _JobTile(
                  job: job,
                  running: true,
                  tickOffset: _tickOffsetSeconds,
                ),
              const SizedBox(height: 14),
            ],
            if (_waiting.isNotEmpty) ...[
              _SectionHeader(
                title: t('queue.waiting'),
                count: _waiting.length,
                color: AppColors.statusWarning,
              ),
              const SizedBox(height: 8),
              for (final job in _waiting)
                _JobTile(
                  job: job,
                  running: false,
                  tickOffset: _tickOffsetSeconds,
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final Color color;

  const _SectionHeader({
    required this.title,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: AppRadius.pillBorder,
          ),
          child: Text(
            '$count',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _QueueCounter extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _QueueCounter({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: AppTextStyles.metric(
              fontSize: 18,
              color: AppColors.navyPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _JobTile extends StatelessWidget {
  final Map<String, dynamic> job;
  final bool running;
  final int tickOffset;

  const _JobTile({
    required this.job,
    required this.running,
    this.tickOffset = 0,
  });

  String _formatElapsed(int seconds, bool isId) {
    final s = seconds < 0 ? 0 : seconds;
    if (s < 60) return isId ? '${s}d' : '${s}s';
    final m = s ~/ 60;
    final rem = s % 60;
    if (m < 60) {
      return isId
          ? (rem > 0 ? '${m}m ${rem}d' : '${m}m')
          : (rem > 0 ? '${m}m ${rem}s' : '${m}m');
    }
    final h = m ~/ 60;
    final rm = m % 60;
    return isId
        ? (rm > 0 ? '${h}j ${rm}m' : '${h}j')
        : (rm > 0 ? '${h}h ${rm}m' : '${h}h');
  }

  @override
  Widget build(BuildContext context) {
    final isId = LocaleProvider.isIndonesian(context);
    final userObj = job['user'];
    final userName = userObj is Map
        ? (userObj['name'] ?? userObj['email'] ?? '—')
        : '${userObj ?? '—'}';
    final modelObj = job['model'];
    final modelName = modelObj is Map
        ? '${modelObj['name'] ?? '—'}${modelObj['version'] != null ? ' v${modelObj['version']}' : ''}'
        : '${modelObj ?? '—'}';
    final fileName = job['file_name']?.toString();
    final pos = job['queue_position'];
    final frames = (job['input_files_count'] as num?)?.toInt();
    final outputFrames = (job['output_files_count'] as num?)?.toInt() ?? 0;
    final expectedFrames = (job['expected_output_files_count'] as num?)?.toInt();
    final baseElapsed = (job['elapsed_seconds'] as num?)?.toInt();
    final elapsed = baseElapsed != null ? baseElapsed + tickOffset : null;
    final estWait = (job['estimated_wait_minutes'] as num?)?.toInt();

    final progress = (running && expectedFrames != null && expectedFrames > 0)
        ? (outputFrames / expectedFrames).clamp(0.0, 1.0)
        : null;

    final metaParts = <String>[
      '$userName',
      if (fileName != null && fileName.isNotEmpty) fileName,
      if (frames != null) '$frames ${isId ? 'frame' : 'frames'}',
      if (running && expectedFrames != null && expectedFrames > 0)
        '$outputFrames/$expectedFrames AI',
      if (elapsed != null) _formatElapsed(elapsed, isId),
      if (!running && estWait != null) '~$estWait ${isId ? 'mnt' : 'min'}',
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: running
                    ? AppColors.infoLight
                    : AppColors.statusWarningLight,
                shape: BoxShape.circle,
              ),
              child: running
                  ? const Icon(
                      Icons.play_arrow_rounded,
                      color: AppColors.infoAccent,
                      size: 20,
                    )
                  : Text(
                      '#${pos ?? '–'}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.statusWarning,
                      ),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${job['job_id'] ?? '#${job['id']}'} · $modelName',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: running
                              ? AppColors.infoLight
                              : AppColors.statusWarningLight,
                          borderRadius: AppRadius.pillBorder,
                        ),
                        child: Text(
                          running
                              ? (isId ? 'Diproses' : 'Processing')
                              : (isId ? 'Menunggu' : 'Waiting'),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: running
                                ? AppColors.infoAccent
                                : AppColors.statusWarning,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    metaParts.join(' · '),
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 5,
                        backgroundColor: AppColors.infoLight,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          AppColors.infoAccent,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
