// Cumulus for Safari — background script.
//
// Opens the menu on the page (menu.js), builds the right-click menu and runs the
// saves. Everything is sent to the running Cumulus app over http://127.0.0.1
// (see BrowserExtensionBridge.swift).

const API = "http://127.0.0.1:4320/ext";
const NATIVE = "com.manath.magpie";
const menus = browser.menus || browser.contextMenus;
const UNSORTED = "Unsorted";
const MAX_INLINE_BYTES = 40 * 1024 * 1024;
const PAGE_SCRIPTS = ["pictures.js", "menu.js", "content.js"];

// ---------------------------------------------------------------------------
// What the extension remembers. Settings live in the app.
//
// recent: collections used last, newest first. places, theme, defaultPlace: the
// app's last answer, so the menu opens at once and also while the app is closed.

const DEFAULTS = { recent: [], places: [], theme: "system", defaultPlace: null, hintSeen: false };

async function memory() {
  return { ...DEFAULTS, ...(await browser.storage.local.get(Object.keys(DEFAULTS))) };
}

const remember = (patch) => browser.storage.local.set(patch);

async function rememberPlace(name) {
  const { recent } = await memory();
  await remember({ recent: [name, ...recent.filter((n) => n !== name)].slice(0, 2) });
}

/// The last collection used that still exists, else the one new saves go to in the app.
function currentPlace(m) {
  const exists = (name) => name === UNSORTED || m.places.some((p) => p.name === name);
  return [...m.recent, m.defaultPlace].find((name) => name && exists(name)) || UNSORTED;
}

const menuStatus = (m) => ({ places: m.places, theme: m.theme, place: currentPlace(m), hint: !m.hintSeen });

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
    throw new AppError("Cumulus isn't running", true);
  }
  const json = await res.json().catch(() => ({ ok: false, error: `Cumulus answered ${res.status}` }));
  if (!json.ok) throw new AppError(json.error || "Something went wrong");
  return json;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/// Calls the app; if it isn't running, opens it behind Safari and retries.
async function api(action, payload = {}) {
  try {
    return await call(action, payload);
  } catch (err) {
    if (!err.unreachable) throw err;
    await openApp({ activate: false });
    for (let i = 0; i < 14; i++) {
      await sleep(700);
      try {
        return await call(action, payload);
      } catch (retryErr) {
        if (!retryErr.unreachable) throw retryErr;
      }
    }
    throw new AppError("Cumulus did not open", true);
  }
}

async function openApp({ activate }) {
  try {
    const reply = await browser.runtime.sendNativeMessage(NATIVE, { action: "launchApp", activate });
    return !!reply?.ok;
  } catch {
    return false;
  }
}

/// Asks the app what is new. Doesn't open it. Throws when it is closed.
async function refresh(pageURL) {
  const s = await call("status", { url: pageURL || null });
  await remember({ places: s.places || [], theme: s.theme || "system", defaultPlace: s.defaultCollection || null });
  return s;
}

// ---------------------------------------------------------------------------
// The menu on the page

browser.action.onClicked.addListener((tab) => toggleMenu(tab));
browser.commands?.onCommand.addListener(async (command, tab) => {
  if (command !== "open-menu") return;
  toggleMenu(tab || (await browser.tabs.query({ active: true, currentWindow: true }))[0]);
});

async function toggleMenu(tab) {
  if (!tab) return;
  const message = { type: "toggle", status: menuStatus(await memory()) };
  let reply = await ask(tab.id, message);
  if (!reply && (await inject(tab.id))) reply = await ask(tab.id, message);
  if (!reply) return explainProtectedPage(tab.id);
  if (!reply.open) return;
  try {
    const { savedOn } = await refresh(tab.url);
    ask(tab.id, { type: "status", status: { ...menuStatus(await memory()), savedOn: savedOn || null } });
  } catch {
    /* the app is closed: what we remember is on the page already */
  }
}

/// Pages that were open before the extension was turned on don't have the scripts yet.
async function inject(tabId) {
  try {
    await browser.scripting.executeScript({ target: { tabId }, files: PAGE_SCRIPTS });
    return true;
  } catch {
    return false;
  }
}

/// Safari's own pages take no scripts, so this one answer is a small popover.
async function explainProtectedPage(tabId) {
  try {
    await browser.action.setPopup({ tabId, popup: "protected.html" });
    await browser.action.openPopup();
  } catch {
    /* it opens on the next click instead */
    return;
  }
  setTimeout(() => browser.action.setPopup({ tabId, popup: "" }).catch(() => {}), 500);
}

// ---------------------------------------------------------------------------
// Right-click menu

let rebuilding = Promise.resolve();

function rebuildMenus() {
  rebuilding = rebuilding.then(buildMenus, buildMenus);
  return rebuilding;
}

async function buildMenus() {
  await refresh().catch(() => {}); // the app is closed: use the remembered list
  const m = await memory();
  const current = currentPlace(m);
  const names = [...m.places.map((p) => p.name), UNSORTED];
  const recent = m.recent.filter((n) => names.includes(n));

  await menus.removeAll();
  const add = (props) => menus.create({ contexts: ["image"], ...props });
  const place = (name) =>
    add({ id: `img:to:${name}`, parentId: "img", type: "checkbox", checked: name === current, title: name });

  add({ id: "img", title: "Save Picture to Cumulus" });
  recent.forEach(place);
  if (recent.length) add({ id: "img:line1", parentId: "img", type: "separator" });
  names.filter((n) => !recent.includes(n)).forEach(place);
  add({ id: "img:line2", parentId: "img", type: "separator" });
  add({ id: "img:new", parentId: "img", title: "New Collection…" });

  add({ id: "page", title: "Save Page to Cumulus", contexts: ["page"] });
  add({ id: "link", title: "Save Link to Cumulus", contexts: ["link"] });
}

