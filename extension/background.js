// Follows Meridian Desktop on this computer: when the desktop app has a
// "computer location" switched on, websites in Chrome get that location.
// The desktop app answers only on 127.0.0.1, so nothing leaves this computer.
const KEY = "meridian";
const DESKTOP = "http://127.0.0.1:8765/v1/desktop";

async function sync() {
  const s = (await chrome.storage.local.get(KEY))[KEY] || {};
  if (s.followDesktop === false) return;
  let d;
  try {
    const r = await fetch(DESKTOP, { cache: "no-store" });
    if (!r.ok) return;
    d = await r.json();
  } catch { return; } // desktop app not running: leave Chrome as it is
  const next = { ...s };
  if (d.enabled && typeof d.lat === "number" && typeof d.lon === "number") {
    if (s.enabled && s.source === "desktop" && s.lat === d.lat && s.lon === d.lon) return;
    Object.assign(next, { enabled: true, lat: d.lat, lon: d.lon, label: d.label || "Meridian Desktop", source: "desktop" });
  } else {
    if (!(s.enabled && s.source === "desktop")) return; // only undo what the desktop app turned on
    Object.assign(next, { enabled: false, source: null });
  }
  await chrome.storage.local.set({ [KEY]: next });
}

function schedule() {
  chrome.alarms.create("meridian-desktop", { periodInMinutes: 0.5 });
  sync();
}
chrome.runtime.onInstalled.addListener(schedule);
chrome.runtime.onStartup.addListener(schedule);
chrome.alarms.onAlarm.addListener((a) => { if (a.name === "meridian-desktop") sync(); });
chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
  if (msg === "desktop-sync") { sync().then(() => reply(true)); return true; }
});
