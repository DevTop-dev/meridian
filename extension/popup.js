const KEY = "meridian";
const $ = (id) => document.getElementById(id);
const fmt = (c) => `${c.lat.toFixed(6)}, ${c.lon.toFixed(6)}`;

let state = { enabled: false, lat: null, lon: null, label: "", accuracy: 15, saved: [], companion: null };
let selection = null; // {lat, lon, label}

// ---------- storage
async function load() {
  const r = await chrome.storage.local.get(KEY);
  state = { ...state, ...(r[KEY] || {}) };
}
const save = () => chrome.storage.local.set({ [KEY]: state });

// ---------- rendering
function renderStatus() {
  const on = state.enabled && state.lat != null;
  $("enabled").checked = state.enabled;
  $("dot").classList.toggle("on", on);
  const via = state.source === "desktop" ? " (from Meridian Desktop)" : "";
  $("statusText").textContent = on ? `On: websites see ${state.label || "the chosen location"}${via}` : "Off: websites see your real location";
  $("activeCoords").textContent = state.lat != null ? fmt(state) : "No location chosen yet";
}

function renderSelection() {
  $("previewWrap").hidden = !selection;
  if (!selection) return;
  $("selLabel").textContent = selection.label || "Selected point";
  $("selCoords").textContent = fmt(selection);
  const d = 0.01;
  const bbox = [selection.lon - d, selection.lat - d * 0.6, selection.lon + d, selection.lat + d * 0.6].join(",");
  $("map").src = `https://www.openstreetmap.org/export/embed.html?bbox=${bbox}&layer=mapnik&marker=${selection.lat},${selection.lon}`;
  $("sendPhone").disabled = !state.companion;
}

function renderSaved() {
  const ul = $("saved");
  ul.innerHTML = "";
  $("savedCount").textContent = state.saved.length ? `(${state.saved.length})` : "";
  state.saved.forEach((p, i) => {
    const li = document.createElement("li");
    li.innerHTML = `<div><div></div><div class="sub mono"></div></div><button class="del" title="Remove">✕</button>`;
    li.querySelector("div > div").textContent = p.label;
    li.querySelector(".sub").textContent = fmt(p);
    li.addEventListener("click", () => { selection = { ...p }; renderSelection(); });
    li.querySelector(".del").addEventListener("click", (e) => {
      e.stopPropagation(); state.saved.splice(i, 1); save(); renderSaved();
    });
    ul.appendChild(li);
  });
}

function showError(msg) { $("error").hidden = !msg; $("error").textContent = msg || ""; }

// ---------- search (OpenStreetMap Nominatim; only on Enter / button, per its usage policy)
async function search() {
  const q = $("query").value.trim();
  showError("");
  if (!q) return;
  const c = MeridianParser.parse(q);
  if (c) { selection = { ...c, label: "Pasted coordinates" }; $("results").hidden = true; renderSelection(); reverse(selection); return; }
  $("results").hidden = false;
  $("results").innerHTML = "<li class='sub'>Searching…</li>";
  try {
    const r = await fetch(`https://nominatim.openstreetmap.org/search?format=jsonv2&limit=6&q=${encodeURIComponent(q)}`, { headers: { "Accept-Language": navigator.language } });
    const items = await r.json();
    $("results").innerHTML = "";
    if (!items.length) { $("results").innerHTML = "<li class='sub'>No results</li>"; return; }
    for (const it of items) {
      const li = document.createElement("li");
      li.innerHTML = "<div><div></div><div class='sub'></div></div>";
      const [name, ...rest] = it.display_name.split(", ");
      li.querySelector("div > div").textContent = name;
      li.querySelector(".sub").textContent = rest.join(", ");
      li.addEventListener("click", () => {
        selection = { lat: +it.lat, lon: +it.lon, label: name };
        $("results").hidden = true; renderSelection();
      });
      $("results").appendChild(li);
    }
  } catch (e) {
    $("results").hidden = true;
    showError("Search failed. Check your connection, or paste coordinates.");
  }
}

async function reverse(sel) {
  try {
    const r = await fetch(`https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=14&lat=${sel.lat}&lon=${sel.lon}`, { headers: { "Accept-Language": navigator.language } });
    const j = await r.json();
    if (j && j.display_name && selection === sel) { sel.label = j.display_name.split(", ").slice(0, 2).join(", "); renderSelection(); }
  } catch (_) {}
}

