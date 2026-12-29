// Offprint for Safari — toolbar popup ("Save to Offprint").
// Lists the images on the current page; the picked ones are saved by the
// background script so saving keeps going after the popup closes.

const UNSORTED = "Unsorted";
const $ = (id) => document.getElementById(id);

let tab = null;
let images = [];
const selected = new Set();
let status = null;

async function init() {
  [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  status = await browser.runtime.sendMessage({ type: "status" });
  if (!status || !status.running) {
    showOffline();
    return;
  }
  $("main").hidden = false;
  fillLibraries();
  fillCollections();
  $("keepLink").checked = status.prefs.keepLink;
  $("autoTag").checked = status.prefs.autoTag;
  $("autoTag").closest(".li").hidden = !status.autoTagAvailable;

  let host = "";
  try { host = new URL(tab.url).host + new URL(tab.url).pathname.replace(/\/$/, ""); } catch {}
  $("host").textContent = host;

  let page = null;
  try {
    page = await browser.tabs.sendMessage(tab.id, { type: "collectImages" });
  } catch {}
  images = (page && page.images) || [];
  renderGrid();
}

function showOffline() {
  $("libPill").hidden = true;
  $("offline").hidden = false;
  $("launch").addEventListener("click", async () => {
    $("launch").textContent = "Opening…";
    await browser.runtime.sendMessage({ type: "launch" });
    setTimeout(() => location.reload(), 2500);
  });
}

function fillLibraries() {
  const sel = $("library");
  sel.innerHTML = "";
  for (const lib of status.libraries) {
    const o = new Option(lib.name, lib.id, false, lib.id === status.libraryID);
    sel.add(o);
  }
  const current = status.libraries.find((l) => l.id === status.libraryID);
  $("libName").textContent = current ? current.name : "Library";
  $("libPill").hidden = status.libraries.length < 2 && !current;
}

function fillCollections() {
  const sel = $("collection");
  sel.innerHTML = "";
  const last = status.prefs.recent[0];
  const names = [UNSORTED, ...status.collections];
  const pick = names.includes(last) ? last : UNSORTED;
  for (const name of names) sel.add(new Option(name, name, false, name === pick));
  sel.add(new Option("New Collection…", "__new__"));
  $("colName").textContent = pick;
}

function renderGrid() {
  const grid = $("grid");
  grid.innerHTML = "";
  $("count").textContent = images.length ? `On this page · ${images.length} image${images.length === 1 ? "" : "s"}` : "On this page";
  $("selectAll").hidden = !images.length;
  $("empty").hidden = !!images.length;
  images.forEach((img, i) => {
    const b = document.createElement("button");
    b.style.backgroundImage = `url("${img.src.replace(/"/g, "%22")}")`;
    b.title = img.alt || "";
    if (selected.has(i)) b.classList.add("sel");
    b.addEventListener("click", () => {
      selected.has(i) ? selected.delete(i) : selected.add(i);
      b.classList.toggle("sel");
      updateButton();
    });
    grid.appendChild(b);
  });
  updateButton();
}

function updateButton() {
  const n = selected.size;
  const btn = $("save");
  if (!images.length) {
    btn.textContent = "Save page";
    btn.disabled = false;
  } else {
    btn.textContent = n ? `Save ${n} image${n === 1 ? "" : "s"}` : "Select images to save";
    btn.disabled = n === 0;
  }
  $("selectAll").textContent = images.length && n === images.length ? "Select none" : "Select all";
}

$("selectAll").addEventListener("click", (e) => {
  e.preventDefault();
  if (selected.size === images.length) selected.clear();
  else images.forEach((_, i) => selected.add(i));
  renderGrid();
});

$("keepLink").addEventListener("change", (e) => browser.runtime.sendMessage({ type: "setPrefs", prefs: { keepLink: e.target.checked } }));
$("autoTag").addEventListener("change", (e) => browser.runtime.sendMessage({ type: "setPrefs", prefs: { autoTag: e.target.checked } }));

$("library").addEventListener("change", async (e) => {
  await browser.runtime.sendMessage({ type: "setPrefs", prefs: { libraryID: e.target.value, recent: [] } });
  status = await browser.runtime.sendMessage({ type: "status" });
  fillLibraries();
  fillCollections();
});

$("collection").addEventListener("change", (e) => {
  if (e.target.value === "__new__") {
    const name = (window.prompt("New collection name", "") || "").trim();
    if (name) {
      if (!status.collections.includes(name)) status.collections.push(name);
      status.prefs.recent = [name, ...status.prefs.recent.filter((n) => n !== name)];
      fillCollections();
    } else {
      e.target.value = $("colName").textContent;
    }
    return;
  }
  $("colName").textContent = e.target.value;
});

$("save").addEventListener("click", async () => {
  const collection = $("collection").value === "__new__" ? UNSORTED : $("collection").value;
  if (!images.length) {
    await browser.runtime.sendMessage({ type: "setPrefs", prefs: { recent: [collection, ...status.prefs.recent.filter((n) => n !== collection)].slice(0, 2) } });
    await browser.runtime.sendMessage({ type: "savePageFromPopup", url: tab.url, title: tab.title, tabId: tab.id });
    window.close();
    return;
  }
  const items = [...selected].sort((a, b) => a - b).map((i) => ({ src: images[i].src, alt: images[i].alt }));
  await browser.runtime.sendMessage({ type: "saveMany", items, collection, tabId: tab.id, pageURL: tab.url, pageTitle: tab.title });
  window.close();
});

init();
