import type { Metadata } from "next";
import { Nunito_Sans } from "next/font/google";
import type { ReactNode } from "react";
import { ConnectionStatus } from "@/components/connection-status";
import { DownloadNotificationCenter } from "@/components/download-notifications";
import { LocaleProvider } from "@/lib/i18n";
import "./globals.css";

const avenirFallback = Nunito_Sans({
  subsets: ["latin"],
  weight: ["400", "500", "600"],
  variable: "--font-avenir-fallback",
  display: "swap",
});

export const metadata: Metadata = {
  metadataBase: new URL(process.env.NEXT_PUBLIC_SITE_URL ?? "http://localhost:3000"),
  title: {
    default: "BRIN DeepCT-AI Platform",
    template: "%s | BRIN DeepCT-AI Platform",
  },
  description:
    "Platform DeepCT-AI BRIN untuk riset tomografi berbasis deep learning multi-model.",
  icons: { icon: "/assets/BRIN_Logo.ico" },
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="id" className={avenirFallback.variable}>
      <body>
        <LocaleProvider>
          <ConnectionStatus />
          <DownloadNotificationCenter />
          {children}
        </LocaleProvider>
      </body>
    </html>
  );
}
