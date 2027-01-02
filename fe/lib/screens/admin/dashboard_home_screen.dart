import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/activity_log.dart';
import '../../services/api_client.dart';
import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/animated_app_icon.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/connection_status_dot.dart';
import '../../widgets/scale_tap_button.dart';
import '../../widgets/storage_panel.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/wave_header.dart';
import 'admin_shell.dart';

/// Landing section of the Administrator console (`Menu Admin`).
class DashboardHomeScreen extends StatefulWidget {
  final VoidCallback? onViewAllActivities;
  final ValueChanged<AdminSection>? onNavigate;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onChangePhoto;
  final Widget? notificationBell;
  final bool showMobileHeaderBar;
  final int unreadConversations;

  const DashboardHomeScreen({
    super.key,
    this.onViewAllActivities,
    this.onNavigate,
    this.onOpenDrawer,
    this.onChangePhoto,
    this.notificationBell,
    this.showMobileHeaderBar = false,
    this.unreadConversations = 0,
  });

  @override
  State<DashboardHomeScreen> createState() => _DashboardHomeScreenState();
}

class _DashboardHomeScreenState extends State<DashboardHomeScreen> {
  bool _initialLoading = true;
  bool _refreshing = false;
  String? _error;

  int _totalUsers = 0;
  int _activeUsers = 0;
  int _inactiveUsers = 0;

  int _totalModels = 0;
  int _onlineModels = 0;
  int _offlineModels = 0;
  int _troubleModels = 0;

