// Runs in the extension's isolated world. Reads settings from chrome.storage and
// hands the *active* location (or "off") to content/main.js in the page world.
(() => {
  const KEY = "meridian";
  const toPayload = (s) =>
    s && s.enabled && typeof s.lat === "number" && typeof s.lon === "number"
      ? { enabled: true, lat: s.lat, lon: s.lon, accuracy: s.accuracy || 15, altitude: s.altitude ?? null }
      : { enabled: false };

  let current = { enabled: false };
  const push = () => window.postMessage({ __meridian: "config", config: current }, "*");

  chrome.storage.local.get(KEY, (r) => { current = toPayload(r[KEY]); push(); });
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === "local" && changes[KEY]) { current = toPayload(changes[KEY].newValue); push(); }
  });
  window.addEventListener("message", (e) => {
    if (e.source === window && e.data && e.data.__meridian === "request") push();
  });
})();
