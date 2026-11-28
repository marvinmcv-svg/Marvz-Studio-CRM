import type { MetadataRoute } from "next";

export default function manifest(): MetadataRoute.Manifest {
  // launch_handler is newer than Next's manifest type
  return {
    id: "/",
    name: "Squad CRM — Marvz Studio",
    short_name: "Squad CRM",
    description: "Pipeline, approvals, deals and delivery for Marvz Studio and its agent squad.",
    start_url: "/",
    scope: "/",
    display: "standalone",
    display_override: ["window-controls-overlay", "standalone"],
    orientation: "any",
    background_color: "#08080a",
    theme_color: "#08080a",
    categories: ["business", "productivity"],
    lang: "en",
    dir: "ltr",
    prefer_related_applications: false,
    // re-use the open window instead of stacking new ones
    launch_handler: { client_mode: ["navigate-existing", "auto"] },
    // richer install dialog on Android and desktop Chrome/Edge
    screenshots: [
      { src: "/screenshots/wide-overview.png", sizes: "1280x800", type: "image/png", form_factor: "wide", label: "Overview: KPIs, pipeline flow and the Grok squad" },
      { src: "/screenshots/wide-pipeline.png", sizes: "1280x800", type: "image/png", form_factor: "wide", label: "Pipeline board" },
      { src: "/screenshots/narrow-overview.png", sizes: "780x1688", type: "image/png", form_factor: "narrow", label: "Overview on a phone" },
      { src: "/screenshots/narrow-pipeline.png", sizes: "780x1688", type: "image/png", form_factor: "narrow", label: "Pipeline on a phone" },
    ],
    icons: [
      { src: "/icons/icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
      { src: "/icons/icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" },
      { src: "/icons/maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
    shortcuts: [
      { name: "Pipeline", url: "/pipeline", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
      { name: "New lead", url: "/leads/new", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
      { name: "Approvals", url: "/approvals", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
      { name: "Deal builder", url: "/deals/new", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
    ],
  } as MetadataRoute.Manifest;
}
