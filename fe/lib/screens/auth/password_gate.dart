import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/change_password_dialog.dart';
import '../../widgets/wave_header.dart';
import 'access_denied_screen.dart';

/// Stands between a signed-in account and its console until the account is
/// active and off its temporary administrator-issued password.
class PasswordGate extends StatelessWidget {
  final Widget child;

  const PasswordGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;

    if (user == null) return child;
    if (!user.isActive) return const AccessDeniedScreen();
    if (!user.mustChangePassword) return child;

    return const _ForcedPasswordChangeScreen();
  }
}

class _ForcedPasswordChangeScreen extends StatelessWidget {
  const _ForcedPasswordChangeScreen();

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthProvider>();
    final topPadding = MediaQuery.paddingOf(context).top;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.canvasLight,
        body: SingleChildScrollView(
          child: Column(
            children: [
              WaveHeader(
                height: 152 + topPadding,
                padding: EdgeInsets.fromLTRB(20, 14 + topPadding, 20, 32),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Row(
                    children: [
                      const BrandEmblem(size: 40, darkBackground: true),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              LocaleProvider.tr(
                                context,
                                id: 'Keamanan Akun',
                                en: 'Account Security',
                              ),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              LocaleProvider.tr(
                                context,
                                id: 'Pembaruan kata sandi wajib saat login pertama',
                                en: 'Password update required on first sign-in',
                              ),
                              style: TextStyle(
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
              Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: AppColors.surfaceCard,
                            borderRadius: AppRadius.cardBorder,
                            border: Border.all(color: AppColors.borderSubtle),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.navyPrimary.withValues(
                                  alpha: 0.06,
                                ),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: ChangePasswordForm(
                            mandatory: true,
                            onChanged: (message) {
                              auth.clearMustChangePassword();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(message),
                                  backgroundColor: AppColors.statusSuccess,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextButton.icon(
                          onPressed: () async {
                            await auth.logout();
                            if (!context.mounted) return;
                            Navigator.of(
                              context,
                            ).popUntil((route) => route.isFirst);
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.crimsonAccent,
                          ),
                          icon: const Icon(Icons.logout_rounded, size: 18),
                          label: Text(
                            LocaleProvider.tr(
                              context,
                              id: 'Keluar Sesi',
                              en: 'Sign Out',
                            ),
                          ),
                        ),
                      ],
                    ),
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
