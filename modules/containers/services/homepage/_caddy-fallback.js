// Caddy links go to the LAN address while Caddy is unreachable. The domain is a secret,
// so it's read off the links (Homepage substitutes it into services.yaml only)
({ lanUrls, portSuffix }) => {
  const subdomains = Object.keys(lanUrls);
  // LAN URL by Caddy host name, once the domain is known
  let lanByHost = null;
  let caddyUp = true;
  let probing = false;

  const learnDomain = () => {
    for (const link of document.querySelectorAll("a[href^='https://']")) {
      const [subdomain, ...rest] = link.hostname.split(".");
      if (rest.length && subdomains.includes(subdomain)) {
        const domain = rest.join(".");
        lanByHost = new Map(subdomains.map((sub) => [`${sub}.${domain}`, lanUrls[sub]]));
        return domain;
      }
    }
    return null;
  };

  // Rewritten links are http://, so they no longer match: no loop through the observer
  const toLan = () => {
    for (const link of document.querySelectorAll("a[href^='https://']")) {
      const lanUrl = lanByHost.get(link.hostname);
      if (!lanUrl) continue;
      link.dataset.caddyHref = link.href;
      link.href = lanUrl;
    }
  };

  // Only needed while down: tabs mount their links on switch, and re-renders may reset them
  const observer = new MutationObserver(toLan);

  const setCaddyUp = (up) => {
    if (up === caddyUp) return;
    caddyUp = up;
    if (up) {
      observer.disconnect();
      for (const link of document.querySelectorAll("a[data-caddy-href]")) {
        link.href = link.dataset.caddyHref;
        delete link.dataset.caddyHref;
      }
    } else {
      toLan();
      observer.observe(document.body, {
        childList: true,
        subtree: true,
        attributeFilter: ["href"],
      });
    }
  };

  let domain = null;
  const probe = async () => {
    if (probing || document.hidden) return;
    domain ??= learnDomain();
    if (!domain) return;
    probing = true;
    try {
      // Opaque, but it only rejects if Caddy can't be reached
      await fetch(`https://health.${domain}${portSuffix}`, {
        mode: "no-cors",
        cache: "no-store",
        signal: AbortSignal.timeout(3000),
      });
      setCaddyUp(true);
    } catch {
      setCaddyUp(false);
    } finally {
      probing = false;
    }
  };

  document.addEventListener("visibilitychange", probe);
  setInterval(probe, 60000);
  // The dashboard renders after this runs; links stay on Caddy until the first probe.
  // If this tab has no Caddy links, the periodic probe takes over
  const first = setInterval(() => (probe(), domain && clearInterval(first)), 250);
  setTimeout(() => clearInterval(first), 10000);
};
