"use client";

import clsx from "clsx";
import { Download, Monitor, Moon, Plus, Share, Sun, X } from "lucide-react";
import { useEffect, useState } from "react";

type Theme = "system" | "light" | "dark";
const THEME_KEY = "squad-theme";

/** Inline script for <head>: applies the saved appearance before first paint (no flash). */
export const themeBootScript = `try{var t=localStorage.getItem("${THEME_KEY}");if(t==="light"||t==="dark")document.documentElement.dataset.theme=t}catch(e){}`;

function applyTheme(t: Theme) {
  const el = document.documentElement;
  if (t === "system") delete el.dataset.theme;
  else el.dataset.theme = t;
  try { localStorage.setItem(THEME_KEY, t); } catch { /* private mode */ }
  // keep the status-bar / title-bar colour in step
  const dark = t === "dark" || (t === "system" && matchMedia("(prefers-color-scheme: dark)").matches);
  document.querySelectorAll('meta[name="theme-color"]').forEach((m) => m.setAttribute("content", dark ? "#08080a" : "#fafafa"));
}

/** Apple-style segmented control: System · Light · Dark. */
export function ThemeSwitch() {
  const [theme, setTheme] = useState<Theme>("system");
  useEffect(() => {
    try {
      const t = localStorage.getItem(THEME_KEY);
      if (t === "light" || t === "dark") setTheme(t);
    } catch { /* ignore */ }
  }, []);
  const opts: { v: Theme; icon: React.ReactNode; label: string }[] = [
    { v: "system", icon: <Monitor size={13} />, label: "Automatic" },
    { v: "light", icon: <Sun size={13} />, label: "Light" },
    { v: "dark", icon: <Moon size={13} />, label: "Dark" },
  ];
  return (
    <div className="segmented w-full" role="radiogroup" aria-label="Appearance">
      {opts.map((o) => (
        <button key={o.v} role="radio" aria-checked={theme === o.v} aria-label={o.label} title={o.label}
          data-active={theme === o.v} className="segment h-7 flex-1 justify-center px-2"
          onClick={() => { setTheme(o.v); applyTheme(o.v); }}>
          {o.icon}
        </button>
      ))}
    </div>
  );
}

type BIPEvent = Event & { prompt: () => Promise<void>; userChoice: Promise<{ outcome: string }> };

const DISMISS_KEY = "squad-install-dismissed";
const DISMISS_DAYS = 14;

let swRegistered = false;
/** Registers the service worker once per page, however many install controls are mounted. */
function registerServiceWorker() {
  if (swRegistered) return;
  swRegistered = true;
  const secure = location.protocol === "https:" || location.hostname === "localhost";
  if ("serviceWorker" in navigator && secure) {
    navigator.serviceWorker.register("/sw.js").catch(() => { /* offline support is optional */ });
  }
}

/** Shared install state: the deferred Chrome/Android prompt, iOS detection and standalone mode. */
function useInstall() {
  const [prompt, setPrompt] = useState<BIPEvent | null>(null);
  const [ios, setIos] = useState(false);
  const [installed, setInstalled] = useState(true);

  useEffect(() => {
    registerServiceWorker();
    const standalone = matchMedia("(display-mode: standalone)").matches
      || (navigator as Navigator & { standalone?: boolean }).standalone === true;
    setInstalled(standalone);
    const ua = navigator.userAgent;
    setIos(/iPhone|iPad|iPod/.test(ua) || (ua.includes("Mac") && "ontouchend" in document));
    const onPrompt = (e: Event) => { e.preventDefault(); setPrompt(e as BIPEvent); };
    const onInstalled = () => { setInstalled(true); setPrompt(null); };
    window.addEventListener("beforeinstallprompt", onPrompt);
    window.addEventListener("appinstalled", onInstalled);
    return () => {
      window.removeEventListener("beforeinstallprompt", onPrompt);
      window.removeEventListener("appinstalled", onInstalled);
    };
  }, []);

  const install = async () => {
    if (!prompt) return false;
    await prompt.prompt();
    await prompt.userChoice.catch(() => null);
    setPrompt(null);
    return true;
  };

  return { canInstall: !installed && (!!prompt || ios), native: !!prompt, ios, install };
}

