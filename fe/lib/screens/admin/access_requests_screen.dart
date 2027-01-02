import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../models/access_request.dart';
import '../../models/pagination.dart';
import '../../services/access_request_service.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/pagination_bar.dart';

/// The "Join Research" queue: who has asked for an account, and what came of it.
///
/// Approving here creates the account outright and returns its one-time
/// password. That password is shown once and stored nowhere readable, so the
/// dialog makes it copyable rather than expecting the admin to retype it.
class AccessRequestsScreen extends StatefulWidget {
  const AccessRequestsScreen({super.key});

  @override
  State<AccessRequestsScreen> createState() => _AccessRequestsScreenState();
}

class _AccessRequestsScreenState extends State<AccessRequestsScreen> {
  final AccessRequestService _service = AccessRequestService();
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  List<AccessRequest> _items = const [];
  Pagination _pagination = const Pagination.empty();
  int _pendingCount = 0;

  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String? _statusFilter;
  int _loadSeq = 0;
  final Set<int> _busyIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await _service.list(
        page: _page,
        status: _statusFilter,
        search: _searchController.text.trim(),
      );

      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = result.page.items;
        _pagination = result.page.pagination;
        _pendingCount = result.pendingCount;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = LocaleProvider.tr(
          context,
          id: 'Gagal memuat permintaan akses. Silakan coba lagi.',
          en: 'Failed to load access requests. Please try again.',
          listen: false,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _approve(AccessRequest request) async {
    if (_busyIds.contains(request.id)) return;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final note = await _askForNote(
      title: tr('Setujui ${request.fullName}', 'Approve ${request.fullName}'),
      body: tr(
        'Akun untuk ${request.email} akan langsung dibuat beserta kata sandi sementara.',
        'This creates an account for ${request.email} straight away and returns its one-time password.',
      ),
      confirmLabel: tr('SETUJUI & BUAT AKUN', 'APPROVE & CREATE ACCOUNT'),
    );

    if (note == null || !mounted) return;
    setState(() => _busyIds.add(request.id));

    try {
      final account = await _service.approve(request.id, note: note);
      if (!mounted) return;
      await _showCredentials(account);
      await _load();
    } on ApiException catch (e) {
      _toast(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(request.id));
    }
  }

  Future<void> _reject(AccessRequest request) async {
    if (_busyIds.contains(request.id)) return;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final note = await _askForNote(
      title: tr('Tolak ${request.fullName}', 'Reject ${request.fullName}'),
      body: tr(
        'Tidak ada akun yang dibuat. Alasan akan disimpan pada catatan.',
        'No account is created. The reason is kept on the record.',
      ),
      confirmLabel: tr('TOLAK', 'REJECT'),
      destructive: true,
    );

    if (note == null || !mounted) return;
    setState(() => _busyIds.add(request.id));

    try {
      await _service.reject(request.id, note: note);
      if (!mounted) return;
      await _load();
    } on ApiException catch (e) {
      _toast(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(request.id));
    }
  }

  Future<void> _delete(AccessRequest request) async {
    if (_busyIds.contains(request.id)) return;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final confirmed = await showAppAlertDialog<bool>(
      context: context,
      title: tr('Hapus permintaan', 'Delete request'),
      content: Text(
        tr(
          'Hapus data permintaan untuk ${request.email}? Akun yang sudah dibuat tidak ikut terhapus.',
          'Remove the record for ${request.email}? Any account already created from it is left alone.',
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

    if (confirmed != true || !mounted) return;
    setState(() => _busyIds.add(request.id));

    try {
      await _service.delete(request.id);
      if (!mounted) return;
      await _load();
    } on ApiException catch (e) {
      _toast(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(request.id));
    }
  }

  Future<String?> _askForNote({
    required String title,
    required String body,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    var noteText = '';

    final result = await showAppAlertDialog<String>(
      context: context,
      title: title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(body, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          TextField(
            maxLines: 2,
            onChanged: (v) => noteText = v,
            decoration: InputDecoration(
              labelText: tr('Catatan (opsional)', 'Note (optional)'),
              hintText: tr('Disimpan pada riwayat', 'Kept on the record'),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('BATAL', 'CANCEL')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, noteText),
          style: destructive
              ? ElevatedButton.styleFrom(backgroundColor: AppTheme.error)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    );

    return result;
  }

  Future<void> _showCredentials(ApprovedAccount account) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    return showAppAlertDialog<void>(
      context: context,
      title: tr('Akun dibuat', 'Account created'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'Berikan kredensial ini kepada ${account.name}. Kata sandi sementara hanya ditampilkan sekali.',
              'Pass these to ${account.name}. The password is not stored in readable form and cannot be shown again.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          const SizedBox(height: 8),
          _CredentialRow(label: 'Email', value: account.email),
          const SizedBox(height: 8),
          _CredentialRow(
            label: tr('Kata Sandi', 'Password'),
            value: account.defaultPassword,
          ),
        ],
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('SELESAI', 'DONE')),
        ),
      ],
    );
  }

  Future<void> _showDetails(AccessRequest request) async {
    String t(String k) => LocaleProvider.of(context, k, listen: false);
    final fmt = DateFormat('dd MMM yyyy HH:mm');
    await showAppAlertDialog<void>(
      context: context,
      title: request.fullName,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ReqDetailRow(t('col.firstName'), request.firstName),
            _ReqDetailRow(t('col.lastName'), request.lastName),
            _ReqDetailRow(t('col.email'), request.email),
            _ReqDetailRow(t('col.phone'), request.phone ?? '—'),
            _ReqDetailRow(t('col.institution'), request.institution),
            _ReqDetailRow(t('col.reason'), request.reason ?? '—'),
            _ReqDetailRow(t('col.status'), request.status.toUpperCase()),
            _ReqDetailRow(
              t('col.createdAt'),
              request.createdAt != null
                  ? fmt.format(request.createdAt!.toLocal())
                  : '—',
            ),
            if (request.reviewerName != null)
              _ReqDetailRow(
                LocaleProvider.tr(
                  context,
                  id: 'Peninjau',
                  en: 'Reviewer',
                  listen: false,
                ),
                request.reviewerName!,
              ),
            if (request.reviewNote != null && request.reviewNote!.isNotEmpty)
              _ReqDetailRow(t('col.reviewNote'), request.reviewNote!),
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

  void _toast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.error : AppTheme.success,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width < 600;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Padding(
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
                      LocaleProvider.of(context, 'nav.accessRequests'),
                      style: Theme.of(context).textTheme.titleLarge,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      _pendingCount == 0
                          ? tr(
                              'Tidak ada yang menunggu tinjauan',
                              'Nothing awaiting review',
                            )
                          : tr(
                              '$_pendingCount menunggu tinjauan',
                              '$_pendingCount awaiting review',
                            ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: LocaleProvider.of(context, 'common.refresh'),
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _searchController,
            onChanged: (_) {
              _searchDebounce?.cancel();
              _searchDebounce = Timer(const Duration(milliseconds: 350), () {
                _page = 1;
                _load();
              });
            },
            decoration: InputDecoration(
              hintText: LocaleProvider.of(context, 'common.searchPlaceholder'),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              isDense: true,
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () {
                        _searchController.clear();
                        _page = 1;
                        _load();
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in [
                (null, LocaleProvider.of(context, 'common.all')),
                ('pending', LocaleProvider.of(context, 'common.pending')),
                ('approved', LocaleProvider.of(context, 'common.approved')),
                ('rejected', LocaleProvider.of(context, 'common.rejected')),
              ])
                _FilterChip(
                  label: option.$2,
                  selected: _statusFilter == option.$1,
                  onTap: () {
                    setState(() {
                      _statusFilter = option.$1;
                      _page = 1;
                    });
                    _load();
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),

          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return LoadingView(
        message: LocaleProvider.tr(
          context,
          id: 'Memuat permintaan akses…',
          en: 'Loading requests...',
        ),
      );
    }

    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }

    if (_items.isEmpty) {
      return EmptyView(
        message: LocaleProvider.tr(
          context,
          id: 'Belum ada permintaan akses',
          en: 'No access requests',
        ),
        icon: Icons.how_to_reg_outlined,
      );
    }

    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) => _RequestCard(
                request: _items[index],
                onDetails: () => _showDetails(_items[index]),
                onApprove: () => _approve(_items[index]),
                onReject: () => _reject(_items[index]),
                onDelete: () => _delete(_items[index]),
              ),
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

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: AppRadius.pillBorder,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : AppTheme.surface,
          borderRadius: AppRadius.pillBorder,
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppTheme.textMuted,
          ),
        ),
      ),
    );
  }
}

class _CredentialRow extends StatelessWidget {
  final String label;
  final String value;

