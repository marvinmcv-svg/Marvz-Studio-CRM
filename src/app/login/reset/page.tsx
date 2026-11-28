import Link from "next/link";
import { redirect } from "next/navigation";
import { isLive } from "@/lib/supabase/env";
import { supabaseServer } from "@/lib/supabase/server";
import { AuthCard, AuthError } from "@/components/auth/auth-card";

export const metadata = { title: "Set new password" };

const MIN = 8;

async function setPassword(formData: FormData) {
  "use server";
  const password = String(formData.get("password") ?? "");
  const confirm = String(formData.get("confirm") ?? "");
  const fail = (m: string) => redirect("/login/reset?error=" + encodeURIComponent(m));
  if (password.length < MIN) fail(`Use at least ${MIN} characters.`);
  if (password !== confirm) fail("The two passwords don't match.");
  const sb = await supabaseServer();
  const { data: { user } } = await sb.auth.getUser();
  if (!user) redirect("/login/forgot?error=" + encodeURIComponent("Your reset session expired. Request a new link."));
  const { error } = await sb.auth.updateUser({ password });
  if (error) fail(error.message);
  redirect("/");
}

export default async function ResetPage({ searchParams }: { searchParams: Promise<{ error?: string }> }) {
  if (!isLive) redirect("/");
  const { error } = await searchParams;
  const sb = await supabaseServer();
  const { data: { user } } = await sb.auth.getUser();
  if (!user) {
    return (
      <AuthCard title="Reset link needed" subtitle="Open the link from your reset email to set a new password.">
        <Link href="/login/forgot" className="btn-primary h-10 w-full justify-center text-[14px]">Send a reset link</Link>
      </AuthCard>
    );
  }
  return (
    <AuthCard title="Set a new password" subtitle={user.email ?? undefined}>
      <form action={setPassword}>
        <input type="email" name="username" autoComplete="username" defaultValue={user.email ?? ""} hidden readOnly />
        <label className="label" htmlFor="password">New password</label>
        <input id="password" name="password" type="password" required minLength={MIN} autoComplete="new-password" className="input mb-4 h-10" placeholder={`At least ${MIN} characters`} />
        <label className="label" htmlFor="confirm">Confirm password</label>
        <input id="confirm" name="confirm" type="password" required minLength={MIN} autoComplete="new-password" className="input mb-5 h-10" placeholder="Type it again" />
        {error && <AuthError>{error}</AuthError>}
        <button className="btn-primary h-10 w-full justify-center text-[14px]">Save password and sign in</button>
      </form>
    </AuthCard>
  );
}
