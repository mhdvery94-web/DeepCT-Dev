"use client";

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
  type ReactNode,
} from "react";

import { LOCALE_STORAGE_KEY, type Locale } from "@/lib/locale-text";

export type { Locale };

type Dict = Record<string, string>;

const idDict: Dict = {
  // Navigation
  "nav.home": "Beranda",
  "nav.about": "Tentang",
  "nav.research": "Riset",
  "nav.join": "Akses",
  "nav.login": "Masuk",
  "nav.logout": "Keluar",
  "nav.dashboard": "Dashboard",
  "nav.users": "Manajemen Pengguna",
  "nav.accessRequests": "Permintaan Akses",
  "nav.messages": "Pesan",
  "nav.news": "Berita Riset",
  "nav.models": "Manajemen Model",
  "nav.availableModels": "Model Tersedia",
  "nav.predictions": "Prediksi",
  "nav.storage": "Manajemen Disk",
  "nav.queue": "Monitor Antrean",
  "nav.account": "Pengaturan Akun",
  "nav.activity": "Log Aktivitas",
  "nav.myActivity": "Aktivitas Saya",
  "nav.notifications": "Notifikasi",
  "nav.adminSection": "Administrasi",
  "nav.researchSection": "Ruang Riset",
  "nav.workspace": "Workspace",
  "nav.mobileApp": "Aplikasi Mobile (Android)",
  "nav.privacy": "Kebijakan Privasi",

  // Roles & Common Actions
  "role.admin": "Administrator",
  "role.user": "Peneliti",
  "common.search": "Cari",
  "common.searchPlaceholder": "Cari data…",
  "common.all": "Semua",
  "common.allRoles": "Semua peran",
  "common.active": "Aktif",
  "common.inactive": "Nonaktif",
  "common.published": "Terbit",
  "common.draft": "Draf",
  "common.pending": "Menunggu",
  "common.approved": "Disetujui",
  "common.rejected": "Ditolak",
  "common.refresh": "Segarkan",
  "common.loading": "Memuat…",
  "common.save": "Simpan",
  "common.saving": "Menyimpan…",
  "common.cancel": "Batal",
  "common.close": "Tutup",
  "common.create": "Tambah",
  "common.edit": "Ubah",
  "common.delete": "Hapus",
  "common.details": "Detail",
  "common.approve": "Setujui",
  "common.reject": "Tolak",
  "common.enable": "Aktifkan",
  "common.disable": "Nonaktifkan",
  "common.publish": "Terbitkan",
  "common.hide": "Sembunyikan",
  "common.media": "Media",
  "common.health": "Cek Status",
  "common.test": "Uji",
  "common.photo": "Foto",
  "common.resetPassword": "Reset Sandi",
  "common.more": "Lainnya",
  "common.previous": "Sebelumnya",
  "common.next": "Berikutnya",
  "common.noRecords": "Belum ada data.",
  "common.changePassword": "Ubah Kata Sandi",
  "common.markRead": "Tandai dibaca",
  "common.markAllRead": "Tandai semua dibaca",
  "common.viewAll": "Lihat semua",

  // Table Columns (Unified Web & Mobile)
  "col.firstName": "Nama Depan",
  "col.lastName": "Nama Belakang",
  "col.email": "Email",
  "col.phone": "Telepon",
  "col.institution": "Institusi",
  "col.role": "Peran",
  "col.status": "Status",
  "col.lastLogin": "Login Terakhir",
  "col.actions": "Aksi",
  "col.reason": "Tujuan Riset",
  "col.createdAt": "Tanggal",
  "col.reviewNote": "Catatan",
  "col.title": "Judul",
  "col.summary": "Ringkasan",
  "col.sortOrder": "Urutan",
  "col.publishedAt": "Tanggal Terbit",
  "col.media": "Media",
  "col.name": "Nama Model",
  "col.modelType": "Tipe",
  "col.version": "Versi",
  "col.health": "Kesehatan",
  "col.endpoint": "Endpoint",
  "col.user": "Pengguna",
  "col.activityType": "Aktivitas",
  "col.read": "Dibaca",
  "col.jobId": "ID Pekerjaan",
  "col.model": "Model",
  "col.queuePosition": "Posisi Antrean",
  "col.lastHealthCheck": "Cek Terakhir",
  "col.healthReason": "Keterangan Status",
  "col.timestamp": "Waktu",

  // Queue Monitor
  "queue.healthy": "Antrean sehat — worker aktif",
  "queue.stalled": "Antrean terhenti — periksa worker",
  "queue.running": "Sedang Diproses",
  "queue.waiting": "Menunggu Antrean",
  "queue.empty": "Tidak ada pekerjaan yang sedang berjalan atau menunggu.",
  "queue.live": "Realtime (WebSocket)",
  "queue.reconnecting": "Menyambung ulang…",
  "queue.lastUpdated": "Diperbarui",

  // Landing
  "landing.heroEyebrow": "BRIN · Platform DeepCT-AI",
  "landing.heroTitleA": "Dari data CT menuju ",
  "landing.heroTitleB": "temuan riset baru.",
  "landing.heroDesc": "Portal riset tomografi berbasis deep learning multi-model BRIN.",
  "landing.explore": "Lihat Riset",
  "landing.openWorkspace": "Buka Workspace",
  "landing.aboutBadge": "Tentang Platform",
  "landing.aboutTitle": "Komputasi CT lebih cepat dan terukur.",
  "landing.aboutDesc": "Satu portal untuk prediksi CT, perbandingan model, dan kolaborasi peneliti BRIN.",
  "landing.joinCta": "Ajukan Akses",
  "landing.researchBadge": "Berita Riset",
  "landing.researchTitle": "Publikasi & Pembaruan",
  "landing.joinBadge": "Akses Portal",
  "landing.joinTitle": "Ajukan Akun Peneliti",
  "landing.joinHaveAccount": "Sudah punya akun?",
  "landing.joinSignIn": "Masuk ke workspace",
  "landing.formSubmit": "Kirim Permintaan",
  "landing.formSubmitting": "Mengirim…",
  "landing.formSuccessTitle": "Permintaan diterima",
  "landing.formAnother": "Kirim lagi",

  // APK Modal
  "apk.badge": "Aplikasi Mobile Android",
  "apk.title": "Unduh Aplikasi Mobile?",
  "apk.availableCopy": "Versi terbaru aplikasi Android DeepCT.",
  "apk.compatibility": "Satu APK universal ini mendukung perangkat Android ARM dan emulator Android x86_64.",
  "apk.unavailableCopy": "APK belum tersedia di server.",
  "apk.version": "Versi",
  "apk.releaseNumber": "Nomor rilis",
  "apk.updated": "Terakhir diperbarui",
  "apk.updateHint": "Sudah memasang aplikasinya? Versi yang terpasang tampil di menu Pengaturan Akun. Kalau tidak tampil atau lebih lama dari versi ini, unduh dan pasang APK ini. Kalau Android menolak, hapus dulu aplikasi yang lama. Data Anda tetap tersimpan di server.",
  "apk.size": "Ukuran",
  "apk.download": "Unduh APK (HP & Emulator)",
  "apk.downloading": "Mengunduh…",

  // Messaging (Unified Web & Mobile)
  "chat.title": "Pesan",
  "chat.newMessage": "Pesan Baru",
  "chat.supportThread": "Dukungan IT",
  "chat.searchThreads": "Cari percakapan…",
  "chat.searchAccounts": "Cari nama atau email akun…",
  "chat.all": "Semua",
  "chat.direct": "Langsung",
  "chat.support": "Support",
  "chat.archived": "Arsip",
  "chat.archive": "Arsipkan",
  "chat.restore": "Pulihkan",
  "chat.emptyInbox": "Belum ada percakapan.",
  "chat.selectThread": "Pilih percakapan atau mulai pesan baru.",
  "chat.placeholder": "Tulis pesan…",
  "chat.send": "Kirim",
  "chat.pickAccount": "Pilih Akun Tujuan",
  "chat.noAccounts": "Tidak ada akun aktif lain.",
  "chat.read": "Dibaca",
  "chat.sent": "Terkirim",
  "chat.guest": "Tamu",
  "chat.you": "Anda",

  // Notifications
  "notif.title": "Notifikasi",
  "notif.empty": "Tidak ada notifikasi baru.",
  "notif.allCaughtUp": "Semua sudah dibaca.",

  // Models
  "models.tabList": "Daftar Model",
  "models.tabUpload": "Upload Model (.h5/.keras)",
  "models.syncGpu": "Sinkronkan GPU",
  "models.newManual": "Tambah Manual",
};

