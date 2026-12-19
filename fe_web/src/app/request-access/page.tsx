import Link from "next/link";
import { JoinForm } from "@/components/join-form";
import { Brand } from "@/components/brand";
import { Tr } from "@/components/localized-text";
import { LanguageToggle } from "@/lib/i18n";

export const metadata = { title: "Request research access" };

export default function RequestAccessPage() {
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
        <h1><Tr id="Ajukan Akses Riset" en="Request research access" /></h1>
        <p>
          <Tr
            id="Lengkapi data riset Anda. Administrator akan meninjau permintaan Anda."
            en="Tell us about your research. An administrator will review your request."
          />
        </p>
        <JoinForm />
      </section>
    </main>
  );
}
