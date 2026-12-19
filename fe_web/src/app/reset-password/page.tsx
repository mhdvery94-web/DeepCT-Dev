import Link from "next/link";
import { Brand } from "@/components/brand";
import { Tr } from "@/components/localized-text";
import { ResetRequestForm } from "@/components/reset-request-form";
import { LanguageToggle } from "@/lib/i18n";

export const metadata = { title: "Reset password" };

export default function ResetPasswordPage() {
  return (
    <main className="public-form-page">
      <Brand />
      <section className="auth-card">
        <div className="module-actions" style={{ justifyContent: "space-between", marginBottom: 8 }}>
          <Link className="auth-card__back" href="/login">
            ← <Tr id="Kembali ke masuk" en="Back to login" />
          </Link>
          <LanguageToggle />
        </div>
        <h1><Tr id="Reset Kata Sandi" en="Reset password" /></h1>
        <p>
          <Tr
            id="Masukkan email dan nomor telepon terdaftar. Permintaan yang cocok akan diverifikasi administrator."
            en="Enter your registered email and phone number. Matching requests are reviewed by the administrator."
          />
        </p>
        <ResetRequestForm />
      </section>
    </main>
  );
}
