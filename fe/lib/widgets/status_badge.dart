import 'package:flutter/material.dart';
import '../services/locale_provider.dart';
import '../theme/app_theme.dart';

/// Rounded pill status badge matching the Deep Navy + Crimson design system.
class StatusBadge extends StatelessWidget {
  final String label;
  final String? enLabel;
  final Color color;
  final Color background;
  final IconData? icon;

  const StatusBadge({
    super.key,
    required this.label,
    this.enLabel,
    required this.color,
    required this.background,
    this.icon,
  });

  /// Badge for a model health status (`online` / `offline` / `trouble`).
  factory StatusBadge.modelStatus(String status) {
    switch (status) {
      case 'online':
        return const StatusBadge(
          label: 'ONLINE',
          enLabel: 'ONLINE',
          color: AppColors.statusSuccess,
          background: AppColors.statusSuccessLight,
          icon: Icons.check_circle,
        );
      case 'trouble':
        return const StatusBadge(
          label: 'LAMBAT',
          enLabel: 'TROUBLE',
          color: AppColors.statusWarning,
          background: AppColors.statusWarningLight,
          icon: Icons.warning_amber_rounded,
        );
      default:
        return const StatusBadge(
          label: 'OFFLINE',
          enLabel: 'OFFLINE',
          color: AppColors.crimsonAccent,
          background: AppColors.crimsonSoft,
          icon: Icons.cancel,
        );
    }
  }

  /// Badge for an active/inactive flag.
  factory StatusBadge.active(bool isActive) {
    return isActive
        ? const StatusBadge(
            label: 'AKTIF',
            enLabel: 'ACTIVE',
            color: AppColors.statusSuccess,
            background: AppColors.statusSuccessLight,
          )
        : const StatusBadge(
            label: 'NONAKTIF',
            enLabel: 'INACTIVE',
            color: AppColors.textMuted,
            background: Color(0xFFF1F5F9),
          );
  }

  /// Badge for a user role (`ADMINISTRATOR` / `PENELITI` / `RESEARCHER`).
  factory StatusBadge.role(String role) {
    return role == 'admin'
        ? const StatusBadge(
            label: 'ADMINISTRATOR',
            enLabel: 'ADMINISTRATOR',
            color: AppColors.crimsonAccent,
            background: AppColors.crimsonSoft,
          )
        : const StatusBadge(
            label: 'PENELITI',
            enLabel: 'RESEARCHER',
            color: AppColors.navyPrimary,
            background: AppColors.navySoft,
          );
  }

  @override
  Widget build(BuildContext context) {
    final display = enLabel == null
        ? label
        : LocaleProvider.tr(context, id: label, en: enLabel!);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppRadius.pillBorder,
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            display,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}