menus.onClicked.addListener(async (info, tab) => {
  const id = String(info.menuItemId);
  const tabId = tab?.id;
  const m = await memory();
  const page = { url: info.pageUrl || tab?.url, title: tab?.title || "" };

  if (id === "img:new") {
    const message = { type: "newCollection", status: menuStatus(m), src: info.srcUrl || null };
    if (!(await ask(tabId, message)) && (await inject(tabId))) await ask(tabId, message);
  } else if (id.startsWith("img:to:")) {
    const picture = (await ask(tabId, { type: "clicked", src: info.srcUrl || null })) || { src: info.srcUrl, alt: "" };
    await save({ items: [picture], page, place: id.slice(7) }, tabId);
  } else if (id === "page") {
    await save({ items: null, page, place: currentPlace(m) }, tabId);
  } else if (id === "link") {
    await save({ items: null, page: { url: info.linkUrl, title: info.linkText || "" }, place: currentPlace(m), isLink: true }, tabId);
  }
});

// ---------------------------------------------------------------------------
// Saving

const stopped = new Set();

/// Runs one save from start to notice. `items`: pictures; null for the page itself.
async function save({ run = `${Date.now()}`, items, page, place, isLink = false }, tabId) {
  const collection = place === UNSORTED ? null : place;
  const total = items?.length || 0;
  const saved = [];
  const failed = [];
  let error = null;

  for (let i = 0; i < Math.max(total, 1); i++) {
    if (stopped.has(run)) break;
    tell(tabId, { type: "saving", run, total, done: i });
    try {
      saved.push(items ? await savePicture(items[i], page, collection, tabId) : await savePage(page, collection));
    } catch (err) {
      error = err;
      // Nothing else will get through either.
      failed.push(...(err.unreachable && items ? items.slice(i) : items ? [items[i]] : []));
      if (err.unreachable) break;
    }
  }
  stopped.delete(run);

  if (saved.length) {
    await rememberPlace(place);
    await rebuildMenus(); // also brings the cover of a new collection
  }
  const { places } = await memory();
  const notice = { type: "notice", run, places };
  const ids = saved.map((s) => s.id);

  if (error) {
    const retry = { items: items && failed, page, place, isLink };
    const text = total > 1 && !error.unreachable ? `${failed.length} of ${total} pictures could not be saved` : error.message;
    tell(tabId, { ...notice, text, retry });
  } else if (!saved.length) {
    tell(tabId, { ...notice, text: "Nothing was saved", brief: true });
  } else {
    const what = !items ? (isLink ? "Link" : "Page") : ids.length === 1 ? "Picture" : `${ids.length} pictures`;
    tell(tabId, { ...notice, text: `${what} saved to ${place}`, place, ids });
  }
}

async function savePage({ url, title }, collection) {
  if (!/^https?:/i.test(url || "")) throw new AppError("Only web pages can be saved");
  return api("savePage", { url, title: title || null, collection });
}

async function savePicture({ src, fallback, alt }, page, collection, tabId) {
  if (!src) throw new AppError("There is no picture here");
  let used = src;
  let bytes = await pictureBytes(src, tabId);
  if (!bytes.dataBase64 && fallback) {
    const shown = await pictureBytes(fallback, tabId);
    if (shown.dataBase64) [used, bytes] = [fallback, shown];
  }
  return api("saveImage", { ...bytes, src: used, alt: alt || "", pageURL: page.url || "", pageTitle: page.title || "", collection });
}

/// Gets the picture with the browser's own cookies/session, so pictures behind a
/// login still save. Empty when that fails: then the app downloads the address.
async function pictureBytes(src, tabId) {
  try {
    if (src.startsWith("blob:")) return (await ask(tabId, { type: "readBlob", src })) || {};
    const res = await fetch(src, { credentials: "include" });
    if (!res.ok) return {};
    const blob = await res.blob();
    // A login or error page instead of the picture.
    if (!blob.size || blob.size > MAX_INLINE_BYTES || blob.type.startsWith("text/html")) return {};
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

async function undo(ids, tabId) {
  try {
    await call("undo", { ids });
    tell(tabId, { type: "notice", text: "Moved to Trash", brief: true });
  } catch (err) {
    tell(tabId, { type: "notice", text: err.message });
  }
}

// ---------------------------------------------------------------------------
// Messages to and from the page

/// null when nobody is there to answer.
async function ask(tabId, message) {
  if (tabId == null) return null;
  try {
    return (await browser.tabs.sendMessage(tabId, message)) ?? null;
  } catch {
    return null;
  }
}

const tell = (tabId, message) => void ask(tabId, message);

browser.runtime.onMessage.addListener((msg, sender) => {
  const tabId = sender.tab?.id;
  switch (msg?.type) {
    case "save":
      save(msg, tabId);
      break;
    case "stop":
      stopped.add(msg.run);
      break;
    case "undo":
      undo(msg.ids, tabId);
      break;
    case "open":
      openApp({ activate: true }).then((opened) => opened || call("open").catch(() => {}));
      break;
    case "hintSeen":
      remember({ hintSeen: true });
      break;
    default:
      return undefined;
  }
  return Promise.resolve({ ok: true });
});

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
