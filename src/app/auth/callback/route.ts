import { NextResponse, type NextRequest } from "next/server";
import type { EmailOtpType } from "@supabase/supabase-js";
import { supabaseServer } from "@/lib/supabase/server";

/**
 * Landing point for the password reset email. Supports both link styles:
 *  - ?code=…                    (default Supabase template, PKCE)
 *  - ?token_hash=…&type=recovery (custom template using {{ .TokenHash }}; works on any device)
 */
export async function GET(request: NextRequest) {
  const url = request.nextUrl;
  const code = url.searchParams.get("code");
  const tokenHash = url.searchParams.get("token_hash");
  const type = (url.searchParams.get("type") ?? "recovery") as EmailOtpType;
  const sb = await supabaseServer();

  let error: { message: string } | null = null;
  if (tokenHash) ({ error } = await sb.auth.verifyOtp({ token_hash: tokenHash, type }));
  else if (code) ({ error } = await sb.auth.exchangeCodeForSession(code));
  else error = { message: url.searchParams.get("error_description") ?? "missing code" };

  if (error) {
    const msg = "That reset link is invalid or has expired. Request a new one and open it in the same browser.";
    return NextResponse.redirect(new URL(`/login/forgot?error=${encodeURIComponent(msg)}`, request.url), { status: 303 });
  }
  return NextResponse.redirect(new URL("/login/reset", request.url), { status: 303 });
}
