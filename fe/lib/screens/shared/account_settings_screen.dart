import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';
import '../../widgets/avatar_editor_sheet.dart';
import '../../widgets/change_password_dialog.dart';
import '../../widgets/privacy_policy_dialog.dart';
import '../../widgets/user_avatar.dart';

/// Unified Account Settings screen for BOTH Admin and Researcher, matching Website `/workspace/profile`.
class AccountSettingsScreen extends StatefulWidget {
  final VoidCallback? onLogout;

  const AccountSettingsScreen({super.key, this.onLogout});

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<AuthProvider>().refreshUser();
      }
    });
  }

  Future<void> _refresh() async {
    await context.read<AuthProvider>().refreshUser();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    String t(String k) => LocaleProvider.of(context, k);

    if (user == null) {
      return const SizedBox.shrink();
    }

    Future<void> editPhoto() async {
      final result = await showAvatarEditor(
        context,
        name: user.name,
        currentPath: user.avatarPath,
      );
      if (result != null && result.changed) {
        auth.setAvatarPath(result.path);
      }
    }

    Future<void> changePassword() async {
      final message = await showChangePasswordDialog(context);
      if (message == null || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                AvatarButton(user: user, onTap: editPhoto),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name,
                        style: Theme.of(context).textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${user.email} · ${user.isAdmin ? t('role.admin') : t('role.user')}',
                        style: Theme.of(context).textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: editPhoto,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    t('common.photo'),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _InfoRow(label: t('col.firstName'), value: user.firstName ?? '—'),
                const Divider(height: 18),
                _InfoRow(label: t('col.lastName'), value: user.lastName ?? '—'),
                const Divider(height: 18),
                _InfoRow(label: t('col.email'), value: user.email),
                const Divider(height: 18),
                _InfoRow(label: t('col.phone'), value: user.phone ?? '—'),
                const Divider(height: 18),
                _InfoRow(label: t('col.institution'), value: user.institution ?? '—'),
                const Divider(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      t('common.language'),
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textMuted,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const LanguageToggleChip(),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: changePassword,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                  minimumSize: const Size(0, 42),
                ),
                icon: const Icon(Icons.lock_outline_rounded, size: 16),
                label: Text(
                  t('common.changePassword'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => showPrivacyPolicyDialog(context),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                  minimumSize: const Size(0, 42),
                ),
                icon: const Icon(Icons.privacy_tip_outlined, size: 16),
                label: Text(
                  t('nav.privacy'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ],
        ),
        if (widget.onLogout != null) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: widget.onLogout,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.crimsonAccent,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                minimumSize: const Size(0, 44),
              ),
              icon: const Icon(Icons.logout_rounded, size: 17),
              label: Text(t('nav.logout')),
            ),
          ),
        ],
      ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value.trim().isEmpty ? '—' : value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
