import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Translucent animated loading overlay for login, logout, and connection checks.
class LoadingOverlay extends StatelessWidget {
  final bool visible;
  final String title;
  final String subtitle;
  final Widget child;

  const LoadingOverlay({
    super.key,
    required this.visible,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return Stack(
      children: [
        child,
        if (visible)
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: disableAnim
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              child: ColoredBox(
                color: AppColors.navyPrimary.withValues(alpha: 0.56),
                child: Center(
                  child: Container(
                    width: 300,
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceCard,
                      borderRadius: AppRadius.cardBorder,
                      border: Border.all(color: AppColors.borderSubtle),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.navyPrimary.withValues(alpha: 0.18),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 44,
                          height: 4,
                          decoration: const BoxDecoration(
                            color: AppColors.crimsonAccent,
                            borderRadius: AppRadius.pillBorder,
                          ),
                        ),
                        const SizedBox(height: 18),
                        const SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(
                            color: AppColors.navyPrimary,
                            strokeWidth: 3,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