const enDict: Dict = {
  // Navigation
  "nav.home": "Home",
  "nav.about": "About",
  "nav.research": "Research",
  "nav.join": "Join",
  "nav.login": "Sign In",
  "nav.logout": "Sign Out",
  "nav.dashboard": "Dashboard",
  "nav.users": "User Management",
  "nav.accessRequests": "Access Requests",
  "nav.messages": "Messages",
  "nav.news": "Research News",
  "nav.models": "Model Management",
  "nav.availableModels": "Available Models",
  "nav.predictions": "Predictions",
  "nav.storage": "Disk Management",
  "nav.queue": "Queue Monitor",
  "nav.account": "Account Settings",
  "nav.activity": "Activity Logs",
  "nav.myActivity": "My Activity",
  "nav.notifications": "Notifications",
  "nav.adminSection": "Administration",
  "nav.researchSection": "Research Workspace",
  "nav.workspace": "Workspace",
  "nav.mobileApp": "Mobile App (Android)",
  "nav.privacy": "Privacy Policy",

  // Roles & Common Actions
  "role.admin": "Administrator",
  "role.user": "Researcher",
  "common.search": "Search",
  "common.searchPlaceholder": "Search records…",
  "common.all": "All",
  "common.allRoles": "All roles",
  "common.active": "Active",
  "common.inactive": "Inactive",
  "common.published": "Published",
  "common.draft": "Draft",
  "common.pending": "Pending",
  "common.approved": "Approved",
  "common.rejected": "Rejected",
  "common.refresh": "Refresh",
  "common.loading": "Loading…",
  "common.save": "Save",
  "common.saving": "Saving…",
  "common.cancel": "Cancel",
  "common.close": "Close",
  "common.create": "Create",
  "common.edit": "Edit",
  "common.delete": "Delete",
  "common.details": "Details",
  "common.approve": "Approve",
  "common.reject": "Reject",
  "common.enable": "Enable",
  "common.disable": "Disable",
  "common.publish": "Publish",
  "common.hide": "Hide",
  "common.media": "Media",
  "common.health": "Health",
  "common.test": "Test",
  "common.photo": "Photo",
  "common.resetPassword": "Reset Password",
  "common.more": "More",
  "common.previous": "Prev",
  "common.next": "Next",
  "common.noRecords": "No records found.",
  "common.changePassword": "Change Password",
  "common.markRead": "Mark read",
  "common.markAllRead": "Mark all read",
  "common.viewAll": "View all",

  // Table Columns
  "col.firstName": "First Name",
  "col.lastName": "Last Name",
  "col.email": "Email",
  "col.phone": "Phone",
  "col.institution": "Institution",
  "col.role": "Role",
  "col.status": "Status",
  "col.lastLogin": "Last Login",
  "col.actions": "Actions",
  "col.reason": "Research Purpose",
  "col.createdAt": "Submitted",
  "col.reviewNote": "Note",
  "col.title": "Title",
  "col.summary": "Summary",
  "col.sortOrder": "Order",
  "col.publishedAt": "Published",
  "col.media": "Media",
  "col.name": "Model Name",
  "col.modelType": "Type",
  "col.version": "Version",
  "col.health": "Health",
  "col.endpoint": "Endpoint",
  "col.user": "User",
  "col.activityType": "Activity",
  "col.read": "Read",
  "col.jobId": "Job ID",
  "col.model": "Model",
  "col.queuePosition": "Queue Position",
  "col.lastHealthCheck": "Last Check",
  "col.healthReason": "Status Detail",
  "col.timestamp": "Time",

  // Queue Monitor
  "queue.healthy": "Queue healthy — worker active",
  "queue.stalled": "Queue stalled — check worker",
  "queue.running": "Currently Processing",
  "queue.waiting": "Waiting in Queue",
  "queue.empty": "No jobs are currently processing or waiting.",
  "queue.live": "Live (WebSocket)",
  "queue.reconnecting": "Reconnecting…",
  "queue.lastUpdated": "Updated",

  // Landing
  "landing.heroEyebrow": "BRIN · DeepCT-AI Platform",
  "landing.heroTitleA": "From CT data to the ",
  "landing.heroTitleB": "next discovery.",
  "landing.heroDesc": "BRIN multi-model deep learning portal for computed tomography research.",
  "landing.explore": "Explore Research",
  "landing.openWorkspace": "Open Workspace",
  "landing.aboutBadge": "About Platform",
  "landing.aboutTitle": "Faster, reproducible CT computation.",
  "landing.aboutDesc": "One portal for CT prediction, model comparison, and research collaboration.",
  "landing.joinCta": "Request Access",
  "landing.researchBadge": "Research News",
  "landing.researchTitle": "Publications & Updates",
  "landing.joinBadge": "Portal Access",
  "landing.joinTitle": "Request Researcher Account",
  "landing.joinHaveAccount": "Already have an account?",
  "landing.joinSignIn": "Sign in to workspace",
  "landing.formSubmit": "Submit Request",
  "landing.formSubmitting": "Submitting…",
  "landing.formSuccessTitle": "Request received",
  "landing.formAnother": "Submit another",

  // APK Modal
  "apk.badge": "Android Mobile App",
  "apk.title": "Download Mobile App?",
  "apk.availableCopy": "The latest DeepCT Android app.",
  "apk.compatibility": "This universal APK supports ARM Android devices and x86_64 Android emulators.",
  "apk.unavailableCopy": "APK is not available on the server yet.",
  "apk.version": "Version",
  "apk.releaseNumber": "Release number",
  "apk.updated": "Last updated",
  "apk.updateHint": "Already have the app? The installed version is shown under Account Settings. If it is missing or older than this one, download and install this APK. If Android refuses, uninstall the old app first. Your data stays on the server.",
  "apk.size": "Size",
  "apk.download": "Download APK (Phone & Emulator)",
  "apk.downloading": "Downloading…",

  // Messaging
  "chat.title": "Messages",
  "chat.newMessage": "New Message",
  "chat.supportThread": "IT Support",
  "chat.searchThreads": "Search conversations…",
  "chat.searchAccounts": "Search name or email…",
  "chat.all": "All",
  "chat.direct": "Direct",
  "chat.support": "Support",
  "chat.archived": "Archived",
  "chat.archive": "Archive",
  "chat.restore": "Restore",
  "chat.emptyInbox": "No conversations yet.",
  "chat.selectThread": "Select a conversation or start a new message.",
  "chat.placeholder": "Write a message…",
  "chat.send": "Send",
  "chat.pickAccount": "Choose Recipient",
  "chat.noAccounts": "No other active accounts found.",
  "chat.read": "Read",
  "chat.sent": "Sent",
  "chat.guest": "Guest",
  "chat.you": "You",

  // Notifications
  "notif.title": "Notifications",
  "notif.empty": "No new notifications.",
  "notif.allCaughtUp": "All caught up.",

  // Models
  "models.tabList": "Model List",
  "models.tabUpload": "Upload Model (.h5/.keras)",
  "models.syncGpu": "Sync GPU",
  "models.newManual": "Add Manual",
};

