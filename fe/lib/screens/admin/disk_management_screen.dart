import 'package:flutter/material.dart';

import '../../config/api_config.dart';
import '../../models/storage_report.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/async_state_views.dart';

/// Admin Disk Management screen matching Website `/admin/storage`.
class DiskManagementScreen extends StatefulWidget {
  const DiskManagementScreen({super.key});

  @override
  State<DiskManagementScreen> createState() => _DiskManagementScreenState();
}

class _DiskManagementScreenState extends State<DiskManagementScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  StorageReport? _report;
  List<Map<String, dynamic>> _candidates = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiClient.instance.get(ApiConfig.adminStorage);
      final data = Map<String, dynamic>.from(res['data'] as Map);
      final rawCandidates = (data['cleanup_candidates'] as List? ?? []);
      if (!mounted) return;
      setState(() {
        _report = StorageReport.fromJson(data);
        _candidates = rawCandidates
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = LocaleProvider.tr(
          context,
          id: 'Gagal memuat status penyimpanan. Silakan coba lagi.',
          en: 'Failed to load storage status. Please try again.',
          listen: false,
        );
        _loading = false;
      });
    }
  }

  Future<void> _confirmCleanup({
    required String path,
    required String title,
    String? detail,
  }) async {
    var checked = false;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(ctx).textTheme.headlineSmall),
              const SizedBox(height: 10),
              if (detail != null) ...[
                Text(detail, style: Theme.of(ctx).textTheme.bodySmall),
                const SizedBox(height: 12),
              ],
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: checked,
                onChanged: (v) => setLocal(() => checked = v ?? false),
                title: Text(
                  LocaleProvider.isIndonesian(ctx, listen: false)
                      ? 'Saya memahami file akan dihapus permanen.'
                      : 'I understand files will be permanently removed.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text(
                      LocaleProvider.of(ctx, 'common.cancel', listen: false),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: checked ? () => Navigator.pop(ctx, true) : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.crimsonAccent,
                    ),
                    child: Text(
                      LocaleProvider.of(ctx, 'common.delete', listen: false),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final res = await ApiClient.instance.post(path, data: const {});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${res['message'] ?? LocaleProvider.tr(context, id: 'Pembersihan selesai', en: 'Cleanup complete', listen: false)}',
          ),
        ),
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppTheme.error),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String k) => LocaleProvider.of(context, k);
    final isId = LocaleProvider.isIndonesian(context);

    if (_loading) return LoadingView(message: t('common.loading'));
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);

    final report = _report;
    if (report == null) return EmptyView(message: t('common.noRecords'));

    final pct = ((report.usedFraction ?? 0) * 100).round();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _load,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    minimumSize: const Size(0, 40),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(
                    t('common.refresh'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _busy || !report.mounted
                      ? null
                      : () => _confirmCleanup(
                            path: ApiConfig.adminStorageCleanup,
                            title: t('disk.cleanExpired'),
                          ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.tealAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    minimumSize: const Size(0, 40),
                  ),
                  icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                  label: Text(
                    t('disk.cleanExpired'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            ],
          ),
          if (!report.mounted) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.statusErrorLight,
                borderRadius: AppRadius.inputBorder,
              ),
              child: Text(
                t('disk.unmounted'),
                style: const TextStyle(color: AppColors.statusError),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _DiskStatCard(
                  label: t('disk.free'),
                  value: report.freeBytes == null
                      ? '—'
                      : StorageReport.human(report.freeBytes!),
                  color: AppColors.tealAccent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DiskStatCard(
                  label: t('disk.total'),
                  value: report.totalBytes == null
                      ? '—'
                      : StorageReport.human(report.totalBytes!),
                  color: AppColors.navyPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DiskStatCard(
                  label: t('disk.used'),
                  value: report.mounted ? '$pct%' : '—',
                  color: pct > 85 ? AppColors.crimsonAccent : AppColors.infoAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('disk.breakdown'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: AppRadius.pillBorder,
                    child: LinearProgressIndicator(
                      value: report.usedFraction ?? 0,
                      minHeight: 8,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      _ChipStat(
                        label: isId ? 'Prediksi' : 'Predictions',
                        value: StorageReport.human(report.predictionBytes),
                      ),
                      _ChipStat(
                        label: isId ? 'Thumbnail' : 'Evidence',
                        value: StorageReport.human(report.evidenceBytes),
                      ),
                      _ChipStat(
                        label: isId ? 'Sementara' : 'Temporary',
                        value: StorageReport.human(report.temporaryBytes),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            t('disk.candidates'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (_candidates.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Center(
                  child: Text(
                    t('common.noRecords'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            )
          else
            for (final row in _candidates)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(
                    '${row['file_name'] ?? row['job_id'] ?? '#${row['id']}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${row['owner'] ?? '—'} · ${row['status'] ?? ''} · '
                    '${StorageReport.human((row['bytes'] as num?)?.toInt() ?? 0)}',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                  trailing: TextButton(
                    onPressed: _busy || !report.mounted
                        ? null
                        : () => _confirmCleanup(
                              path: '${ApiConfig.adminStorage}/predictions/${row['id']}/cleanup',
                              title: t('disk.cleanJob'),
                              detail:
                                  '${row['file_name'] ?? row['job_id']} (${StorageReport.human((row['bytes'] as num?)?.toInt() ?? 0)})',
                            ),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.crimsonAccent,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      t('disk.cleanJob'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _DiskStatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _DiskStatCard({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: AppTextStyles.metric(fontSize: 18, color: color),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _ChipStat extends StatelessWidget {
  final String label;
  final String value;

  const _ChipStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.canvasLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Text(
        '$label: $value',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}
