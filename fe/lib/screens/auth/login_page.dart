import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/animated_app_icon.dart';
import '../../widgets/connection_status_dot.dart';
import '../../widgets/loading_overlay.dart';
import '../../widgets/privacy_policy_dialog.dart';
import '../../widgets/scale_tap_button.dart';
import '../../widgets/wave_header.dart';
import '../admin/admin_shell.dart';
import '../messages/public_message_sheet.dart';
import '../user/user_shell.dart';
import 'access_denied_screen.dart';
import 'password_gate.dart';

/// Closed institutional authentication screen (`DeepCT-AI · BRIN`).
///
/// Strictly no Google Sign-In, no social providers, and no self-registration.
/// Accounts are issued by an Administrator or requested via the landing page.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isPasswordVisible = false;
  bool _hasError = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _hasError = false;
    });

    final authProvider = Provider.of<AuthProvider>(context, listen: false);

    final success = await authProvider.login(
      _emailController.text.trim(),
      _passwordController.text,
    );

    if (!mounted) return;

    if (success) {
      final user = authProvider.user;
      if (user != null && !user.isActive) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const AccessDeniedScreen()),
        );
        return;
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PasswordGate(
            child: authProvider.isAdmin ? const AdminShell() : const UserShell(),
          ),
        ),
      );
    } else {
      setState(() {
        _hasError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = context.watch<AuthProvider>().isLoading;
    final isId = LocaleProvider.isIndonesian(context);

    return LoadingOverlay(
      visible: isLoading,
      title: isId ? 'Memverifikasi akun' : 'Verifying account',
      subtitle: isId
          ? 'Menghubungkan ke server BRIN DeepCT-AI…'
          : 'Connecting to BRIN DeepCT-AI server…',
      child: Scaffold(
        backgroundColor: AppColors.canvasLight,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 768;
            if (isMobile) {
              return _buildMobileLayout(context);
            }
            return _buildDesktopLayout(context);
          },
        ),
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;

    return SingleChildScrollView(
      child: Column(
        children: [
          WaveHeader(
            height: 176 + topPadding,
            padding: EdgeInsets.fromLTRB(20, 14 + topPadding, 20, 34),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    if (Navigator.canPop(context))
                      IconButton(
                        tooltip: LocaleProvider.tr(
                          context,
                          id: 'Kembali',
                          en: 'Back',
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    const Spacer(),
                    const ConnectionStatusDot(darkBackground: true),
                    const SizedBox(width: 6),
                    const LanguageToggleChip(darkBackground: true),
                  ],
                ),
                Row(
                  children: [
                    const AnimatedAppIcon(
                      size: 46,
                      showOrbitalRing: false,
                      animate: false,
                      darkBackground: true,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'DeepCT-AI',
                            style: AppTextStyles.urbanist(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.8,
                            ),
                          ),
                          Text(
                            LocaleProvider.tr(
                              context,
                              id: 'Platform Prediksi Citra Riset BRIN',
                              en: 'BRIN Research CT Prediction Platform',
                            ),
                            style: AppTextStyles.avenirNext(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.78),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: AppColors.surfaceCard,
                borderRadius: AppRadius.cardBorder,
                border: Border.all(color: AppColors.borderSubtle),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.navyPrimary.withValues(alpha: 0.06),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: _buildFormContent(compactHeader: true),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopLayout(BuildContext context) {
    return SafeArea(
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Container(
              color: AppColors.canvasLight,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(40),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceCard,
                        borderRadius: AppRadius.cardBorder,
                        border: Border.all(color: AppColors.borderSubtle),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.navyPrimary.withValues(
                              alpha: 0.06,
                            ),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: _buildFormContent(compactHeader: false),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(flex: 6, child: _buildHeroPanel()),
        ],
      ),
    );
  }

  Widget _buildFormContent({required bool compactHeader}) {
    final authProvider = Provider.of<AuthProvider>(context);

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compactHeader) ...[
            Row(
              children: [
                const AnimatedAppIcon(
                  size: 40,
                  showOrbitalRing: false,
                  animate: false,
                  darkBackground: false,
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'DeepCT-AI',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    Text(
                      'BRIN DeepCT-AI Platform',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
                const Spacer(),
                const ConnectionStatusDot(darkBackground: false),
              ],
            ),
            const SizedBox(height: 24),
          ],

          Text(
            LocaleProvider.of(context, 'nav.login'),
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 36,
              height: 3.5,
              decoration: const BoxDecoration(
                color: AppColors.tealAccent,
                borderRadius: AppRadius.pillBorder,
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Email / Researcher ID
          Text(
            LocaleProvider.tr(
              context,
              id: 'ID Periset / Email',
              en: 'Researcher ID / Email',
            ),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              hintText: LocaleProvider.tr(
                context,
                id: 'nama@brin.go.id',
                en: 'name@brin.go.id',
              ),
              prefixIcon: const Icon(
                Icons.alternate_email_rounded,
                size: 19,
                color: AppColors.textMuted,
              ),
            ),
            validator: (value) {
              final isId = LocaleProvider.isIndonesian(context, listen: false);
              if (value == null || value.trim().isEmpty) {
                return isId
                    ? 'Email institusi wajib diisi'
                    : 'Institutional email is required';
              }
              if (!value.contains('@')) {
                return isId
                    ? 'Masukkan format email yang valid'
                    : 'Enter a valid email address';
              }
              return null;
            },
            onChanged: (_) {
              if (_hasError) {
                setState(() => _hasError = false);
                authProvider.clearError();
              }
            },
          ),
          const SizedBox(height: 18),

          // Password
          Text(
            LocaleProvider.tr(context, id: 'Kata Sandi', en: 'Password'),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _passwordController,
            obscureText: !_isPasswordVisible,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _handleLogin(),
            decoration: InputDecoration(
              hintText: LocaleProvider.tr(
                context,
                id: 'Masukkan kata sandi Anda',
                en: 'Enter your password',
              ),
              prefixIcon: const Icon(
                Icons.lock_outline_rounded,
                size: 19,
                color: AppColors.textMuted,
              ),
              suffixIcon: IconButton(
                tooltip: _isPasswordVisible
                    ? LocaleProvider.tr(
                        context,
                        id: 'Sembunyikan sandi',
                        en: 'Hide password',
                      )
                    : LocaleProvider.tr(
                        context,
                        id: 'Tampilkan sandi',
                        en: 'Show password',
                      ),
                icon: Icon(
                  _isPasswordVisible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: AppColors.textMuted,
                  size: 20,
                ),
                onPressed: () {
                  setState(() => _isPasswordVisible = !_isPasswordVisible);
                },
              ),
            ),
            validator: (value) {
              final isId = LocaleProvider.isIndonesian(context, listen: false);
              if (value == null || value.isEmpty) {
                return isId ? 'Kata sandi wajib diisi' : 'Password is required';
              }
              return null;
            },
            onChanged: (_) {
              if (_hasError) {
                setState(() => _hasError = false);
                authProvider.clearError();
              }
            },
          ),

          // Error Banner
          if (_hasError && authProvider.errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.statusErrorLight,
                  borderRadius: AppRadius.inputBorder,
                  border: Border.all(
                    color: AppColors.statusError.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      authProvider.errorMessage!.toLowerCase().contains(
                                'connect',
                              ) ||
                              authProvider.errorMessage!.toLowerCase().contains(
                                'koneksi',
                              ) ||
                              authProvider.errorMessage!.toLowerCase().contains(
                                'timeout',
                              )
                          ? Icons.wifi_off_rounded
                          : Icons.error_outline_rounded,
                      size: 18,
                      color: AppColors.statusError,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        authProvider.errorMessage!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.statusError,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 22),

          // Primary CTA
          ScaleTapButton(
            onTap: authProvider.isLoading ? null : _handleLogin,
            child: ElevatedButton(
              onPressed: authProvider.isLoading ? null : _handleLogin,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: authProvider.isLoading
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          LocaleProvider.tr(
                            context,
                            id: 'Memverifikasi…',
                            en: 'Verifying…',
                          ),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          LocaleProvider.tr(
                            context,
                            id: 'Masuk Aplikasi',
                            en: 'Sign In',
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward_rounded, size: 19),
                      ],
                    ),
            ),
          ),

          const SizedBox(height: 14),

          // Crimson reset-password / contact-admin link
          Center(
            child: TextButton(
              onPressed: () => showPublicMessageSheet(context),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.crimsonAccent,
              ),
              child: Text(
                LocaleProvider.tr(
                  context,
                  id: 'Ajukan Reset Kata Sandi (Hubungi Admin)',
                  en: 'Request Password Reset (Contact Admin)',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),

          const Divider(height: 22),

          // Secondary links: Request Access + Privacy Policy
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              TextButton(
                onPressed: () {
                  if (Navigator.canPop(context)) Navigator.pop(context);
                },
                child: Text(
                  LocaleProvider.tr(
                    context,
                    id: 'Ajukan Akses Riset',
                    en: 'Request Access',
                  ),
                ),
              ),
              Text('·', style: Theme.of(context).textTheme.bodySmall),
              TextButton(
                onPressed: () => showPrivacyPolicyDialog(context),
                child: Text(LocaleProvider.of(context, 'nav.privacy')),
              ),
            ],
          ),

          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _buildHeroPanel() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.navyPrimary, AppColors.navySurface],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: 48,
            right: 48,
            child: Opacity(
              opacity: 0.14,
              child: const BrandEmblem(size: 210, darkBackground: true),
            ),
          ),
          Positioned(
            top: 44,
            left: 44,
            child: Row(
              children: [
                Image.asset(
                  'assets/branding/brin_logo.png',
                  width: 34,
                  height: 34,
                ),
                const SizedBox(width: 12),
                const Text(
                  'BRIN · PUSPIPTEK',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white70,
                    letterSpacing: 1.4,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 52,
            left: 44,
            right: 44,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: const BoxDecoration(
                    color: AppColors.crimsonAccent,
                    borderRadius: AppRadius.pillBorder,
                  ),
                  child: Text(
                    LocaleProvider.tr(
                      context,
                      id: 'PLATFORM RISET INTERNAL',
                      en: 'INTERNAL RESEARCH PLATFORM',
                    ),
                    style: AppTextStyles.roleBadge(),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'DeepCT-AI · BRIN Platform',
                  style: AppTextStyles.urbanist(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  LocaleProvider.tr(
                    context,
                    id: 'Analisis, interpolasi, dan rekonstruksi citra tomografi komputer terintegrasi dengan komputasi GPU klaster BRIN.',
                    en: 'CT image analysis, interpolation, and reconstruction integrated with BRIN GPU compute cluster.',
                  ),
                  style: TextStyle(
                    fontSize: 15,
                    color: Colors.white.withValues(alpha: 0.82),
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
