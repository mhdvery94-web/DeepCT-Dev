import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/model_info.dart';
import '../../models/model_status_message.dart';
import '../../models/model_task.dart';
import '../../models/pagination.dart';
import '../../services/admin_model_service.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../services/reverb_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/model_upload_dialog.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/pagination_bar.dart';
import '../../widgets/model_status_strip.dart';
import '../../widgets/status_badge.dart';

/// Admin screen for managing remotely deployed inference models.
///
/// Models run on one or more FastAPI servers. A server is synchronized from
/// `/models`; each returned slug gets its own `/predict/{slug}` row.
class ModelManagementScreen extends StatefulWidget {
  const ModelManagementScreen({super.key});

  @override
  State<ModelManagementScreen> createState() => _ModelManagementScreenState();
}

class _ModelManagementScreenState extends State<ModelManagementScreen> {
  final AdminModelService _service = AdminModelService();
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  List<ModelInfo> _models = [];
  Pagination _pagination = const Pagination.empty();

  bool _isLoading = true;
  bool _syncing = false;
  String? _error;
  int _page = 1;
  String? _statusFilter;
  int _tabIndex = 0; // 0 = Registry, 1 = Upload (.h5/.keras)

  final Set<int> _checking = {};
  VoidCallback? _unsubModels;

  @override
  void initState() {
    super.initState();
    _load();
    _unsubModels = ReverbClient.instance.subscribe(
      'private-models',
      'model.status.changed',
      (_) {
        if (mounted && _tabIndex == 0) _load(silent: true);
      },
    );
  }

