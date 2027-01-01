// Cumulus for Safari — the menu on the page.
//
// The app's bottom menu, standing on any web page (Cape → Magpie → Redesign flow,
// frames 24.1–24.6). Nothing chosen: the whole page is saved. Click pictures: only
// those. The same capsule then shows the progress and the notice with Undo.
//
// It lives in a closed shadow root, so the page's CSS can't touch it. The page's
// security rules (CSP) can still block <style> and data: pictures, so the CSS is a
// constructed sheet and covers are drawn into a canvas.

globalThis.CumulusMenu ??= (() => {
  const Pictures = globalThis.CumulusPictures;
  const Cushion = globalThis.CumulusCushion;
  const UNSORTED = "Unsorted";
  const NOTICE_MS = 5000;

  // Values are the app's tokens (Theme.swift, FloatingMetrics); change them together.
  const CSS = `
    :host { all: initial; }
    .root {
      --ink: #2b2b2e; --muted: #525254; --idle: #474747; --main: #2b2b2e; --on-main: #fff;
      --fill: rgba(0,0,0,.075); --line: rgba(0,0,0,.1); --edge: rgba(0,0,0,.1); --frame: #85878c;
      --notice: #2b2b2e; --on-notice: #fff; --quiet: rgba(255,255,255,.15);
      --glass: rgba(226,226,227,.68); --panel: rgba(238,238,239,.76); --solid: #e9e9ea;
      --shadow: 0 6px 22px rgba(0,0,0,.14); --accent: #3478f6;
      color-scheme: light; color: var(--ink);
      font: 14px/20px -apple-system, system-ui, "Helvetica Neue", sans-serif;
      -webkit-font-smoothing: antialiased; -webkit-user-select: none; user-select: none;
    }
    .root.dark {
      --ink: #e8e8ea; --muted: #c4c4c7; --idle: #ccc; --main: #f1f1f2; --on-main: #1d1e21;
      --fill: rgba(255,255,255,.13); --line: rgba(255,255,255,.12); --edge: rgba(255,255,255,.2); --frame: #b9babf;
      --notice: #e8e8ea; --on-notice: #1d1e21; --quiet: rgba(0,0,0,.1);
      --glass: rgba(40,40,42,.64); --panel: rgba(34,34,36,.78); --solid: #2a2a2c;
      --shadow: 0 8px 24px rgba(0,0,0,.5);
      color-scheme: dark;
    }
    *, *::before, *::after { box-sizing: border-box; }
    svg { display: block; flex: none; fill: none; stroke: currentColor; stroke-linecap: round; stroke-linejoin: round; }
    button { all: unset; box-sizing: border-box; cursor: default; white-space: nowrap; flex: none; }
    :focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }

    .marks, .dock { position: fixed; z-index: 2147483647; pointer-events: none; }
    .marks { inset: 0; overflow: hidden; }
    .cushion { position: absolute; left: 0; top: 0; }
    .page { position: absolute; inset: 6px; border: 1.5px solid var(--frame); border-radius: 8px; }
    .sel { position: absolute; left: 0; top: 0; border: 1.5px solid var(--frame); }
    .dot { position: absolute; right: 13px; bottom: 13px; width: 22px; height: 22px; border-radius: 50%; display: grid; place-items: center; }
    .check { background: var(--main); color: var(--on-main); box-shadow: 0 0 0 1.5px rgba(255,255,255,.8); }
    .dark .check { box-shadow: 0 0 0 1.5px rgba(0,0,0,.4); }
    .empty { border: 1.5px solid #fff; background: rgba(0,0,0,.18); box-shadow: 0 0 3px rgba(0,0,0,.33); }
    .hover { border-color: transparent; }

    .dock { left: 12px; right: 12px; bottom: 22px; display: flex; flex-direction: column; align-items: center; gap: 12px; }
    .dock > * { pointer-events: auto; }
    .fade { animation: fade .15s ease both; }
    @keyframes fade { from { opacity: 0; } }
    .glass { background: var(--glass); -webkit-backdrop-filter: blur(30px) saturate(1.6); backdrop-filter: blur(30px) saturate(1.6); }
    .cap { height: 44px; max-width: 100%; border-radius: 22px; padding: 0 6px 0 0; display: flex; align-items: center;
      white-space: nowrap; overflow: hidden; box-shadow: var(--shadow); outline: none; }
    .tip { height: 34px; border-radius: 17px; padding: 0 16px; font-size: 13px; line-height: 34px; font-weight: 500;
      background: var(--notice); color: var(--on-notice); white-space: nowrap; pointer-events: none; }
    .icon { width: 44px; height: 44px; border-radius: 50%; display: grid; place-items: center; color: var(--idle); }
    .icon:hover { color: var(--ink); }
    .icon:focus-visible { outline-offset: -6px; }
    .what { padding-right: 14px; font-variant-numeric: tabular-nums; }
    .rule { flex: none; width: .5px; height: 20px; background: var(--frame); opacity: .6; }
    .place { height: 32px; margin: 0 8px 0 6px; padding: 0 9px 0 7px; border-radius: 16px; display: flex; align-items: center; gap: 8px; flex: 0 1 auto; min-width: 60px; }
    .place:hover, .place.open { background: var(--fill); }
    .place svg { color: var(--idle); }
    .name { overflow: hidden; text-overflow: ellipsis; max-width: 180px; }
    .thumb { flex: none; width: 20px; height: 20px; border-radius: 50%; background: var(--fill); color: var(--idle);
      display: grid; place-items: center; overflow: hidden; font-size: 11px; line-height: 20px; }
    canvas.thumb { display: block; }
    .main { height: 32px; border-radius: 16px; padding: 0 13px 0 15px; display: flex; align-items: center; gap: 8px;
      font-size: 13px; font-weight: 500; background: var(--main); color: var(--on-main); }
    .main svg { opacity: .65; }
    .main:active { opacity: .85; }
    .main[disabled] { opacity: .4; }
    .plain { padding: 0 10px 0 16px; font-weight: 500; height: 44px; line-height: 44px; }
    .spin { margin: 0 12px 0 16px; animation: spin .9s linear infinite; }
    @keyframes spin { to { transform: rotate(360deg); } }
    input { all: unset; box-sizing: border-box; width: 220px; min-width: 60px; height: 44px; cursor: text; caret-color: var(--accent);
      -webkit-user-select: text; user-select: text; }
    input::placeholder { color: var(--muted); }
    input:focus-visible { outline: none; }

    .list { position: absolute; bottom: 56px; width: 232px; max-width: 100%; max-height: min(360px, calc(100vh - 110px)); overflow-y: auto;
      overscroll-behavior: contain; padding: 5px; border-radius: 14px; background: var(--panel);
      box-shadow: inset 0 0 0 .5px var(--edge), var(--shadow);
      -webkit-backdrop-filter: blur(30px) saturate(1.6); backdrop-filter: blur(30px) saturate(1.6); }
    .row { width: 100%; height: 32px; padding: 0 9px; border-radius: 9px; display: flex; align-items: center; gap: 8px; }
    .row.on { background: var(--fill); outline: none; }
    .row .name { max-width: none; flex: 1; }
    .row svg { color: var(--idle); }
    .hr { height: .5px; margin: 5px 9px; background: var(--line); }

    .note { outline: none; height: 44px; max-width: 100%; border-radius: 22px; padding: 0 6px 0 18px; display: flex; align-items: center; gap: 8px;
      font-weight: 500; white-space: nowrap; background: var(--notice); color: var(--on-notice); box-shadow: var(--shadow); }
    .note.covered { padding-left: 12px; }
    .note.bare { padding-right: 18px; }
    .note .text { overflow: hidden; text-overflow: ellipsis; padding-right: 6px; }
    .note .thumb { background: var(--quiet); color: inherit; }
    .note button { height: 32px; border-radius: 16px; line-height: 32px; padding: 0 14px; background: var(--quiet); }
    .note button.strong { background: var(--on-notice); color: var(--notice); }

    @media (prefers-reduced-motion: reduce) { .fade { animation: none; } .spin { animation-duration: 3s; } }
    @media (prefers-reduced-transparency: reduce) { .glass, .list { background: var(--solid); -webkit-backdrop-filter: none; backdrop-filter: none; } }
  `;

  const ICONS = {
    close: [14, 14, 1.3, "m2.5 2.5 9 9m0-9-9 9"],
    back: [14, 14, 1.4, "M9 2.5 4.5 7 9 11.5"],
    updown: [10, 14, 1.2, "M2.5 5 5 2.500 7.500 5M2.500 9 5 11.500 7.500 9"],
    enter: [13, 13, 1.2, "M11.500 2.500V7h-10M4 4.500 1.500 7 4 9.500"],
    check: [12, 12, 1.4, "m2.500 6.500 2.300 2.300L9.500 3.500"],
    stack: [12, 12, 1.1, "M2.500 5h7v5h-7zM3.500 3h5"],
  };

  // -------------------------------------------------------------------------
  // Small DOM helpers

  const SVG = "http://www.w3.org/2000/svg";

  function svg(width, height, stroke, ...paths) {
    const el = document.createElementNS(SVG, "svg");
    const set = (node, attrs) => Object.entries(attrs).forEach(([k, v]) => node.setAttribute(k, v));
    set(el, { width, height, viewBox: `0 0 ${width} ${height}`, "stroke-width": stroke, "aria-hidden": "true" });
    for (const p of paths) {
      const path = document.createElementNS(SVG, "path");
      set(path, typeof p === "string" ? { d: p } : p);
      el.append(path);
    }
    return el;
  }

  const icon = (name) => svg(...ICONS[name]);

  function spinner() {
    const el = svg(20, 20, 2, { d: "M10 2.500a7.500 7.500 0 1 1 0 15a7.500 7.500 0 0 1 0-15", opacity: ".15" }, "M10 2.500A7.500 7.500 0 0 1 17.500 10");
    el.classList.add("spin");
    return el;
  }

  function h(tag, props = {}, ...children) {
    const el = document.createElement(tag);
    for (const [key, value] of Object.entries(props)) {
      if (key.startsWith("on")) el.addEventListener(key.slice(2), value);
      else if (key === "class") el.className = value;
      else if (value === true) el.setAttribute(key, "");
      else if (value !== false && value != null) el.setAttribute(key, value);
    }
    el.append(...children.filter((c) => c != null && c !== false));
    return el;
  }

  const rule = () => h("div", { class: "rule" });
  const plural = (n, videos) => {
    if (videos && videos < n) return `${n} selected`;
    const word = videos ? "video" : "picture";
    return n === 1 ? `1 ${word}` : `${n} ${word}s`;
  };

  /// A collection's circle: its emoji, or else its newest picture (PlaceThumb in the app).
  function thumb(name) {
    const place = state.places.find((p) => p.name === name);
    if (place?.emoji) return h("span", { class: "thumb", "aria-hidden": "true" }, place.emoji);
    if (!place?.cover) return h("span", { class: "thumb", "aria-hidden": "true" }, icon("stack"));
    const canvas = h("canvas", { class: "thumb", width: 60, height: 60, "aria-hidden": "true" });
    const bytes = Uint8Array.from(atob(place.cover), (c) => c.charCodeAt(0));
    createImageBitmap(new Blob([bytes], { type: "image/jpeg" }))
      .then((bitmap) => canvas.getContext("2d").drawImage(bitmap, 0, 0, 60, 60))
      .catch(() => {});
    return canvas;
  }

  // -------------------------------------------------------------------------
  // State

  /// mode: null (nothing on the page) · "menu" · "naming" · "saving" · "notice"
  const state = { mode: null, places: [], place: UNSORTED, theme: "system", listOpen: false, hint: false, savedOn: null };
  const picks = new Map(); // key → a picture or video of Pictures.at, and its mark
  let hover = null;
  let run = null; // the save in progress
  let notice = null;
  let noticeTimer = 0;
  let restoreFocus = null;

  let host, sheet, rootEl, marks, dock;
  const systemDark = matchMedia("(prefers-color-scheme: dark)");
  systemDark.addEventListener("change", applyTheme);

  const send = (message) => browser.runtime.sendMessage(message);
  const isPicking = () => state.mode === "menu" || state.mode === "naming";

  function mount() {
    if (host?.isConnected) return;
    if (!host) {
      host = document.createElement("cumulus-menu");
      const root = host.attachShadow({ mode: "closed" });
      sheet = new CSSStyleSheet();
      sheet.replaceSync(CSS);
      root.adoptedStyleSheets = [sheet];
      marks = h("div", { class: "marks", "aria-hidden": "true" });
      dock = h("div", { class: "dock" });
      rootEl = h("div", { class: "root" }, marks, dock);
      root.append(rootEl);
      // What is typed or clicked here is not the page's business.
      for (const type of ["keydown", "keyup", "keypress", "input", "paste", "click", "pointerdown", "mousedown", "pointerup", "mouseup"]) {
        root.addEventListener(type, (e) => e.stopPropagation());
      }
      root.addEventListener("keydown", onKey);
    }
    document.documentElement.append(host);
    applyTheme();
  }

  function applyTheme() {
    const dark = state.theme === "system" ? systemDark.matches : state.theme === "dark";
    rootEl?.classList.toggle("dark", dark);
  }

  function unmount() {
    clearTimeout(noticeTimer);
    stopPicking();
    picks.clear();
    state.mode = null;
    state.listOpen = false;
    notice = null;
    host?.remove();
    restoreFocus?.focus?.({ preventScroll: true });
    restoreFocus = null;
  }

  function apply(status) {
    if (!status) return;
    for (const key of ["places", "theme", "hint", "savedOn"]) if (status[key] !== undefined) state[key] = status[key];
    if (status.place && !state.placeChosen) state.place = status.place;
    if (host) applyTheme();
  }

  // -------------------------------------------------------------------------
  // Opening and closing

  function open(status, { naming = false, picture = null } = {}) {
    clearTimeout(noticeTimer);
    picks.clear();
    state.placeChosen = false;
    state.listOpen = false;
    state.savedOn = null;
    apply(status);
    state.hint = state.hint && Pictures.any();
    if (picture) addPick(picture);
    restoreFocus ??= document.activeElement;
    mount();
    startPicking();
    setMode(naming ? "naming" : "menu");
  }

  function toggle(status) {
    if (isPicking()) unmount();
    else if (state.mode !== "saving") open(status);
    return { open: isPicking() };
  }

  /// Fresher facts from the app, a moment after opening.
  function update(status) {
    if (!isPicking()) return;
    apply(status);
    state.hint = state.hint && Pictures.any();
    if (state.listOpen) showList(true);
    else if (state.mode === "menu") render();
  }

  function setMode(mode) {
    state.mode = mode;
    render(true);
  }

  // -------------------------------------------------------------------------
  // Drawing the capsule

  /// `changed`: another kind of content, so the capsule fades and stretches to it.
  function render(changed = false) {
    const before = dock.querySelector(".cap, .note")?.getBoundingClientRect().width;
    const active = dock.getRootNode().activeElement;
    const focused = active?.dataset.focus;
    const views = { menu: menuView, naming: namingView, saving: savingView, notice: noticeView };
    dock.replaceChildren(...views[state.mode]().filter(Boolean));
    marks.hidden = !isPicking();
    drawMarks();

    const capsule = dock.querySelector(".cap, .note");
    if (state.listOpen) placeList();
    const target = (focused && dock.querySelector(`[data-focus="${focused}"]`)) || dock.querySelector("input") || (isPicking() || active ? capsule : null);
    target?.focus({ preventScroll: true });

    const width = capsule.getBoundingClientRect().width;
    if (before && Math.abs(before - width) > 1 && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
      capsule.animate([{ width: `${before}px` }, { width: `${width}px` }], { duration: 360, easing: "cubic-bezier(.2,.9,.25,1)" });
    } else if (changed && !before) {
      capsule.classList.add("fade");
    }
  }

  function menuView() {
    const n = picks.size;
    const tip = n ? null : state.savedOn ? `Saved ${state.savedOn}` : state.hint ? "Click a picture or video to save only that" : null;
    return [
      state.listOpen ? listView() : tip && h("div", { class: "tip" }, tip),
      h("div", { class: "cap glass", role: "dialog", "aria-label": "Save to Cumulus", tabindex: "-1" },
        h("button", { class: "icon", "data-focus": "close", "aria-label": "Close", onclick: unmount }, icon("close")),
        h("div", { class: "what", "aria-live": "polite" }, n ? plural(n, [...picks.values()].filter((p) => p.isVideo).length) : "Whole page"),
        rule(),
        h("button", { class: `place${state.listOpen ? " open" : ""}`, "data-focus": "place", "aria-haspopup": "listbox", "aria-expanded": String(state.listOpen),
          "aria-label": `Collection: ${state.place}`, onclick: () => showList(!state.listOpen) },
          thumb(state.place), h("span", { class: "name" }, state.place), icon("updown")),
        h("button", { class: "main", "data-focus": "save", onclick: save }, !n && state.savedOn ? "Save again" : "Save", icon("enter"))),
    ];
  }

  // Collections

  function listView() {
    const row = (name, label, action, extra) =>
      h("button", { class: "row", role: "option", "aria-selected": String(name === state.place), tabindex: "-1", onclick: action,
        onpointermove: (e) => highlight(e.currentTarget) }, ...extra, h("span", { class: "name" }, label), name === state.place && icon("check"));
    const choose = (name) => () => {
      state.place = name;
      state.placeChosen = true;
      showList(false);
    };
    return h("div", { class: "list fade", role: "listbox", "aria-label": "Collections" },
      ...state.places.map((p) => row(p.name, p.name, choose(p.name), [thumb(p.name)])),
      state.places.length > 0 && h("div", { class: "hr" }),
      row(null, "New collection…", () => { state.listOpen = false; setMode("naming"); }, []),
      row(UNSORTED, UNSORTED, choose(UNSORTED), []));
  }

  function showList(isOpen) {
    state.listOpen = isOpen;
    render();
    if (!isOpen) return;
    const current = dock.querySelector('.row[aria-selected="true"]') || dock.querySelector(".row");
    highlight(current);
    current.scrollIntoView({ block: "nearest" });
  }

  /// Stands over the collection's name, inside the window.
  function placeList() {
    const list = dock.querySelector(".list");
    const area = dock.getBoundingClientRect();
    const left = dock.querySelector(".place").getBoundingClientRect().left - area.left;
    list.style.left = `${Math.max(0, Math.min(left, area.width - list.offsetWidth))}px`;
  }

  function highlight(row) {
    dock.querySelector(".row.on")?.classList.remove("on");
    row?.classList.add("on");
  }

  function moveHighlight(step) {
    const rows = [...dock.querySelectorAll(".row")];
    const next = rows[(rows.indexOf(dock.querySelector(".row.on")) + step + rows.length) % rows.length];
    highlight(next);
    next.scrollIntoView({ block: "nearest" });
  }

  // A new collection: the menu becomes the field, as in the app. The app creates
  // the collection together with the first save, so giving up leaves nothing behind.

  function namingView() {
    const add = h("button", { class: "main", disabled: true, onclick: () => finishNaming(field.value) }, "Add", icon("enter"));
    const field = h("input", { type: "text", placeholder: "New collection", "aria-label": "New collection", maxlength: 80, autocomplete: "off", spellcheck: "false",
      oninput: () => add.toggleAttribute("disabled", !field.value.trim()) });
    return [h("div", { class: "cap glass", role: "dialog", "aria-label": "New collection", tabindex: "-1" },
      h("button", { class: "icon", "aria-label": "Back", onclick: () => setMode("menu") }, icon("back")), field, add)];
  }

  function finishNaming(raw) {
    const name = raw.trim();
    if (!name) return;
    const known = [UNSORTED, ...state.places.map((p) => p.name)].find((n) => n.toLowerCase() === name.toLowerCase());
    state.place = known || name;
    state.placeChosen = true;
    if (!known) state.places = [{ name }, ...state.places];
    setMode("menu");
  }

  // Saving

  function save() {
    if (state.mode !== "menu") return;
    const items = [...picks.values()].map(Pictures.request);
    begin({ items: items.length ? items : null, page: { url: location.href, title: document.title }, place: state.place });
  }

  function begin(job) {
    const id = `${Date.now()}-${Math.random()}`;
    if (job.items) job = { ...job, items: job.items.map(Pictures.renew) };
    showSaving({ run: id, total: job.items?.length || 0, done: 0, isVideo: job.items?.[0].isVideo });
    send({ type: "save", run: id, ...job }).catch(() =>
      showNotice({ run: id, text: "Safari stopped the extension", retry: job }));
  }

  function savingView() {
    const { total, done, isVideo, progress } = run;
    const canStop = total > 1 || isVideo;
    const percent = isVideo && progress ? ` ${Math.round(progress * 100)}%` : "…";
    const text = total > 1 ? `Saving ${Math.min(done + 1, total)} of ${total}${percent}` : isVideo ? `Saving video${percent}` : total ? "Saving picture…" : "Saving page…";
    return [h("div", { class: "cap glass", role: "status", tabindex: "-1" }, spinner(), h("div", { class: "what" }, text),
      canStop && rule(), canStop && h("button", { class: "plain", onclick: stop }, "Stop"))];
  }

  function stop() {
    if (run?.total > 1 || run?.isVideo) send({ type: "stop", run: run.run }).catch(() => {});
  }

  function showSaving(next) {
    clearTimeout(noticeTimer);
    const isNew = state.mode !== "saving";
    run = next;
    mount();
    stopPicking();
    state.listOpen = false;
    if (isNew) setMode("saving");
    else render();
  }

  // Notices

  function noticeView() {
    const { text, place, ids, retry, brief } = notice;
    const button = (label, action, strong) => h("button", { class: strong ? "strong" : "", onclick: action }, label);
    const buttons = [
      ids?.length && button("Undo", () => { send({ type: "undo", ids }).catch(() => {}); }),
      ids?.length && button("Open", () => { send({ type: "open", ids }).catch(() => {}); unmount(); }, true),
      retry && button("Try again", () => begin(retry), true),
    ].filter(Boolean);
    return [h("div", { class: `note${place ? " covered" : ""}${buttons.length ? "" : " bare"}`, role: "status", tabindex: "-1",
      // Undo leaves the pointer here, so a short notice doesn't wait for it.
      onpointerenter: () => brief || clearTimeout(noticeTimer), onpointerleave: () => brief || leaveSoon(2500) },
      place && thumb(place), h("span", { class: "text" }, text), ...buttons)];
  }

  function showNotice(next) {
    // The answer to an older save must not cover a menu opened since.
    if (isPicking() || (state.mode === "saving" && next.run && next.run !== run?.run)) return;
    if (next.places) state.places = next.places;
    run = null;
    notice = next;
    mount();
    setMode("notice");
    leaveSoon(next.brief ? 1800 : next.retry ? 9000 : NOTICE_MS);
  }

  function leaveSoon(delay) {
    clearTimeout(noticeTimer);
    noticeTimer = setTimeout(() => state.mode === "notice" && unmount(), delay);
  }

  // -------------------------------------------------------------------------
  // Keys

  function onKey(e) {
    if (e.isComposing) return;
    const take = () => { e.preventDefault(); e.stopImmediatePropagation(); };
    if (e.key === "Escape") {
      take();
      if (state.mode === "saving") stop();
      else if (state.listOpen) showList(false);
      else if (state.mode === "naming") setMode("menu");
      else unmount();
      return;
    }
    if (state.mode === "naming" && e.key === "Enter") {
      take();
      finishNaming(dock.querySelector("input").value);
    } else if (state.mode === "menu" && state.listOpen) {
      if (e.key === "ArrowDown" || e.key === "ArrowUp") { take(); moveHighlight(e.key === "ArrowDown" ? 1 : -1); }
      if (e.key === "Enter" || e.key === " ") { take(); dock.querySelector(".row.on")?.click(); }
    } else if (state.mode === "menu" && e.key === "Enter") {
      const own = e.target.closest?.("[data-focus=close], [data-focus=place]");
      if (!own) { take(); save(); }
    }
  }

  /// Keys pressed while the page itself has the focus.
  function onPageKey(e) {
    if (e.composedPath().includes(host)) return; // handled in the shadow root
    const typing = e.target.closest?.("input, textarea, select, [contenteditable=''], [contenteditable=true]");
    if (e.key === "Escape" || (e.key === "Enter" && !typing)) onKey(e);
  }

  // -------------------------------------------------------------------------
  // Choosing pictures on the page

  let frame = 0;
  let preparing = 0;
  let pressed = null; // the picture the pointer went down on
  const PRESS = ["pointerdown", "mousedown", "pointerup", "mouseup", "click"];

  function startPicking() {
    stopPicking();
    PRESS.forEach((type) => window.addEventListener(type, onPress, true));
    window.addEventListener("pointermove", onMove, true);
    window.addEventListener("keydown", onPageKey, true);
    document.documentElement.addEventListener("pointerleave", onLeave);
    const follow = () => {
      drawMarks();
      frame = requestAnimationFrame(follow);
    };
    frame = requestAnimationFrame(follow);
  }

  function stopPicking() {
    PRESS.forEach((type) => window.removeEventListener(type, onPress, true));
    window.removeEventListener("pointermove", onMove, true);
    window.removeEventListener("keydown", onPageKey, true);
    document.documentElement.removeEventListener("pointerleave", onLeave);
    cancelAnimationFrame(frame);
    clearTimeout(preparing);
    Cushion.stop();
    leaving.clear();
    pressed = null;
    hover = null;
    marks?.replaceChildren();
  }

  const isOurs = (e) => e.composedPath().includes(host);

  function onPress(e) {
    if (isOurs(e)) return;
    const plain = e.button === 0 && !e.metaKey && !e.ctrlKey;
    if (e.type === "pointerdown") {
      pressed = plain ? Pictures.at(e.clientX, e.clientY) : null;
      Cushion.prepare(pressed);
      if (state.listOpen) showList(false);
    }
    if (!plain || !pressed) return;
    // The link or lightbox under the picture must not open.
    e.preventDefault();
    e.stopImmediatePropagation();
    if (e.type !== "click") return;
    const now = Pictures.at(e.clientX, e.clientY);
    if (now?.el === pressed.el) togglePick(pressed, { x: e.clientX, y: e.clientY });
    pressed = null;
  }

  const leaving = new Set(); // marks of pictures no longer chosen, fading

  function togglePick(picture, click) {
    const isOn = !picks.has(picture.key);
    if (!isOn) {
      const pick = picks.get(picture.key);
      picks.delete(picture.key);
      leaving.add(pick);
      fade(pick.mark, false).then(() => {
        leaving.delete(pick);
        pick.mark.remove();
      });
    } else {
      addPick(picture);
      fade(picks.get(picture.key).mark, true);
      if (state.hint) {
        state.hint = false;
        send({ type: "hintSeen" }).catch(() => {});
      }
    }
    Cushion.play(picture, click, isOn, marks);
    if (state.mode === "menu") render();
  }

  /// The frame comes while the picture gives way (cushion.js), not before it.
  function fade(mark, isIn) {
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return Promise.resolve();
    const steps = [{ opacity: 0 }, { opacity: 1 }];
    const timing = isIn ? { duration: 420, delay: 170, fill: "backwards" } : { duration: 260, fill: "forwards" };
    return mark.animate(isIn ? steps : steps.reverse(), { easing: "ease-in-out", ...timing }).finished.catch(() => {});
  }

  function addPick(picture) {
    picks.set(picture.key, { ...picture, mark: h("div", { class: "sel" }, h("div", { class: "dot check" }, icon("check"))) });
  }

  function onMove(e) {
    const before = hover?.key;
    hover = isOurs(e) ? null : Pictures.at(e.clientX, e.clientY);
    if (hover?.key === before) return;
    clearTimeout(preparing);
    const next = hover;
    if (next) preparing = setTimeout(() => Cushion.prepare(next), 60); // not for pictures only passed over
  }

  function onLeave() {
    hover = null;
  }

  const hoverMark = h("div", { class: "sel hover" }, h("div", { class: "dot empty" }));
  const pageMark = h("div", { class: "page" });

  /// Every frame while choosing: pages scroll, load and move their pictures.
  function drawMarks() {
    if (!isPicking()) return;
    toggleMark(pageMark, picks.size === 0);
    for (const pick of picks.values()) {
      const shown = pick.el?.isConnected && Pictures.describe(pick.el)?.key === pick.key;
      toggleMark(pick.mark, shown);
      if (shown) surround(pick.mark, pick.el);
    }
    for (const pick of leaving) if (pick.el?.isConnected) surround(pick.mark, pick.el);
    const hovering = hover?.el.isConnected && !picks.has(hover.key);
    toggleMark(hoverMark, hovering);
    if (hovering) surround(hoverMark, hover.el);
  }

  function toggleMark(mark, isShown) {
    if (isShown && !mark.isConnected) marks.append(mark);
    else if (!isShown && mark.isConnected) mark.remove();
  }

  /// 2 pt of air, then the line.
  function surround(mark, el) {
    const r = el.getBoundingClientRect();
    const radius = parseFloat(getComputedStyle(el).borderTopLeftRadius) || 0;
    const look = `${r.left},${r.top},${r.width},${r.height},${radius}`;
    if (mark.look === look) return;
    mark.look = look;
    Object.assign(mark.style, {
      transform: `translate(${r.left - 3.5}px, ${r.top - 3.5}px)`,
      width: `${r.width + 7}px`,
      height: `${r.height + 7}px`,
      borderRadius: `${Math.max(4, radius) + 3}px`,
    });
  }

  return { toggle, open, update, showSaving, showNotice };
})();
