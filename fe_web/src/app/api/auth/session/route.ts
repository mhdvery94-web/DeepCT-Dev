import { NextResponse } from "next/server";
import { getCurrentUser } from "@/lib/api";
import { sayTo } from "@/lib/locale-text";

export async function GET(request: Request) {
  const user = await getCurrentUser();
  if (!user) {
    return NextResponse.json(
      { success: false, message: sayTo(request, "Sesi tidak aktif.", "No active session.") },
      { status: 401 },
    );
  }

  return NextResponse.json({ success: true, data: { user } });
}
