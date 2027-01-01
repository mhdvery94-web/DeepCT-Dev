import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/app_theme.dart';
import 'app_language.dart';
import 'secure_store.dart';

enum AppLocale { id, en }

/// Live ID / EN language provider persisted via [SecureStore], synchronized
/// with Website terminology (`fe_web/src/lib/i18n.tsx`).
class LocaleProvider extends ChangeNotifier {
  static const String _storageKey = 'deepct_locale';

  AppLocale _locale = AppLocale.id;

  AppLocale get locale => _locale;
  bool get isId => _locale == AppLocale.id;
  String get code => _locale == AppLocale.id ? 'id' : 'en';

  Future<void> load() async {
    try {
      final saved = await SecureStore.read(_storageKey);
      if (saved == 'en' && _locale != AppLocale.en) {
        _locale = AppLocale.en;
        AppLanguage.code = code;
        notifyListeners();
      } else if (saved == 'id' && _locale != AppLocale.id) {
        _locale = AppLocale.id;
        AppLanguage.code = code;
        notifyListeners();
      }
    } catch (_) {
      // Fall back to default Indonesian locale if storage fails.
    }
  }

  Future<void> setLocale(AppLocale next) async {
    if (_locale == next) return;
    _locale = next;
    AppLanguage.code = code;
    notifyListeners();
    await SecureStore.write(_storageKey, next == AppLocale.en ? 'en' : 'id');
  }

  String t(String key, {String? fallback}) {
    final map = _locale == AppLocale.id ? _idDict : _enDict;
    return map[key] ?? _idDict[key] ?? fallback ?? key;
  }

  static String of(
    BuildContext context,
    String key, {
    String? fallback,
    bool listen = true,
  }) {
    final provider = Provider.of<LocaleProvider?>(context, listen: listen);
    if (provider != null) return provider.t(key, fallback: fallback);
    return _idDict[key] ?? fallback ?? key;
  }

  static bool isIndonesian(BuildContext context, {bool listen = true}) {
    final provider = Provider.of<LocaleProvider?>(context, listen: listen);
    return provider?.isId ?? true;
  }

  /// Inline bilingual helper reacting immediately to live ID/EN toggles.
  /// Defaults to [id] when running outside [MyApp] (no [LocaleProvider]).
  static String tr(
    BuildContext context, {
    required String id,
    required String en,
    bool listen = true,
  }) {
    return isIndonesian(context, listen: listen) ? id : en;
  }

  /// Bilingual helper for standalone widgets that have legacy English-only
  /// unit tests mounted without [LocaleProvider]. Inside [MyApp], [LocaleProvider]
  /// is always present and defaults to Indonesian (`id`).
  static String trFallbackEn(
    BuildContext context, {
    required String id,
    required String en,
    bool listen = true,
  }) {
    final provider = Provider.of<LocaleProvider?>(context, listen: listen);
    if (provider == null) return en;
    return provider.isId ? id : en;
  }

