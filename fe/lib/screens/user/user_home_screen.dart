import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/activity_log.dart';
import '../../models/me_stats.dart';
import '../../models/pagination.dart';
import '../../services/api_client.dart';
import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../services/me_service.dart';
import '../../services/reverb_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/animated_app_icon.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/connection_status_dot.dart';
import '../../widgets/privacy_policy_dialog.dart';
import '../../widgets/scale_tap_button.dart';
import '../../widgets/status_badge.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/wave_header.dart';
import 'user_activity_tile.dart';
import 'user_shell.dart';

/// Landing section of the researcher console (`Menu Peneliti`).
///
/// Backed by real `/api/me/stats`, `/api/me/activities`, and `/api/me/models`.
class UserHomeScreen extends StatefulWidget {
  final VoidCallback? onViewAllActivity;
  final ValueChanged<UserSection>? onNavigate;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onChangePhoto;
  final Widget? notificationBell;
  final bool showMobileHeaderBar;

  const UserHomeScreen({
    super.key,
    this.onViewAllActivity,
    this.onNavigate,
    this.onOpenDrawer,
    this.onChangePhoto,
    this.notificationBell,
    this.showMobileHeaderBar = false,
  });

  @override
  State<UserHomeScreen> createState() => _UserHomeScreenState();
}

class _UserHomeScreenState extends State<UserHomeScreen> {
  final MeService _service = MeService();

  bool _initialLoading = true;
  bool _refreshing = false;
  String? _error;

  MeStats _stats = const MeStats.empty();
  List<ActivityLog> _recent = const [];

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
      final responses = await Future.wait([
        _service.stats(),
        _service.activities(perPage: 5),
      ]);

      final stats = responses[0] as MeStats;
      final recent = responses[1] as PaginatedResult<ActivityLog>;

