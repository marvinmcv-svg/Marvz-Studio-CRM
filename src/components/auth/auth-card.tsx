import type { ReactNode } from "react";

/** Centred card used by the password reset screens. */
export function AuthCard({ title, subtitle, children }: { title: string; subtitle?: string; children: ReactNode }) {
  return (
    <div className="flex min-h-dvh items-center justify-center px-4 py-[max(24px,env(safe-area-inset-top))]">
      <div className="w-full max-w-[360px]">
        <div className="mb-8">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/icons/icon-192.png" alt="" width={44} height={44} className="mb-5 rounded-[12px]" />
          <h1 className="text-[24px] font-semibold tracking-[-0.025em]">{title}</h1>
          {subtitle && <p className="mt-1 text-[14px] text-ink-3">{subtitle}</p>}
        </div>
        {children}
      </div>
    </div>
  );
}

export function AuthError({ children }: { children: ReactNode }) {
  return <p role="alert" className="mb-4 rounded-[8px] border border-rose-400/20 bg-rose-400/10 px-3 py-2.5 text-[13px] text-rose-300">{children}</p>;
}

export function AuthNotice({ children }: { children: ReactNode }) {
  return <p role="status" className="mb-4 rounded-[8px] border border-emerald-400/20 bg-emerald-400/10 px-3 py-2.5 text-[13px] text-emerald-300">{children}</p>;
}