  static const Map<String, String> _idDict = {
    // Navigation (matching Website)
    'nav.home': 'Beranda',
    'nav.about': 'Tentang',
    'nav.research': 'Riset',
    'nav.join': 'Akses',
    'nav.login': 'Masuk',
    'nav.logout': 'Keluar',
    'nav.dashboard': 'Dashboard',
    'nav.users': 'Manajemen Pengguna',
    'nav.accessRequests': 'Permintaan Akses',
    'nav.messages': 'Pesan',
    'nav.news': 'Berita Riset',
    'nav.models': 'Manajemen Model',
    'nav.availableModels': 'Model Tersedia',
    'nav.predictions': 'Prediksi',
    'nav.history': 'Riwayat Sesi',
    'nav.storage': 'Manajemen Disk',
    'nav.queue': 'Monitor Antrean',
    'nav.account': 'Pengaturan Akun',
    'nav.activity': 'Log Aktivitas',
    'nav.myActivity': 'Aktivitas Saya',
    'nav.notifications': 'Notifikasi',
    'nav.adminSection': 'Administrasi',
    'nav.researchSection': 'Ruang Riset',
    'nav.privacy': 'Kebijakan Privasi',

    // Roles & Actions
    'role.admin': 'Administrator',
    'role.user': 'Peneliti',
    'common.search': 'Cari',
    'common.searchPlaceholder': 'Cari data…',
    'common.all': 'Semua',
    'common.allRoles': 'Semua peran',
    'common.active': 'Aktif',
    'common.inactive': 'Nonaktif',
    'common.published': 'Terbit',
    'common.draft': 'Draf',
    'common.pending': 'Menunggu',
    'common.approved': 'Disetujui',
    'common.rejected': 'Ditolak',
    'common.refresh': 'Segarkan',
    'common.loading': 'Memuat…',
    'common.save': 'Simpan',
    'common.cancel': 'Batal',
    'common.close': 'Tutup',
    'common.create': 'Tambah',
    'common.edit': 'Ubah',
    'common.delete': 'Hapus',
    'common.details': 'Detail',
    'common.approve': 'Setujui',
    'common.reject': 'Tolak',
    'common.enable': 'Aktifkan',
    'common.disable': 'Nonaktifkan',
    'common.publish': 'Terbitkan',
    'common.hide': 'Sembunyikan',
    'common.health': 'Cek Status',
    'common.test': 'Uji',
    'common.photo': 'Foto',
    'common.resetPassword': 'Reset Sandi',
    'common.changePassword': 'Ubah Kata Sandi',
    'common.noRecords': 'Belum ada data.',
    'common.language': 'Bahasa',

    // Columns (Parity with Website)
    'col.firstName': 'Nama Depan',
    'col.lastName': 'Nama Belakang',
    'col.email': 'Email',
    'col.phone': 'Telepon',
    'col.institution': 'Institusi',
    'col.role': 'Peran',
    'col.status': 'Status',
    'col.lastLogin': 'Login Terakhir',
    'col.actions': 'Aksi',
    'col.reason': 'Tujuan Riset',
    'col.createdAt': 'Tanggal',
    'col.reviewNote': 'Catatan',
    'col.title': 'Judul',
    'col.summary': 'Ringkasan',
    'col.sortOrder': 'Urutan',
    'col.publishedAt': 'Tanggal Terbit',
    'col.name': 'Nama Model',
    'col.version': 'Versi',
    'col.endpoint': 'Endpoint',

    // Chat (Unified Web & Mobile)
    'chat.title': 'Pesan',
    'chat.newMessage': 'Pesan Baru',
    'chat.supportThread': 'Dukungan IT',
    'chat.searchThreads': 'Cari percakapan…',
    'chat.searchAccounts': 'Cari nama atau email akun…',
    'chat.all': 'Semua',
    'chat.direct': 'Langsung',
    'chat.support': 'Support',
    'chat.archived': 'Arsip',
    'chat.archive': 'Arsipkan',
    'chat.restore': 'Pulihkan',
    'chat.emptyInbox': 'Belum ada percakapan.',
    'chat.selectThread': 'Pilih percakapan atau mulai pesan baru.',
    'chat.placeholder': 'Tulis pesan…',
    'chat.send': 'Kirim',
    'chat.pickAccount': 'Pilih Akun Tujuan',
    'chat.noAccounts': 'Tidak ada akun aktif lain.',
    'chat.guest': 'Tamu',
    'chat.you': 'Anda',

    // Disk & Queue
    'disk.free': 'Ruang Kosong',
    'disk.total': 'Total Volume',
    'disk.used': 'Terpakai',
    'disk.breakdown': 'Rincian Penggunaan',
    'disk.cleanExpired': 'Bersihkan Kedaluwarsa',
    'disk.candidates': 'Prediksi Selesai',
    'disk.cleanJob': 'Hapus File',
    'disk.unmounted': 'Penyimpanan belum ter-mount.',
    'queue.running': 'Sedang Berjalan',
    'queue.waiting': 'Menunggu Antrean',
    'queue.empty': 'Tidak ada antrean aktif.',
    'queue.stalled': 'Antrean melambat',
    'queue.healthy': 'Antrean normal',

    // Models
    'models.tabList': 'Daftar Model',
    'models.tabUpload': 'Upload (.h5/.keras)',
    'models.syncGpu': 'Sinkronkan GPU',
  };

