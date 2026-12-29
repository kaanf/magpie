// Offprint for Safari — content script.
//
// Runs in every page. It remembers what was right-clicked (for the alt text),
// lists the page's images for the toolbar popup, reads blob: images, asks for a
// new collection name, and draws the "Saved to …" toast. The toast lives in a
// closed shadow root so the page's CSS can't touch it (and vice versa).

(() => {
  if (window.top !== window && !document.body) return;
  if (window.__magpieLoaded) return;
  window.__magpieLoaded = true;

  let lastTarget = null;
  document.addEventListener(
    "contextmenu",
    (e) => {
      const el = e.target;
      const img = el && el.closest ? el.closest("img, picture img, video") : null;
      lastTarget = img || el;
    },
    true
  );

  function targetInfo() {
    const el = lastTarget;
    if (!el) return null;
    if (el.tagName === "IMG") return { src: el.currentSrc || el.src, alt: el.alt || el.title || "" };
    if (el.tagName === "VIDEO") return { src: el.currentSrc || el.src, alt: el.title || "" };
    return { src: null, alt: el.getAttribute && (el.getAttribute("aria-label") || el.title || "") };
  }

  /// Visible, reasonably large images on the page, largest first, without duplicates.
  function collectImages() {
    const seen = new Set();
    const out = [];
    const push = (src, alt, w, h) => {
      if (!src || seen.has(src) || src.startsWith("data:image/svg")) return;
      if (w < 120 || h < 80) return;
      seen.add(src);
      out.push({ src, alt: alt || "", w, h });
    };
    for (const img of document.images) {
      push(img.currentSrc || img.src, img.alt || img.title, img.naturalWidth, img.naturalHeight);
    }
    // CSS background images on large elements (hero sections, cards).
    for (const el of document.querySelectorAll("[style*='background']")) {
      const m = /url\(["']?([^"')]+)["']?\)/.exec(el.style.backgroundImage || "");
      if (!m) continue;
      const r = el.getBoundingClientRect();
      try {
        push(new URL(m[1], location.href).href, el.getAttribute("aria-label"), r.width * 2, r.height * 2);
      } catch {}
    }
    out.sort((a, b) => b.w * b.h - a.w * a.h);
    return out.slice(0, 60);
  }

  async function readBlob(src) {
    try {
      const blob = await (await fetch(src)).blob();
      const dataURL = await new Promise((resolve, reject) => {
        const r = new FileReader();
        r.onload = () => resolve(r.result);
        r.onerror = reject;
        r.readAsDataURL(blob);
      });
      return { dataBase64: String(dataURL).split(",")[1], mime: blob.type || "" };
    } catch {
      return {};
    }
  }

  browser.runtime.onMessage.addListener((msg) => {
    if (window.top !== window) return undefined; // only the top frame answers
    switch (msg && msg.type) {
      case "lastTarget":
        return Promise.resolve(targetInfo());
      case "collectImages":
        return Promise.resolve({ images: collectImages(), url: location.href, title: document.title });
      case "readBlob":
        return readBlob(msg.src);
      case "prompt":
        return Promise.resolve(window.prompt(msg.message || "", ""));
      case "toast":
        showToast(msg);
        return Promise.resolve(true);
      default:
        return undefined;
    }
  });

  // -------------------------------------------------------------------------
  // Toast

  const CSS = `
    :host { all: initial; }
    .toast {
      position: fixed; left: 50%; bottom: 26px; z-index: 2147483647;
      transform: translate(-50%, 16px) scale(.98); opacity: 0;
      transition: transform .32s cubic-bezier(.2,.9,.25,1.15), opacity .22s ease;
      display: flex; align-items: center; gap: 10px; height: 52px; padding: 0 8px 0 7px;
      border-radius: 999px; background: #1d1d21; color: #eee;
      box-shadow: inset 0 0 0 .5px rgba(255,255,255,.16), 0 16px 40px rgba(0,0,0,.55);
      font: 13px/1.25 -apple-system, system-ui, "Helvetica Neue", sans-serif;
      -webkit-font-smoothing: antialiased; max-width: calc(100vw - 32px);
    }
    .toast.in { transform: translate(-50%, 0) scale(1); opacity: 1; }
    .thumb { position: relative; flex: none; width: 38px; height: 38px; border-radius: 999px;
      background: #2a2a2f center/cover no-repeat; box-shadow: 0 0 0 .5px rgba(255,255,255,.15);
      display: grid; place-items: center; color: #cfcfd4; }
    .thumb svg { width: 17px; height: 17px; }
    .badge { position: absolute; right: -3px; bottom: -3px; width: 18px; height: 18px; border-radius: 50%;
      display: grid; place-items: center; box-shadow: 0 0 0 2px #1d1d21; color: #fff; }
    .badge svg { width: 10px; height: 10px; }
    .ok { background: #34c759; } .err { background: #ff453a; }
    .spin { width: 10px; height: 10px; border-radius: 50%; border: 2px solid rgba(255,255,255,.3);
      border-top-color: #fff; animation: spin .8s linear infinite; }
    .busy { background: #3a3a40; }
    @keyframes spin { to { transform: rotate(360deg); } }
    .text { min-width: 0; padding-right: 6px; }
    .text b { display: block; font-size: 13.5px; font-weight: 600; color: #f4f4f5; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 320px; }
    .text span { display: block; font-size: 12px; color: #8a8a90; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 320px; }
    .text span:empty { display: none; }
    button { all: unset; cursor: default; height: 36px; padding: 0 14px; border-radius: 999px;
      font-size: 13px; font-weight: 600; color: #ddd; display: flex; align-items: center; white-space: nowrap; }
    button:hover { background: rgba(255,255,255,.06); }
    button.primary { background: rgba(255,255,255,.1); }
    button.primary:hover { background: rgba(255,255,255,.16); }
    button[hidden] { display: none; }
  `;

  const CHECK = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6 12l4 4 8-8"/></svg>';
  const CROSS = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linecap="round"><path d="M7 7l10 10M17 7 7 17"/></svg>';
  const LINK = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"/></svg>';

  let host, root, el, hideTimer, ids = [];

  function ensureToast() {
    if (host && host.isConnected) return;
    host = document.createElement("magpie-toast");
    root = host.attachShadow({ mode: "closed" });
    root.innerHTML = `<style>${CSS}</style>
      <div class="toast" role="status" aria-live="polite">
        <div class="thumb"><div class="badge"></div></div>
        <div class="text"><b></b><span></span></div>
        <button class="undo">Undo</button>
        <button class="primary open">Open in Offprint</button>
      </div>`;
    el = root.querySelector(".toast");
    root.querySelector(".undo").addEventListener("click", () => {
      if (ids.length) browser.runtime.sendMessage({ type: "undo", ids });
    });
    root.querySelector(".open").addEventListener("click", () => {
      browser.runtime.sendMessage({ type: el.dataset.unreachable ? "launch" : "open", ids });
      hide(0);
    });
    el.addEventListener("mouseenter", () => clearTimeout(hideTimer));
    el.addEventListener("mouseleave", () => hide(2500));
    (document.body || document.documentElement).appendChild(host);
  }

  function hide(delay) {
    clearTimeout(hideTimer);
    hideTimer = setTimeout(() => {
      if (!el) return;
      el.classList.remove("in");
      setTimeout(() => host && host.remove(), 350);
    }, delay);
  }

  function showToast(msg) {
    if (msg.state === "update") {
      if (!el || !host.isConnected) return;
      root.querySelector(".text span").textContent = msg.subtitle || "";
      hide(4500);
      return;
    }
    ensureToast();
    const thumb = root.querySelector(".thumb");
    const badge = root.querySelector(".badge");
    const undo = root.querySelector(".undo");
    const open = root.querySelector(".open");

    thumb.querySelectorAll(":scope > svg").forEach((s) => s.remove());
    if (msg.thumb && !msg.thumb.startsWith("blob:")) {
      thumb.style.backgroundImage = `url("${String(msg.thumb).replace(/"/g, "%22")}")`;
    } else if (msg.state !== "undone") {
      thumb.style.backgroundImage = "";
      if (msg.icon === "link") thumb.insertAdjacentHTML("afterbegin", LINK);
    }

    root.querySelector(".text b").textContent = msg.title || "";
    root.querySelector(".text span").textContent = msg.subtitle || "";
    delete el.dataset.unreachable;

    if (msg.state === "saving") {
      badge.className = "badge busy";
      badge.innerHTML = '<div class="spin"></div>';
      undo.hidden = true;
      open.hidden = true;
      clearTimeout(hideTimer);
    } else if (msg.state === "saved") {
      ids = msg.ids || [];
      badge.className = "badge ok";
      badge.innerHTML = CHECK;
      undo.hidden = !ids.length;
      open.hidden = false;
      open.textContent = "Open in Offprint";
      hide(msg.subtitle === "Tagging…" ? 9000 : 4500);
    } else if (msg.state === "undone") {
      ids = [];
      badge.className = "badge busy";
      badge.innerHTML = CHECK;
      undo.hidden = true;
      open.hidden = true;
      hide(1800);
    } else {
      ids = [];
      badge.className = "badge err";
      badge.innerHTML = CROSS;
      undo.hidden = true;
      open.hidden = !msg.unreachable;
      open.textContent = "Open Offprint";
      if (msg.unreachable) el.dataset.unreachable = "1";
      hide(6000);
    }
    requestAnimationFrame(() => el.classList.add("in"));
  }
})();
