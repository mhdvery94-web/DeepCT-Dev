import { cookies } from "next/headers";
import { NextResponse, type NextRequest } from "next/server";
import { apiUrl, publicApiBaseUrl } from "@/lib/api";
import { AUTH_COOKIE_NAME } from "@/lib/auth-constants";
import { buildPredictionDownload } from "@/lib/prediction-download";
import { sayTo } from "@/lib/locale-text";
import { hasTrustedOrigin } from "@/lib/request-security";

const METHODS_WITHOUT_BODY = new Set(["GET", "HEAD"]);
const MUTATING_METHODS = new Set(["POST", "PUT", "PATCH", "DELETE"]);
const REQUEST_HEADERS = [
  "accept",
  "accept-language",
  "content-length",
  "content-type",
  "range",
  "if-none-match",
  "if-modified-since",
  "content-range",
  "x-forwarded-for",
  "x-real-ip",
];
const RESPONSE_HEADERS = [
  "accept-ranges",
  "cache-control",
  "content-disposition",
  "content-language",
  "content-length",
  "content-range",
  "content-type",
  "etag",
  "retry-after",
  "last-modified",
  "x-checksum-md5",
];

function buildPath(segments: string[]): string {
  return `/${segments.map((segment) => encodeURIComponent(segment)).join("/")}`;
}

async function handler(
  request: NextRequest,
  context: { params: Promise<{ path: string[] }> },
) {
  if (MUTATING_METHODS.has(request.method) && !hasTrustedOrigin(request)) {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Asal permintaan tidak diizinkan.", "The request origin is not allowed.") },
      { status: 403 },
    );
  }

  const { path } = await context.params;

  const headers = new Headers();
  headers.set("accept", "application/json");
  for (const name of REQUEST_HEADERS) {
    const value = request.headers.get(name);
    if (value) headers.set(name, value);
  }
  const forwardedFor = request.headers.get("x-forwarded-for") || request.headers.get("x-real-ip");
  if (forwardedFor && !headers.has("x-forwarded-for")) {
    headers.set("x-forwarded-for", forwardedFor);
  }

  const token = (await cookies()).get(AUTH_COOKIE_NAME)?.value;
  if (token) headers.set("authorization", `Bearer ${token}`);

  const init: RequestInit & { duplex?: "half" } = {
    method: request.method,
    headers,
    cache: "no-store",
    redirect: "manual",
    signal: request.signal,
  };

  if (!METHODS_WITHOUT_BODY.has(request.method)) {
    init.body = request.body;
    init.duplex = "half";
  }

  try {
    // Redirect large artifacts to a short-lived Laravel URL instead of
    // streaming gigabytes through Vercel's function response limit.
    const resourcePath = buildPath(path);
    const predictionDownload = resourcePath.match(/^\/predictions\/(\d+)\/download\/(results|complete)$/);
    if (request.method === "GET" && predictionDownload) {
      const linkPath = `/predictions/${predictionDownload[1]}/download-link?kind=${predictionDownload[2]}`;
      const linkResponse = await fetch(apiUrl(linkPath), { headers, cache: "no-store" });
      const payload = await linkResponse.json();
      if (!linkResponse.ok) return NextResponse.json(payload, { status: linkResponse.status });
      const download = buildPredictionDownload(publicApiBaseUrl(request), payload?.data?.path, predictionDownload[1], predictionDownload[2]);
      if (request.nextUrl.searchParams.get("prepare") === "1") {
        return NextResponse.json({ success: true, data: download }, { headers: { "cache-control": "no-store" } });
      }
      return NextResponse.redirect(download.url, 307);
    }
    const target = new URL(apiUrl(buildPath(path)));
    target.search = request.nextUrl.search;
    const upstream = await fetch(target, init);
    const responseHeaders = new Headers();
    for (const name of RESPONSE_HEADERS) {
      const value = upstream.headers.get(name);
      if (value) responseHeaders.set(name, value);
    }

    return new Response(upstream.body, {
      status: upstream.status,
      statusText: upstream.statusText,
      headers: responseHeaders,
    });
  } catch {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Server sedang tidak dapat dijangkau. Coba beberapa saat lagi.", "The server cannot be reached right now. Please try again in a moment.") },
      { status: 502 },
    );
  }
}

export const GET = handler;
export const POST = handler;
export const PUT = handler;
export const PATCH = handler;
export const DELETE = handler;
export const HEAD = handler;