  @override
  void dispose() {
    _unsubModels?.call();
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final result = await _service.list(
        page: _page,
        status: _statusFilter,
        search: _searchController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _models = result.items;
        _pagination = result.pagination;
        _isLoading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) {
          _error = LocaleProvider.tr(
            context,
            id: 'Gagal memuat model. Silakan coba lagi.',
            en: 'Failed to load models. Please try again.',
            listen: false,
          );
        }
        _isLoading = false;
      });
    }
  }

  Future<void> _syncGpuCatalog() async {
    setState(() => _syncing = true);
    try {
      final msg = await _service.syncCatalog();
      _showMessage(msg);
      await _load();
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _showDetails(ModelInfo model) async {
    String t(String k) => LocaleProvider.of(context, k, listen: false);
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final fmt = DateFormat('dd MMM yyyy HH:mm');
    await showAppAlertDialog<void>(
      context: context,
      title: model.name,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ModelDetailLine(
              t('col.status'),
              '${model.status.toUpperCase()} · ${model.isActive ? t('common.active') : t('common.inactive')}',
            ),
            _ModelDetailLine(t('col.version'), model.version),
            _ModelDetailLine(
              tr('Jenis data', 'Data type'),
              model.task.label(
                isId: LocaleProvider.isIndonesian(context, listen: false),
              ),
            ),
            _ModelDetailLine(
              t('col.endpoint'),
              model.endpointUrl ?? model.baseUrl ?? '—',
            ),
            if (model.modelFile != null)
              _ModelDetailLine(tr('Berkas', 'File'), model.modelFile!),
            if (model.slug != null) _ModelDetailLine('Slug', model.slug!),
            _ModelDetailLine(
              tr('Verifikasi TLS', 'Verify TLS'),
              model.verifyTls ? tr('Ya', 'Yes') : tr('Tidak', 'No'),
            ),
            _ModelDetailLine(
              tr('Worker Aktif', 'Worker Active'),
              model.workerActive ? tr('Ya', 'Yes') : tr('Tidak', 'No'),
            ),
            _ModelDetailLine(
              tr('Prediksi', 'Predictions'),
              '${model.totalPredictions} (${model.currentJobsCount} ${tr('berjalan', 'running')})',
            ),
            _ModelDetailLine(
              tr('Cek Terakhir', 'Last Check'),
              model.lastHealthCheck != null
                  ? fmt.format(model.lastHealthCheck!.toLocal())
                  : '—',
            ),
            if (model.deployedAt != null)
              _ModelDetailLine(
                tr('Diterapkan', 'Deployed'),
                fmt.format(model.deployedAt!.toLocal()),
              ),
            if (model.description != null && model.description!.isNotEmpty)
              _ModelDetailLine(t('col.summary'), model.description!),
          ],
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('common.close')),
        ),
      ],
    );
  }

  /// Failures here are silent on purpose: this is a secondary panel, and a
  /// model worker that is unreachable must not take the model list with
  /// it.
  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.error : AppTheme.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ---------------------------------------------------------------- actions

  Future<void> _openModelDialog({ModelInfo? existing}) async {
    final saved = await showAppDialog<bool>(
      context: context,
      barrierDismissible: false,
      maxWidth: 480,
      builder: (_) => _ModelFormDialog(service: _service, existing: existing),
    );

    if (saved == true) {
      if (existing == null) _page = 1;
      _load();
    }
  }

  Future<void> _healthCheck(ModelInfo model) async {
    setState(() => _checking.add(model.id));

    try {
      final result = await _service.healthCheck(model.id);
      if (!mounted) return;

      final rt = result.responseTimeMs;
      _showMessage(
        '${LocaleProvider.tr(context, id: 'Cek status', en: 'Health check', listen: false)}: '
        '${result.status.toUpperCase()}'
        '${rt != null ? ' (${rt.toStringAsFixed(0)} ms)' : ''}'
        '${result.error != null ? ' - ${result.error}' : ''}',
        isError: result.status != 'online',
      );

      await _load();
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _checking.remove(model.id));
    }
  }

  Future<void> _testPrediction(ModelInfo model) async {
    setState(() => _checking.add(model.id));

    try {
      final result = await _service.testPrediction(model.id);
      if (!mounted) return;

      if (result.success) {
        _showMessage(
          LocaleProvider.tr(
            context,
            id: 'Uji prediksi berhasil${result.responseTimeMs != null ? ' dalam ${result.responseTimeMs!.toStringAsFixed(0)} ms' : ''}',
            en: 'Test prediction succeeded${result.responseTimeMs != null ? ' in ${result.responseTimeMs!.toStringAsFixed(0)} ms' : ''}',
            listen: false,
          ),
        );
      } else {
        _showMessage(
          result.error ??
              LocaleProvider.tr(
                context,
                id: 'Uji prediksi gagal',
                en: 'Test prediction failed',
                listen: false,
              ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _checking.remove(model.id));
    }
  }

  Future<void> _toggle(ModelInfo model) async {
    try {
      final isActive = await _service.toggleStatus(model.id);
      if (!mounted) return;
      _showMessage(
        isActive
            ? LocaleProvider.tr(
                context,
                id: '${model.name} sekarang aktif',
                en: '${model.name} is now active',
                listen: false,
              )
            : LocaleProvider.tr(
                context,
                id: '${model.name} sekarang nonaktif',
                en: '${model.name} is now inactive',
                listen: false,
              ),
      );
      _load();
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    }
  }

  Future<void> _delete(ModelInfo model) async {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final confirmed = await showAppAlertDialog<bool>(
      context: context,
      title: tr('Hapus model', 'Delete model'),
      content: Text(
        tr(
          'Hapus permanen "${model.displayName}"? Ini tidak menghapus berkas di server model.',
          'Permanently delete "${model.displayName}"? This does not affect the remote deployment.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('BATAL', 'CANCEL')),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error),
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('HAPUS', 'DELETE')),
        ),
      ],
    );
    if (confirmed != true) return;

    try {
      await _service.delete(model.id);
      if (!mounted) return;
      _showMessage(tr('${model.name} dihapus', '${model.name} deleted'));
      if (_models.length == 1 && _page > 1) _page--;
      _load();
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    }
  }

  // ------------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    String t(String k) => LocaleProvider.of(context, k);
    final isNarrow = MediaQuery.of(context).size.width < 640;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isNarrow ? 14 : 24,
        isNarrow ? 12 : 24,
        isNarrow ? 14 : 24,
        isNarrow ? 16 : 24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.navySoft,
              borderRadius: AppRadius.buttonBorder,
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _ModelTabButton(
                    label: t('models.tabList'),
                    selected: _tabIndex == 0,
                    onTap: () => setState(() => _tabIndex = 0),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _ModelTabButton(
                    label: t('models.tabUpload'),
                    selected: _tabIndex == 1,
                    onTap: () => setState(() => _tabIndex = 1),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_tabIndex == 1)
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 128),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: ModelUploadDialog(
                    embedded: true,
                    onChanged: _load,
                  ),
                ),
              ),
            )
          else ...[
            _buildToolbar(isNarrow: isNarrow),
            const SizedBox(height: 10),
            ModelStatusStrip(onChanged: (_) => _load()),
            const SizedBox(height: 10),
            Expanded(child: _buildContent()),
            PaginationBar(
              pagination: _pagination,
              onPageChanged: (p) {
                _page = p;
                _load();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildToolbar({required bool isNarrow}) {
    String t(String k) => LocaleProvider.of(context, k);
    final searchField = TextField(
      controller: _searchController,
      onChanged: (_) {
        _searchDebounce?.cancel();
        _searchDebounce = Timer(const Duration(milliseconds: 350), () {
          _page = 1;
          _load();
        });
      },
      decoration: InputDecoration(
        hintText: t('common.searchPlaceholder'),
        prefixIcon: const Icon(Icons.search_rounded, size: 18),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 11,
        ),
      ),
    );

    final statusDropdown = Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: AppRadius.inputBorder,
        border: Border.all(color: AppColors.borderStrong),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: _statusFilter,
          isExpanded: isNarrow,
          items: [
            DropdownMenuItem(value: null, child: Text(t('common.all'))),
            const DropdownMenuItem(value: 'online', child: Text('Online')),
            DropdownMenuItem(
              value: 'trouble',
              child: Text(
                LocaleProvider.tr(context, id: 'Lambat', en: 'Trouble'),
              ),
            ),
            const DropdownMenuItem(value: 'offline', child: Text('Offline')),
          ],
          onChanged: (v) {
            setState(() {
              _statusFilter = v;
              _page = 1;
            });
            _load();
          },
        ),
      ),
    );

    final refreshBtn = OutlinedButton.icon(
      onPressed: _isLoading ? null : _load,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      icon: const Icon(Icons.refresh, size: 16),
      label: Text(
        t('common.refresh'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final syncBtn = ElevatedButton.icon(
      onPressed: _syncing ? null : _syncGpuCatalog,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.tealAccent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      icon: const Icon(Icons.sync_rounded, size: 16),
      label: Text(
        t('models.syncGpu'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final createBtn = ElevatedButton.icon(
      onPressed: () => _openModelDialog(),
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      icon: const Icon(Icons.add, size: 16),
      label: Text(
        t('common.create'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    if (isNarrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          searchField,
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: statusDropdown),
              const SizedBox(width: 8),
              refreshBtn,
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: syncBtn),
              const SizedBox(width: 8),
              Expanded(child: createBtn),
            ],
          ),
        ],
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(width: 220, child: searchField),
        statusDropdown,
        refreshBtn,
        syncBtn,
        createBtn,
      ],
    );
  }

  Widget _buildContent() {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    if (_isLoading) {
      return LoadingView(
        message: tr('Memuat daftar model…', 'Loading models...'),
      );
    }
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);
    if (_models.isEmpty) {
      return EmptyView(
        message: tr(
          'Belum ada model terdaftar. Tambahkan endpoint atau unggah bobot.',
          'No models registered yet. Add your deployment endpoint.',
        ),
        icon: Icons.memory_outlined,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // Use natural-height ListView on phones so cards never overflow under
        // accessibility font scaling; multi-column grid on tablets/desktop.
        final columns = constraints.maxWidth > 1250
            ? 3
            : constraints.maxWidth > 780
            ? 2
            : 1;

        if (columns == 1) {
          return RefreshIndicator(
            onRefresh: () => _load(silent: true),
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 84),
              itemCount: _models.length,
              separatorBuilder: (_, _) => const SizedBox(height: 14),
              itemBuilder: (context, index) {
                final model = _models[index];
                return _ModelCard(
                  model: model,
                  isBusy: _checking.contains(model.id),
                  expandBody: false,
                  onDetails: () => _showDetails(model),
                  onHealthCheck: () => _healthCheck(model),
                  onTestPrediction: () => _testPrediction(model),
                  onToggle: () => _toggle(model),
                  onEdit: () => _openModelDialog(existing: model),
                  onDelete: () => _delete(model),
                );
              },
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: () => _load(silent: true),
          child: GridView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
              mainAxisExtent: 430,
            ),
            itemCount: _models.length,
            itemBuilder: (context, index) {
              final model = _models[index];
              return _ModelCard(
                model: model,
                isBusy: _checking.contains(model.id),
                expandBody: true,
                onDetails: () => _showDetails(model),
                onHealthCheck: () => _healthCheck(model),
                onTestPrediction: () => _testPrediction(model),
                onToggle: () => _toggle(model),
                onEdit: () => _openModelDialog(existing: model),
                onDelete: () => _delete(model),
              );
            },
          ),
        );
      },
    );
  }
}

