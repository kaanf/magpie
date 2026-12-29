// Offprint for Safari — background script.
//
// Builds the right-click menu ("Save Image to Offprint" with a collection
// submenu, "Save Page/Link to Offprint"), runs saves, and drives the toast that
// the content script draws on the page. Everything is sent to the running
// Offprint app over http://127.0.0.1 (see BrowserExtensionBridge.swift).

const API = "http://127.0.0.1:4320/ext";
const menus = browser.menus || browser.contextMenus;
const UNSORTED = "Unsorted";
const MAX_INLINE_BYTES = 40 * 1024 * 1024;

// ---------------------------------------------------------------------------
// Preferences (kept in extension storage)

const DEFAULT_PREFS = { keepLink: true, autoTag: true, libraryID: null, recent: [], collections: [] };

async function prefs() {
  const stored = await browser.storage.local.get(Object.keys(DEFAULT_PREFS));
  return { ...DEFAULT_PREFS, ...stored };
}

async function setPrefs(patch) {
  await browser.storage.local.set(patch);
}

/// Remembers a collection as most recently used (max two shown in the menu).
async function rememberCollection(name) {
  const { recent } = await prefs();
  const next = [name, ...recent.filter((n) => n !== name)].slice(0, 2);
  await setPrefs({ recent: next });
}

// ---------------------------------------------------------------------------
// Talking to the app

class AppError extends Error {
  constructor(message, unreachable = false) {
    super(message);
    this.unreachable = unreachable;
  }
}

async function call(action, payload = {}) {
  let res;
  try {
    res = await fetch(API, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Magpie-Extension": "1" },
      body: JSON.stringify({ action, ...payload }),
    });
  } catch {
    throw new AppError("Offprint isn't running.", true);
  }
  const json = await res.json().catch(() => ({ ok: false, error: `Offprint answered ${res.status}.` }));
  if (!json.ok) throw new AppError(json.error || "Something went wrong.");
  return json;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/// Calls the app; if it isn't running, launches it and retries for a few seconds.
async function api(action, payload = {}, { launch = true } = {}) {
  try {
    return await call(action, payload);
  } catch (err) {
    if (!err.unreachable || !launch) throw err;
    await launchApp();
    for (let i = 0; i < 14; i++) {
      await sleep(700);
      try {
        return await call(action, payload);
      } catch (retryErr) {
        if (!retryErr.unreachable) throw retryErr;
      }
    }
    throw err;
  }
}

async function launchApp() {
  try {
    await browser.runtime.sendNativeMessage("com.manath.magpie", { action: "launchApp" });
  } catch {
    /* nothing more we can do; the caller reports "not running" */
  }
}

// ---------------------------------------------------------------------------
// Context menu

let rebuilding = Promise.resolve();

function rebuildMenus() {
  rebuilding = rebuilding.then(buildMenus, buildMenus);
  return rebuilding;
}

async function buildMenus() {
  let p = await prefs();
  // Refresh the collection list from the app when it's up; keep the cached one otherwise.
  try {
    const status = await call("status", { libraryID: p.libraryID });
    await setPrefs({ collections: status.collections, libraryID: status.libraryID });
    p = await prefs();
  } catch {
    /* app closed — use the cached list */
  }

  await menus.removeAll();
  const last = p.recent[0] || UNSORTED;
  const add = (props) => menus.create(props);

  add({ id: "img", title: "Save Image to Offprint", contexts: ["image"] });
  const recent = p.recent.filter((n) => n === UNSORTED || p.collections.includes(n));
  if (recent.length) {
    add({ id: "img:hdr", parentId: "img", title: "Recent", enabled: false, contexts: ["image"] });
    for (const name of recent) {
      add({ id: `img:r:${name}`, parentId: "img", type: "checkbox", checked: name === last, title: name, contexts: ["image"] });
    }
    add({ id: "img:sep1", parentId: "img", type: "separator", contexts: ["image"] });
  }
  add({ id: `img:c:${UNSORTED}`, parentId: "img", type: "checkbox", checked: !recent.length && last === UNSORTED, title: UNSORTED, contexts: ["image"] });
  for (const name of p.collections) {
    if (recent.includes(name)) continue;
    add({ id: `img:c:${name}`, parentId: "img", type: "checkbox", checked: false, title: name, contexts: ["image"] });
  }
  add({ id: "img:sep2", parentId: "img", type: "separator", contexts: ["image"] });
  add({ id: "img:new", parentId: "img", title: "New Collection…", contexts: ["image"] });

  add({ id: "page", title: "Save Page to Offprint", contexts: ["page"] });
  add({ id: "link", title: "Save Link to Offprint", contexts: ["link"] });
}