  List<ActivityLog> _recentActivities = [];
  int _todayActivityCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      if (_initialLoading) _error = null;
    });

    try {
      final res = await ApiClient.instance.get('/admin/stats');
      final data = Map<String, dynamic>.from(res['data'] as Map? ?? {});
      final rawActivities = (data['recent_activities'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ActivityLog.fromJson(Map<String, dynamic>.from(e)))
          .toList();

      if (!mounted) return;
      final totalUsers = (data['users_total'] as num?)?.toInt() ?? 0;
      final activeUsers =
          (data['users_active'] as num?)?.toInt() ?? totalUsers;
      final inactiveUsers =
          (data['users_inactive'] as num?)?.toInt() ??
          (totalUsers - activeUsers).clamp(0, totalUsers);

      final totalModels = (data['models_total'] as num?)?.toInt() ?? 0;
      final onlineModels =
          (data['models_healthy'] as num?)?.toInt() ??
          (data['models_online'] as num?)?.toInt() ??
          0;
      final troubleModels = (data['models_trouble'] as num?)?.toInt() ?? 0;
      final offlineModels =
          (data['models_offline'] as num?)?.toInt() ??
          (totalModels - onlineModels - troubleModels).clamp(0, totalModels);

      setState(() {
        _totalUsers = totalUsers;
        _activeUsers = activeUsers;
        _inactiveUsers = inactiveUsers;

        _totalModels = totalModels;
        _onlineModels = onlineModels;
        _offlineModels = offlineModels;
        _troubleModels = troubleModels;

        _recentActivities = rawActivities;
        _todayActivityCount = (data['activities_today'] as num?)?.toInt() ?? 0;

        _initialLoading = false;
        _refreshing = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (_initialLoading) _error = e.message;
        _initialLoading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_initialLoading) {
          _error = LocaleProvider.tr(
            context,
            id: 'Gagal memuat dasbor administrator. Silakan coba lagi.',
            en: 'Failed to load admin dashboard. Please try again.',
            listen: false,
          );
        }
        _initialLoading = false;
        _refreshing = false;
      });
    }
  }

  String _modelsSubtitle(bool isId) {
    final parts = <String>[
      '$_onlineModels online',
      '$_offlineModels offline',
      if (_troubleModels > 0) '$_troubleModels ${isId ? 'lambat' : 'trouble'}',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final isId = LocaleProvider.isIndonesian(context);
    final width = MediaQuery.of(context).size.width;
    final isNarrow = width < 640;

    if (_initialLoading) {
      return LoadingView(
        message: isId
            ? 'Memuat dasbor administrator…'
            : 'Loading admin dashboard…',
      );
    }

    if (_error != null) {
      return ErrorView(message: _error!, onRetry: () {
        setState(() => _initialLoading = true);
        _load();
      });
    }

    final topPadding = widget.showMobileHeaderBar
        ? MediaQuery.paddingOf(context).top
        : 0.0;

    return RefreshIndicator(
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WaveHeader(
              height: (widget.showMobileHeaderBar ? 190 : 148) + topPadding,
              padding: EdgeInsets.fromLTRB(
                isNarrow ? 16 : 28,
                (widget.showMobileHeaderBar ? 10 : 16) + topPadding,
                isNarrow ? 16 : 28,
                32,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (widget.showMobileHeaderBar)
                    Row(
                      children: [
                        if (widget.onOpenDrawer != null)
                          IconButton(
                            tooltip: 'Menu',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                            onPressed: widget.onOpenDrawer,
                            icon: const Icon(
                              Icons.menu_rounded,
                              color: Colors.white,
                            ),
                          ),
                        const SizedBox(width: 6),
                        const AnimatedAppIcon(
                          size: 26,
                          showOrbitalRing: false,
                          animate: false,
                          darkBackground: true,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'DeepCT-AI',
                            style: AppTextStyles.urbanist(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.6,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const ConnectionStatusDot(darkBackground: true),
                        const SizedBox(width: 2),
                        const LanguageToggleChip(darkBackground: true),
                        IconButton(
                          tooltip: LocaleProvider.of(context, 'common.refresh'),
                          onPressed: _load,
                          icon: const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                        ),
                        if (widget.notificationBell != null)
                          Theme(
                            data: Theme.of(context).copyWith(
                              iconTheme: const IconThemeData(
                                color: Colors.white,
                              ),
                            ),
                            child: widget.notificationBell!,
                          ),
                      ],
                    ),
                  Row(
                    children: [
                      AvatarButton(
                        user: user,
                        onTap: widget.onChangePhoto ?? () {},
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    user?.name ?? 'Administrator',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3,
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
                            const SizedBox(height: 3),
                            Text(
                              isId
                                  ? 'Ringkasan operasional klaster & pengguna hari ini'
                                  : 'Cluster & user operational overview today',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.76),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (!widget.showMobileHeaderBar) ...[
                        const ConnectionStatusDot(darkBackground: true),
                        const SizedBox(width: 2),
                        const LanguageToggleChip(darkBackground: true),
                        IconButton(
                          tooltip: LocaleProvider.of(context, 'common.refresh'),
                          onPressed: _load,
                          icon: const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            Padding(
              padding: EdgeInsets.fromLTRB(
                isNarrow ? 16 : 28,
                6,
                isNarrow ? 16 : 28,
                96,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top 2+1 Metric Cards
                  Row(
                    children: [
                      Expanded(
                        child: StaggeredEntrance(
                          index: 0,
                          child: _AdminStatCard(
                            title: isId ? 'Pengguna Aktif' : 'Active Users',
                            value: _activeUsers,
                            suffix: '/$_totalUsers',
                            icon: Icons.people_outline_rounded,
                            color: AppColors.navyPrimary,
                            subtitle: isId
                                ? '$_inactiveUsers akun nonaktif'
                                : '$_inactiveUsers inactive accounts',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: StaggeredEntrance(
                          index: 1,
                          child: _AdminStatCard(
                            title: isId ? 'Model AI' : 'AI Models',
                            value: _onlineModels,
                            suffix: '/$_totalModels',
                            icon: Icons.memory_rounded,
                            color: _onlineModels > 0
                                ? AppColors.statusSuccess
                                : AppColors.crimsonAccent,
                            subtitle: _modelsSubtitle(isId),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  StaggeredEntrance(
                    index: 2,
                    child: _AdminStatCard(
                      title: isId ? 'Aktivitas Hari Ini' : 'Activity Today',
                      value: _todayActivityCount,
                      icon: Icons.timeline_rounded,
                      color: AppColors.statusWarning,
                      subtitle: isId
                          ? 'Tercatat lintas seluruh pengguna BRIN'
                          : 'Recorded across all BRIN users',
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 3 rows x 3 columns Icon-Only Platform Management Grid
                  // (all 9 Admin menu tabs excluding Activity Logs)
                  Text(
                    isId ? 'Manajemen Platform' : 'Platform Management',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceCard,
                      borderRadius: AppRadius.cardBorder,
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: GridView(
                      key: const Key('admin-dashboard-menu-grid'),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 1.32,
                          ),
                      children: [
                        _AdminIconTile(
                          index: 0,
                          icon: Icons.home_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.dashboard'),
                          onTap: _load,
                        ),
                        _AdminIconTile(
                          index: 1,
                          icon: Icons.people_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.users'),
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.users),
                        ),
                        _AdminIconTile(
                          index: 2,
                          icon: Icons.how_to_reg_rounded,
                          tooltip: LocaleProvider.of(
                            context,
                            'nav.accessRequests',
                          ),
                          onTap: () => widget.onNavigate?.call(
                            AdminSection.accessRequests,
                          ),
                        ),
                        _AdminIconTile(
                          index: 3,
                          icon: Icons.forum_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.messages'),
                          badge: widget.unreadConversations > 0
                              ? (widget.unreadConversations > 99
                                    ? '99+'
                                    : '${widget.unreadConversations}')
                              : null,
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.messages),
                        ),
                        _AdminIconTile(
                          index: 4,
                          icon: Icons.article_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.news'),
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.news),
                        ),
                        _AdminIconTile(
                          index: 5,
                          icon: Icons.memory_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.models'),
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.models),
                        ),
                        _AdminIconTile(
                          index: 6,
                          icon: Icons.storage_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.storage'),
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.storage),
                        ),
                        _AdminIconTile(
                          index: 7,
                          icon: Icons.queue_play_next_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.queue'),
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.queue),
                        ),
                        _AdminIconTile(
                          index: 8,
                          icon: Icons.manage_accounts_rounded,
                          tooltip: LocaleProvider.of(context, 'nav.account'),
                          onTap: () =>
                              widget.onNavigate?.call(AdminSection.account),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),

                  // Server Storage Health Panel
                  const StoragePanel(),
                  const SizedBox(height: 26),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          isId ? 'Aktivitas Terbaru' : 'Recent Activity',
                          style: Theme.of(context).textTheme.titleLarge,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.onViewAllActivities != null)
                        TextButton.icon(
                          onPressed: widget.onViewAllActivities,
                          icon: const Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                          ),
                          label: Text(isId ? 'Lihat Semua' : 'View All'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  if (_recentActivities.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceCard,
                        borderRadius: AppRadius.cardBorder,
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: EmptyView(
                        message: isId
                            ? 'Belum ada aktivitas tercatat'
                            : 'No activity recorded yet',
                      ),
                    )
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.surfaceCard,
                        borderRadius: AppRadius.cardBorder,
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: ClipRRect(
                        borderRadius: AppRadius.cardBorder,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 320),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: _recentActivities.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) => _ActivityTile(
                              activity: _recentActivities[index],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdminStatCard extends StatelessWidget {
  final String title;
  final int value;
  final String suffix;
  final IconData icon;
  final Color color;
  final String? subtitle;

  const _AdminStatCard({
    required this.title,
    required this.value,
    this.suffix = '',
    required this.icon,
    required this.color,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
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
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: AppRadius.inputBorder,
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const Spacer(),
              AnimatedCountText(
                value: value,
                suffix: suffix,
                style: AppTextStyles.metric(
                  fontSize: 22,
                  color: AppColors.navyPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: Theme.of(context).textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

class _AdminIconTile extends StatelessWidget {
  final int index;
  final IconData icon;
  final String tooltip;
  final String? badge;
  final VoidCallback onTap;

  const _AdminIconTile({
    required this.index,
    required this.icon,
    required this.tooltip,
    this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const gradientColors = [AppColors.navyPrimary, AppColors.navySurface];

    return StaggeredEntrance(
      index: index,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Tooltip(
          message: tooltip,
          child: ScaleTapButton(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: double.infinity,
                  height: double.infinity,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: gradientColors,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: gradientColors.first.withValues(alpha: 0.16),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Icon(icon, color: Colors.white, size: 28),
                ),
                if (badge != null)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.crimsonAccent,
                        borderRadius: AppRadius.pillBorder,
                        border: Border.all(
                          color: AppColors.surfaceCard,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        badge!,
                        style: AppTextStyles.outfit(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityTile extends StatelessWidget {
  final ActivityLog activity;

  const _ActivityTile({required this.activity});

  IconData get _icon {
    final type = activity.activityType;
    if (type == 'login' || type == 'logout') return Icons.login_rounded;
    if (type.contains('model')) return Icons.memory_outlined;
    if (type.contains('user')) return Icons.person_outline_rounded;
    return Icons.info_outline_rounded;
  }

  Color get _color {
    final type = activity.activityType;
    if (type.contains('delete')) return AppColors.statusError;
    if (type.contains('create')) return AppColors.statusSuccess;
    if (type.contains('update') || type.contains('toggle')) {
      return AppColors.statusWarning;
    }
    return AppColors.navyPrimary;
  }

  String _timeLabel(bool isId) {
    final createdAt = activity.createdAt;
    if (createdAt == null) return isId ? 'waktu tidak diketahui' : 'unknown time';

    final diff = DateTime.now().difference(createdAt.toLocal());
    if (diff.inMinutes < 1) return isId ? 'baru saja' : 'just now';
    if (diff.inMinutes < 60) {
      return isId ? '${diff.inMinutes}m lalu' : '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return isId ? '${diff.inHours}j lalu' : '${diff.inHours}h ago';
    }
    return isId ? '${diff.inDays}h lalu' : '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final isId = LocaleProvider.isIndonesian(context);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      leading: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: AppRadius.inputBorder,
        ),
        child: Icon(_icon, color: color, size: 18),
      ),
      title: Text(
        activity.description ?? activity.typeLabel,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${isId ? 'oleh' : 'by'} ${activity.actorLabel} · ${_timeLabel(isId)}',
        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
      ),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 108),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: AppRadius.pillBorder,
          ),
          child: Text(
            activity.activityType.replaceAll('_', ' ').toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}