// ---------- Meridian Companion (iPhone)
function parsePairing(text) {
  try {
    const u = new URL(text.trim());
    if (u.protocol !== "meridian:") return null;
    const p = new URLSearchParams(u.search || u.href.split("?")[1] || "");
    const host = p.get("host"), token = p.get("token");
    if (!host || !token) return null;
    return { host, port: +(p.get("port") || 8765), token, udid: p.get("udid") || "" };
  } catch { return null; }
}

const companionBase = (c) => `http://${c.host.includes(":") ? `[${c.host}]` : c.host}:${c.port}`;

async function companion(method, body) {
  const c = state.companion;
  if (!c) throw new Error("Not paired");
  const url = `${companionBase(c)}/v1/${method === "GET" ? "status" : "location"}${c.udid ? `?udid=${encodeURIComponent(c.udid)}` : ""}`;
  const r = await fetch(url, {
    method,
    headers: { Authorization: `Bearer ${c.token}`, ...(body ? { "Content-Type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  if (r.status === 401) throw new Error("Token rejected. Pair again.");
  const j = await r.json();
  if (!j.ok) throw new Error(j.error || `HTTP ${r.status}`);
  return j;
}

async function phoneAction(label, fn) {
  $("phoneStatus").textContent = `${label}…`;
  try {
    const j = await fn();
    const sim = j.simulated ? `simulating ${j.simulated[0].toFixed(5)}, ${j.simulated[1].toFixed(5)}` : "real location";
    $("phoneStatus").textContent = `✓ ${j.device_name || "iPhone"} (iOS ${j.ios_version || "?"}): ${sim}`;
  } catch (e) {
    $("phoneStatus").textContent = `✕ ${e.message === "Failed to fetch" ? "Companion not reachable. Is it running?" : e.message}`;
  }
}

// ---------- events
$("enabled").addEventListener("change", async (e) => {
  state.enabled = e.target.checked && state.lat != null;
  state.source = "popup";
  if (e.target.checked && state.lat == null) showError("Choose a location first.");
  await save(); renderStatus();
});
$("searchBtn").addEventListener("click", search);
$("query").addEventListener("keydown", (e) => { if (e.key === "Enter") search(); });

$("apply").addEventListener("click", async () => {
  if (!selection) return;
  Object.assign(state, { lat: selection.lat, lon: selection.lon, label: selection.label, enabled: true, source: "popup" });
  await save(); renderStatus();
  $("apply").textContent = "Applied ✓ Reload the page";
  setTimeout(() => ($("apply").textContent = "Use in Chrome"), 2200);
});

$("save").addEventListener("click", async () => {
  if (!selection) return;
  if (!state.saved.some((p) => p.lat === selection.lat && p.lon === selection.lon)) {
    state.saved.unshift({ lat: selection.lat, lon: selection.lon, label: selection.label || fmt(selection) });
    state.saved = state.saved.slice(0, 50);
    await save(); renderSaved();
  }
  $("save").textContent = "★";
});

$("pairBtn").addEventListener("click", async () => {
  const c = parsePairing($("pairing").value);
  if (!c) { $("phoneStatus").textContent = "✕ Not a valid meridian://pair link."; return; }
  // The companion runs on your computer/LAN: Chrome asks you once for access to that address.
  const granted = await chrome.permissions.request({ origins: [`http://${c.host}/*`] });
  if (!granted) { $("phoneStatus").textContent = "✕ Permission denied. Meridian can't reach the companion."; return; }
  state.companion = c; await save();
  $("pairing").value = "";
  renderSelection();
  phoneAction("Connecting", () => companion("GET"));
});
$("testPhone").addEventListener("click", () => phoneAction("Checking", () => companion("GET")));
$("resetPhone").addEventListener("click", () => phoneAction("Resetting", () => companion("DELETE")));
$("sendPhone").addEventListener("click", () => {
  if (!selection) return;
  $("phoneBox").open = true;
  phoneAction("Sending to iPhone", () => companion("POST", { lat: selection.lat, lon: selection.lon }));
});

// ---------- init
$("followDesktop").addEventListener("change", async (e) => {
  state.followDesktop = e.target.checked; await save();
  if (e.target.checked) { await chrome.runtime.sendMessage("desktop-sync").catch(() => {}); await load(); renderStatus(); }
});

(async () => {
  await chrome.runtime.sendMessage("desktop-sync").catch(() => {}); // pick up Meridian Desktop right away
  await load();
  $("followDesktop").checked = state.followDesktop !== false;
  if (state.lat != null) selection = { lat: state.lat, lon: state.lon, label: state.label };
  renderStatus(); renderSelection(); renderSaved();
  if (state.companion) $("phoneStatus").textContent = `Paired with ${state.companion.host}:${state.companion.port}`;
})();
