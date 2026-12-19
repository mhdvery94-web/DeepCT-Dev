import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/animated_app_icon.dart';
import '../../widgets/scale_tap_button.dart';
import '../../widgets/wave_header.dart';
import '../landing/landing_page.dart';
import '../messages/public_message_sheet.dart';

/// Calm institutional screen shown when an account is inactive (`isActive == false`)
/// or does not have permission to open a console. Uses a calm shield-lock mark
/// and clear guidance to contact an Administrator.
class AccessDeniedScreen extends StatelessWidget {
  final String? reason;

  const AccessDeniedScreen({super.key, this.reason});

  Future<void> _backToLogin(BuildContext context) async {
    final auth = context.read<AuthProvider>();
    await auth.logout();
    if (!context.mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LandingPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;

    return Scaffold(
      backgroundColor: AppColors.canvasLight,
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            WaveHeader(
              height: 150,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Row(
                  children: [
                    const AnimatedAppIcon(
                      size: 38,
                      showOrbitalRing: false,
                      animate: false,
                      darkBackground: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'DeepCT-AI · BRIN',
                            style: AppTextStyles.urbanist(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.6,
                            ),
                          ),
                          Text(
                            LocaleProvider.tr(
                              context,
                              id: 'Verifikasi Status Akses',
                              en: 'Access Status Verification',
                            ),
                            style: AppTextStyles.avenirNext(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.78),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceCard,
                        borderRadius: AppRadius.cardBorder,
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              color: AppColors.navySoft,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.navyPrimary.withValues(
                                  alpha: 0.15,
                                ),
                                width: 1.5,
                              ),
                            ),
                            child: const Icon(
                              Icons.shield_outlined,
                              size: 36,
                              color: AppColors.navyPrimary,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            LocaleProvider.tr(
                              context,
                              id: 'Akses Akun Belum Aktif',
                              en: 'Account Access Inactive',
                            ),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            reason ??
                                LocaleProvider.tr(
                                  context,
                                  id: 'Akun Anda saat ini berstatus nonaktif atau aksesnya sedang dibatasi oleh Administrator BRIN. Silakan hubungi tim IT/Admin untuk aktivasi ulang.',
                                  en: 'Your account is currently inactive or restricted by a BRIN Administrator. Please contact IT Support to reactivate.',
                                ),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (user != null) ...[
                            const SizedBox(height: 16),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.canvasLight,
                                borderRadius: AppRadius.inputBorder,
                                border: Border.all(
                                  color: AppColors.borderSubtle,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    user.name,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelLarge,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    user.email,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          SizedBox(
                            width: double.infinity,
                            child: ScaleTapButton(
                              onTap: () => showPublicMessageSheet(context),
                              child: ElevatedButton.icon(
                                onPressed: () =>
                                    showPublicMessageSheet(context),
                                icon: const Icon(
                                  Icons.support_agent_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  LocaleProvider.tr(
                                    context,
                                    id: 'Hubungi Administrator',
                                    en: 'Contact Administrator',
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: () => _backToLogin(context),
                              child: Text(
                                LocaleProvider.tr(
                                  context,
                                  id: 'Kembali ke Halaman Awal',
                                  en: 'Back to Home',
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
