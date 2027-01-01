import { cookies } from "next/headers";
import { NextResponse } from "next/server";
import { apiRequest } from "@/lib/api";
import { AUTH_COOKIE_NAME } from "@/lib/auth-constants";
import { sayTo } from "@/lib/locale-text";
import { hasTrustedOrigin } from "@/lib/request-security";

export async function POST(request: Request) {
  if (!hasTrustedOrigin(request)) {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Asal permintaan tidak diizinkan.", "The request origin is not allowed.") },
      { status: 403 },
    );
  }

  const cookieStore = await cookies();
  const token = cookieStore.get(AUTH_COOKIE_NAME)?.value;

  if (token) {
    await apiRequest("/logout", { method: "POST", cache: "no-store" }, token).catch(
      () => null,
    );
  }

  const response = NextResponse.json({ success: true, message: sayTo(request, "Logout berhasil.", "Signed out successfully.") });
  response.cookies.set(AUTH_COOKIE_NAME, "", {
    httpOnly: true,
    secure: (request.headers.get("x-forwarded-proto")?.split(",")[0].trim() ?? new URL(request.url).protocol.replace(":", "")) === "https",
    sameSite: "lax",
    path: "/",
    maxAge: 0,
  });
  return response;
}
