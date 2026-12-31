// Cumulus for Safari — content script.
//
// Runs in every page and passes the background script's messages on: to the menu
// (menu.js) and to the picture finder (pictures.js). It also remembers what was
// right-clicked, for the picture's name.

(() => {
  if (window.top !== window || globalThis.__cumulusLoaded) return;
  globalThis.__cumulusLoaded = true;

  const Menu = globalThis.CumulusMenu;
  const Pictures = globalThis.CumulusPictures;

  let target = null;
  document.addEventListener("contextmenu", (e) => {
    target = Pictures.at(e.clientX, e.clientY);
  }, true);

  /// The right-clicked picture; Safari's own answer wins if they differ.
  function clicked(src) {
    if (target && (!src || src === target.key || src === target.src)) return target;
    return src ? { el: null, key: src, src, fallback: null, alt: "" } : null;
  }

  browser.runtime.onMessage.addListener((msg) => {
    switch (msg?.type) {
      case "toggle":
        return Promise.resolve(Menu.toggle(msg.status));
      case "status":
        Menu.update(msg.status);
        return Promise.resolve(true);
      case "newCollection":
        Menu.open(msg.status, { naming: true, picture: clicked(msg.src) });
        return Promise.resolve(true);
      case "clicked": {
        const picture = clicked(msg.src);
        return Promise.resolve(picture && { src: picture.src, fallback: picture.fallback, alt: picture.alt });
      }
      case "saving":
        Menu.showSaving(msg);
        return Promise.resolve(true);
      case "notice":
        Menu.showNotice(msg);
        return Promise.resolve(true);
      case "readBlob":
        return Pictures.readBlob(msg.src);
      default:
        return undefined;
    }
  });
})();
