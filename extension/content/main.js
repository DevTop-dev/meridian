// Runs in the page's own JavaScript world at document_start, before site code.
// Replaces navigator.geolocation methods so that, while Meridian is enabled,
// websites receive the chosen coordinate instead of Chrome's real position.
// When Meridian is off, every call is passed straight to the real API.
(() => {
  const geo = navigator.geolocation;
  if (!geo || geo.__meridianPatched) return;

  const real = {
    getCurrentPosition: geo.getCurrentPosition.bind(geo),
    watchPosition: geo.watchPosition.bind(geo),
    clearWatch: geo.clearWatch.bind(geo),
  };

  let config = null;            // null until bridge.js answers
  const waiting = [];           // calls made before config arrived
  const fakeWatches = new Map(); // id -> {success}
  const realWatches = new Map(); // our id -> real id
  let nextId = 1;

  const jitter = () => (Math.random() - 0.5) * 2e-6; // ~0.1 m, avoids identical repeats

  function makePosition() {
    const c = {
      latitude: config.lat + jitter(),
      longitude: config.lon + jitter(),
      accuracy: config.accuracy,
      altitude: config.altitude,
      altitudeAccuracy: config.altitude == null ? null : 10,
      heading: null,
      speed: null,
    };
    const coordsProto = typeof GeolocationCoordinates !== "undefined" ? GeolocationCoordinates.prototype : Object.prototype;
    const posProto = typeof GeolocationPosition !== "undefined" ? GeolocationPosition.prototype : Object.prototype;
    const coords = Object.create(coordsProto);
    for (const k of Object.keys(c)) Object.defineProperty(coords, k, { value: c[k], enumerable: true });
    Object.defineProperty(coords, "toJSON", { value: () => ({ ...c }) });
    const pos = Object.create(posProto);
    const ts = Date.now();
    Object.defineProperty(pos, "coords", { value: coords, enumerable: true });
    Object.defineProperty(pos, "timestamp", { value: ts, enumerable: true });
    Object.defineProperty(pos, "toJSON", { value: () => ({ coords: { ...c }, timestamp: ts }) });
    return pos;
  }

  const deliver = (success) => setTimeout(() => { try { success(makePosition()); } catch (e) { setTimeout(() => { throw e; }); } }, 30);

  function whenReady(fn) {
    if (config) return fn();
    waiting.push(fn);
  }

  // If the bridge never answers (e.g. a page where the extension can't run), fall back.
  setTimeout(() => { if (!config) { config = { enabled: false }; waiting.splice(0).forEach((f) => f()); } }, 1500);

  window.addEventListener("message", (e) => {
    if (e.source !== window || !e.data || e.data.__meridian !== "config") return;
    const first = config === null;
    const wasEnabled = !!(config && config.enabled);
    config = e.data.config;
    if (first) { waiting.splice(0).forEach((f) => f()); return; }
    if (wasEnabled !== config.enabled) {
      // Move existing watches between the real and the simulated source.
      fakeWatches.forEach((w, id) => attachWatch(id, w.success, w.error, w.options));
    } else if (config.enabled) {
      // Coordinate changed while enabled: notify watchers.
      fakeWatches.forEach((w) => deliver(w.success));
    }
  });
  window.postMessage({ __meridian: "request" }, "*");

  function attachWatch(id, success, error, options) {
    const prevReal = realWatches.get(id);
    if (prevReal !== undefined) { real.clearWatch(prevReal); realWatches.delete(id); }
    if (!config.enabled) realWatches.set(id, real.watchPosition(success, error, options));
    else deliver(success);
  }

  const patched = {
    getCurrentPosition(success, error, options) {
      if (typeof success !== "function") return real.getCurrentPosition(success, error, options);
      whenReady(() => (config.enabled ? deliver(success) : real.getCurrentPosition(success, error, options)));
    },
    watchPosition(success, error, options) {
      if (typeof success !== "function") return real.watchPosition(success, error, options);
      const id = nextId++;
      fakeWatches.set(id, { success, error, options });
      whenReady(() => attachWatch(id, success, error, options));
      return id;
    },
    clearWatch(id) {
      fakeWatches.delete(id);
      const r = realWatches.get(id);
      if (r !== undefined) { real.clearWatch(r); realWatches.delete(id); }
    },
  };

  for (const name of Object.keys(patched)) {
    Object.defineProperty(Geolocation.prototype, name, {
      value: patched[name], writable: true, configurable: true, enumerable: true,
    });
  }
  Object.defineProperty(geo, "__meridianPatched", { value: true });
})();
