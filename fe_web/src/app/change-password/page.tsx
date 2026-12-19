import type { Metadata } from "next";
import { PortalHeading } from "@/components/localized-text";
import { PasswordForm } from "@/components/password-form";
import { LanguageToggle } from "@/lib/i18n";
import { requireUser } from "@/lib/api";

export const metadata: Metadata = { title: "Change password" };

export default async function ChangePasswordPage() {
  await requireUser();

  return (
    <main className="portal-content">
      <div className="module-actions" style={{ justifyContent: "space-between", alignItems: "flex-start" }}>
        <PortalHeading
          eyebrowId="Keamanan Akun"
          eyebrowEn="Account Security"
          titleId="Ubah Kata Sandi"
          titleEn="Change your password"
          descId="Atur kata sandi pribadi sebelum melanjutkan ke workspace riset."
          descEn="Set a private password before opening the rest of your research workspace."
        />
        <LanguageToggle />
      </div>
      <PasswordForm />
    </main>
  );
}