  static const Map<String, String> _enDict = {
    // Navigation
    'nav.home': 'Home',
    'nav.about': 'About',
    'nav.research': 'Research',
    'nav.join': 'Join',
    'nav.login': 'Sign In',
    'nav.logout': 'Sign Out',
    'nav.dashboard': 'Dashboard',
    'nav.users': 'User Management',
    'nav.accessRequests': 'Access Requests',
    'nav.messages': 'Messages',
    'nav.news': 'Research News',
    'nav.models': 'Model Management',
    'nav.availableModels': 'Available Models',
    'nav.predictions': 'Predictions',
    'nav.history': 'History',
    'nav.storage': 'Disk Management',
    'nav.queue': 'Queue Monitor',
    'nav.account': 'Account Settings',
    'nav.activity': 'Activity Logs',
    'nav.myActivity': 'My Activity',
    'nav.notifications': 'Notifications',
    'nav.adminSection': 'Administration',
    'nav.researchSection': 'Research Workspace',
    'nav.privacy': 'Privacy Policy',

    // Roles & Actions
    'role.admin': 'Administrator',
    'role.user': 'Researcher',
    'common.search': 'Search',
    'common.searchPlaceholder': 'Search records…',
    'common.all': 'All',
    'common.allRoles': 'All roles',
    'common.active': 'Active',
    'common.inactive': 'Inactive',
    'common.published': 'Published',
    'common.draft': 'Draft',
    'common.pending': 'Pending',
    'common.approved': 'Approved',
    'common.rejected': 'Rejected',
    'common.refresh': 'Refresh',
    'common.loading': 'Loading…',
    'common.save': 'Save',
    'common.cancel': 'Cancel',
    'common.close': 'Close',
    'common.create': 'Create',
    'common.edit': 'Edit',
    'common.delete': 'Delete',
    'common.details': 'Details',
    'common.approve': 'Approve',
    'common.reject': 'Reject',
    'common.enable': 'Enable',
    'common.disable': 'Disable',
    'common.publish': 'Publish',
    'common.hide': 'Hide',
    'common.health': 'Health',
    'common.test': 'Test',
    'common.photo': 'Photo',
    'common.resetPassword': 'Reset Password',
    'common.changePassword': 'Change Password',
    'common.noRecords': 'No records found.',
    'common.language': 'Language',

    // Columns
    'col.firstName': 'First Name',
    'col.lastName': 'Last Name',
    'col.email': 'Email',
    'col.phone': 'Phone',
    'col.institution': 'Institution',
    'col.role': 'Role',
    'col.status': 'Status',
    'col.lastLogin': 'Last Login',
    'col.actions': 'Actions',
    'col.reason': 'Research Purpose',
    'col.createdAt': 'Submitted',
    'col.reviewNote': 'Note',
    'col.title': 'Title',
    'col.summary': 'Summary',
    'col.sortOrder': 'Order',
    'col.publishedAt': 'Published',
    'col.name': 'Model Name',
    'col.version': 'Version',
    'col.endpoint': 'Endpoint',

    // Chat
    'chat.title': 'Messages',
    'chat.newMessage': 'New Message',
    'chat.supportThread': 'IT Support',
    'chat.searchThreads': 'Search conversations…',
    'chat.searchAccounts': 'Search name or email…',
    'chat.all': 'All',
    'chat.direct': 'Direct',
    'chat.support': 'Support',
    'chat.archived': 'Archived',
    'chat.archive': 'Archive',
    'chat.restore': 'Restore',
    'chat.emptyInbox': 'No conversations yet.',
    'chat.selectThread': 'Select a conversation or start a new message.',
    'chat.placeholder': 'Write a message…',
    'chat.send': 'Send',
    'chat.pickAccount': 'Choose Recipient',
    'chat.noAccounts': 'No other active accounts found.',
    'chat.guest': 'Guest',
    'chat.you': 'You',

    // Disk & Queue
    'disk.free': 'Free Space',
    'disk.total': 'Total Volume',
    'disk.used': 'Used',
    'disk.breakdown': 'Usage Breakdown',
    'disk.cleanExpired': 'Clean Expired',
    'disk.candidates': 'Finished Predictions',
    'disk.cleanJob': 'Clean Files',
    'disk.unmounted': 'Storage volume is not mounted.',
    'queue.running': 'Running Jobs',
    'queue.waiting': 'Waiting Queue',
    'queue.empty': 'No active jobs in queue.',
    'queue.stalled': 'Queue stalled',
    'queue.healthy': 'Queue healthy',

    // Models
    'models.tabList': 'Model List',
    'models.tabUpload': 'Upload (.h5/.keras)',
    'models.syncGpu': 'Sync GPU',
  };
}

/// Compact ID | EN switcher matching Website's `.lang-toggle`.
class LanguageToggleChip extends StatelessWidget {
  final bool darkBackground;

  const LanguageToggleChip({super.key, this.darkBackground = false});

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<LocaleProvider?>(context);
    if (provider == null) return const SizedBox.shrink();

    final isId = provider.isId;
    final borderColor = darkBackground
        ? Colors.white.withValues(alpha: 0.25)
        : AppColors.borderSubtle;
    final bgColor = darkBackground
        ? Colors.white.withValues(alpha: 0.1)
        : AppColors.canvasLight;

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _LangBtn(
            label: 'ID',
            selected: isId,
            darkBackground: darkBackground,
            onTap: () => provider.setLocale(AppLocale.id),
          ),
          const SizedBox(width: 2),
          _LangBtn(
            label: 'EN',
            selected: !isId,
            darkBackground: darkBackground,
            onTap: () => provider.setLocale(AppLocale.en),
          ),
        ],
      ),
    );
  }
}

class _LangBtn extends StatelessWidget {
  final String label;
  final bool selected;
  final bool darkBackground;
  final VoidCallback onTap;

  const _LangBtn({
    required this.label,
    required this.selected,
    required this.darkBackground,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? (darkBackground ? Colors.white : AppColors.navyPrimary)
        : Colors.transparent;
    final fg = selected
        ? (darkBackground ? AppColors.navyPrimary : Colors.white)
        : (darkBackground ? Colors.white70 : AppColors.textMuted);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: AppTextStyles.urbanist(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: fg,
          ),
        ),
      ),
    );
  }
}