      if (!mounted) return;
      setState(() {
        _stats = stats;
        _recent = recent.items;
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
            id: 'Gagal memuat ringkasan peneliti. Silakan coba lagi.',
            en: 'Failed to load researcher summary. Please try again.',
            listen: false,
          );
        }
        _initialLoading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _showModelStatusSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _ModelStatusSheet(service: _service),
    );
  }

  Future<void> _showResearchGuideSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final isId = LocaleProvider.isIndonesian(sheetCtx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isId ? 'Panduan Riset & Privasi' : 'Research Guide & Privacy',
                  style: Theme.of(sheetCtx).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                _GuideStep(
                  number: '1',
                  text: isId
                      ? 'Siapkan berkas sesuai modelnya: frame .tif bernomor untuk citra CT, atau sinogram .tif. Keduanya juga bisa dikirim sebagai arsip .zip.'
                      : 'Prepare files for the model you will use: numbered .tif frames for CT images, or .tif sinograms. Either can also be sent as a .zip archive.',
                ),
                const SizedBox(height: 8),
                _GuideStep(
                  number: '2',
                  text: isId
                      ? 'Pilih model AI berstatus ONLINE di menu Prediksi Citra, lalu unggah dataset (mendukung resume otomatis).'
                      : 'Choose an ONLINE AI model in Predictions, then upload your dataset (resumable transfer supported).',
                ),
                const SizedBox(height: 8),
                _GuideStep(
                  number: '3',
                  text: isId
                      ? 'Tinjau hasil di Riwayat Sesi dengan pembanding Asli / Hasil dan unduh arsip sebelum kedaluwarsa 24 jam.'
                      : 'Inspect results in History with Original / Output comparison and download before the 24-hour expiry.',
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          showPrivacyPolicyDialog(context);
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 11,
                          ),
                        ),
                        icon: const Icon(Icons.privacy_tip_outlined, size: 16),
                        label: Text(
                          isId ? 'Privasi' : 'Privacy',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          widget.onNavigate?.call(UserSection.analysis);
                        },
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 11,
                          ),
                        ),
                        child: Text(
                          isId ? 'Mulai Prediksi' : 'Start Prediction',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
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
            ? 'Memuat dasbor peneliti…'
            : 'Loading researcher dashboard…',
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
            // Deep-navy organic WaveHeader with researcher profile + PERISET pill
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
                                    user?.name ??
                                        LocaleProvider.of(context, 'role.user'),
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
                                    LocaleProvider.of(
                                      context,
                                      'role.user',
                                    ).toUpperCase(),
                                    style: AppTextStyles.roleBadge(),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              user?.institution?.isNotEmpty == true
                                  ? user!.institution!
                                  : (user?.email ?? ''),
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.76),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (!widget.showMobileHeaderBar)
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
                  // 2 Headline Metric Cards
                  Row(
                    children: [
                      Expanded(
                        child: StaggeredEntrance(
                          index: 0,
                          child: _MetricCard(
                            label: isId ? 'Total Prediksi' : 'Total Predictions',
                            countValue: _stats.analysesTotal,
                            subtitle: isId
                                ? '${_stats.analysesCompleted} selesai · ${_stats.analysesProcessing} berjalan'
                                : '${_stats.analysesCompleted} done · ${_stats.analysesProcessing} running',
                            icon: Icons.auto_graph_rounded,
                            accentColor: AppColors.navyPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: StaggeredEntrance(
                          index: 1,
                          child: _MetricCard(
                            label: isId ? 'Model Aktif' : 'Active Models',
                            countValue: _stats.modelsOnline,
                            suffix: '/${_stats.modelsTotal}',
                            subtitle: _stats.canRunAnalysis
                                ? (isId
                                      ? 'GPU siap inferensi'
                                      : 'GPU ready for inference')
                                : (isId
                                      ? 'Model sedang offline'
                                      : 'Models offline'),
                            icon: Icons.memory_rounded,
                            accentColor: _stats.canRunAnalysis
                                ? AppColors.statusSuccess
                                : AppColors.crimsonAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // 2x3 Dark Navy Rounded Icon Tile Grid
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        LocaleProvider.of(context, 'nav.researchSection'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        isId ? '6 layanan aktif' : '6 active services',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GridView(
                    key: const Key('user-dashboard-menu-grid'),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: isNarrow ? 2 : 3,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: isNarrow ? 72 : 78,
                    ),
                    children: [
                      _NavyMenuTile(
                        index: 0,
                        icon: Icons.radar_rounded,
                        title: isId ? 'Prediksi Citra' : 'CT Prediction',
                        subtitle: isId ? 'Jalankan inferensi' : 'Run inference',
                        badgeText: _stats.canRunAnalysis
                            ? (isId ? 'SIAP' : 'READY')
                            : null,
                        onTap: () =>
                            widget.onNavigate?.call(UserSection.analysis),
                      ),
                      _NavyMenuTile(
                        index: 1,
                        icon: Icons.timeline_rounded,
                        title: LocaleProvider.of(context, 'nav.myActivity'),
                        subtitle: isId
                            ? '${_stats.activitiesToday} hari ini'
                            : '${_stats.activitiesToday} today',
                        onTap: () =>
                            widget.onNavigate?.call(UserSection.activity),
                      ),
                      _NavyMenuTile(
                        index: 2,
                        icon: Icons.folder_copy_rounded,
                        title: LocaleProvider.of(context, 'nav.history'),
                        subtitle: isId
                            ? '${_stats.analysesTotal} analisis'
                            : '${_stats.analysesTotal} jobs',
                        onTap: () =>
                            widget.onNavigate?.call(UserSection.history),
                      ),
                      _NavyMenuTile(
                        index: 3,
                        icon: Icons.memory_rounded,
                        title: isId ? 'Model AI' : 'AI Models',
                        subtitle: '${_stats.modelsOnline} online',
                        onTap: _showModelStatusSheet,
                      ),
                      _NavyMenuTile(
                        index: 4,
                        icon: Icons.forum_rounded,
                        title: LocaleProvider.of(context, 'nav.messages'),
                        subtitle: isId ? 'Antar akun & IT' : 'Direct & IT',
                        onTap: () =>
                            widget.onNavigate?.call(UserSection.messages),
                      ),
                      _NavyMenuTile(
                        index: 5,
                        icon: Icons.menu_book_rounded,
                        title: isId ? 'Panduan Riset' : 'Research Guide',
                        subtitle: isId ? 'Alur & privasi' : 'Workflow & privacy',
                        onTap: _showResearchGuideSheet,
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),

                  // Aktivitas Terakhir
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          isId ? 'Aktivitas Terakhir' : 'Recent Activity',
                          style: Theme.of(context).textTheme.titleLarge,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.onViewAllActivity != null)
                        TextButton.icon(
                          onPressed: widget.onViewAllActivity,
                          icon: const Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                          ),
                          label: Text(isId ? 'Lihat Semua' : 'View All'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  if (_recent.isEmpty)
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
                            ? 'Belum ada aktivitas yang tercatat'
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
                            itemCount: _recent.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) =>
                                UserActivityTile(activity: _recent[index]),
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

class _MetricCard extends StatelessWidget {
  final String label;
  final int countValue;
  final String suffix;
  final String subtitle;
  final IconData icon;
  final Color accentColor;

  const _MetricCard({
    required this.label,
    required this.countValue,
    this.suffix = '',
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: AppColors.navyPrimary.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.1),
                  borderRadius: AppRadius.inputBorder,
                ),
                child: Icon(icon, size: 18, color: accentColor),
              ),
              const Spacer(),
              AnimatedCountText(
                value: countValue,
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
            label,
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: Theme.of(context).textTheme.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _NavyMenuTile extends StatelessWidget {
  final int index;
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badgeText;
  final VoidCallback onTap;

  const _NavyMenuTile({
    required this.index,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.badgeText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return StaggeredEntrance(
      index: index,
      child: ScaleTapButton(
        onTap: onTap,
        borderRadius: AppRadius.inputBorder,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.navyPrimary, AppColors.navySurface],
            ),
            borderRadius: AppRadius.inputBorder,
            boxShadow: [
              BoxShadow(
                color: AppColors.navyPrimary.withValues(alpha: 0.14),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: AppTextStyles.outfit(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              height: 1.15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (badgeText != null) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: const BoxDecoration(
                              color: AppColors.crimsonAccent,
                              borderRadius: AppRadius.pillBorder,
                            ),
                            child: Text(
                              badgeText!,
                              style: AppTextStyles.outfit(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTextStyles.avenirNext(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.72),
                        height: 1.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModelStatusSheet extends StatefulWidget {
  final MeService service;

  const _ModelStatusSheet({required this.service});

  @override
  State<_ModelStatusSheet> createState() => _ModelStatusSheetState();
}

class _ModelStatusSheetState extends State<_ModelStatusSheet> {
  bool _loading = true;
  String? _error;
  List<AvailableModel> _models = const [];
  VoidCallback? _unsub;

  @override
  void initState() {
    super.initState();
    _fetch();
    _unsub = ReverbClient.instance.subscribe(
      'private-models',
      'model.status.changed',
      (_) => _fetch(silent: true),
    );
  }

  @override
  void dispose() {
    _unsub?.call();
    super.dispose();
  }

  Future<void> _fetch({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final list = await widget.service.models();
      if (!mounted) return;
      setState(() {
        _models = list;
        _loading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isId = LocaleProvider.isIndonesian(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isId
                            ? 'Status Model AI Terdaftar'
                            : 'Registered AI Model Status',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isId
                            ? 'Ketersediaan server inferensi GPU terdaftar.'
                            : 'Registered GPU inference server availability.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: LocaleProvider.of(context, 'common.refresh'),
                  onPressed: _loading ? null : () => _fetch(),
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              ErrorView(message: _error!, onRetry: _fetch)
            else if (_models.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: EmptyView(
                  message: isId
                      ? 'Belum ada model aktif terdaftar'
                      : 'No active models registered yet',
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _models.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final m = _models[i];
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.canvasLight,
                        borderRadius: AppRadius.inputBorder,
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.name,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  '${LocaleProvider.of(context, 'col.version')} ${m.version}',
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                          StatusBadge.modelStatus(m.status),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GuideStep extends StatelessWidget {
  final String number;
  final String text;

  const _GuideStep({required this.number, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.navyPrimary,
            shape: BoxShape.circle,
          ),
          child: Text(
            number,
            style: AppTextStyles.tabular(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}