menus.onClicked.addListener(async (info, tab) => {
  const id = String(info.menuItemId);
  const tabId = tab && tab.id;
  try {
    if (id.startsWith("img:r:") || id.startsWith("img:c:")) {
      await saveImageFromMenu(info, tab, id.slice(6));
    } else if (id === "img:new") {
      const name = await ask(tabId, { type: "prompt", message: "New collection name" });
      if (!name || !name.trim()) return;
      await api("createCollection", { name: name.trim(), libraryID: (await prefs()).libraryID });
      await saveImageFromMenu(info, tab, name.trim());
    } else if (id === "page") {
      await savePage(tab.url, tab.title, tabId);
    } else if (id === "link") {
      await savePage(info.linkUrl, info.linkText || null, tabId);
    }
  } catch (err) {
    toast(tabId, { state: "error", title: "Couldn't save", subtitle: err.message, unreachable: !!err.unreachable });
  } finally {
    rebuildMenus();
  }
});

// ---------------------------------------------------------------------------
// Saving

async function saveImageFromMenu(info, tab, collection) {
  const tabId = tab && tab.id;
  const target = (await ask(tabId, { type: "lastTarget" })) || {};
  const src = info.srcUrl || target.src;
  if (!src) throw new AppError("No image found under the cursor.");

  toast(tabId, { state: "saving", title: "Saving to Offprint…", thumb: src });
  const result = await saveOne({ src, alt: target.alt, pageURL: info.pageUrl || tab.url, pageTitle: tab.title, collection, tabId });
  await rememberCollection(collection);
  await announceSaved(tabId, [result], collection, src);
}

/// Saves one image; returns the app's answer ({ id, title, tagging }).
async function saveOne({ src, alt, pageURL, pageTitle, collection, tabId }) {
  const p = await prefs();
  const bytes = await imageBytes(src, tabId);
  return api("saveImage", {
    ...bytes,
    src,
    alt: alt || "",
    pageURL: pageURL || "",
    pageTitle: pageTitle || "",
    collection: collection === UNSORTED ? null : collection,
    libraryID: p.libraryID,
    keepLink: p.keepLink,
    autoTag: p.autoTag,
  });
}

async function announceSaved(tabId, results, collection, thumb) {
  const ids = results.map((r) => r.id);
  const where = collection === UNSORTED ? "Unsorted" : collection;
  const title = results.length === 1 ? `Saved to ${where}` : `Saved ${results.length} images to ${where}`;
  const tagging = results.length === 1 && results[0].tagging;
  toast(tabId, { state: "saved", title, subtitle: tagging ? "Tagging…" : results[0].subtitle || "", thumb, ids });

  if (tagging) {
    try {
      const { tags } = await call("awaitTags", { id: ids[0] });
      toast(tabId, { state: "update", subtitle: tags.length ? `Tagged: ${tags.slice(0, 4).join(", ")}` : "" });
    } catch {
      toast(tabId, { state: "update", subtitle: "" });
    }
  }
}

async function savePage(url, title, tabId) {
  if (!url || !/^https?:/i.test(url)) throw new AppError("Only web pages (http/https) can be saved.");
  const p = await prefs();
  const collection = p.recent[0] || UNSORTED;
  toast(tabId, { state: "saving", title: "Saving page to Offprint…" });
  const result = await api("savePage", {
    url,
    title: title || null,
    collection: collection === UNSORTED ? null : collection,
    libraryID: p.libraryID,
  });
  const where = collection === UNSORTED ? "Unsorted" : collection;
  toast(tabId, { state: "saved", title: `Saved to ${where}`, subtitle: result.title || url, ids: [result.id], icon: "link" });
}

