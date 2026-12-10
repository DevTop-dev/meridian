(() => {
  const cfg = window.MERIDIAN_CONFIG || {};

  // "Download extension" → Chrome Web Store (or manual install until it's live)
  document.querySelectorAll(".js-extension").forEach((b) =>
    b.addEventListener("click", () => {
      if (cfg.CHROME_STORE_URL) {
        window.location.href = cfg.CHROME_STORE_URL;
      } else {
        const m = document.getElementById("manual");
        m.scrollIntoView({ behavior: "smooth", block: "center" });
        m.classList.remove("flash"); void m.offsetWidth; m.classList.add("flash");
      }
    })
  );

  // DevTop footer: "—" reveals Post; Post asks for the Post code and opens DevTop's publish flow.
  const dash = document.getElementById("devtopDash");
  const post = document.getElementById("devtopPost");
  dash.addEventListener("click", () => { post.hidden = !post.hidden; });
  post.addEventListener("click", () => {
    const code = prompt("DevTop Post code:");
    if (!code) return;
    const params = new URLSearchParams({ post: location.origin, title: document.title.split(" · ")[0], icon: new URL("assets/icon.png", location.href).href });
    // The code travels in the URL fragment, which browsers never send to a server.
    window.open(`${cfg.DEVTOP_URL}?${params}#code=${encodeURIComponent(code)}`, "_blank", "noopener");
  });
})();
