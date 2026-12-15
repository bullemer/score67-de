// Website only. Keep the Google script off the page until the visitor opts in.
(() => {
  const script = document.currentScript;
  const id = script.dataset.tag;
  if (location.hostname !== "score67.de" || !/^(G|GTM)-[A-Z0-9]+$/.test(id)) return;

  const panel = document.getElementById("analytics-choice");
  const settings = document.getElementById("analytics-settings");
  const key = "score67.analytics.v1";
  const lifetime = 180 * 86400;
  let active = false;

  function readChoice() {
    try {
      const choice = JSON.parse(localStorage.getItem(key));
      return choice?.until > Date.now() ? choice.allow : undefined;
    } catch { return undefined; }
  }

  function gtag() { window.dataLayer.push(arguments); }

  function enable() {
    // An automatic page_view can use the actual URL and referrer even when
    // config overrides them. Only load the library on clean public URLs.
    if (active || location.pathname !== script.dataset.path ||
        (location.search && !/^\?lang=(de|en)$/.test(location.search)) ||
        (document.referrer && new URL(document.referrer).href !== new URL(document.referrer).origin + "/")) return;
    active = true;
    window.dataLayer = window.dataLayer || [];
    gtag("consent", "default", {
      analytics_storage: "granted", ad_storage: "denied",
      ad_user_data: "denied", ad_personalization: "denied"
    });
    const options = {
      allow_google_signals: false,
      allow_ad_personalization_signals: false,
      cookie_domain: "none", cookie_expires: lifetime, cookie_update: false,
      page_location: location.origin + script.dataset.path,
      page_referrer: document.referrer ? new URL(document.referrer).origin : ""
    };
    const tag = document.createElement("script");
    tag.async = true;
    tag.referrerPolicy = "no-referrer";
    gtag("set", options);
    if (id.startsWith("GTM-")) {
      window.dataLayer.push({"gtm.start": Date.now(), event: "gtm.js"});
      tag.src = "https://www.googletagmanager.com/gtm.js?id=" + id;
    } else {
      window["ga-disable-" + id] = false;
      gtag("js", new Date());
      gtag("config", id, options);
      tag.src = "https://www.googletagmanager.com/gtag/js?id=" + id;
    }
    document.head.append(tag);
  }

  function apply(allow) {
    panel.hidden = true;
    if (allow) return enable();
    if (id.startsWith("G-")) window["ga-disable-" + id] = true;
    if (active) gtag("consent", "update", {analytics_storage: "denied"});
    // Remove both host-only and domain cookies, including the GA4 stream cookie.
    for (const pair of document.cookie.split(";")) {
      const name = pair.split("=")[0].trim();
      if (!/^_ga(?:_[A-Za-z0-9_-]+)?$/.test(name)) continue;
      const expired = name + "=; Max-Age=0; Path=/; Secure";
      document.cookie = expired;
      document.cookie = expired + "; Domain=score67.de";
    }
    if (active) location.reload();
  }

  settings.hidden = false;
  settings.onclick = () => {
    panel.hidden = false;
    panel.querySelector("button").focus();
  };
  for (const button of panel.querySelectorAll("button")) {
    button.onclick = () => {
      const allow = button.value === "yes";
      try {
        localStorage.setItem(key, JSON.stringify({allow, until: Date.now() + lifetime * 1000}));
      } catch { /* Without storage this choice only applies to this page. */ }
      apply(allow);
    };
  }
  window.addEventListener("storage", event => {
    if (event.key === key || event.key === null) apply(readChoice() === true);
  });
  window.addEventListener("pageshow", event => {
    if (event.persisted && active && readChoice() !== true) apply(false);
  });
  const choice = readChoice();
  if (choice === true) enable();
  else if (choice !== false && script.dataset.path !== "/datenschutz") panel.hidden = false;
})();
