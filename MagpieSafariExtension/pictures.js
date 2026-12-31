// Cumulus for Safari — finding pictures on a page.
//
// What counts as a picture, which one is under the pointer, and the largest file
// the page has for it. No UI here (see menu.js).

globalThis.CumulusPictures ??= (() => {
  const MIN_SIDE = 48; // smaller ones are icons and avatars
  const isSVG = (src) => /^data:image\/svg/i.test(src) || /\.svg($|[?#])/i.test(src);

  function absolute(src) {
    try {
      return new URL(src, document.baseURI).href;
    } catch {
      return null;
    }
  }

  /// "a.jpg 400w, b.jpg 800w" → [{ src, size }]. Addresses may contain commas.
  function parseSrcset(srcset) {
    const out = [];
    for (const m of (srcset || "").matchAll(/(\S*[^,\s])(?:\s+([\d.]+)([wx]))?\s*(?:,|$)/g)) {
      const src = absolute(m[1]);
      if (src) out.push({ src, size: m[2] ? Number(m[2]) : 1 });
    }
    return out;
  }

  /// The largest version in the set the browser itself chose from.
  function largest(img) {
    const shown = img.currentSrc || img.src;
    const sets = [img.srcset];
    if (img.parentElement?.tagName === "PICTURE") {
      for (const source of img.parentElement.querySelectorAll("source")) sets.push(source.srcset);
    }
    for (const set of sets.map(parseSrcset)) {
      if (!set.some((c) => c.src === shown)) continue;
      return set.reduce((best, c) => (c.size > best.size ? c : best)).src;
    }
    return shown;
  }

  function backgroundSource(el) {
    if (el === document.body || el === document.documentElement) return null;
    const m = /url\((?:"([^"]+)"|'([^']+)'|([^)]+))\)/.exec(getComputedStyle(el).backgroundImage || "");
    return m ? absolute(m[1] || m[2] || m[3]) : null;
  }

  /// { key, src, fallback, alt } of an element, or null when there is nothing to save.
  /// `key` is what is shown now: pages reuse one element for different pictures.
  function describe(el) {
    if (!el || !el.getBoundingClientRect) return null;
    const rect = el.getBoundingClientRect();
    if (rect.width < MIN_SIDE || rect.height < MIN_SIDE) return null;

    let key = null;
    let src = null;
    if (el.tagName === "IMG") {
      key = el.currentSrc || el.src;
      src = key && largest(el);
    } else if (el.tagName === "VIDEO") {
      const file = el.currentSrc || el.src;
      // A streamed video has no file of its own; its poster is a picture.
      key = src = /^https?:/i.test(file) ? file : el.poster || null;
    } else {
      key = src = backgroundSource(el);
    }
    if (!key || isSVG(key)) return null;
    const alt = el.alt || el.title || el.getAttribute("aria-label") || "";
    return { key, src, fallback: src === key ? null : key, alt };
  }

  function stackAt(x, y, scope = document) {
    const out = [];
    for (const el of scope.elementsFromPoint(x, y)) {
      if (el.shadowRoot && el.shadowRoot !== scope) {
        out.push(...stackAt(x, y, el.shadowRoot).filter((inner) => !out.includes(inner)));
      }
      out.push(el);
    }
    return out;
  }

  const area = (el) => {
    const r = el.getBoundingClientRect();
    return r.width * r.height;
  };

  /// The picture under a point, through the links and veils pages lay over it.
  /// A small button over a picture (next, like) keeps working as a button.
  function at(x, y) {
    let control = null;
    for (const el of stackAt(x, y)) {
      const picture = describe(el);
      if (picture) {
        if (control && !control.contains(el) && area(control) < area(el) * 0.5) return null;
        return { el, ...picture };
      }
      control ??= el.closest("button, input, select, textarea, [role=button], [contenteditable=true]");
    }
    return null;
  }

  function any() {
    return [...document.querySelectorAll("img, video")].some((el) => describe(el));
  }

  /// Files that only the page itself can read.
  async function readBlob(src) {
    try {
      const blob = await (await fetch(src)).blob();
      const dataURL = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(reader.result);
        reader.onerror = reject;
        reader.readAsDataURL(blob);
      });
      return { dataBase64: String(dataURL).split(",")[1], mime: blob.type || "" };
    } catch {
      return {};
    }
  }

  return { at, any, describe, readBlob };
})();