class _ModelTabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModelTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 38,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.navyPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppColors.navyPrimary,
          ),
        ),
      ),
    );
  }
}

class _ModelActionBtn extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final double iconSize;
  final Color? color;
  final VoidCallback? onPressed;

  const _ModelActionBtn({
    required this.tooltip,
    required this.icon,
    this.iconSize = 18,
    this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 34,
      decoration: BoxDecoration(
        color: AppColors.canvasLight,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 34),
        icon: Icon(
          icon,
          size: iconSize,
          color: onPressed == null
              ? AppColors.borderStrong
              : (color ?? AppColors.navyPrimary),
        ),
        onPressed: onPressed,
      ),
    );
  }
}

class _ModelCard extends StatelessWidget {
  final ModelInfo model;
  final bool isBusy;
  final bool expandBody;
  final VoidCallback onDetails;
  final VoidCallback onHealthCheck;
  final VoidCallback onTestPrediction;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _ModelCard({
    required this.model,
    required this.isBusy,
    this.expandBody = true,
    required this.onDetails,
    required this.onHealthCheck,
    required this.onTestPrediction,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('dd MMM, HH:mm');

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.name,
                        style: Theme.of(context).textTheme.headlineSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${LocaleProvider.of(context, 'col.version')} ${model.version}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                StatusBadge.modelStatus(model.status),
              ],
            ),
          ),

          // Body
          (() {
            final body = Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      StatusBadge.active(model.isActive),
                      const SizedBox(width: 8),
                      if (model.accuracy != null)
                        Text(
                          '${model.accuracy!.toStringAsFixed(2)}% acc',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _kv(
                    context,
                    LocaleProvider.of(context, 'col.endpoint'),
                    model.endpointUrl ??
                        LocaleProvider.tr(
                          context,
                          id: 'Belum diatur',
                          en: 'Not set',
                        ),
                  ),
                  if (model.modelFile != null)
                    _kv(
                      context,
                      LocaleProvider.tr(
                        context,
                        id: 'Berkas model',
                        en: 'Model file',
                      ),
                      model.modelFile!,
                    ),
                  if (model.slug != null) _kv(context, 'Slug', model.slug!),
                  _kv(
                    context,
                    LocaleProvider.tr(context, id: 'Berjalan', en: 'Jobs running'),
                    '${model.currentJobsCount}',
                  ),
                  _kv(
                    context,
                    LocaleProvider.tr(context, id: 'Prediksi', en: 'Predictions'),
                    '${model.totalPredictions}',
                  ),
                  _kv(
                    context,
                    LocaleProvider.tr(context, id: 'Cek terakhir', en: 'Last check'),
                    model.lastHealthCheck != null
                        ? dateFormat.format(model.lastHealthCheck!.toLocal())
                        : LocaleProvider.tr(context, id: 'Belum pernah', en: 'Never'),
                  ),
                  if (model.healthCheckError != null &&
                      model.healthCheckError!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      color: model.isTrouble
                          ? AppTheme.warningLight
                          : AppTheme.errorLight,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            modelStatusMessage(model.healthCheckReason),
                            style: TextStyle(
                              fontSize: 11,
                              color: model.isTrouble
                                  ? AppTheme.warning
                                  : AppTheme.error,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            model.healthCheckError!,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppTheme.textMuted,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
            return expandBody ? Expanded(child: SingleChildScrollView(child: body)) : body;
          })(),

          // Actions
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (isBusy)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else ...[
                  _ModelActionBtn(
                    tooltip: LocaleProvider.of(context, 'common.details'),
                    icon: Icons.info_outline_rounded,
                    onPressed: onDetails,
                  ),
                  _ModelActionBtn(
                    tooltip: LocaleProvider.of(context, 'common.health'),
                    icon: Icons.monitor_heart_outlined,
                    onPressed: onHealthCheck,
                  ),
                  _ModelActionBtn(
                    tooltip: (model.isOnline || model.isTrouble)
                        ? LocaleProvider.tr(
                            context,
                            id: 'Jalankan uji prediksi',
                            en: 'Run test prediction',
                          )
                        : LocaleProvider.tr(
                            context,
                            id: 'Model harus online untuk diuji',
                            en: 'Model must be online to test',
                          ),
                    icon: Icons.science_outlined,
                    onPressed: (model.isOnline || model.isTrouble) && model.isActive
                        ? (model.managedModelId == null
                              ? onTestPrediction
                              : null)
                        : null,
                  ),
                ],
                _ModelActionBtn(
                  tooltip: model.isActive
                      ? LocaleProvider.of(context, 'common.disable')
                      : LocaleProvider.of(context, 'common.enable'),
                  icon: model.isActive
                      ? Icons.toggle_on
                      : Icons.toggle_off_outlined,
                  iconSize: 22,
                  color: model.isActive ? AppTheme.success : AppTheme.textMuted,
                  onPressed: model.managedModelId == null ? onToggle : null,
                ),
                _ModelActionBtn(
                  tooltip: LocaleProvider.of(context, 'common.edit'),
                  icon: Icons.edit_outlined,
                  onPressed: onEdit,
                ),
                _ModelActionBtn(
                  tooltip: LocaleProvider.of(context, 'common.delete'),
                  icon: Icons.delete_outline,
                  color: AppTheme.error,
                  onPressed: model.managedModelId == null ? onDelete : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: Theme.of(context).textTheme.labelSmall),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Create / edit dialog for a model deployment.
class _ModelFormDialog extends StatefulWidget {
  final AdminModelService service;
  final ModelInfo? existing;

  const _ModelFormDialog({required this.service, this.existing});

  @override
  State<_ModelFormDialog> createState() => _ModelFormDialogState();
}

class _ModelFormDialogState extends State<_ModelFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _name;
  late final TextEditingController _version;
  late final TextEditingController _endpoint;
  late final TextEditingController _description;

  /// Never prefilled, because the stored secret is never readable. Blank on an
  /// edit means "leave it as it is".
  late final TextEditingController _authToken;

  /// Explicit removal, which a blank field cannot express — blank already
  /// means "unchanged".
  bool _clearAuthToken = false;

  /// Checked by default when creating: a new endpoint should get the secure
  /// answer, while an existing one keeps whatever it was registered with.
  bool _verifyTls = true;

  ModelTask _task = ModelTask.frames;

  bool _isSaving = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final m = widget.existing;
    _name = TextEditingController(text: m?.name ?? '');
    _version = TextEditingController(text: m?.version ?? '');
    _endpoint = TextEditingController(text: m?.endpointUrl ?? '');
    _description = TextEditingController(text: m?.description ?? '');
    _authToken = TextEditingController();
    _verifyTls = m?.verifyTls ?? true;
    _task = m?.task ?? ModelTask.frames;
  }

  @override
  void dispose() {
    _name.dispose();
    _version.dispose();
    _endpoint.dispose();
    _description.dispose();
    _authToken.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      if (_isEdit) {
        final typed = _authToken.text.trim();

        await widget.service.update(
          id: widget.existing!.id,
          name: _name.text.trim(),
          version: widget.existing!.managedModelId == null
              ? _version.text.trim()
              : null,
          endpointUrl: widget.existing!.managedModelId == null
              ? _endpoint.text.trim()
              : null,
          description: _description.text.trim(),
          // Three meanings, and the difference matters: null leaves the
          // stored secret alone, '' clears it, and a string replaces it.
          // Sending the field unconditionally would wipe the credential every
          // time somebody fixed a typo in the description.
          authToken: widget.existing!.managedModelId != null
              ? null
              : _clearAuthToken
              ? ''
              : (typed.isEmpty ? null : typed),
          verifyTls: widget.existing!.managedModelId == null
              ? _verifyTls
              : null,
          task: _task == widget.existing!.task ? null : _task,
        );
      } else {
        await widget.service.create(
          name: _name.text.trim(),
          version: _version.text.trim(),
          endpointUrl: _endpoint.text.trim(),
          description: _description.text.trim(),
          authToken: _authToken.text.trim(),
          verifyTls: _verifyTls,
          task: _task,
        );
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String k) => LocaleProvider.of(context, k);
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _isEdit
                ? tr('Ubah model', 'Edit model')
                : tr('Tambah model', 'Add model'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_error != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.errorLight,
                      border: Border.all(color: AppTheme.error),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: AppTheme.error,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                TextFormField(
                  controller: _name,
                  decoration: InputDecoration(
                    labelText: t('col.name').toUpperCase(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? LocaleProvider.tr(
                          context,
                          id: 'Nama model wajib diisi',
                          en: 'Model name is required',
                          listen: false,
                        )
                      : null,
                ),
                const SizedBox(height: 16),
                if (widget.existing?.managedModelId == null) ...[
                  TextFormField(
                    controller: _version,
                    decoration: InputDecoration(
                      labelText: t('col.version').toUpperCase(),
                      hintText: tr('mis. v3.0', 'e.g. v3.0'),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? LocaleProvider.tr(
                            context,
                            id: 'Versi wajib diisi',
                            en: 'Version is required',
                            listen: false,
                          )
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _endpoint,
                    decoration: InputDecoration(
                      labelText: tr('URL ENDPOINT', 'ENDPOINT URL'),
                      helperText: tr(
                        'URL inferensi, mis. .../predict',
                        'Inference URL, e.g. .../predict',
                      ),
                    ),
                    validator: (v) {
                      final value = v?.trim() ?? '';
                      if (value.isEmpty) {
                        return LocaleProvider.tr(
                          context,
                          id: 'URL endpoint wajib diisi',
                          en: 'Endpoint URL is required',
                          listen: false,
                        );
                      }
                      final uri = Uri.tryParse(value);
                      if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
                        return LocaleProvider.tr(
                          context,
                          id: 'Masukkan URL lengkap termasuk http:// atau https://',
                          en: 'Enter a full URL including https://',
                          listen: false,
                        );
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _authToken,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: _isEdit && widget.existing!.hasAuthToken
                          ? tr(
                              'TOKEN RAHASIA (KOSONGKAN UNTUK TETAP)',
                              'SHARED SECRET (LEAVE BLANK TO KEEP)',
                            )
                          : tr(
                              'TOKEN RAHASIA (OPSIONAL)',
                              'SHARED SECRET (OPTIONAL)',
                            ),
                      helperText: _isEdit && widget.existing!.hasAuthToken
                          ? tr(
                              'Token sudah diatur. Isi baru untuk mengganti.',
                              'A secret is set. Type a new one to replace it.',
                            )
                          : tr(
                              'Dikirim ke worker sebagai Authorization: Bearer.',
                              'Sent to the worker as Authorization: Bearer.',
                            ),
                      helperMaxLines: 3,
                    ),
                  ),
                  if (_isEdit && widget.existing!.hasAuthToken) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () =>
                            setState(() => _clearAuthToken = !_clearAuthToken),
                        style: TextButton.styleFrom(
                          foregroundColor: _clearAuthToken
                              ? AppTheme.error
                              : AppTheme.textMuted,
                          padding: EdgeInsets.zero,
                        ),
                        child: Text(
                          _clearAuthToken
                              ? tr(
                                  'TOKEN AKAN DIHAPUS SAAT SIMPAN — BATALKAN',
                                  'SECRET WILL BE REMOVED ON SAVE — UNDO',
                                )
                              : tr('HAPUS TOKEN', 'REMOVE SECRET'),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: _verifyTls,
                    onChanged: (v) => setState(() => _verifyTls = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      tr('Verifikasi sertifikat TLS', 'Verify TLS certificate'),
                    ),
                    subtitle: Text(
                      tr(
                        'Matikan hanya untuk tunnel atau sertifikat self-signed di LAN.',
                        'Turn off only for a tunnel or a self-signed certificate.',
                      ),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),

                  const SizedBox(height: 16),
                ],
                DropdownButtonFormField<ModelTask>(
                  initialValue: _task,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: tr('JENIS DATA', 'DATA TYPE'),
                  ),
                  items: [
                    for (final task in ModelTask.values)
                      DropdownMenuItem(
                        value: task,
                        child: Text(
                          task.label(isId: LocaleProvider.isIndonesian(context)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _task = v ?? _task),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _description,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: tr(
                      'DESKRIPSI (OPSIONAL)',
                      'DESCRIPTION (OPTIONAL)',
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _isSaving
                    ? null
                    : () => Navigator.pop(context, false),
                child: Text(t('common.cancel').toUpperCase()),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _isSaving ? null : _submit,
                child: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        (_isEdit ? t('common.save') : t('common.create'))
                            .toUpperCase(),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModelDetailLine extends StatelessWidget {
  final String label;
  final String value;

  const _ModelDetailLine(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              value.trim().isEmpty ? '—' : value,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
