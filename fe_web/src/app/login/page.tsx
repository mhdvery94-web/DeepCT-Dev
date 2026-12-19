import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { Brand } from "@/components/brand";
import { ConnectionStatusDot } from "@/components/connection-status";
import { Tr } from "@/components/localized-text";
import { LoginForm } from "@/components/login-form";
import { LanguageToggle } from "@/lib/i18n";
import { getCurrentUser } from "@/lib/api";

export const metadata: Metadata = { title: "Login" };

function safeNextPath(value?: string): string {
  if (!value?.startsWith("/") || value.startsWith("//") || /[\\\x00-\x1f]/.test(value)) return "/dashboard";
  return value;
}

export default async function LoginPage({
  searchParams,
}: {
  searchParams: Promise<{ next?: string }>;
}) {
  const user = await getCurrentUser();
  if (user) redirect(user.must_change_password ? "/change-password" : "/dashboard");
  const params = await searchParams;

  return (
    <main className="auth-page">
      <section className="auth-copy">
        <Brand />
        <div className="auth-copy__body">
          <span className="eyebrow eyebrow--light">BRIN · DeepCT-AI v1.0</span>
          <h1>
            <Tr
              id="Ruang Riset CT Deep Learning Multi-Model."
              en="Multi-Model CT Research Workspace."
            />
          </h1>
        </div>
        <p className="auth-copy__footer">Badan Riset dan Inovasi Nasional · 2026</p>
      </section>
      <section className="auth-panel">
        <div className="auth-card">
          <div className="module-actions" style={{ justifyContent: "space-between", marginBottom: 8 }}>
            <Link className="auth-card__back" href="/">
              ← <Tr id="Beranda" en="Home" />
            </Link>
            <div style={{ display: "inline-flex", alignItems: "center", gap: 6 }}>
              <ConnectionStatusDot />
              <LanguageToggle />
            </div>
          </div>
          <h2>DeepCT-AI</h2>
          <LoginForm nextPath={safeNextPath(params.next)} />
          <div className="auth-actions">
            <Link className="button button--secondary button--wide" href="/request-access">
              <Tr id="Ajukan Akses" en="Request Access" />
            </Link>
            <Link href="/reset-password">
              <Tr id="Reset Kata Sandi" en="Reset Password" />
            </Link>
          </div>
          <div className="auth-card__footer">
            <p className="auth-privacy-link">
              <Link href="/privacy-policy">
                <Tr id="Kebijakan Privasi" en="Privacy Policy" />
              </Link>
            </p>
          </div>
        </div>
      </section>
    </main>
  );
}