const dictionaries: Record<Locale, Dict> = { id: idDict, en: enDict };

type LocaleContextValue = {
  locale: Locale;
  setLocale: (next: Locale) => void;
  t: (key: string, fallback?: string) => string;
  tr: (idText: string, enText: string) => string;
};

const LocaleContext = createContext<LocaleContextValue>({
  locale: "id",
  setLocale: () => {},
  t: (key, fallback) => idDict[key] ?? fallback ?? key,
  tr: (idText) => idText,
});

export function LocaleProvider({ children }: { children: ReactNode }) {
  const [locale, setLocaleState] = useState<Locale>("id");

  useEffect(() => {
    let active = true;
    try {
      const saved = window.localStorage.getItem(LOCALE_STORAGE_KEY);
      if (saved === "id" || saved === "en") {
        document.documentElement.lang = saved;
        void Promise.resolve().then(() => {
          if (active) setLocaleState(saved);
        });
      }
    } catch {
      // Ignore storage failures in restricted contexts.
    }
    return () => {
      active = false;
    };
  }, []);

  const setLocale = useCallback((next: Locale) => {
    setLocaleState(next);
    try {
      window.localStorage.setItem(LOCALE_STORAGE_KEY, next);
      document.documentElement.lang = next;
    } catch {
      // Ignore storage errors.
    }
  }, []);

  const t = useCallback(
    (key: string, fallback?: string) =>
      dictionaries[locale][key] ?? dictionaries.id[key] ?? fallback ?? key,
    [locale],
  );

  const tr = useCallback(
    (idText: string, enText: string) => (locale === "id" ? idText : enText),
    [locale],
  );

  return (
    <LocaleContext.Provider value={{ locale, setLocale, t, tr }}>
      {children}
    </LocaleContext.Provider>
  );
}

export function useLocale() {
  return useContext(LocaleContext);
}

export function LanguageToggle({ light = false }: { light?: boolean }) {
  const { locale, setLocale } = useLocale();
  return (
    <div
      className={`lang-toggle${light ? " lang-toggle--light" : ""}`}
      role="group"
      aria-label="Language"
    >
      <button
        type="button"
        className={locale === "id" ? "is-active" : ""}
        aria-pressed={locale === "id"}
        onClick={() => setLocale("id")}
      >
        ID
      </button>
      <button
        type="button"
        className={locale === "en" ? "is-active" : ""}
        aria-pressed={locale === "en"}
        onClick={() => setLocale("en")}
      >
        EN
      </button>
    </div>
  );
}
