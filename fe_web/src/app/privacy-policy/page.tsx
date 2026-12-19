import type { Metadata } from "next";
import Link from "next/link";
import { Brand } from "@/components/brand";
import { Tr } from "@/components/localized-text";
import { LanguageToggle } from "@/lib/i18n";

export const metadata: Metadata = {
  title: "Kebijakan Privasi",
  description:
    "Kebijakan privasi dan tata kelola perlindungan data pribadi pada BRIN DeepCT AI Platform (web dan aplikasi mobile).",
};

export default function PrivacyPolicyPage() {
  return (
    <main className="research-article">
      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 16, marginBottom: 28, flexWrap: "wrap" }}>
        <Link className="text-link" href="/" style={{ marginBottom: 0 }}>
          ← <Tr id="Kembali ke beranda" en="Back to home" />
        </Link>
        <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
          <LanguageToggle />
          <Brand compact />
        </div>
      </div>

      <article>
        <span className="eyebrow">
          <Tr id="Tata Kelola Data · UU PDP No. 27/2022" en="Data Governance · Indonesia PDP Law No. 27/2022" />
        </span>
        <h1><Tr id="Kebijakan Privasi" en="Privacy Policy" /></h1>
        <time dateTime="2026-12-15">
          <Tr id="Terakhir diperbarui: 15 Desember 2026" en="Last updated: December 15, 2026" />
        </time>

        <p className="research-article__summary">
          <Tr
            id="Kebijakan Privasi ini menjelaskan bagaimana BRIN DeepCT AI Platform (portal web dan aplikasi mobile Android) mengumpulkan, menggunakan, menyimpan, dan melindungi data pribadi serta data riset pengguna."
            en="This Privacy Policy explains how the BRIN DeepCT AI Platform (web portal and Android mobile app) collects, uses, stores, and protects user personal and research data."
          />
        </p>

        <div className="research-article__body">
          <h2><Tr id="1. Ruang Lingkup & Pengendali Data" en="1. Scope & Data Controller" /></h2>
          <p>
            <Tr
              id="Layanan ini dikelola untuk mendukung kegiatan riset pencitraan tomografi komputasi dan komputasi deep learning multi-model di lingkungan Badan Riset dan Inovasi Nasional (BRIN) bersama mitra akademik yang disetujui."
              en="This service supports computed tomography imaging research and multi-model deep learning workflows at the National Research and Innovation Agency (BRIN) with approved academic partners."
            />
          </p>

          <h2><Tr id="2. Data yang Dikumpulkan" en="2. Data Collected" /></h2>
          <ul>
            <li>
              <strong><Tr id="Identitas & kontak akun:" en="Account identity & contact:" /></strong>{" "}
              <Tr
                id="nama depan, nama belakang, alamat email institusional, nomor telepon, dan departemen/institusi."
                en="first name, last name, institutional email address, phone number, and department/institution."
              />
            </li>
            <li>
              <strong><Tr id="Permintaan akses & dukungan:" en="Access requests & support:" /></strong>{" "}
              <Tr
                id="tujuan riset (opsional) serta pesan komunikasi dengan administrator TI."
                en="optional research purpose and support correspondence with IT administrators."
              />
            </li>
            <li>
              <strong><Tr id="Data riset & model:" en="Research & model data:" /></strong>{" "}
              <Tr
                id="berkas citra CT (TIFF/ZIP), hasil prediksi, metrik evaluasi, dan bobot model (.h5/.keras) yang diunggah oleh pengguna berwenang."
                en="CT imaging files (TIFF/ZIP), prediction outputs, evaluation metrics, and model weights (.h5/.keras) uploaded by authorized users."
              />
            </li>
            <li>
              <strong><Tr id="Log keamanan & sesi:" en="Security & session logs:" /></strong>{" "}
              <Tr
                id="waktu login terakhir, alamat IP permintaan publik, dan catatan aktivitas audit untuk keamanan sistem."
                en="last login time, public request IP addresses, and audit activity logs for system security."
              />
            </li>
          </ul>

          <h2><Tr id="3. Tujuan Pemrosesan Data" en="3. Purpose of Processing" /></h2>
          <ul>
            <li><Tr id="Memverifikasi kelayakan peneliti dan menerbitkan akun akses institusional." en="Verifying researcher eligibility and issuing institutional portal accounts." /></li>
            <li><Tr id="Memverifikasi permintaan reset kata sandi melalui nomor telepon yang terdaftar." en="Verifying password reset requests via registered phone numbers." /></li>
            <li><Tr id="Menjalankan antrean inferensi deep learning pada server internal BRIN dan menampilkan riwayat hasil." en="Running deep learning inference queues on internal BRIN servers and presenting traceable history." /></li>
            <li><Tr id="Menjaga keamanan infrastruktur, stabilitas layanan, dan jejak audit penelitian." en="Maintaining infrastructure security, service reliability, and research audit trails." /></li>
          </ul>

          <h2><Tr id="4. Penyimpanan, Retensi & Keamanan" en="4. Storage, Retention & Security" /></h2>
          <p>
            <Tr
              id="Seluruh data akun, hasil komputasi, dan berkas citra diproses di infrastruktur internal BRIN. Kata sandi di-hash satu arah, sesi web dilindungi cookie HttpOnly, dan hasil komputasi besar memiliki retensi terbatas. Data pribadi tidak pernah diperjualbelikan atau dibagikan ke pihak ketiga komersial."
              en="All account data, computation results, and imaging files are processed on internal BRIN infrastructure. Passwords are one-way hashed, web sessions use HttpOnly cookies, and large outputs follow retention policies. Personal data is never sold or shared with commercial third parties."
            />
          </p>

          <h2><Tr id="5. Hak Subjek Data" en="5. User Rights" /></h2>
          <p>
            <Tr
              id="Sesuai UU No. 27 Tahun 2022 (UU PDP), setiap pengguna berhak meminta pembaruan profil, penghapusan foto profil, atau penonaktifan akun melalui Dukungan IT atau administrator sistem."
              en="Under Law No. 27/2022 (UU PDP), users may request profile updates, profile photo deletion, or account deactivation through IT Support or the system administrator."
            />
          </p>

          <h2><Tr id="6. Kontak Administrator" en="6. Administrator Contact" /></h2>
          <p>
            <Tr
              id="Pertanyaan terkait privasi atau penghapusan data dapat disampaikan melalui kanal dukungan resmi setelah masuk ke "
              en="Questions regarding privacy or data removal may be submitted through official support channels after signing in to "
            />
            <Link href="/login">Workspace BRIN DeepCT AI</Link>.
          </p>
        </div>
      </article>
    </main>
  );
}
