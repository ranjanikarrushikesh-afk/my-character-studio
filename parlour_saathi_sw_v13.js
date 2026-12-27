/* Parlour Saathi V13 Service Worker — versioned cache, network-first HTML, Supabase excluded */
const CACHE_NAME = "parlour-saathi-v13";
const SHELL_ASSETS = [
  "./parlour_saathi_owner_onboarding_v13.html",
  "./parlour_saathi_manifest_v13.json",
  "./parlour_saathi_icon_192.png",
  "./parlour_saathi_icon_512.png"
];

function isExcludedApiRequest(url) {
  const host = url.hostname.toLowerCase();
  if (host.endsWith(".supabase.co") || host.endsWith(".supabase.in")) return true;
  const p = url.pathname.toLowerCase();
  return (
    p.includes("/auth/v1/") ||
    p.includes("/rest/v1/") ||
    p.includes("/storage/v1/") ||
    p.includes("/functions/v1/")
  );
}

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then((cache) => cache.addAll(SHELL_ASSETS))
      .catch((err) => {
        console.warn("[SW v13] Shell asset caching failed:", err && err.message ? err.message : err);
        throw err;
      })
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(
        keys
          .filter((k) => k.startsWith("parlour-saathi-") && k !== CACHE_NAME)
          .map((k) => caches.delete(k))
      ))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  // Never cache cross-origin or Supabase API/Auth/Storage/Functions traffic
  if (url.origin !== self.location.origin || isExcludedApiRequest(url)) return;

  // Network-first for HTML navigation requests
  if (req.mode === "navigate" || url.pathname.endsWith(".html")) {
    event.respondWith(
      fetch(req)
        .then((res) => {
          if (res && res.ok) {
            const copy = res.clone();
            caches.open(CACHE_NAME).then((cache) => cache.put(req, copy)).catch(() => {});
          }
          return res;
        })
        .catch(() => caches.match(req).then((c) => c || caches.match("./parlour_saathi_owner_onboarding_v13.html")))
    );
    return;
  }

  // Cache-first only for versioned same-origin shell assets
  const isShellAsset =
    url.pathname.endsWith("/parlour_saathi_manifest_v13.json") ||
    url.pathname.endsWith("/parlour_saathi_icon_192.png") ||
    url.pathname.endsWith("/parlour_saathi_icon_512.png");
  if (!isShellAsset) return;

  event.respondWith(
    caches.match(req).then((cached) => cached || fetch(req).then((res) => {
      if (res && res.ok) {
        const copy = res.clone();
        caches.open(CACHE_NAME).then((cache) => cache.put(req, copy)).catch(() => {});
      }
      return res;
    }))
  );
});
