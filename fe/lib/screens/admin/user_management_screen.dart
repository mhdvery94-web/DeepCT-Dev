import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/pagination.dart';
import '../../models/user_model.dart';
import '../../services/admin_user_service.dart';
import '../../services/api_client.dart';
import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/avatar_editor_sheet.dart';
import '../../widgets/pagination_bar.dart';
import '../../widgets/status_badge.dart';
import '../../widgets/user_avatar.dart';

/// Admin screen for listing and managing platform users.
///
/// Covers all 7 backend endpoints: list (search/filter/paginate), create,
/// update, delete, toggle status and reset password.
class UserManagementScreen extends StatefulWidget {
  const UserManagementScreen({super.key});

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  final AdminUserService _service = AdminUserService();
  final TextEditingController _searchController = TextEditingController();

  List<UserModel> _users = [];
  Pagination _pagination = const Pagination.empty();

  bool _isLoading = true;
  String? _error;

  int _page = 1;
  String? _roleFilter;
  String? _statusFilter;

  /// Debounces the search field so we don't fire a request per keystroke.
  Timer? _searchDebounce;
  int _loadSeq = 0;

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
        search: _searchController.text.trim(),
        role: _roleFilter,
        status: _statusFilter,
      );

      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _users = result.items;
        _pagination = result.pagination;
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
          id: 'Gagal memuat pengguna. Silakan coba lagi.',
          en: 'Failed to load users. Please try again.',
          listen: false,
        );
        _isLoading = false;
      });
    }
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      _page = 1;
      _load();
    });
  }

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

  Future<void> _openUserDialog({UserModel? existing}) async {
    final saved = await showAppDialog<bool>(
      context: context,
      barrierDismissible: false,
      maxWidth: 480,
      builder: (_) => _UserFormDialog(service: _service, existing: existing),
    );

    if (saved == true) {
      if (existing == null) _page = 1;
      _load();
    }
  }

  Future<void> _toggleStatus(UserModel user) async {
    try {
      await _service.toggleStatus(user.id);
      if (!mounted) return;
      _showMessage(
        user.isActive
            ? LocaleProvider.tr(
                context,
                id: '${user.name} dinonaktifkan',
                en: '${user.name} has been deactivated',
                listen: false,
              )
            : LocaleProvider.tr(
                context,
                id: '${user.name} diaktifkan',
                en: '${user.name} has been activated',
                listen: false,
              ),
      );
      _load();
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    }
  }

  /// Set or clear someone else's photo.
  ///
  /// An administrator needs this to take down an inappropriate picture from an
  /// account that is not theirs — the researcher's own control only ever
  /// touches their own.
  Future<void> _changePhoto(UserModel user) async {
    final result = await showAvatarEditor(
      context,
      userId: user.id,
      name: user.name,
      currentPath: user.avatarPath,
    );

    if (result != null && result.changed) _load();
  }

  Future<void> _showUserDetails(UserModel user) async {
    String t(String k) => LocaleProvider.of(context, k, listen: false);
    final fmt = DateFormat('dd MMM yyyy HH:mm');
    await showAppAlertDialog<void>(
      context: context,
      title: user.name,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _UserDetailLine(t('col.firstName'), user.resolvedFirstName),
            _UserDetailLine(t('col.lastName'), user.resolvedLastName),
            _UserDetailLine(t('col.email'), user.email),
            _UserDetailLine(t('col.phone'), user.phone ?? '—'),
            _UserDetailLine(t('col.institution'), user.institution ?? '—'),
            _UserDetailLine(
              t('col.role'),
              user.isAdmin ? t('role.admin') : t('role.user'),
            ),
            _UserDetailLine(
              t('col.status'),
              user.isActive ? t('common.active') : t('common.inactive'),
            ),
            _UserDetailLine(
              t('col.lastLogin'),
              user.lastLoginAt != null
                  ? fmt.format(user.lastLoginAt!.toLocal())
                  : '—',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            _changePhoto(user);
          },
          child: Text(t('common.photo')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('common.close')),
        ),
      ],
    );
  }

  Future<void> _resetPassword(UserModel user) async {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final confirmed = await _confirm(
      title: tr('Reset kata sandi', 'Reset password'),
      message: tr(
        'Reset kata sandi untuk "${user.name}" ke kata sandi default?',
        'Reset the password for "${user.name}" to the platform default?',
      ),
      confirmLabel: tr('RESET', 'RESET'),
    );
    if (confirmed != true) return;

    try {
      final password = await _service.resetPassword(user.id);
      if (!mounted) return;

      await showAppAlertDialog<void>(
        context: context,
        title: tr('Kata sandi direset', 'Password reset'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Kata sandi baru untuk ${user.name}:',
                'New password for ${user.name}:',
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              color: AppTheme.background,
              child: SelectableText(
                password,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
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
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    }
  }

  Future<void> _delete(UserModel user) async {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en, listen: false);
    final confirmed = await _confirm(
      title: tr('Hapus pengguna', 'Delete user'),
      message: tr(
        'Hapus permanen "${user.name}"? Tindakan ini tidak dapat dibatalkan.',
        'Permanently delete "${user.name}"? This cannot be undone.',
      ),
      confirmLabel: tr('HAPUS', 'DELETE'),
      destructive: true,
    );
    if (confirmed != true) return;

    try {
      await _service.delete(user.id);
      if (!mounted) return;
      _showMessage(
        tr('${user.name} dihapus', '${user.name} deleted'),
      );

      // Step back a page if we just removed the only row on it.
      if (_users.length == 1 && _page > 1) _page--;
      _load();
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    }
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
    bool destructive = false,
  }) {
    return showAppAlertDialog<bool>(
      context: context,
      title: title,
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            LocaleProvider.of(context, 'common.cancel', listen: false)
                .toUpperCase(),
          ),
        ),
        ElevatedButton(
          style: destructive
              ? ElevatedButton.styleFrom(backgroundColor: AppTheme.error)
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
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
          _buildToolbar(isNarrow: isNarrow),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceCard,
                borderRadius: AppRadius.cardBorder,
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: ClipRRect(
                borderRadius: AppRadius.cardBorder,
                child: Column(
                  children: [
                    Expanded(child: _buildContent()),
                    PaginationBar(
                      pagination: _pagination,
                      onPageChanged: (p) {
                        _page = p;
                        _load();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar({required bool isNarrow}) {
    String t(String k) => LocaleProvider.of(context, k);
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    final searchField = TextField(
      controller: _searchController,
      onChanged: _onSearchChanged,
      decoration: InputDecoration(
        hintText: tr(
          'Cari nama, email, unit riset…',
          'Search name, email, institution…',
        ),
        prefixIcon: const Icon(Icons.search_rounded, size: 18),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 11,
        ),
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
    );

    final roleDropdown = _FilterDropdown(
      hint: t('common.allRoles'),
      value: _roleFilter,
      expanded: isNarrow,
      items: {
        'admin': t('role.admin'),
        'user': t('role.user'),
      },
      onChanged: (v) {
        setState(() {
          _roleFilter = v;
          _page = 1;
        });
        _load();
      },
    );

    final statusDropdown = _FilterDropdown(
      hint: tr('Semua status', 'All statuses'),
      value: _statusFilter,
      expanded: isNarrow,
      items: {
        'active': t('common.active'),
        'inactive': t('common.inactive'),
      },
      onChanged: (v) {
        setState(() {
          _statusFilter = v;
          _page = 1;
        });
        _load();
      },
    );

    final refreshBtn = OutlinedButton.icon(
      onPressed: _isLoading ? null : _load,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      icon: const Icon(Icons.refresh_rounded, size: 16),
      label: Text(
        t('common.refresh'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final addUserBtn = ElevatedButton.icon(
      onPressed: () => _openUserDialog(),
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
      label: Text(
        tr('Tambah Pengguna', 'Add User'),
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
              Expanded(child: roleDropdown),
              const SizedBox(width: 8),
              Expanded(child: statusDropdown),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: refreshBtn),
              const SizedBox(width: 8),
              Expanded(child: addUserBtn),
            ],
          ),
        ],
      );
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(width: 260, child: searchField),
        roleDropdown,
        statusDropdown,
        refreshBtn,
        addUserBtn,
      ],
    );
  }

  Widget _buildContent() {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    if (_isLoading) {
      return LoadingView(
        message: tr('Memuat daftar pengguna…', 'Loading users...'),
      );
    }
    if (_error != null) return ErrorView(message: _error!, onRetry: _load);
    if (_users.isEmpty) {
      return EmptyView(
        message: tr(
          'Tidak ada pengguna yang cocok dengan filter.',
          'No users match the current filters.',
        ),
        icon: Icons.people_outline,
      );
    }

    // The current admin cannot delete or deactivate their own account.
    final currentUserId = context.watch<AuthProvider>().user?.id;
    final dateFormat = DateFormat('dd MMM yyyy, HH:mm');

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 720) {
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(12),
              itemCount: _users.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final user = _users[index];
                final isSelf = user.id == currentUserId;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.canvasLight,
                    borderRadius: AppRadius.cardBorder,
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          UserAvatar(
                            avatarPath: user.versionedAvatarPath,
                            name: user.name,
                            size: 40,
                            bordered: false,
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      user.name,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleSmall,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (isSelf) ...[
                                    const SizedBox(width: 5),
                                    Text(
                                      '(${LocaleProvider.of(context, 'chat.you')})',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              Text(
                                user.email,
                                style: Theme.of(context).textTheme.labelSmall,
                                overflow: TextOverflow.ellipsis,
                              ),
                                if (user.phone?.trim().isNotEmpty == true)
                                  Text(
                                    user.phone!,
                                    style: Theme.of(context).textTheme.labelSmall,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (user.institution?.trim().isNotEmpty == true)
                                  Text(
                                    user.institution!,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(fontSize: 11.5),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                Text(
                                  '${LocaleProvider.of(context, 'col.lastLogin')}: '
                                  '${user.lastLoginAt != null ? dateFormat.format(user.lastLoginAt!.toLocal()) : '—'}',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(fontSize: 10.5),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: user.isActive,
                            onChanged: isSelf ? null : (_) => _toggleStatus(user),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          StatusBadge.role(user.role),
                          StatusBadge.active(user.isActive),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _CardActionIconButton(
                            tooltip: LocaleProvider.of(context, 'common.details'),
                            icon: Icons.info_outline_rounded,
                            onPressed: () => _showUserDetails(user),
                          ),
                          _CardActionIconButton(
                            tooltip: LocaleProvider.of(context, 'common.photo'),
                            icon: Icons.photo_camera_outlined,
                            onPressed: () => _changePhoto(user),
                          ),
                          _CardActionIconButton(
                            tooltip: LocaleProvider.of(context, 'common.edit'),
                            icon: Icons.edit_outlined,
                            onPressed: () => _openUserDialog(existing: user),
                          ),
                          _CardActionIconButton(
                            tooltip: LocaleProvider.of(
                              context,
                              'common.resetPassword',
                            ),
                            icon: Icons.key_rounded,
                            color: AppColors.crimsonAccent,
                            onPressed: () => _resetPassword(user),
                          ),
                          _CardActionIconButton(
                            tooltip: isSelf
                                ? tr(
                                    'Tidak dapat menghapus akun sendiri',
                                    'Cannot delete your own account',
                                  )
                                : LocaleProvider.of(context, 'common.delete'),
                            icon: Icons.delete_outline_rounded,
                            color: isSelf
                                ? AppColors.borderStrong
                                : AppColors.statusError,
                            onPressed: isSelf ? null : () => _delete(user),
                          ),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
        );
        }

        return SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(AppTheme.background),
                columns: [
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.firstName'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.lastName'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.email'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.phone'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.institution'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.role'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.status'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.lastLogin'))),
                  DataColumn(label: Text(LocaleProvider.of(context, 'col.actions'))),
                ],
                rows: _users.map((user) {
                  final isSelf = user.id == currentUserId;

                  return DataRow(
                    cells: [
                      DataCell(
                        Row(
                          children: [
                            UserAvatar(
                              avatarPath: user.versionedAvatarPath,
                              name: user.name,
                              size: 30,
                              bordered: false,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              user.resolvedFirstName,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                      DataCell(Text(user.resolvedLastName.isEmpty ? '—' : user.resolvedLastName)),
                      DataCell(Text(user.email)),
                      DataCell(Text(user.phone ?? '—')),
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 200),
                          child: Text(
                            (user.institution != null &&
                                    user.institution!.trim().isNotEmpty)
                                ? user.institution!
                                : '—',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      DataCell(StatusBadge.role(user.role)),
                      DataCell(StatusBadge.active(user.isActive)),
                      DataCell(
                        Text(
                          user.lastLoginAt != null
                              ? dateFormat.format(user.lastLoginAt!.toLocal())
                              : '—',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      DataCell(
                        Row(
                          children: [
                            IconButton(
                              tooltip: LocaleProvider.of(context, 'common.details'),
                              icon: const Icon(Icons.info_outline_rounded, size: 18),
                              onPressed: () => _showUserDetails(user),
                            ),
                            IconButton(
                              tooltip: LocaleProvider.of(context, 'common.edit'),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () => _openUserDialog(existing: user),
                            ),
                            IconButton(
                              tooltip: LocaleProvider.of(context, 'common.photo'),
                              icon: const Icon(
                                Icons.photo_camera_outlined,
                                size: 18,
                              ),
                              onPressed: () => _changePhoto(user),
                            ),
                            IconButton(
                              tooltip: isSelf
                                  ? tr(
                                      'Tidak dapat mengubah status akun sendiri',
                                      'You cannot change your own status',
                                    )
                                  : (user.isActive
                                      ? LocaleProvider.of(
                                          context,
                                          'common.disable',
                                        )
                                      : LocaleProvider.of(
                                          context,
                                          'common.enable',
                                        )),
                              icon: Icon(
                                user.isActive
                                    ? Icons.toggle_on
                                    : Icons.toggle_off_outlined,
                                size: 22,
                                color: user.isActive
                                    ? AppTheme.success
                                    : AppTheme.textMuted,
                              ),
                              onPressed: isSelf
                                  ? null
                                  : () => _toggleStatus(user),
                            ),
                            IconButton(
                              tooltip: LocaleProvider.of(
                                context,
                                'common.resetPassword',
                              ),
                              icon: const Icon(Icons.key_outlined, size: 18),
                              onPressed: () => _resetPassword(user),
                            ),
                            IconButton(
                              tooltip: isSelf
                                  ? tr(
                                      'Tidak dapat menghapus akun sendiri',
                                      'You cannot delete your own account',
                                    )
                                  : LocaleProvider.of(context, 'common.delete'),
                              icon: Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: isSelf
                                    ? AppTheme.borderDark
                                    : AppTheme.error,
                              ),
                              onPressed: isSelf ? null : () => _delete(user),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Compact, uniform icon button for mobile user cards so actions never clip.
class _CardActionIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final Color? color;
  final VoidCallback? onPressed;

  const _CardActionIconButton({
    required this.tooltip,
    required this.icon,
    this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 36,
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 38, height: 36),
        icon: Icon(
          icon,
          size: 18,
          color: color ?? AppColors.navyPrimary,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// Compact dropdown used for the role/status filters.
class _FilterDropdown extends StatelessWidget {
  final String hint;
  final String? value;
  final Map<String, String> items;
  final ValueChanged<String?> onChanged;
  final bool expanded;

  const _FilterDropdown({
    required this.hint,
    required this.value,
    required this.items,
    required this.onChanged,
    this.expanded = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.inputBorder,
        border: Border.all(color: AppColors.borderStrong),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: value,
          isExpanded: expanded,
          hint: Text(
            hint,
            style: const TextStyle(fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
          borderRadius: AppRadius.inputBorder,
          items: [
            DropdownMenuItem<String?>(value: null, child: Text(hint)),
            ...items.entries.map(
              (e) =>
                  DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
            ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// Create / edit dialog. Password is only offered on create, matching the
/// backend which does not accept password changes through update().
class _UserFormDialog extends StatefulWidget {
  final AdminUserService service;
  final UserModel? existing;

  const _UserFormDialog({required this.service, this.existing});

  @override
  State<_UserFormDialog> createState() => _UserFormDialogState();
}

class _UserFormDialogState extends State<_UserFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _phone;
  late final TextEditingController _institution;
  late final TextEditingController _email;
  late final TextEditingController _password;

  String _role = 'user';
  bool _isSaving = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final u = widget.existing;
    _firstName = TextEditingController(text: u?.resolvedFirstName ?? '');
    _lastName = TextEditingController(text: u?.resolvedLastName ?? '');
    _phone = TextEditingController(text: u?.phone ?? '');
    _institution = TextEditingController(text: u?.institution ?? '');
    _email = TextEditingController(text: u?.email ?? '');
    _password = TextEditingController();
    _role = u?.role ?? 'user';
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _phone.dispose();
    _institution.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    final firstName = _firstName.text.trim();
    final lastName = _lastName.text.trim();
    final fullName = '$firstName $lastName'.trim();
    final phone = _phone.text.trim().isEmpty ? null : _phone.text.trim();
    final institution = _institution.text.trim().isEmpty
        ? null
        : _institution.text.trim();

    try {
      if (_isEdit) {
        await widget.service.update(
          id: widget.existing!.id,
          firstName: firstName,
          lastName: lastName,
          name: fullName,
          phone: phone,
          institution: institution,
          email: _email.text.trim(),
          role: _role,
        );
        if (!mounted) return;
        Navigator.pop(context, true);
      } else {
        final result = await widget.service.create(
          firstName: firstName,
          lastName: lastName,
          name: fullName,
          phone: phone,
          institution: institution,
          email: _email.text.trim(),
          role: _role,
          password: _password.text.trim().isEmpty
              ? null
              : _password.text.trim(),
        );

        if (!mounted) return;
        Navigator.pop(context, true);

        // When the backend assigned the default password, show it once.
        final defaultPassword = result.defaultPassword;
        if (defaultPassword != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                LocaleProvider.tr(
                  context,
                  id: 'Pengguna dibuat. Kata sandi sementara: $defaultPassword',
                  en: 'User created. Default password: $defaultPassword',
                  listen: false,
                ),
              ),
              backgroundColor: AppTheme.success,
              duration: const Duration(seconds: 6),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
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
                ? tr('Ubah pengguna', 'Edit user')
                : tr('Tambah pengguna', 'Add user'),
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
                  controller: _firstName,
                  decoration: InputDecoration(
                    labelText: t('col.firstName').toUpperCase(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? LocaleProvider.tr(
                          context,
                          id: 'Nama depan wajib diisi',
                          en: 'First name is required',
                          listen: false,
                        )
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _lastName,
                  decoration: InputDecoration(
                    labelText: t('col.lastName').toUpperCase(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? LocaleProvider.tr(
                          context,
                          id: 'Nama belakang wajib diisi',
                          en: 'Last name is required',
                          listen: false,
                        )
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: tr('EMAIL INSTITUSIONAL', 'INSTITUTIONAL EMAIL'),
                  ),
                  validator: (v) {
                    final value = v?.trim() ?? '';
                    if (value.isEmpty) {
                      return LocaleProvider.tr(
                        context,
                        id: 'Email wajib diisi',
                        en: 'Email is required',
                        listen: false,
                      );
                    }
                    if (!RegExp(
                      r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                    ).hasMatch(value)) {
                      return LocaleProvider.tr(
                        context,
                        id: 'Masukkan alamat email yang valid',
                        en: 'Enter a valid email address',
                        listen: false,
                      );
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: tr('NOMOR TELEPON', 'PHONE NUMBER'),
                    hintText: '+6281234567890',
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _institution,
                  decoration: InputDecoration(
                    labelText: tr(
                      'DEPARTEMEN / INSTITUSI',
                      'DEPARTMENT / INSTITUTION',
                    ),
                    hintText: 'Pusat Riset Teknologi Deteksi Radiasi — BRIN',
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _role,
                  decoration: InputDecoration(
                    labelText: t('col.role').toUpperCase(),
                  ),
                  borderRadius: BorderRadius.zero,
                  items: [
                    DropdownMenuItem(value: 'user', child: Text(t('role.user'))),
                    DropdownMenuItem(
                      value: 'admin',
                      child: Text(t('role.admin')),
                    ),
                  ],
                  onChanged: (v) => setState(() => _role = v ?? 'user'),
                ),
                if (!_isEdit) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _password,
                    decoration: InputDecoration(
                      labelText: tr(
                        'KATA SANDI (OPSIONAL)',
                        'PASSWORD (OPTIONAL)',
                      ),
                      helperText: tr(
                        'Kosongkan untuk memakai kata sandi bawaan',
                        'Leave blank to use default password',
                      ),
                    ),
                    obscureText: true,
                    validator: (v) {
                      final value = v?.trim() ?? '';
                      if (value.isNotEmpty && value.length < 8) {
                        return LocaleProvider.tr(
                          context,
                          id: 'Kata sandi minimal 8 karakter',
                          en: 'Password must be at least 8 characters',
                          listen: false,
                        );
                      }
                      return null;
                    },
                  ),
                ],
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

class _UserDetailLine extends StatelessWidget {
  final String label;
  final String value;

  const _UserDetailLine(this.label, this.value);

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
