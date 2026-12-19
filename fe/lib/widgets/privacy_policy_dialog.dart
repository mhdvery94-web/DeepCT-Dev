import 'package:flutter/material.dart';
import '../services/locale_provider.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';

/// In-app Privacy Policy dialog aligned with the web portal's `/privacy-policy`.
Future<void> showPrivacyPolicyDialog(BuildContext context) {
  final isId = LocaleProvider.isIndonesian(context, listen: false);
  String tr(String id, String en) => isId ? id : en;

  return showAppAlertDialog<void>(
    context: context,
    title: tr('Kebijakan Privasi', 'Privacy Policy'),
    content: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr(
              'BRIN DeepCT AI Platform · UU PDP No. 27/2022',
              'BRIN DeepCT AI Platform · Indonesia PDP Law No. 27/2022',
            ),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: AppTheme.primary,
            ),
          ),
          const SizedBox(height: 12),
          _PolicyBlock(
            title: tr('1. Data yang Dikumpulkan', '1. Data Collected'),
            body: tr(
              'Platform mengumpulkan nama depan, nama belakang, email institusional, nomor telepon, departemen/institusi, tujuan riset (opsional), serta berkas citra CT/model yang Anda unggah beserta log aktivitas keamanan.',
              'The platform collects your first name, last name, institutional email, phone number, department/institution, optional research purpose, uploaded CT imaging/model files, and security audit logs.',
            ),
          ),
          _PolicyBlock(
            title: tr('2. Tujuan Penggunaan', '2. Purpose of Use'),
            body: tr(
              'Data digunakan untuk verifikasi akun peneliti, reset kata sandi berbasis nomor terdaftar, pemrosesan inferensi deep learning multi-model pada infrastruktur internal BRIN, serta audit keamanan sistem.',
              'Data is used for researcher account verification, phone-verified password resets, multi-model deep learning inference on internal BRIN infrastructure, and system security auditing.',
            ),
          ),
          _PolicyBlock(
            title: tr('3. Keamanan & Retensi', '3. Security & Retention'),
            body: tr(
              'Kata sandi dienkripsi satu arah, akses API dilindungi token terenkripsi, dan data riset diproses secara terisolasi tanpa pernah diperjualbelikan atau dibagikan ke pihak ketiga komersial.',
              'Passwords are one-way hashed, API access is protected by encrypted tokens, and research data is processed in isolation without ever being sold or shared with commercial third parties.',
            ),
          ),
          _PolicyBlock(
            title: tr('4. Hak Pengguna', '4. User Rights'),
            body: tr(
              'Sesuai UU PDP No. 27 Tahun 2022, Anda dapat meminta pembaruan data profil, penghapusan foto profil, atau penonaktifan akun melalui Dukungan IT / administrator sistem.',
              'Under Law No. 27/2022 (UU PDP), you may request profile updates, profile photo removal, or account deactivation through IT Support or the system administrator.',
            ),
          ),
        ],
      ),
    ),
    actions: [
      ElevatedButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('MENGERTI', 'GOT IT')),
      ),
    ],
  );
}

class _PolicyBlock extends StatelessWidget {
  final String title;
  final String body;

  const _PolicyBlock({required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppTheme.textMuted,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
