import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/locale_provider.dart';
import '../services/me_service.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'scale_tap_button.dart';

/// Change your own password via `/api/me/password` (shared by both consoles).
///
/// Returns the backend's confirmation message on success, or null if cancelled.
Future<String?> showChangePasswordDialog(BuildContext context) {
  return showAppDialog<String>(
    context: context,
    barrierDismissible: false,
    maxWidth: 440,
    builder: (_) => const ChangePasswordForm(),
  );
}

/// Password change form reused by both the in-app dialog and the mandatory
/// first-login [PasswordGate] screen. Includes a live password strength meter
/// (`Lemah` / `Sedang` / `Kuat`) and live validation checklist.
class ChangePasswordForm extends StatefulWidget {
  /// Drops cancel and updates copy for accounts still on an admin-issued
  /// temporary password.
  final bool mandatory;

  /// Called instead of `Navigator.pop` when [mandatory].
  final void Function(String message)? onChanged;

  const ChangePasswordForm({
    super.key,
    this.mandatory = false,
    this.onChanged,
  });

  @override
  State<ChangePasswordForm> createState() => _ChangePasswordFormState();
}

class _ChangePasswordFormState extends State<ChangePasswordForm> {
  final MeService _service = MeService();
  final _formKey = GlobalKey<FormState>();

  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _busy = false;
  bool _showCurrent = false;
  bool _showNew = false;
  bool _showConfirm = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _newController.addListener(_onPasswordTyped);
  }

  @override
  void dispose() {
    _newController.removeListener(_onPasswordTyped);
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _onPasswordTyped() {
    if (mounted) setState(() {});
  }

  bool get _hasMinLength => _newController.text.length >= 8;
  bool get _hasLettersAndDigits =>
      RegExp(r'[A-Za-z]').hasMatch(_newController.text) &&
      RegExp(r'[0-9]').hasMatch(_newController.text);
  bool get _hasUniqueSymbol =>
      RegExp(r'[^A-Za-z0-9\s]').hasMatch(_newController.text);

  int get _strengthScore {
    var score = 0;
    if (_hasMinLength) score++;
    if (_hasLettersAndDigits) score++;
    if (_hasUniqueSymbol) score++;
    return score;
  }

  (String, Color, double) _strengthVisual(BuildContext context) {
    if (_newController.text.isEmpty) {
      return (
        LocaleProvider.tr(context, id: 'Belum diisi', en: 'Not entered'),
        AppColors.borderStrong,
        0.0,
      );
    }
    switch (_strengthScore) {
      case 3:
        return (
          LocaleProvider.tr(context, id: 'Kuat', en: 'Strong'),
          AppColors.statusSuccess,
          1.0,
        );
      case 2:
        return (
          LocaleProvider.tr(context, id: 'Sedang', en: 'Medium'),
          AppColors.statusWarning,
          0.66,
        );
      default:
        return (
          LocaleProvider.tr(context, id: 'Lemah', en: 'Weak'),
          AppColors.crimsonAccent,
          0.33,
        );
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final message = await _service.changePassword(
        currentPassword: _currentController.text,
        newPassword: _newController.text,
        newPasswordConfirmation: _confirmController.text,
      );

      if (!mounted) return;

      if (widget.mandatory) {
        widget.onChanged?.call(message);
        return;
      }

      Navigator.pop(context, message);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final (strengthLabel, strengthColor, strengthValue) =
        _strengthVisual(context);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.mandatory
                  ? tr('Atur Kata Sandi Baru', 'Set New Password')
                  : tr('Ubah Kata Sandi', 'Change Password'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            Text(
              widget.mandatory
                  ? tr(
                      'Akun Anda masih menggunakan kata sandi sementara dari Administrator. Buat kata sandi pribadi sebelum melanjutkan ke dasbor.',
                      'Your account is still using a temporary administrator password. Create a personal password before continuing.',
                    )
                  : tr(
                      'Mengubah kata sandi akan mengeluarkan sesi aktif di perangkat lain secara otomatis.',
                      'Changing your password will sign out active sessions on other devices.',
                    ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 20),

            _field(
              context,
              label: widget.mandatory
                  ? tr('Kata Sandi Sementara', 'Temporary Password')
                  : tr('Kata Sandi Saat Ini', 'Current Password'),
              controller: _currentController,
              obscure: !_showCurrent,
              onToggleVisibility: () =>
                  setState(() => _showCurrent = !_showCurrent),
              validator: (v) => (v == null || v.isEmpty)
                  ? LocaleProvider.tr(
                      context,
                      id: 'Masukkan kata sandi saat ini',
                      en: 'Enter current password',
                      listen: false,
                    )
                  : null,
            ),
            const SizedBox(height: 16),

            _field(
              context,
              label: tr('Kata Sandi Baru', 'New Password'),
              controller: _newController,
              obscure: !_showNew,
              onToggleVisibility: () => setState(() => _showNew = !_showNew),
              validator: (v) {
                if (v == null || v.isEmpty) {
                  return LocaleProvider.tr(
                    context,
                    id: 'Masukkan kata sandi baru',
                    en: 'Enter new password',
                    listen: false,
                  );
                }
                if (v.length < 8) {
                  return LocaleProvider.tr(
                    context,
                    id: 'Minimal 8 karakter',
                    en: 'Minimum 8 characters',
                    listen: false,
                  );
                }
                return null;
              },
            ),
            const SizedBox(height: 12),

            // Live password strength bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  tr('Kekuatan Kata Sandi', 'Password Strength'),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                Text(
                  strengthLabel,
                  key: const Key('password-strength-label'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: strengthColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: AppRadius.pillBorder,
              child: Container(
                height: 6,
                width: double.infinity,
                color: AppColors.borderSubtle,
                alignment: Alignment.centerLeft,
                child: AnimatedFractionallySizedBox(
                  duration: disableAnim
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  widthFactor: strengthValue,
                  child: Container(color: strengthColor),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Live validation checklist
            _CheckItem(
              label: tr('Minimal 8 karakter', 'At least 8 characters'),
              passed: _hasMinLength,
            ),
            const SizedBox(height: 4),
            _CheckItem(
              label: tr(
                'Kombinasi huruf dan angka',
                'Mix of letters and digits',
              ),
              passed: _hasLettersAndDigits,
            ),
            const SizedBox(height: 4),
            _CheckItem(
              label: tr('Minimal satu simbol unik', 'At least one symbol'),
              passed: _hasUniqueSymbol,
            ),

            const SizedBox(height: 16),
            _field(
              context,
              label: tr('Konfirmasi Kata Sandi Baru', 'Confirm New Password'),
              controller: _confirmController,
              obscure: !_showConfirm,
              onToggleVisibility: () =>
                  setState(() => _showConfirm = !_showConfirm),
              validator: (v) {
                if (v != _newController.text) {
                  return LocaleProvider.tr(
                    context,
                    id: 'Konfirmasi kata sandi tidak cocok',
                    en: 'Password confirmation does not match',
                    listen: false,
                  );
                }
                return null;
              },
            ),

            if (_error != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.statusErrorLight,
                  borderRadius: AppRadius.inputBorder,
                  border: Border.all(
                    color: AppColors.statusError.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  _error!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.statusError,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 20),
            Row(
              children: [
                if (!widget.mandatory)
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: Text(tr('Batal', 'Cancel')),
                  ),
                const Spacer(),
                ScaleTapButton(
                  onTap: _busy ? null : _submit,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.mandatory
                                ? tr('Simpan Kata Sandi', 'Save Password')
                                : tr('Simpan Perubahan', 'Save Changes'),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    required bool obscure,
    required VoidCallback onToggleVisibility,
    required String? Function(String?) validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          obscureText: obscure,
          validator: validator,
          decoration: InputDecoration(
            suffixIcon: IconButton(
              icon: Icon(
                obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 19,
                color: AppColors.textMuted,
              ),
              onPressed: onToggleVisibility,
            ),
          ),
        ),
      ],
    );
  }
}

class _CheckItem extends StatelessWidget {
  final String label;
  final bool passed;

  const _CheckItem({required this.label, required this.passed});

  @override
  Widget build(BuildContext context) {
    final color = passed ? AppColors.statusSuccess : AppColors.textMuted;

    return Row(
      children: [
        Icon(
          passed ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
          size: 15,
          color: color,
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: passed ? FontWeight.w600 : FontWeight.w400,
            color: color,
          ),
        ),
      ],
    );
  }
}
