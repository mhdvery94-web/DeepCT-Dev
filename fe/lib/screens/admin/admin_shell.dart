import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_update_dialog.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/avatar_editor_sheet.dart';
import '../../widgets/change_password_dialog.dart';
import '../../widgets/connection_status_dot.dart';
import '../../widgets/curved_bottom_nav_bar.dart';
import '../../widgets/loading_overlay.dart';
import '../../widgets/notification_bell.dart';
import '../../widgets/privacy_policy_dialog.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/animated_app_icon.dart';
import '../landing/landing_page.dart';
import '../messages/unified_messages_screen.dart';
import '../shared/account_settings_screen.dart';
import 'access_requests_screen.dart';
import 'activity_logs_screen.dart';
import 'dashboard_home_screen.dart';
import 'disk_management_screen.dart';
import 'model_management_screen.dart';
import 'news_management_screen.dart';
import 'queue_monitor_screen.dart';
import 'user_management_screen.dart';

/// Navigation destinations available to an administrator — 100% aligned with Website.
enum AdminSection {
  dashboard('Dashboard', 'nav.dashboard', Icons.home_outlined),
  users('Manajemen Pengguna', 'nav.users', Icons.people_outline_rounded),
  accessRequests('Permintaan Akses', 'nav.accessRequests', Icons.how_to_reg_outlined),
  messages('Pesan', 'nav.messages', Icons.forum_outlined),
  news('Berita Riset', 'nav.news', Icons.article_outlined),
  models('Manajemen Model', 'nav.models', Icons.memory_outlined),
  storage('Manajemen Disk', 'nav.storage', Icons.storage_rounded),
  queue('Monitor Antrean', 'nav.queue', Icons.queue_play_next_rounded),
  account('Pengaturan Akun', 'nav.account', Icons.manage_accounts_outlined),
  activities('Log Aktivitas', 'nav.activity', Icons.history_rounded);

  const AdminSection(this.label, this.i18nKey, this.icon);

  final String label;
  final String i18nKey;
  final IconData icon;

  String localizedLabel(BuildContext context) =>
      LocaleProvider.of(context, i18nKey, fallback: label);
}

/// One step along the section list, clamped at both ends.
AdminSection nextAdminSection(AdminSection from, int step) {
  final index = AdminSection.values.indexOf(from) + step;

  if (index < 0 || index >= AdminSection.values.length) return from;

  return AdminSection.values[index];
}

