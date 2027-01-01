import { NextResponse } from "next/server";
import { apiRequest, ApiError } from "@/lib/api";
import { AUTH_COOKIE_NAME, AUTH_MAX_AGE_SECONDS } from "@/lib/auth-constants";
import { requestLocale, sayTo } from "@/lib/locale-text";
import { hasTrustedOrigin } from "@/lib/request-security";
import type { ApiEnvelope, DeepCtUser } from "@/lib/types";

type LoginPayload = ApiEnvelope<{ user: DeepCtUser; token: string }>;

export async function POST(request: Request) {
  if (!hasTrustedOrigin(request)) {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Asal permintaan tidak diizinkan.", "The request origin is not allowed.") },
      { status: 403 },
    );
  }

  if (!request.headers.get("content-type")?.includes("application/json")) {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Format permintaan tidak didukung.", "Unsupported request format.") },
      { status: 415 },
    );
  }

  const body: unknown = await request.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Data login tidak valid.", "The sign-in data is not valid.") },
      { status: 400 },
    );
  }

  const { email, password } = body as Record<string, unknown>;
  if (typeof email !== "string" || typeof password !== "string") {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Email dan kata sandi wajib diisi.", "Email and password are required.") },
      { status: 422 },
    );
  }

  try {
    const payload = await apiRequest<LoginPayload>("/login", {
      method: "POST",
      cache: "no-store",
      headers: {
        "Content-Type": "application/json",
        "Accept-Language": requestLocale(request),
        ...(request.headers.get("x-forwarded-for") ? { "x-forwarded-for": request.headers.get("x-forwarded-for")! } : {}),
      },
      body: JSON.stringify({ email: email.trim(), password }),
    });

    const response = NextResponse.json({
      success: true,
      message: payload.message ?? sayTo(request, "Login berhasil.", "Signed in successfully."),
      data: { user: payload.data.user },
    });

    const forwardedProto = request.headers.get("x-forwarded-proto")?.split(",")[0].trim();
    const isHttps = forwardedProto ? forwardedProto === "https" : new URL(request.url).protocol === "https:";

    response.cookies.set(AUTH_COOKIE_NAME, payload.data.token, {
      httpOnly: true,
      secure: isHttps,
      sameSite: "lax",
      path: "/",
      maxAge: AUTH_MAX_AGE_SECONDS,
      priority: "high",
    });

    return response;
  } catch (error) {
    const status = error instanceof ApiError ? error.status : 502;
    const message =
      error instanceof ApiError
        ? error.message
        : sayTo(request, "Server sedang tidak dapat dijangkau. Coba beberapa saat lagi.", "The server cannot be reached right now. Please try again in a moment.");

    const headers = error instanceof ApiError && error.retryAfter ? { "Retry-After": error.retryAfter } : undefined;
    return NextResponse.json({ success: false, message }, { status, headers });
  }
}