/** The three Safari steps, shown in a sheet. */
function IosSteps({ onClose }: { onClose: () => void }) {
  return (
    <div data-modal-open className="fixed inset-0 z-[80] flex items-end justify-center bg-black/40 p-3 backdrop-blur-[2px] sm:items-center" onClick={onClose}>
      <div role="dialog" aria-modal="true" aria-label="Install Squad CRM" className="float sheet-in w-full max-w-[380px] rounded-[18px] p-5 pb-[calc(1.25rem+env(safe-area-inset-bottom))] sm:pb-5" onClick={(e) => e.stopPropagation()}>
        <div className="flex items-start justify-between">
          <div className="flex items-center gap-3">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/icons/icon-192.png" alt="" className="size-11 rounded-[10px]" />
            <div className="leading-tight">
              <div className="text-[17px] font-semibold">Install Squad CRM</div>
              <div className="text-[12.5px] text-ink-3">Full screen, own icon, opens instantly</div>
            </div>
          </div>
          <button className="btn-ghost -mr-2 -mt-1 h-8 w-8 px-0" onClick={onClose} aria-label="Close"><X size={16} /></button>
        </div>
        <ol className="mt-4 space-y-2.5 text-[14px] text-ink-2">
          <li className="flex items-center gap-2"><span className="kbd">1</span> Tap <Share size={15} className="text-accent" /> <b className="text-ink">Share</b> in the browser toolbar</li>
          <li className="flex items-center gap-2"><span className="kbd">2</span> Choose <b className="text-ink">Add to Home Screen</b> <span className="inline-flex size-5 items-center justify-center rounded-[5px] border border-line-2"><Plus size={12} /></span></li>
          <li className="flex items-center gap-2"><span className="kbd">3</span> Tap <b className="text-ink">Add</b></li>
        </ol>
      </div>
    </div>
  );
}

/** Sidebar button: "Install app" (Chrome/Edge/Android) or iPhone/iPad instructions. */
export function InstallApp({ compact = false }: { compact?: boolean }) {
  const { canInstall, native, install } = useInstall();
  const [showIosHelp, setShowIosHelp] = useState(false);
  if (!canInstall) return null;
  return (
    <>
      <button onClick={async () => { if (!native || !(await install())) setShowIosHelp(true); }}
        className={clsx(compact ? "btn-ghost" : "btn w-full")} aria-label="Install app">
        <Download size={15} /> {!compact && "Install app"}
      </button>
      {showIosHelp && <IosSteps onClose={() => setShowIosHelp(false)} />}
    </>
  );
}

/**
 * Phones and tablets: a card that offers to install the app a moment after the first
 * visit, like a native "Get the app" prompt. "Not now" hides it for two weeks.
 */
export function InstallBanner() {
  const { canInstall, native, install } = useInstall();
  const [show, setShow] = useState(false);
  const [steps, setSteps] = useState(false);

  useEffect(() => {
    if (!canInstall || !matchMedia("(pointer: coarse)").matches) return;
    try {
      const at = Number(localStorage.getItem(DISMISS_KEY) ?? 0);
      if (Date.now() - at < DISMISS_DAYS * 864e5) return;
    } catch { /* private mode: still offer */ }
    const id = setTimeout(() => setShow(true), 2500);
    return () => clearTimeout(id);
  }, [canInstall]);

  const dismiss = () => {
    setShow(false);
    try { localStorage.setItem(DISMISS_KEY, String(Date.now())); } catch { /* ignore */ }
  };

  if (steps) return <IosSteps onClose={() => { setSteps(false); dismiss(); }} />;
  if (!show || !canInstall) return null;

  return (
    <div role="dialog" aria-label="Install Squad CRM"
      className="float sheet-in fixed inset-x-3 bottom-[calc(64px+env(safe-area-inset-bottom))] z-40 mx-auto flex max-w-[440px] items-center gap-3 rounded-[16px] p-3 md:bottom-6">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/icons/icon-192.png" alt="" className="size-11 shrink-0 rounded-[10px]" />
      <div className="min-w-0 flex-1 leading-tight">
        <div className="text-[14px] font-semibold">Get the Squad CRM app</div>
        <div className="text-[12px] text-ink-3">Home-screen icon, full screen, works offline</div>
      </div>
      <button className="btn-ghost h-9 shrink-0 px-2.5 text-[13px]" onClick={dismiss}>Not now</button>
      <button className="btn-primary h-9 shrink-0 px-3 text-[13px]"
        onClick={async () => { if (native && (await install())) dismiss(); else setSteps(true); }}>Install</button>
    </div>
  );
}
