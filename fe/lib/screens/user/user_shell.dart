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
import 'prediction_history_screen.dart';
import 'upload_screen.dart';
import 'user_activity_screen.dart';
import 'user_home_screen.dart';

/// Navigation destinations available to a researcher.
enum UserSection {
  dashboard('Dashboard', 'nav.dashboard', Icons.home_outlined),
  analysis('Prediksi', 'nav.predictions', Icons.radar_rounded),
  history('Riwayat Sesi', 'nav.history', Icons.folder_copy_outlined),
  activity('Aktivitas Saya', 'nav.myActivity', Icons.timeline_rounded),
  messages('Pesan', 'nav.messages', Icons.forum_outlined),
  account('Pengaturan Akun', 'nav.account', Icons.manage_accounts_outlined);

  const UserSection(this.label, this.i18nKey, this.icon);

  final String label;
  final String i18nKey;
  final IconData icon;

  String localizedLabel(BuildContext context) =>
      LocaleProvider.of(context, i18nKey, fallback: label);
}

/// One step along the section list, clamped at both ends.
UserSection nextSection(UserSection from, int step) {
  final index = UserSection.values.indexOf(from) + step;

  if (index < 0 || index >= UserSection.values.length) return from;

  return UserSection.values[index];
}

/// Researcher console shell: deep-navy persistent sidebar on desktop, curved
/// bottom navigation bar + drawer on mobile.
class UserShell extends StatefulWidget {
  const UserShell({super.key});

  @override
  State<UserShell> createState() => _UserShellState();
}

