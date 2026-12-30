"use client";

import Link from "next/link";
import { Brand } from "@/components/brand";
import { CreatorCredit } from "@/components/creator-credit";
import { CtIllustration } from "@/components/ct-illustration";
import { JoinForm } from "@/components/join-form";
import { NewsShowcase } from "@/components/news-showcase";
import { SiteHeader } from "@/components/site-header";
import { UiIcon, type IconName } from "@/components/ui-icon";
import { LanguageToggle, useLocale } from "@/lib/i18n";
import type { NewsPost } from "@/lib/types";

export function LandingContent({ posts }: { posts: NewsPost[] }) {
  const { locale, t } = useLocale();
  const isId = locale === "id";

  const capabilities: Array<{ icon: IconName; title: string; description: string }> = isId
    ? [
        { icon: "prediction", title: "Analisis CT Multi-Model", description: "Jalankan model deep learning tervalidasi pada dataset tomografi." },
        { icon: "model", title: "Perbandingan Model", description: "Bandingkan arsitektur model pada dataset yang sama." },
        { icon: "shield", title: "Akses Terkelola", description: "Akun peneliti dan admin terverifikasi institusi BRIN." },
        { icon: "activity", title: "Jejak Reproduksibel", description: "Pantau antrean, metrik, dan bukti hasil secara terstruktur." },
      ]
    : [
        { icon: "prediction", title: "Multi-Model CT Analysis", description: "Run validated deep learning models on tomographic datasets." },
        { icon: "model", title: "Model Comparison", description: "Compare model architectures on the same dataset." },
        { icon: "shield", title: "Governed Access", description: "Institutionally verified researcher and admin accounts." },
        { icon: "activity", title: "Traceable Results", description: "Track queue status, metrics, and verifiable evidence." },
      ];

  const steps: ReadonlyArray<readonly [IconName, string]> = isId
    ? [
        ["database", "Unggah dataset"],
        ["model", "Pilih model"],
        ["workflow", "Pantau antrean"],
        ["shield", "Unduh hasil"],
      ]
    : [
        ["database", "Upload dataset"],
        ["model", "Select model"],
        ["workflow", "Monitor queue"],
        ["shield", "Download result"],
      ];

  return (
    <>
      <SiteHeader />
      <div className="bl-language-bar">
        <div className="bl-container">
          <LanguageToggle />
        </div>
      </div>
      <main>
        <section className="bl-hero" id="home" aria-labelledby="hero-title">
          <div className="bl-container bl-hero__inner">
            <div className="bl-hero__copy">
              <span className="bl-hero__eyebrow" data-hero-reveal>{t("landing.heroEyebrow")}</span>
              <h1 id="hero-title" data-hero-reveal>
                {t("landing.heroTitleA")}
                <span>{t("landing.heroTitleB")}</span>
              </h1>
              <p data-hero-reveal>{t("landing.heroDesc")}</p>
              <div className="bl-hero__actions" data-hero-reveal>
                <a className="bl-button bl-button--white" href="#research">
                  {t("landing.explore")} <UiIcon name="arrow" size={15} />
                </a>
                <Link className="bl-workspace-link" href="/login">
                  {t("landing.openWorkspace")} <UiIcon name="arrow" size={15} />
                </Link>
              </div>
              <div className="bl-hero__tags" data-hero-reveal>
                <span>{isId ? "Tomografi Multi-Modal" : "Multi-Modal Tomography"}</span>
                <i aria-hidden="true" />
                <span>{isId ? "Deep Learning Multi-Model" : "Multi-Model Deep Learning"}</span>
              </div>
            </div>
            <div className="bl-hero__art" data-hero-card><CtIllustration /></div>
          </div>
          <svg className="bl-waves" xmlns="http://www.w3.org/2000/svg" viewBox="0 24 150 28" preserveAspectRatio="none" aria-hidden="true">
            <defs><path id="brin-wave" d="M-160 44c30 0 58-18 88-18s58 18 88 18 58-18 88-18 58 18 88 18v44h-352z" /></defs>
            <g className="bl-wave bl-wave--back"><use href="#brin-wave" x="50" y="3" /></g>
            <g className="bl-wave bl-wave--middle"><use href="#brin-wave" x="50" y="0" /></g>
            <g className="bl-wave bl-wave--front"><use href="#brin-wave" x="50" y="9" /></g>
          </svg>
        </section>

        <section className="bl-section bl-about" id="about" aria-labelledby="about-title">
          <div className="bl-container bl-about__layout">
            <div className="bl-about__copy" data-reveal>
              <span className="bl-label">{t("landing.aboutBadge")}</span>
              <h2 id="about-title">{t("landing.aboutTitle")}</h2>
              <p>{t("landing.aboutDesc")}</p>
              <a className="bl-button" href="#join">
                {t("landing.joinCta")} <UiIcon name="arrow" size={15} />
              </a>
            </div>
            <div className="bl-icon-boxes">
              {capabilities.map(({ icon, title, description }) => (
                <article className="bl-icon-box" key={title} data-reveal>
                  <span className="bl-icon-box__icon"><UiIcon name={icon} size={20} /></span>
                  <h3>{title}</h3>
                  <p>{description}</p>
                </article>
              ))}
            </div>
          </div>
          <div className="bl-container bl-feature-strip" aria-label="Workflow" data-reveal>
            {steps.map(([icon, label], index) => (
              <div key={label}>
                <UiIcon name={icon} size={18} />
                <span>{label}</span>
                <small>{String(index + 1).padStart(2, "0")}</small>
              </div>
            ))}
          </div>
        </section>

        <section className="bl-section bl-research" id="research" aria-labelledby="research-title">
          <div className="bl-container">
            <header className="bl-section-title" data-reveal>
              <span>{t("landing.researchBadge")}</span>
              <h2 id="research-title">{t("landing.researchTitle")}</h2>
            </header>
            <div data-reveal><NewsShowcase posts={posts} /></div>
          </div>
        </section>

        <section className="bl-section bl-join" id="join" aria-labelledby="join-title">
          <div className="bl-container">
            <header className="bl-section-title" data-reveal>
              <span>{t("landing.joinBadge")}</span>
              <h2 id="join-title">{t("landing.joinTitle")}</h2>
            </header>
            <div className="bl-join__layout">
              <div className="bl-join__copy" data-reveal>
                <div className="bl-contact-item">
                  <span><UiIcon name="users" size={20} /></span>
                  <div>
                    <h4>{isId ? "Komunitas Riset" : "Research Community"}</h4>
                    <p>{isId ? "Peneliti BRIN & mitra akademik" : "BRIN & academic partners"}</p>
                  </div>
                </div>
                <div className="bl-contact-item">
                  <span><UiIcon name="shield" size={20} /></span>
                  <div>
                    <h4>{isId ? "Verifikasi Admin" : "Reviewed Access"}</h4>
                    <p>{isId ? "Akun diterbitkan oleh tim admin" : "Accounts issued by administrators"}</p>
                  </div>
                </div>
                <div className="bl-join__login">
                  <p>{t("landing.joinHaveAccount")}</p>
                  <Link href="/login">
                    {t("landing.joinSignIn")} <UiIcon name="arrow" size={14} />
                  </Link>
                </div>
              </div>
              <div className="bl-join__form" data-reveal>
                <h3>{t("landing.joinTitle")}</h3>
                <JoinForm />
              </div>
            </div>
          </div>
        </section>
      </main>
      <footer className="bl-footer">
        <div className="bl-container bl-footer__main">
          <Brand />
          <nav aria-label="Footer links">
            <a href="#research">{t("nav.research")}</a>
            <Link href="/request-access">{t("landing.joinCta")}</Link>
            <Link href="/privacy-policy">{t("nav.privacy")}</Link>
            <Link href="/login">{t("nav.workspace")}</Link>
          </nav>
        </div>
        <div className="bl-container bl-footer__bottom">
          <p>© {new Date().getFullYear()} BRIN · DeepCT-AI v1.0</p>
          <CreatorCredit />
        </div>
      </footer>
    </>
  );
}
