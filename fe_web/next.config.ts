import type { NextConfig } from "next";

const internalApiOrigin = (
  process.env.LARAVEL_API_BASE_URL ??
  process.env.RASPI_API_BASE_URL ??
  "http://127.0.0.1:8000"
).trim().replace(/\/+$/, "").replace(/\/api$/, "");

const isProduction = process.env.NODE_ENV === "production";

// Browsers reach Laravel through this server, so its internal address belongs
// in the policy only while developing.
const extraConnectSources = [
  isProduction ? "" : internalApiOrigin,
  (process.env.PUBLIC_API_BASE_URL ?? "").trim().replace(/\/+$/, "").replace(/\/api$/, ""),
]
  .filter((origin) => /^https?:\/\//i.test(origin))
  .filter((origin, index, arr) => arr.indexOf(origin) === index)
  .join(" ");

const connectSrcDirective = extraConnectSources
  ? `connect-src 'self' https: wss: ${extraConnectSources}`
  : "connect-src 'self' https: wss:";

const nextConfig: NextConfig = {
  poweredByHeader: false,
  agentRules: false,
  async rewrites() {
    return {
      afterFiles: [
        {
          source: "/api/downloads/:path*",
          destination: `${internalApiOrigin}/api/downloads/:path*`,
        },
        {
          source: "/api/news/:id/image",
          destination: `${internalApiOrigin}/api/news/:id/image`,
        },
        {
          source: "/api/news/:id/video",
          destination: `${internalApiOrigin}/api/news/:id/video`,
        },
        {
          source: "/api/mobile-app/:path*",
          destination: `${internalApiOrigin}/api/mobile-app/:path*`,
        },
        {
          source: "/api/health",
          destination: `${internalApiOrigin}/api/health`,
        },
      ],
    };
  },
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          ...(isProduction
            ? [{ key: "Strict-Transport-Security", value: "max-age=31536000" }]
            : []),
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "X-Frame-Options", value: "DENY" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          { key: "Cross-Origin-Opener-Policy", value: "same-origin" },
          { key: "Cross-Origin-Resource-Policy", value: "same-origin" },
          {
            key: "Content-Security-Policy",
            value: `default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; font-src 'self' data:; ${connectSrcDirective}; frame-ancestors 'none'; base-uri 'self'; form-action 'self'`,
          },
          {
            key: "Permissions-Policy",
            value: "camera=(), microphone=(), geolocation=()",
          },
        ],
      },
    ];
  },
};

export default nextConfig;
