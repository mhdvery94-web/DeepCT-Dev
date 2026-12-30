import 'package:flutter/material.dart';

import '../../services/access_request_service.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/animated_app_icon.dart';
import '../../widgets/connection_status_dot.dart';
import '../../widgets/news_section.dart';
import '../../widgets/privacy_policy_dialog.dart';
import '../../widgets/scale_tap_button.dart';
import '../auth/login_page.dart';
import '../messages/public_message_sheet.dart';

class LandingPage extends StatefulWidget {
  const LandingPage({super.key});

  /// Identifies the fixed header so tests can assert it clears the status bar.
  static const Key headerKey = Key('landing-header');

  @override
  State<LandingPage> createState() => _LandingPageState();
}

class _LandingPageState extends State<LandingPage> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  static const List<({String id, String key, IconData icon})> _tabs = [
    (id: 'home', key: 'nav.home', icon: Icons.home_rounded),
    (id: 'about', key: 'nav.about', icon: Icons.layers_outlined),
    (id: 'research', key: 'nav.research', icon: Icons.science_outlined),
    (id: 'join', key: 'nav.join', icon: Icons.person_add_alt_1_outlined),
  ];

  String _activeSection = 'home';

  // --------------------------------------------------- "Join Research" form
  final AccessRequestService _accessRequests = AccessRequestService();
  final GlobalKey<FormState> _joinFormKey = GlobalKey<FormState>();
  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _institutionController = TextEditingController();
  final TextEditingController _reasonController = TextEditingController();

  bool _submitting = false;
  bool _submitted = false;
  String? _joinError;

  static const double _desktopBreakpoint = 1000;
  static const double _mobileBreakpoint = 600;

  bool _isDesktop(BuildContext context) =>
      MediaQuery.of(context).size.width >= _desktopBreakpoint;

  bool _isMobile(BuildContext context) =>
      MediaQuery.of(context).size.width < _mobileBreakpoint;

  EdgeInsets _sectionPadding(BuildContext context) => EdgeInsets.symmetric(
    horizontal: _isMobile(context) ? 20 : 40,
    vertical: _isMobile(context) ? 24 : 44,
  );

  @override
  void dispose() {
    _scrollController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _institutionController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  void _selectSection(String section) {
    if (_activeSection == section) return;
    setState(() => _activeSection = section);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _openLogin() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.canvasLight,
      drawer: _buildNavDrawer(context),
      body: SelectionArea(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // Clean minimalist header (Left Hamburger -> Sidebar, Right BRIN + DeepCT-AI)
              _buildHeader(context),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  _isMobile(context) ? 16 : 40,
                  8,
                  _isMobile(context) ? 16 : 40,
                  0,
                ),
                child: Align(
                  key: const Key('landing-language-control'),
                  alignment: Alignment.centerRight,
                  child: const LanguageToggleChip(),
                ),
              ),

              // Active section scrolls independently while footer stays pinned evenly at bottom
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      controller: _scrollController,
                      physics: const ClampingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: AnimatedSwitcher(
                          duration: disableAnim
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: KeyedSubtree(
                            key: ValueKey(_activeSection),
                            child: _buildActiveSection(context),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),

              // Identical sticky bottom footer across Home, About, Research, and Join
              if (!keyboardOpen) _buildFooter(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveSection(BuildContext context) {
    switch (_activeSection) {
      case 'about':
        return _buildAboutSection(context);
      case 'research':
        return _buildResearchSection(context);
      case 'join':
        return _buildJoinSection(context);
      case 'home':
      default:
        return _buildHeroSection(context);
    }
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      key: LandingPage.headerKey,
      height: 62,
      decoration: BoxDecoration(
        color: AppColors.navyPrimary,
        boxShadow: [
          BoxShadow(
            color: AppColors.navyPrimary.withValues(alpha: 0.18),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: EdgeInsets.symmetric(horizontal: _isMobile(context) ? 12 : 24),
      child: Row(
        children: [
          // Left hamburger button -> opens left sidebar Drawer
          IconButton(
            key: const Key('landing-hamburger'),
            tooltip: 'Menu',
            color: Colors.white,
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            icon: const Icon(Icons.menu, size: 24),
          ),
          const SizedBox(width: 4),
          const ConnectionStatusDot(darkBackground: true),
          const SizedBox(width: 6),
          // Right brand block: BRIN logo + DeepCT-AI (scales cleanly on 360px)
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: _buildHeaderBrandRight(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrinBadge({double size = 28}) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.14),
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
      ),
      child: Image.asset(
        'assets/branding/brin_logo.png',
        fit: BoxFit.contain,
        semanticLabel: 'Logo BRIN',
      ),
    );
  }

  Widget _buildHeaderBrandRight(
    BuildContext context, {
    bool showBrinLogo = true,
  }) {
    return Row(
      key: const Key('landing-brand-right'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showBrinLogo) ...[
          _buildBrinBadge(size: 28),
          const SizedBox(width: 9),
        ],
        Text(
          'DeepCT-AI',
          style: AppTextStyles.urbanist(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  /// Left slide-in navigation sidebar for switching Home / About / Research / Join & Login.
  Widget _buildNavDrawer(BuildContext context) {
    return Drawer(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      backgroundColor: AppColors.surfaceCard,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 98,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.navyPrimary, AppColors.navySurface],
                ),
              ),
              child: Row(
                children: [
                  _buildBrinBadge(size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'DeepCT-AI',
                          style: AppTextStyles.urbanist(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'BRIN DeepCT-AI Platform',
                          style: AppTextStyles.avenirNext(
                            fontSize: 11.5,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            for (final tab in _tabs)
              _buildDrawerItem(
                context,
                tab.id,
                LocaleProvider.of(context, tab.key).toUpperCase(),
                tab.icon,
              ),

            const Spacer(),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _openLogin();
                  },
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: Text(
                    LocaleProvider.of(context, 'nav.login').toUpperCase(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerItem(
    BuildContext context,
    String section,
    String label,
    IconData icon,
  ) {
    final isActive = _activeSection == section;

    return InkWell(
      key: Key('landing-drawer-$section'),
      onTap: () {
        Navigator.pop(context);
        _selectSection(section);
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isActive ? AppColors.navySoft : Colors.transparent,
          borderRadius: AppRadius.inputBorder,
        ),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 18,
              decoration: BoxDecoration(
                color: isActive ? AppColors.crimsonAccent : Colors.transparent,
                borderRadius: AppRadius.pillBorder,
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              icon,
              size: 18,
              color: isActive ? AppColors.navyPrimary : AppColors.textMuted,
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: AppTextStyles.outfit(
                fontSize: 14,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive ? AppColors.navyPrimary : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ HOME TAB
  Widget _buildHeroSection(BuildContext context) {
    final isDesktop = _isDesktop(context);

    return Container(
      color: AppTheme.surface,
      padding: EdgeInsets.symmetric(
        horizontal: _isMobile(context) ? 20 : 40,
        vertical: isDesktop ? 48 : 24,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: isDesktop ? 520 : 0),
        child: isDesktop
            ? Row(
                children: [
                  Expanded(flex: 6, child: _buildHeroText(context)),
                  const SizedBox(width: 44),
                  Expanded(flex: 6, child: _buildHeroVisual(context)),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeroText(context),
                  const SizedBox(height: 26),
                  _buildHeroVisual(context),
                ],
              ),
      ),
    );
  }

  Widget _buildHeroText(BuildContext context) {
    final isMobile = _isMobile(context);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Official BRIN institutional emblem row on main page
        Container(
          key: const Key('landing-brin-banner'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: AppColors.canvasLight,
            borderRadius: AppRadius.pillBorder,
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/branding/brin_logo.png',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
                semanticLabel: 'Logo BRIN',
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  LocaleProvider.tr(
                    context,
                    id: 'BRIN · PLATFORM PREDIKSI CITRA RISET',
                    en: 'BRIN · RESEARCH CT PREDICTION PLATFORM',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.crimsonAccent,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          LocaleProvider.isIndonesian(context)
              ? 'Platform Riset Deep Learning CT BRIN'
              : 'Advancing Indonesian CT Research with Deep Learning',
          style: isMobile
              ? Theme.of(context).textTheme.displayMedium
              : Theme.of(context).textTheme.displayLarge,
        ),
        const SizedBox(height: 10),
        Container(
          width: 44,
          height: 3.5,
          decoration: const BoxDecoration(
            color: AppColors.tealAccent,
            borderRadius: AppRadius.pillBorder,
          ),
        ),
        const SizedBox(height: 18),

        // Balanced compact CTA buttons
        if (isMobile)
          Row(
            children: [
              Expanded(
                child: ScaleTapButton(
                  onTap: _openLogin,
                  child: ElevatedButton.icon(
                    onPressed: _openLogin,
                    icon: const Icon(Icons.login_rounded, size: 17),
                    label: Text(
                      LocaleProvider.tr(
                        context,
                        id: 'Masuk Aplikasi',
                        en: 'Sign In',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _selectSection('join'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 13,
                    ),
                  ),
                  child: Text(
                    LocaleProvider.tr(
                      context,
                      id: 'Ajukan Akses',
                      en: 'Request Access',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          )
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              ScaleTapButton(
                onTap: _openLogin,
                child: ElevatedButton.icon(
                  onPressed: _openLogin,
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: Text(
                    LocaleProvider.tr(
                      context,
                      id: 'Masuk Aplikasi',
                      en: 'Sign In',
                    ),
                  ),
                ),
              ),
              OutlinedButton(
                onPressed: () => _selectSection('join'),
                child: Text(
                  LocaleProvider.tr(
                    context,
                    id: 'Ajukan Akses Riset',
                    en: 'Request Access',
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildHeroVisual(BuildContext context) {
    final isDesktop = _isDesktop(context);

    return Container(
      height: isDesktop ? 420 : 236,
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.navyPrimary,
            AppColors.navySurface,
            AppColors.viewerDark,
          ],
        ),
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: AppColors.navyPrimary.withValues(alpha: 0.16),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Top-right subtle BRIN institutional pill inside hero visual
          Positioned(
            top: 14,
            right: 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: AppRadius.pillBorder,
                border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildBrinBadge(size: 18),
                  const SizedBox(width: 6),
                  Text(
                    'BRIN',
                    style: AppTextStyles.outfit(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedAppIcon(
                  key: const Key('landing-animated-icon'),
                  size: isDesktop ? 112 : 84,
                  showOrbitalRing: true,
                  darkBackground: true,
                ),
                const SizedBox(height: 12),
                Text(
                  'DeepCT-AI',
                  style: AppTextStyles.urbanist(
                    fontSize: isDesktop ? 24 : 20,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Multi-Model DeepCT Engine',
                  style: AppTextStyles.avenirNext(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.74),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- ABOUT TAB
  Widget _buildAboutSection(BuildContext context) {
    return Container(
      color: AppTheme.background,
      padding: _sectionPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            LocaleProvider.isIndonesian(context)
                ? 'Tentang Model'
                : 'About the Models',
            style: Theme.of(context).textTheme.displaySmall,
          ),
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 3.5,
            decoration: const BoxDecoration(
              color: AppColors.tealAccent,
              borderRadius: AppRadius.pillBorder,
            ),
          ),
          const SizedBox(height: 18),

          // Swipeable horizontal slider instead of vertical stacked cards
          _AboutModelSlider(isMobile: _isMobile(context)),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- RESEARCH TAB
  Widget _buildResearchSection(BuildContext context) {
    return Container(
      color: AppTheme.surface,
      padding: _sectionPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            LocaleProvider.isIndonesian(context)
                ? 'Berita & Publikasi Riset'
                : 'Research News',
            style: Theme.of(context).textTheme.displaySmall,
          ),
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 3.5,
            decoration: const BoxDecoration(
              color: AppColors.tealAccent,
              borderRadius: AppRadius.pillBorder,
            ),
          ),
          const SizedBox(height: 18),
          const NewsSection(),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ JOIN TAB
  Widget _buildJoinSection(BuildContext context) {
    final isDesktop = _isDesktop(context);

    return Container(
      color: AppTheme.background,
      padding: EdgeInsets.symmetric(
        horizontal: _isMobile(context) ? 16 : 40,
        vertical: _isMobile(context) ? 16 : 32,
      ),
      child: isDesktop
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: _buildJoinCopy(context)),
                const SizedBox(width: 40),
                Expanded(flex: 8, child: _buildJoinForm(context)),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildJoinCopy(context),
                const SizedBox(height: 12),
                _buildJoinForm(context),
              ],
            ),
    );
  }

  Widget _buildJoinCopy(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          LocaleProvider.tr(
            context,
            id: 'Ajukan Akses Riset',
            en: 'Join Research',
          ),
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        const SizedBox(height: 6),
        Container(
          width: 36,
          height: 3,
          decoration: const BoxDecoration(
            color: AppColors.crimsonAccent,
            borderRadius: AppRadius.pillBorder,
          ),
        ),
      ],
    );
  }

  Widget _buildJoinForm(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(_isMobile(context) ? 14 : 24),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: _submitted ? _buildSubmitted(context) : _buildFormFields(context),
    );
  }

  Widget _buildSubmitted(BuildContext context) {
    final isId = LocaleProvider.isIndonesian(context);
    return Column(
      children: [
        const Icon(
          Icons.check_circle_outline,
          size: 44,
          color: AppTheme.success,
        ),
        const SizedBox(height: 16),
        Text(
          isId ? 'Permintaan diterima' : 'Request received',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          isId
              ? 'Administrator akan meninjau permohonan dan mengirim detail akun ke ${_emailController.text.trim()}.'
              : 'An administrator will review it and send your account details to ${_emailController.text.trim()}.',
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AppTheme.textMuted),
        ),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => setState(() {
            _submitted = false;
            _joinError = null;
          }),
          child: Text(isId ? 'KIRIM LAGI' : 'SUBMIT ANOTHER'),
        ),
      ],
    );
  }

  Widget _buildFormFields(BuildContext context) {
    final isId = LocaleProvider.isIndonesian(context);
    return Form(
      key: _joinFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildFormField(
                  context,
                  LocaleProvider.of(context, 'col.firstName'),
                  controller: _firstNameController,
                  hint: LocaleProvider.of(context, 'col.firstName'),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? (isId ? 'Wajib diisi' : 'Required')
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildFormField(
                  context,
                  LocaleProvider.of(context, 'col.lastName'),
                  controller: _lastNameController,
                  hint: LocaleProvider.of(context, 'col.lastName'),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? (isId ? 'Wajib diisi' : 'Required')
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildFormField(
            context,
            isId ? 'Email Institusi' : 'Institutional Email',
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            hint: isId ? 'nama@brin.go.id' : 'name@brin.go.id',
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return isId ? 'Email wajib diisi' : 'Email is required';
              }
              if (!v.contains('@') || !v.contains('.')) {
                return isId
                    ? 'Masukkan format email yang valid'
                    : 'Enter a valid email address';
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          _buildFormField(
            context,
            isId ? 'Nomor Telepon' : 'Phone Number',
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            hint: '+6281234567890',
            validator: (v) {
              final value = v?.trim() ?? '';
              if (value.isEmpty) {
                return isId
                    ? 'Nomor telepon wajib diisi'
                    : 'Phone number is required';
              }
              if (value.replaceAll(RegExp(r'[^0-9+]'), '').length < 8) {
                return isId
                    ? 'Masukkan nomor telepon yang valid'
                    : 'Enter a valid phone number';
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          _buildFormField(
            context,
            isId ? 'Departemen / Institusi' : 'Department / Institution',
            controller: _institutionController,
            hint: isId ? 'Unit / Institusi' : 'Department / Institution',
            validator: (v) => (v == null || v.trim().isEmpty)
                ? (isId ? 'Institusi wajib diisi' : 'Institution is required')
                : null,
          ),
          const SizedBox(height: 10),
          _buildFormField(
            context,
            isId ? 'Tujuan Riset (opsional)' : 'Research Purpose (optional)',
            controller: _reasonController,
            hint: isId
                ? 'Tujuan riset (opsional)'
                : 'Research purpose (optional)',
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                isId ? 'Menyetujui ' : 'By submitting, you agree to the ',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  color: AppTheme.textMuted,
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: AppTextStyles.urbanist(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () => showPrivacyPolicyDialog(context),
                child: Text(LocaleProvider.of(context, 'nav.privacy')),
              ),
            ],
          ),

          if (_joinError != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.errorLight,
                borderRadius: AppRadius.inputBorder,
                border: Border.all(color: AppTheme.error),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline,
                    size: 16,
                    color: AppTheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _joinError!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: _submitting ? null : _submitJoinRequest,
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(isId ? 'KIRIM PERMINTAAN' : 'SUBMIT REQUEST'),
          ),
        ],
      ),
    );
  }

  Future<void> _submitJoinRequest() async {
    if (!(_joinFormKey.currentState?.validate() ?? false)) return;

    setState(() {
      _submitting = true;
      _joinError = null;
    });

    try {
      await _accessRequests.submit(
        firstName: _firstNameController.text.trim(),
        lastName: _lastNameController.text.trim(),
        email: _emailController.text.trim(),
        phone: _phoneController.text.trim(),
        institution: _institutionController.text.trim(),
        reason: _reasonController.text,
      );

      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitted = true;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _joinError = e.message;
      });
    }
  }

  Widget _buildFormField(
    BuildContext context,
    String label, {
    TextEditingController? controller,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    String? hint,
    int maxLines = 1,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: AppTextStyles.urbanist(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textMuted,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        TextFormField(
          controller: controller,
          validator: validator,
          keyboardType: keyboardType,
          maxLines: maxLines,
          style: AppTextStyles.urbanist(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            hintText: hint ?? label,
            hintStyle: AppTextStyles.urbanist(
              fontSize: 12.5,
              color: AppColors.textMuted,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final linkStyle = TextButton.styleFrom(
      foregroundColor: AppColors.navyPrimary,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: AppTextStyles.urbanist(
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      key: const Key('landing-footer'),
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppColors.borderSubtle)),
      ),
      padding: EdgeInsets.fromLTRB(
        _isMobile(context) ? 16 : 40,
        12,
        _isMobile(context) ? 16 : 40,
        12 + bottomInset,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/branding/brin_logo.png',
                width: 18,
                height: 18,
                fit: BoxFit.contain,
                semanticLabel: 'Logo BRIN',
              ),
              const SizedBox(width: 6),
              Text(
                'BRIN · DeepCT-AI',
                style: AppTextStyles.urbanist(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.navyPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              TextButton(
                style: linkStyle,
                onPressed: () => showPrivacyPolicyDialog(context),
                child: Text(LocaleProvider.of(context, 'nav.privacy')),
              ),
              Text(
                '·',
                style: AppTextStyles.urbanist(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.borderStrong,
                ),
              ),
              TextButton(
                style: linkStyle,
                onPressed: () => showPublicMessageSheet(context),
                child: Text(LocaleProvider.of(context, 'chat.supportThread')),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            LocaleProvider.tr(
              context,
              id: '© 2026 BRIN · Platform DeepCT-AI. Hak cipta dilindungi.',
              en: '© 2026 BRIN · DeepCT-AI Platform. All rights reserved.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 11,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Horizontal swipeable slider for "About the Models" so feature highlights
/// stay compact instead of stacking tall cards vertically.
class _AboutModelSlider extends StatefulWidget {
  final bool isMobile;

  const _AboutModelSlider({required this.isMobile});

  @override
  State<_AboutModelSlider> createState() => _AboutModelSliderState();
}

class _AboutModelSliderState extends State<_AboutModelSlider> {
  static const List<
    ({
      IconData icon,
      String tagId,
      String tagEn,
      String titleId,
      String titleEn,
      String descId,
      String descEn,
    })
  >
  _slides = [
    (
      icon: Icons.analytics_outlined,
      tagId: '01 · AKURASI',
      tagEn: '01 · ACCURACY',
      titleId: 'Analisis Presisi Tinggi',
      titleEn: 'High-Fidelity Analysis',
      descId:
          'Jalankan arsitektur neural tervalidasi untuk interpolasi frame CT, peningkatan sinogram, dan riset pencitraan ilmiah yang terukur.',
      descEn:
          'Deploy validated neural architectures for CT frame interpolation, sinogram enhancement, and reproducible scientific imaging tasks.',
    ),
    (
      icon: Icons.security_rounded,
      tagId: '02 · KEAMANAN',
      tagEn: '02 · SECURITY',
      titleId: 'Lingkungan Terisolasi',
      titleEn: 'Sanctioned Environment',
      descId:
          'Seluruh pemrosesan berjalan pada klaster komputasi internal BRIN sesuai kebijakan tata kelola dan keamanan data riset.',
      descEn:
          'All data processing occurs within BRIN\'s secure computational clusters, ensuring compliance with institutional data governance policies.',
    ),
    (
      icon: Icons.integration_instructions_outlined,
      tagId: '03 · EFISIENSI',
      tagEn: '03 · EFFICIENCY',
      titleId: 'Alur Kerja Ringkas',
      titleEn: 'Streamlined Workflow',
      descId:
          'Unggah dataset tomografi berukuran besar dengan transfer bertahap yang dapat dilanjutkan otomatis beserta metrik hasil terstruktur.',
      descEn:
          'Upload large tomography datasets with resumable chunk transfers and receive structured readouts of model confidence and metrics.',
    ),
  ];

  late PageController _controller;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _controller = PageController(viewportFraction: widget.isMobile ? 0.92 : 0.86);
  }

  @override
  void didUpdateWidget(covariant _AboutModelSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isMobile != widget.isMobile) {
      final previousPage = _currentIndex;
      _controller.dispose();
      _controller = PageController(
        initialPage: previousPage,
        viewportFraction: widget.isMobile ? 0.92 : 0.86,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    final target = index.clamp(0, _slides.length - 1);
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('about-model-slider'),
      children: [
        SizedBox(
          height: widget.isMobile ? 236 : 220,
          child: PageView.builder(
            controller: _controller,
            padEnds: false,
            itemCount: _slides.length,
            onPageChanged: (index) => setState(() => _currentIndex = index),
            itemBuilder: (context, index) {
              final slide = _slides[index];
              return Padding(
                padding: EdgeInsets.only(
                  right: index == _slides.length - 1 ? 0 : 12,
                ),
                child: Container(
                  padding: const EdgeInsets.all(22),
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
                            padding: const EdgeInsets.all(10),
                            decoration: const BoxDecoration(
                              color: AppColors.navySoft,
                              borderRadius: AppRadius.inputBorder,
                            ),
                            child: Icon(
                              slide.icon,
                              size: 24,
                              color: AppColors.navyPrimary,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: const BoxDecoration(
                              color: AppColors.crimsonSoft,
                              borderRadius: AppRadius.pillBorder,
                            ),
                            child: Text(
                              LocaleProvider.isIndonesian(context)
                                  ? slide.tagId
                                  : slide.tagEn,
                              style: AppTextStyles.outfit(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.crimsonAccent,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        LocaleProvider.isIndonesian(context)
                            ? slide.titleId
                            : slide.titleEn,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Text(
                          LocaleProvider.isIndonesian(context)
                              ? slide.descId
                              : slide.descEn,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppTheme.textMuted,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                for (var i = 0; i < _slides.length; i++)
                  GestureDetector(
                    onTap: () => _goTo(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.only(right: 6),
                      width: _currentIndex == i ? 24 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _currentIndex == i
                            ? AppColors.navyPrimary
                            : AppColors.borderStrong,
                        borderRadius: AppRadius.pillBorder,
                      ),
                    ),
                  ),
                const SizedBox(width: 8),
                Text(
                  '${_currentIndex + 1} / ${_slides.length}',
                  style: AppTextStyles.tabular(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                IconButton(
                  key: const Key('about-slide-prev'),
                  tooltip: LocaleProvider.tr(
                    context,
                    id: 'Sebelumnya',
                    en: 'Previous',
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: _currentIndex > 0
                      ? () => _goTo(_currentIndex - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded, size: 22),
                ),
                IconButton(
                  key: const Key('about-slide-next'),
                  tooltip: LocaleProvider.tr(
                    context,
                    id: 'Berikutnya',
                    en: 'Next',
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: _currentIndex < _slides.length - 1
                      ? () => _goTo(_currentIndex + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded, size: 22),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
