import Link from "next/link";
import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { isLive } from "@/lib/supabase/env";
import { supabaseServer } from "@/lib/supabase/server";
import { AuthCard, AuthError, AuthNotice } from "@/components/auth/auth-card";

export const metadata = { title: "Reset password" };

async function sendReset(formData: FormData) {
  "use server";
  const email = String(formData.get("email") ?? "").trim();
  if (!email) redirect("/login/forgot?error=" + encodeURIComponent("Enter your email."));
  const h = await headers();
  const host = h.get("x-forwarded-host") ?? h.get("host");
  const proto = h.get("x-forwarded-proto") ?? (host?.startsWith("localhost") ? "http" : "https");
  const sb = await supabaseServer();
  const { error } = await sb.auth.resetPasswordForEmail(email, { redirectTo: `${proto}://${host}/auth/callback` });
  // Only rate limits are worth showing: never reveal whether an account exists.
  if (error && (error.status === 429 || /rate limit/i.test(error.message))) {
    redirect("/login/forgot?error=" + encodeURIComponent("Too many reset emails were sent. Wait a few minutes and try again."));
  }
  redirect("/login/forgot?sent=1");
}

export default async function ForgotPage({ searchParams }: { searchParams: Promise<{ error?: string; sent?: string }> }) {
  if (!isLive) redirect("/");
  const { error, sent } = await searchParams;
  return (
    <AuthCard title="Reset your password" subtitle="We'll email you a link to set a new one.">
      {sent ? (
        <>
          <AuthNotice>If that email belongs to a squad account, a reset link is on its way. Open it on this device, in this browser.</AuthNotice>
          <Link href="/login" className="btn-primary h-10 w-full justify-center text-[14px]">Back to sign in</Link>
        </>
      ) : (
        <form action={sendReset}>
          <label className="label" htmlFor="email">Email</label>
          <input id="email" name="email" type="email" required autoComplete="email" autoCapitalize="none" className="input mb-5 h-10" placeholder="name@studio.com" />
          {error && <AuthError>{error}</AuthError>}
          <button className="btn-primary h-10 w-full justify-center text-[14px]">Send reset link</button>
        </form>
      )}
      {!sent && (
        <p className="mt-6 text-[12px] text-ink-3">
          Remembered it? <Link href="/login" className="text-ink-2 underline underline-offset-2">Sign in</Link>
        </p>
      )}
    </AuthCard>
  );
}