class _UserShellState extends State<UserShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  UserSection _section = UserSection.dashboard;
  bool _loggingOut = false;

  static const double _mobileBreakpoint = 1000;

  int _unreadMessages = 0;

  final NotificationBellController _bellController = NotificationBellController();

  @override
  void dispose() {
    _bellController.dispose();
    super.dispose();
  }

  void _goTo(UserSection section) {
    if (_section == section) return;
    setState(() => _section = section);
    _bellController.triggerRefresh();
  }

  void _openLink(String link) {
    if (link.startsWith('messages')) {
      setState(() => _section = UserSection.messages);
    } else if (link.startsWith('predictions')) {
      setState(() => _section = UserSection.history);
    } else if (link.startsWith('mobile-app')) {
      openAppUpdate(context);
    } else if (link.startsWith('dashboard') || link.startsWith('models')) {
      setState(() => _section = UserSection.dashboard);
    }
  }

  Widget _buildBell(String slot) => NotificationBell(
    key: ValueKey('user-bell-$slot'),
    controller: _bellController,
    onCounts: (_, messages) {
      if (mounted && messages != _unreadMessages) {
        setState(() => _unreadMessages = messages);
      }
    },
    onOpenLink: _openLink,
  );

  int get _mobileTabIndex {
    switch (_section) {
      case UserSection.dashboard:
        return 0;
      case UserSection.history:
        return 1;
      case UserSection.activity:
        return 2;
      case UserSection.messages:
        return 3;
      case UserSection.analysis:
      case UserSection.account:
        return -1;
    }
  }

  void _onMobileTabTap(int index) {
    switch (index) {
      case 0:
        _goTo(UserSection.dashboard);
      case 1:
        _goTo(UserSection.history);
      case 2:
        _goTo(UserSection.activity);
      case 3:
        _goTo(UserSection.messages);
    }
  }

  Future<void> _openQuickActionSheet() async {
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
                  isId ? 'Aksi Cepat Periset' : 'Researcher Quick Actions',
                  style: Theme.of(sheetCtx).textTheme.headlineSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  isId
                      ? 'Pilih tindakan untuk memulai analisis atau kelola akun Anda.'
                      : 'Choose an action to start analysis or manage your account.',
                  style: Theme.of(sheetCtx).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                _SheetActionTile(
                  icon: Icons.radar_rounded,
                  title: isId ? 'Prediksi Citra Baru' : 'New CT Prediction',
                  subtitle: isId
                      ? 'Unggah citra CT atau sinogram (.tif / .zip)'
                      : 'Upload CT images or sinograms (.tif / .zip)',
                  highlighted: true,
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(UserSection.analysis);
                  },
                ),
                const SizedBox(height: 10),
                _SheetActionTile(
                  icon: Icons.folder_copy_outlined,
                  title: isId
                      ? 'Riwayat & Hasil Prediksi'
                      : 'Prediction History & Results',
                  subtitle: isId
                      ? 'Pantau antrean, bandingkan hasil, dan unduh ZIP'
                      : 'Track queue, compare outputs, and download ZIP',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _goTo(UserSection.history);
                  },
                ),
                const SizedBox(height: 10),
                _SheetActionTile(
                  icon: Icons.lock_outline_rounded,
                  title: LocaleProvider.of(sheetCtx, 'common.changePassword'),
                  subtitle: isId
                      ? 'Perbarui keamanan akun Anda'
                      : 'Update your account password',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _changePassword();
                  },
                ),
                const SizedBox(height: 10),
                _SheetActionTile(
                  icon: Icons.privacy_tip_outlined,
                  title: LocaleProvider.of(sheetCtx, 'nav.privacy'),
                  subtitle: isId
                      ? 'Tata kelola data citra riset BRIN'
                      : 'BRIN research imaging data governance',
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      showPrivacyPolicyDialog(context);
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
      case UserSection.dashboard:
        return UserHomeScreen(
          key: const ValueKey('user-dashboard'),
          showMobileHeaderBar: !isWide,
          onOpenDrawer: isWide
              ? null
              : () => _scaffoldKey.currentState?.openDrawer(),
          notificationBell: isWide ? null : _buildBell('dashboard'),
          onChangePhoto: _changePhoto,
          onNavigate: _goTo,
          onViewAllActivity: () => _goTo(UserSection.activity),
        );
      case UserSection.activity:
        return const UserActivityScreen(key: ValueKey('user-activity'));
      case UserSection.analysis:
        return UploadScreen(
          key: const ValueKey('user-analysis'),
          onQueued: (_) => setState(() => _section = UserSection.history),
        );
      case UserSection.history:
        return const PredictionHistoryScreen(key: ValueKey('user-history'));
      case UserSection.messages:
        return UnifiedMessagesScreen(
          key: const ValueKey('user-messages'),
          isAdmin: false,
          onUnreadChanged: (unread) {
            if (mounted) setState(() => _unreadMessages = unread);
          },
        );
      case UserSection.account:
        return AccountSettingsScreen(
          key: const ValueKey('user-account'),
          onLogout: _confirmLogout,
        );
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
            ? 'Apakah Anda yakin ingin mengakhiri sesi aplikasi saat ini?'
            : 'Are you sure you want to end your current session?',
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
                          LocaleProvider.of(context, 'role.user').toUpperCase(),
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
              LocaleProvider.of(context, 'nav.researchSection').toUpperCase(),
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
                for (final section in UserSection.values)
                  _NavItem(
                    section: section,
                    selected: _section == section,
                    badge: section == UserSection.messages ? _unreadMessages : 0,
                    onTap: () {
                      setState(() => _section = section);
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
                            user?.name ??
                                LocaleProvider.of(context, 'role.user'),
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
    final showMobileAppBar = !isWide && _section != UserSection.dashboard;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;

        if (_section != UserSection.dashboard) {
          setState(() => _section = UserSection.dashboard);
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
                        id: 'Riwayat',
                        en: 'History',
                      ),
                      icon: Icons.folder_copy_outlined,
                      activeIcon: Icons.folder_copy_rounded,
                    ),
                    CurvedNavItem(
                      label: LocaleProvider.tr(
                        context,
                        id: 'Aktivitas',
                        en: 'Activity',
                      ),
                      icon: Icons.timeline_outlined,
                      activeIcon: Icons.timeline_rounded,
                    ),
                    CurvedNavItem(
                      label: LocaleProvider.of(context, 'nav.messages'),
                      icon: Icons.forum_outlined,
                      activeIcon: Icons.forum_rounded,
                      badge: _unreadMessages,
                    ),
                  ],
                  selectedIndex: _mobileTabIndex,
                  onItemSelected: _onMobileTabTap,
                  onCenterFabTap: _openQuickActionSheet,
                  fabTooltip: LocaleProvider.tr(
                    context,
                    id: 'Prediksi Citra Baru',
                    en: 'New CT Prediction',
                  ),
                ),
          body: SelectionArea(
            child: GestureDetector(
              onHorizontalDragEnd: (details) {
                if (_section == UserSection.analysis) return;
                final velocity = details.primaryVelocity ?? 0;
                if (velocity.abs() < 650) return;

                final next = nextSection(_section, velocity < 0 ? 1 : -1);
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
                              width: double.infinity,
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

class _NavItem extends StatelessWidget {
  final UserSection section;
  final bool selected;
  final VoidCallback onTap;
  final int badge;

  const _NavItem({
    required this.section,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: InkWell(
        borderRadius: AppRadius.inputBorder,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.navySurface
                : Colors.transparent,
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

class _SheetActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool highlighted;
  final VoidCallback onTap;

  const _SheetActionTile({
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
        padding: const EdgeInsets.all(14),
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
              padding: const EdgeInsets.all(10),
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
            const SizedBox(width: 14),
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
                  const SizedBox(height: 2),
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