/// Admin dashboard shell: deep-navy persistent sidebar on desktop, curved
/// bottom navigation bar + drawer on mobile.
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  AdminSection _section = AdminSection.dashboard;
  bool _loggingOut = false;

  static const double _mobileBreakpoint = 1000;

  int _unreadConversations = 0;

  final NotificationBellController _bellController = NotificationBellController();

  @override
  void dispose() {
    _bellController.dispose();
    super.dispose();
  }

  void _goTo(AdminSection section) {
    setState(() => _section = section);
    _bellController.triggerRefresh();
  }

  void _openLink(String link) {
    if (link.startsWith('messages')) {
      setState(() => _section = AdminSection.messages);
    } else if (link.startsWith('access-requests')) {
      setState(() => _section = AdminSection.accessRequests);
    } else if (link.startsWith('models')) {
      setState(() => _section = AdminSection.models);
    } else if (link.startsWith('storage')) {
      setState(() => _section = AdminSection.storage);
    } else if (link.startsWith('queue')) {
      setState(() => _section = AdminSection.queue);
    } else if (link.startsWith('users')) {
      setState(() => _section = AdminSection.users);
    } else if (link.startsWith('mobile-app')) {
      openAppUpdate(context);
    } else if (link.startsWith('dashboard')) {
      setState(() => _section = AdminSection.dashboard);
    }
  }

  Widget _buildBell(String slot) => NotificationBell(
    key: ValueKey('admin-bell-$slot'),
    controller: _bellController,
    onCounts: (_, messages) {
      if (mounted && messages != _unreadConversations) {
        setState(() => _unreadConversations = messages);
      }
    },
    onOpenLink: _openLink,
  );

  int get _mobileTabIndex {
    switch (_section) {
      case AdminSection.dashboard:
        return 0;
      case AdminSection.users:
        return 1;
      case AdminSection.models:
        return 2;
      case AdminSection.activities:
        return 3;
      case AdminSection.accessRequests:
      case AdminSection.messages:
      case AdminSection.news:
      case AdminSection.storage:
      case AdminSection.queue:
      case AdminSection.account:
        return -1;
    }
  }

  void _onMobileTabTap(int index) {
    switch (index) {
      case 0:
        _goTo(AdminSection.dashboard);
      case 1:
        _goTo(AdminSection.users);
      case 2:
        _goTo(AdminSection.models);
      case 3:
        _goTo(AdminSection.activities);
    }
  }

  Future<void> _openAdminQuickSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) {
        final isId = LocaleProvider.isIndonesian(sheetCtx);
        final maxH = MediaQuery.sizeOf(sheetCtx).height * 0.82;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isId ? 'Aksi Cepat Administrator' : 'Admin Quick Actions',
                    style: Theme.of(sheetCtx).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                _AdminSheetTile(
                  icon: Icons.person_add_alt_1_rounded,
                  title: LocaleProvider.of(sheetCtx, 'nav.users'),
                  subtitle: isId
                      ? 'Buat akun baru, aktif/nonaktif, atau reset sandi'
                      : 'Create accounts, toggle status, or reset password',
                  highlighted: true,
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(AdminSection.users);
                  },
                ),
                const SizedBox(height: 8),
                _AdminSheetTile(
                  icon: Icons.how_to_reg_outlined,
                  title: LocaleProvider.of(sheetCtx, 'nav.accessRequests'),
                  subtitle: isId
                      ? 'Setujui atau tinjau pendaftaran akun baru'
                      : 'Approve or review new access requests',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(AdminSection.accessRequests);
                  },
                ),
                const SizedBox(height: 8),
                _AdminSheetTile(
                  icon: Icons.forum_outlined,
                  title: LocaleProvider.of(sheetCtx, 'nav.messages'),
                  subtitle: _unreadConversations > 0
                      ? (isId
                            ? '$_unreadConversations percakapan belum dibaca'
                            : '$_unreadConversations unread conversations')
                      : (isId
                            ? 'Pesan antar akun & dukungan IT'
                            : 'Direct messages & IT support'),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(AdminSection.messages);
                  },
                ),
                const SizedBox(height: 8),
                _AdminSheetTile(
                  icon: Icons.article_outlined,
                  title: LocaleProvider.of(sheetCtx, 'nav.news'),
                  subtitle: isId ? 'Publikasi BRIN' : 'BRIN Publications',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(AdminSection.news);
                  },
                ),
                const SizedBox(height: 8),
                _AdminSheetTile(
                  icon: Icons.storage_rounded,
                  title: LocaleProvider.of(sheetCtx, 'nav.storage'),
                  subtitle: LocaleProvider.of(sheetCtx, 'disk.free'),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(AdminSection.storage);
                  },
                ),
                const SizedBox(height: 8),
                _AdminSheetTile(
                  icon: Icons.queue_play_next_rounded,
                  title: LocaleProvider.of(sheetCtx, 'nav.queue'),
                  subtitle: LocaleProvider.of(sheetCtx, 'queue.running'),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(AdminSection.queue);
                  },
                ),
                const SizedBox(height: 8),
                  _AdminSheetTile(
                    icon: Icons.manage_accounts_outlined,
                    title: LocaleProvider.of(sheetCtx, 'nav.account'),
                    subtitle: LocaleProvider.of(sheetCtx, 'common.language'),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _goTo(AdminSection.account);
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody({required bool isWide}) {
    switch (_section) {
      case AdminSection.dashboard:
        return DashboardHomeScreen(
          key: const ValueKey('admin-dashboard'),
          showMobileHeaderBar: !isWide,
          onOpenDrawer: isWide
              ? null
              : () => _scaffoldKey.currentState?.openDrawer(),
          notificationBell: isWide ? null : _buildBell('dashboard'),
          onChangePhoto: _changePhoto,
          onNavigate: _goTo,
          unreadConversations: _unreadConversations,
          onViewAllActivities: () => _goTo(AdminSection.activities),
        );
      case AdminSection.users:
        return const UserManagementScreen(key: ValueKey('admin-users'));
      case AdminSection.accessRequests:
        return const AccessRequestsScreen(key: ValueKey('admin-requests'));
      case AdminSection.messages:
        return UnifiedMessagesScreen(
          key: const ValueKey('admin-messages'),
          isAdmin: true,
          onUnreadChanged: (unread) {
            if (mounted) setState(() => _unreadConversations = unread);
          },
        );
      case AdminSection.news:
        return const NewsManagementScreen(key: ValueKey('admin-news'));
      case AdminSection.models:
        return const ModelManagementScreen(key: ValueKey('admin-models'));
      case AdminSection.storage:
        return const DiskManagementScreen(key: ValueKey('admin-storage'));
      case AdminSection.queue:
        return const QueueMonitorScreen(key: ValueKey('admin-queue'));
      case AdminSection.account:
        return AccountSettingsScreen(
          key: const ValueKey('admin-account'),
          onLogout: _confirmLogout,
        );
      case AdminSection.activities:
        return const ActivityLogsScreen(key: ValueKey('admin-logs'));
    }
  }

  Future<void> _changePhoto() async {
    final auth = context.read<AuthProvider>();
    final user = auth.user;
    if (user == null) return;

    final result = await showAvatarEditor(
      context,
      name: user.name,
      currentPath: user.avatarPath,
    );

    if (result != null && result.changed) auth.setAvatarPath(result.path);
  }

  Future<void> _changePassword() async {
    final message = await showChangePasswordDialog(context);
    if (message == null || !mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmLogout() async {
    final authProvider = context.read<AuthProvider>();
    final isId = LocaleProvider.isIndonesian(context, listen: false);

    final confirmed = await showAppAlertDialog<bool>(
      context: context,
      title: LocaleProvider.of(context, 'nav.logout', listen: false),
      content: Text(
        isId
            ? 'Apakah Anda yakin ingin mengakhiri sesi Administrator saat ini?'
            : 'Are you sure you want to end your Administrator session?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            LocaleProvider.of(context, 'common.cancel', listen: false),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.crimsonAccent,
          ),
          child: Text(
            LocaleProvider.of(context, 'nav.logout', listen: false),
          ),
        ),
      ],
    );

    if (confirmed != true) return;

    setState(() => _loggingOut = true);
    try {
      await authProvider.logout();
    } finally {
      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const LandingPage()),
          (route) => false,
        );
      }
    }
  }

  Widget _buildSidebar({required bool isDrawer}) {
    final user = context.watch<AuthProvider>().user;

    return Container(
      width: 272,
      color: AppColors.navyPrimary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 92,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: AppColors.navySurface.withValues(alpha: 0.65),
              border: Border(
                bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
            ),
            child: Row(
              children: [
                const AnimatedAppIcon(
                  size: 36,
                  showOrbitalRing: false,
                  animate: false,
                  darkBackground: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'DeepCT-AI',
                        style: AppTextStyles.urbanist(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 0.6,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: const BoxDecoration(
                          color: AppColors.crimsonAccent,
                          borderRadius: AppRadius.pillBorder,
                        ),
                        child: Text(
                          'ADMINISTRATOR',
                          style: AppTextStyles.roleBadge(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Text(
              LocaleProvider.of(context, 'nav.adminSection').toUpperCase(),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.45),
                letterSpacing: 1.1,
              ),
            ),
          ),

          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (final section in AdminSection.values)
                  _AdminNavItem(
                    section: section,
                    selected: _section == section,
                    badge: section == AdminSection.messages
                        ? _unreadConversations
                        : 0,
                    onTap: () {
                      _goTo(section);
                      if (isDrawer) Navigator.pop(context);
                    },
                  ),
              ],
            ),
          ),

          Divider(height: 1, color: Colors.white.withValues(alpha: 0.1)),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    AvatarButton(user: user, onTap: _changePhoto),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user?.name ?? 'Administrator',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            user?.email ?? '',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.65),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: LocaleProvider.of(context, 'nav.privacy'),
                      color: Colors.white70,
                      onPressed: () {
                        if (isDrawer) Navigator.pop(context);
                        showPrivacyPolicyDialog(context);
                      },
                      icon: const Icon(Icons.privacy_tip_outlined, size: 19),
                    ),
                    IconButton(
                      tooltip: LocaleProvider.of(
                        context,
                        'common.changePassword',
                      ),
                      color: Colors.white70,
                      onPressed: () {
                        if (isDrawer) Navigator.pop(context);
                        _changePassword();
                      },
                      icon: const Icon(Icons.lock_outline_rounded, size: 19),
                    ),
                    IconButton(
                      tooltip: LocaleProvider.of(context, 'nav.logout'),
                      color: const Color(0xFFFCA5A5),
                      onPressed: _loggingOut ? null : _confirmLogout,
                      icon: const Icon(Icons.logout_rounded, size: 19),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= _mobileBreakpoint;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final showMobileAppBar = !isWide && _section != AdminSection.dashboard;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;

        if (_section != AdminSection.dashboard) {
          setState(() => _section = AdminSection.dashboard);
          return;
        }

        _confirmLogout();
      },
      child: LoadingOverlay(
        visible: _loggingOut,
        title: LocaleProvider.tr(
          context,
          id: 'Mengeluarkan sesi Anda',
          en: 'Signing out',
        ),
        subtitle: LocaleProvider.tr(
          context,
          id: 'Menutup sesi dengan aman…',
          en: 'Closing session securely…',
        ),
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: AppColors.canvasLight,
          drawer: isWide
              ? null
              : Drawer(
                  backgroundColor: AppColors.navyPrimary,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.zero,
                  ),
                  child: SafeArea(child: _buildSidebar(isDrawer: true)),
                ),
          appBar: showMobileAppBar
              ? AppBar(
                  backgroundColor: AppColors.navyPrimary,
                  foregroundColor: Colors.white,
                  title: Text(_section.localizedLabel(context)),
                  actions: [
                    const Center(child: ConnectionStatusDot(darkBackground: true)),
                    const SizedBox(width: 2),
                    const Center(child: LanguageToggleChip(darkBackground: true)),
                    const SizedBox(width: 4),
                    _buildBell('appbar'),
                    const SizedBox(width: 4),
                  ],
                )
              : null,
          bottomNavigationBar: isWide
              ? null
              : CurvedBottomNavBar(
                  items: [
                    CurvedNavItem(
                      label: LocaleProvider.of(context, 'nav.home'),
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home_rounded,
                    ),
                    CurvedNavItem(
                      label: LocaleProvider.tr(
                        context,
                        id: 'Pengguna',
                        en: 'Users',
                      ),
                      icon: Icons.people_outline_rounded,
                      activeIcon: Icons.people_rounded,
                    ),
                    CurvedNavItem(
                      label: LocaleProvider.tr(
                        context,
                        id: 'Model',
                        en: 'Models',
                      ),
                      icon: Icons.memory_outlined,
                      activeIcon: Icons.memory_rounded,
                    ),
                    CurvedNavItem(
                      label: LocaleProvider.tr(
                        context,
                        id: 'Log',
                        en: 'Logs',
                      ),
                      icon: Icons.history_outlined,
                      activeIcon: Icons.history_rounded,
                    ),
                  ],
                  selectedIndex: _mobileTabIndex,
                  onItemSelected: _onMobileTabTap,
                  onCenterFabTap: _openAdminQuickSheet,
                  fabTooltip: LocaleProvider.tr(
                    context,
                    id: 'Aksi Cepat Admin',
                    en: 'Admin Quick Actions',
                  ),
                ),
          body: SelectionArea(
            child: GestureDetector(
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity.abs() < 650) return;

                final next = nextAdminSection(_section, velocity < 0 ? 1 : -1);
                if (next != _section) setState(() => _section = next);
              },
              child: SafeArea(
                top: isWide,
                bottom: false,
                child: Row(
                  children: [
                    if (isWide) _buildSidebar(isDrawer: false),
                    Expanded(
                      child: Column(
                        children: [
                          if (isWide)
                            Container(
                              height: 76,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 28,
                              ),
                              decoration: const BoxDecoration(
                                color: AppColors.surfaceCard,
                                border: Border(
                                  bottom: BorderSide(
                                    color: AppColors.borderSubtle,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          _section.localizedLabel(context),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.headlineMedium,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const ConnectionStatusDot(darkBackground: false),
                                  const SizedBox(width: 6),
                                  const LanguageToggleChip(),
                                  const SizedBox(width: 8),
                                  _buildBell('wide'),
                                ],
                              ),
                            ),
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: disableAnim
                                  ? Duration.zero
                                  : const Duration(milliseconds: 200),
                              child: _buildBody(isWide: isWide),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdminNavItem extends StatelessWidget {
  final AdminSection section;
  final bool selected;
  final VoidCallback onTap;
  final int badge;

  const _AdminNavItem({
    required this.section,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: InkWell(
        borderRadius: AppRadius.inputBorder,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? AppColors.navySurface : Colors.transparent,
            borderRadius: AppRadius.inputBorder,
            border: Border.all(
              color: selected
                  ? AppColors.crimsonAccent.withValues(alpha: 0.6)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                section.icon,
                size: 19,
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.68),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  section.localizedLabel(context),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.78),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (badge > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: const BoxDecoration(
                    color: AppColors.crimsonAccent,
                    borderRadius: AppRadius.pillBorder,
                  ),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: AppTextStyles.tabular(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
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

class _AdminSheetTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool highlighted;
  final VoidCallback onTap;

  const _AdminSheetTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: AppRadius.inputBorder,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: highlighted ? AppColors.navyPrimary : AppColors.canvasLight,
          borderRadius: AppRadius.inputBorder,
          border: Border.all(
            color: highlighted
                ? AppColors.navyPrimary
                : AppColors.borderSubtle,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: highlighted
                    ? AppColors.crimsonAccent
                    : AppColors.navySoft,
                borderRadius: AppRadius.inputBorder,
              ),
              child: Icon(
                icon,
                size: 20,
                color: highlighted ? Colors.white : AppColors.navyPrimary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: highlighted
                          ? Colors.white
                          : AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: highlighted
                          ? Colors.white.withValues(alpha: 0.78)
                          : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: highlighted ? Colors.white70 : AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