/// Gets the image bytes with the browser's own cookies/session, so images
/// behind a login still save. Falls back to letting the app download the URL.
async function imageBytes(src, tabId) {
  try {
    if (src.startsWith("data:")) {
      const m = src.match(/^data:([^;,]+)?(;base64)?,(.*)$/s);
      if (m && m[2]) return { dataBase64: m[3], mime: m[1] || "image/png" };
      return {};
    }
    if (src.startsWith("blob:")) {
      return (await ask(tabId, { type: "readBlob", src })) || {};
    }
    const res = await fetch(src, { credentials: "include" });
    if (!res.ok) return {};
    const blob = await res.blob();
    if (!blob.size || blob.size > MAX_INLINE_BYTES) return {};
    return { dataBase64: await toBase64(blob), mime: blob.type || "" };
  } catch {
    return {};
  }
}

async function toBase64(blob) {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

// ---------------------------------------------------------------------------
// Content-script helpers

async function ask(tabId, message) {
  if (tabId == null) return null;
  try {
    return await browser.tabs.sendMessage(tabId, message);
  } catch {
    return null;
  }
}

function toast(tabId, payload) {
  if (tabId == null) return;
  browser.tabs.sendMessage(tabId, { type: "toast", ...payload }).catch(() => {});
}

// ---------------------------------------------------------------------------
// Messages from the popup and the toast

browser.runtime.onMessage.addListener((msg, sender) => {
  switch (msg && msg.type) {
    case "status":
      return popupStatus();
    case "setPrefs":
      return setPrefs(msg.prefs).then(() => rebuildMenus()).then(() => ({ ok: true }));
    case "saveMany":
      saveMany(msg).catch(() => {});
      return Promise.resolve({ ok: true });
    case "savePageFromPopup":
      savePage(msg.url, msg.title, msg.tabId).catch((err) =>
        toast(msg.tabId, { state: "error", title: "Couldn't save", subtitle: err.message, unreachable: !!err.unreachable })
      );
      return Promise.resolve({ ok: true });
    case "undo":
      return api("undo", { ids: msg.ids }, { launch: false })
        .then(() => {
          toast(sender.tab && sender.tab.id, { state: "undone", title: "Removed from Offprint" });
          return { ok: true };
        })
        .catch((err) => ({ ok: false, error: err.message }));
    case "open":
      return api("open", { id: (msg.ids || [])[0] || null }).catch(() => ({ ok: false }));
    case "launch":
      return launchApp().then(() => ({ ok: true }));
    default:
      return undefined;
  }
});

async function popupStatus() {
  const p = await prefs();
  try {
    const status = await call("status", { libraryID: p.libraryID });
    await setPrefs({ collections: status.collections, libraryID: status.libraryID });
    return { running: true, ...status, prefs: await prefs() };
  } catch (err) {
    return { running: false, error: err.message, prefs: p };
  }
}

/// Saves the images picked in the toolbar popup, one after another, so it keeps
/// going after the popup closes.
async function saveMany({ items, collection, tabId, pageURL, pageTitle }) {
  const results = [];
  let failed = 0;
  for (let i = 0; i < items.length; i++) {
    toast(tabId, { state: "saving", title: `Saving ${i + 1} of ${items.length}…`, thumb: items[i].src });
    try {
      results.push(await saveOne({ ...items[i], pageURL, pageTitle, collection, tabId }));
    } catch (err) {
      failed++;
      if (err.unreachable) {
        toast(tabId, { state: "error", title: "Couldn't save", subtitle: err.message, unreachable: true });
        return;
      }
    }
  }
  await rememberCollection(collection);
  rebuildMenus();
  if (!results.length) {
    toast(tabId, { state: "error", title: "Couldn't save", subtitle: "None of the images could be saved." });
    return;
  }
  if (failed) results[0].subtitle = `${failed} couldn't be saved`;
  await announceSaved(tabId, results, collection, items[0].src);
}

// ---------------------------------------------------------------------------
// Keep the menu fresh

browser.runtime.onInstalled.addListener(rebuildMenus);
browser.runtime.onStartup.addListener(rebuildMenus);
let lastRefresh = 0;
browser.tabs.onActivated.addListener(() => {
  if (Date.now() - lastRefresh < 15000) return;
  lastRefresh = Date.now();
  rebuildMenus();
});
rebuildMenus();
