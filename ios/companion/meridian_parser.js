// Coordinate parser (same formats as the Meridian iOS app):
// "46.77, 23.62" · DMS · degrees+decimal minutes · Google/Apple Maps links · geo: URIs
(function (global) {
  const valid = (c) => c && isFinite(c.lat) && isFinite(c.lon) && c.lat >= -90 && c.lat <= 90 && c.lon >= -180 && c.lon <= 180;

  function decimal(s) {
    const m = /^\s*\(?\s*(-?\d{1,3}(?:\.\d+)?)\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)\s*\)?\s*$/.exec(s);
    return m ? { lat: +m[1], lon: +m[2] } : null;
  }

  function url(s) {
    if (/^geo:/i.test(s)) return decimal(s.slice(4).split("?")[0]);
    if (!(s.includes("://") || s.startsWith("maps.") || s.includes("google."))) return null;
    const a = /!3d(-?\d+(?:\.\d+)?)/.exec(s), b = /!4d(-?\d+(?:\.\d+)?)/.exec(s);
    if (a && b) return { lat: +a[1], lon: +b[1] };
    try {
      const u = new URL(s.includes("://") ? s : "https://" + s);
      for (const k of ["ll", "q", "query", "sll", "daddr", "center", "coordinate"]) {
        const v = u.searchParams.get(k);
        const c = v && decimal(v);
        if (c) return c;
      }
    } catch (_) {}
    const m = /@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/.exec(s);
    return m ? { lat: +m[1], lon: +m[2] } : null;
  }

  function dms(s) {
    const n = s.replace(/[′’]/g, "'").replace(/[″”]/g, '"').replace(/''/g, '"').toUpperCase();
    if (!n.includes("°") && !/[NSEW]/.test(n)) return null;
    const body = String.raw`(\d{1,3}(?:\.\d+)?)\s*°\s*(?:(\d{1,2}(?:\.\d+)?)\s*'\s*)?(?:(\d{1,2}(?:\.\d+)?)\s*"\s*)?`;
    const pre = /^[NSEW]/.test(n.trim());
    const re = new RegExp(pre ? String.raw`([NSEW])\s*` + body : body + "([NSEW])?", "g");
    const ms = [...n.matchAll(re)];
    if (ms.length < 2) return null;
    const val = (m) => {
      const o = pre ? 1 : 0;
      const d = +m[1 + o], mi = +(m[2 + o] || 0), se = +(m[3 + o] || 0);
      if (mi >= 60 || se >= 60) return null;
      return { v: d + mi / 60 + se / 3600, h: pre ? m[1] : m[4] };
    };
    let a = val(ms[0]), b = val(ms[1]);
    if (!a || !b) return null;
    if (a.h === "E" || a.h === "W" || b.h === "N" || b.h === "S") [a, b] = [b, a];
    return { lat: (a.h === "S" ? -1 : 1) * a.v, lon: (b.h === "W" ? -1 : 1) * b.v };
  }

  function parse(raw) {
    const s = (raw || "").trim();
    if (!s) return null;
    const c = url(s) || dms(s) || decimal(s);
    return valid(c) ? c : null;
  }

  global.MeridianParser = { parse, valid };
  if (typeof module !== "undefined") module.exports = { parse, valid };
})(typeof window !== "undefined" ? window : globalThis);