  const _CredentialRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 78,
          child: Text(label, style: Theme.of(context).textTheme.labelMedium),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        IconButton(
          tooltip: LocaleProvider.tr(context, id: 'Salin', en: 'Copy'),
          visualDensity: VisualDensity.compact,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: value));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  LocaleProvider.tr(
                    context,
                    id: '$label disalin',
                    en: '$label copied',
                    listen: false,
                  ),
                ),
              ),
            );
          },
          icon: const Icon(Icons.copy, size: 15),
        ),
      ],
    );
  }
}

class _RequestCard extends StatelessWidget {
  final AccessRequest request;
  final VoidCallback onDetails;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onDelete;

  const _RequestCard({
    required this.request,
    required this.onDetails,
    required this.onApprove,
    required this.onReject,
    required this.onDelete,
  });

  (Color, String) _statusStyle(BuildContext context) {
    if (request.isApproved) {
      return (
        AppTheme.success,
        LocaleProvider.of(context, 'common.approved').toUpperCase(),
      );
    }
    if (request.isRejected) {
      return (
        AppTheme.error,
        LocaleProvider.of(context, 'common.rejected').toUpperCase(),
      );
    }
    return (
      AppTheme.warning,
      LocaleProvider.of(context, 'common.pending').toUpperCase(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (color, label) = _statusStyle(context);

    return Container(
      padding: const EdgeInsets.all(14),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      request.fullName,
                      style: Theme.of(context).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      request.email,
                      style: Theme.of(context).textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (request.phone != null && request.phone!.trim().isNotEmpty)
                      Text(
                        request.phone!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppTheme.textMuted,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                color: color.withValues(alpha: 0.1),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            request.institution,
            style: Theme.of(context).textTheme.bodySmall,
          ),

          if (request.reason != null && request.reason!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              color: AppTheme.background,
              child: Text(
                request.reason!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],

          if (request.reviewNote != null && request.reviewNote!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${LocaleProvider.of(context, 'col.reviewNote')}: ${request.reviewNote}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],

          if (request.createdEmail != null) ...[
            const SizedBox(height: 8),
            Text(
              '${LocaleProvider.tr(context, id: 'Akun dibuat', en: 'Account created')}: ${request.createdEmail}',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppTheme.success),
            ),
          ],

          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: onDetails,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.info_outline_rounded, size: 15),
                label: Text(
                  LocaleProvider.of(context, 'common.details'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (request.isPending) ...[
                ElevatedButton.icon(
                  onPressed: onApprove,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.check, size: 15),
                  label: Text(
                    LocaleProvider.of(context, 'common.approve'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onReject,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.close, size: 15),
                  label: Text(
                    LocaleProvider.of(context, 'common.reject'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              TextButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 15),
                label: Text(
                  LocaleProvider.of(context, 'common.delete'),
                  style: const TextStyle(fontSize: 12),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.error,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReqDetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _ReqDetailRow(this.label, this.value);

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
