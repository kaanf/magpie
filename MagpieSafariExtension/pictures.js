// Cumulus for Safari — finding pictures on a page.
//
// What counts as a picture, which one is under the pointer, and the largest file
// the page has for it; for videos, the addresses they come from. No UI here (see menu.js).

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

  /// Addresses where well-known sites and image servers keep the full file of a reduced
  /// copy. These are guesses: the background script downloads them and keeps the largest.
  const RULES = [
    // X: only in the format it was uploaded in, never as WebP.
    [/^pbs\.twimg\.com$/, (u) => {
      if (!/^\/(media|card_img|\w+_video_thumb)\//.test(u.pathname)) return [];
      const version = (name, format) => {
        const v = new URL(u);
        v.pathname = v.pathname.replace(/:\w+$/, ""); // the old "a.jpg:large"
        v.searchParams.set("name", name);
        if (format) v.searchParams.set("format", format);
        return v.href;
      };
      const format = u.searchParams.get("format");
      if (format !== "webp") return [version("orig", format)];
      return [version("orig", "jpg"), version("orig", "png"), version("4096x4096", "webp")];
    }],
    [/\.pinimg\.com$/, (u) => path(u, /^\/\d+x\d*(_RS)?\//, "/originals/")],
    [/\.(googleusercontent|ggpht)\.com$/, (u) => path(u, /=[swh]\d+[^/]*$/, "=s0")],
    [/^upload\.wikimedia\.org$/, (u) => path(u, /\/thumb(\/.+)\/[^/]+$/, "$1")],
    [/^i\d*\.ytimg\.com$/, (u) => path(u, /^\/vi(?:_webp)?\/([^/]+)\/.*$/, "/vi/$1/maxresdefault.jpg", true)],
    [/\.(media-amazon|ssl-images-amazon)\.com$/, (u) => path(u, /\._[^/]*_(?=\.\w+$)/, "")],
    [/\.ebayimg\.com$/, (u) => path(u, /\/s-l\d+(?=\.\w+$)/, "/s-l1600")],
    [/^preview\.redd\.it$/, (u) => [`https://i.redd.it/${u.pathname.replace(/^\/(?:.*-)?/, "")}`]],
    [/^miro\.medium\.com$/, (u) => path(u, /\/(?:v2\/)?(?:resize|max|fit|format)[:/].*\//, "/")],
    [/\.behance\.net$/, (u) => path(u, /\/project_modules\/[^/]+\//, "/project_modules/source/")],
    [/\.artstation\.com$/, (u) => ["4k", "large"].flatMap((size) => path(u, /\/(smaller_square|small_square|small|medium|large)\/(?=[^/]+$)/, `/${size}/`))],
    [/^res\.cloudinary\.com$/, (u) => path(u, /\/upload\/(?:[a-z]{1,3}_[^/]+\/)+/, "/upload/")],
    // Servers that shrink a file whose own address is in theirs.
    [/./, (u) => {
      const inner = /^\/(_next|_vercel)\/image/.test(u.pathname) ? u.searchParams.get("url")
        : /\/image\/fetch\/.*?(https?(?::|%3A).+)$/i.exec(u.pathname)?.[1] || /\/cdn-cgi\/image\/[^/]+\/(.+)$/.exec(u.pathname)?.[1];
      if (!inner) return [];
      try {
        return [new URL(/^https?%3A/i.test(inner) ? decodeURIComponent(inner) : inner, u.origin).href];
      } catch {
        return [];
      }
    }],
    // WordPress "a-300x200.jpg", Shopify "a_300x.jpg".
    [/./, (u) => path(u, /(?:-\d{2,4}x\d{2,4}|_(?:\d{2,4}x\d{0,4}|x\d{2,4})(?:_crop_\w+)?(?:@\dx)?)(?=\.\w+$)/, "")],
    // "a.jpg?w=300&q=75"
    [/./, (u) => {
      const v = new URL(u);
      for (const name of [...v.searchParams.keys()]) if (SIZING.test(name)) v.searchParams.delete(name);
      return [v.href];
    }],
  ];
  const SIZING = /^(w|h|width|height|imwidth|resize|fit|crop|q|quality|dpr|compress|vertical|sw|sh)$/i;

  function path(u, from, to, dropsQuery = false) {
    if (!from.test(u.pathname)) return [];
    const v = new URL(u);
    v.pathname = u.pathname.replace(from, to);
    if (dropsQuery) v.search = "";
    return [v.href];
  }

  function originals(src) {
    let url;
    try {
      url = new URL(src);
    } catch {
      return [];
    }
    if (!/^https?:$/.test(url.protocol)) return [];
    return RULES.flatMap(([host, find]) => (host.test(url.hostname) ? find(url) : []));
  }

  const BIGGER = ["data-original", "data-orig-file", "data-large-file", "data-large_image", "data-full", "data-full-src", "data-zoom-image",
    "data-zoom-src", "data-high-res-src", "data-highres", "data-hires", "data-old-hires", "data-src"];

  /// Larger files the page itself names: in lazy loading, or behind a link to a picture.
  function named(el) {
    const out = BIGGER.map((name) => el.getAttribute(name)).filter((v) => v && /^(https?:|\/|\.)/.test(v));
    const link = el.closest("a[href]")?.href;
    if (link && /^https?:[^?#]+\.(jpe?g|png|webp|avif|gif|heic|tiff?)([?#]|$)/i.test(link) && !/\/wiki\/File:/.test(link)) out.push(link);
    return out.map(absolute).filter((src) => src && !isSVG(src));
  }

  const MAX_FILES = 7;

  /// { src, fallbacks }: every file this picture may have, the best guess first and the
  /// one on the page last.
  function files(shown, more = []) {
    const all = [...new Set([...originals(shown), ...more])].filter((src) => src !== shown).slice(0, MAX_FILES - 1);
    const [src, ...fallbacks] = [...all, shown];
    return { src, fallbacks };
  }

  // -------------------------------------------------------------------------
  // Videos
  //
  // Most sites stream: the video element only has a blob: address, and the page loads
  // a playlist (.m3u8) by itself. The browser tells which addresses were loaded.

  const playlists = new Set();
  try {
    new PerformanceObserver((list) => {
      for (const { name } of list.getEntries()) {
        if (!/^https?:[^?#]+\.m3u8([?#]|$)/i.test(name)) continue;
        playlists.delete(name);
        playlists.add(name);
        if (playlists.size > 200) playlists.delete(playlists.values().next().value);
      }
    }).observe({ type: "resource", buffered: true });
  } catch {
    /* then only videos with a file of their own can be saved */
  }

  /// X names a video's preview picture and its files after the same number.
  const videoNumber = (src) => /^https:\/\/pbs\.twimg\.com\/(?:\w+_video_thumb|amplify_video)\/(\d+)\//.exec(src || "")?.[1];
  const gifName = (src) => /^https:\/\/pbs\.twimg\.com\/tweet_video_thumb\/([\w-]+)/.exec(src || "")?.[1];

  /// Everything the page loaded that may be this video. The app compares the lengths.
  function videoSources(el, preview) {
    const own = [el?.currentSrc, el?.src].filter((src) => /^https?:/i.test(src || ""));
    if (own.length) return [...new Set(own)];
    const gif = gifName(preview);
    if (gif) return [`https://video.twimg.com/tweet_video/${gif}.mp4`];
    const number = videoNumber(preview);
    const loaded = [...playlists].reverse();
    // The playlist with all versions is loaded first, so it is last here.
    if (number) return loaded.filter((src) => src.includes(`/${number}/`)).reverse().slice(0, 12);
    // Without the length another video of the page could be saved instead.
    return Number.isFinite(el?.duration) && el.duration > 0 ? loaded.slice(0, 12) : [];
  }

  const chosen = new Map(); // key → element, to look again before "Try again"

  /// What the background script needs to save a picture or video.
  function request({ el, key, src, fallbacks, alt, isVideo, preview }) {
    if (!isVideo) return { src, fallbacks, alt };
    if (el) chosen.set(key, new WeakRef(el));
    const video = el?.tagName === "VIDEO" ? el : null;
    return { key, isVideo, alt, preview, sources: videoSources(video, preview), duration: Number.isFinite(video?.duration) ? video.duration : null };
  }

  /// The same request with what the page has loaded since.
  function renew(item) {
    if (!item.isVideo) return item;
    const el = chosen.get(item.key)?.deref();
    const now = el?.isConnected ? request({ ...item, el }) : { ...item, sources: videoSources(null, item.preview) };
    return now.sources.length ? now : item;
  }

  function backgroundSource(el) {
    if (el === document.body || el === document.documentElement) return null;
    const m = /url\((?:"([^"]+)"|'([^']+)'|([^)]+))\)/.exec(getComputedStyle(el).backgroundImage || "");
    return m ? absolute(m[1] || m[2] || m[3]) : null;
  }

  /// { key, src, fallbacks, alt } of a picture, { key, isVideo, preview, alt } of a video,
  /// or null when there is nothing to save.
  /// `key` is what is shown now: pages reuse one element for different pictures.
  function describe(el) {
    if (!el || !el.getBoundingClientRect) return null;
    const rect = el.getBoundingClientRect();
    if (rect.width < MIN_SIDE || rect.height < MIN_SIDE) return null;

    const alt = el.alt || el.title || el.getAttribute("aria-label") || "";
    if (el.tagName === "VIDEO") {
      const key = el.currentSrc || el.src || el.poster;
      return key ? { key, isVideo: true, preview: el.poster || "", alt } : null;
    }
    const isImage = el.tagName === "IMG";
    const key = isImage ? el.currentSrc || el.src : backgroundSource(el);
    if (!key || isSVG(key)) return null;
    // X shows only the preview until the video plays.
    if (videoNumber(key) || gifName(key)) return { key, isVideo: true, preview: key, alt };
    return { key, ...files(key, isImage ? [...named(el), largest(el)] : []), alt };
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
    const stack = stackAt(x, y);
    for (const [i, el] of stack.entries()) {
      const picture = describe(el);
      if (picture) {
        if (control && !control.contains(el) && area(control) < area(el) * 0.5) return null;
        // A poster lies over its video: the video is meant.
        const video = el.tagName !== "VIDEO" && stack.slice(i + 1).find((v) => v.tagName === "VIDEO" && area(el) > area(v) * 0.9 && area(el) < area(v) * 1.1);
        const under = video && describe(video);
        if (under) return { el: video, ...under, preview: under.preview || picture.preview || "" };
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

  return { at, any, describe, files, request, renew, readBlob };
})();
