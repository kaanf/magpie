# Changelog

## [Unreleased]

## [0.1.13] — 2026-12-24

The first release under the Magpie name — and Magpie now lives in Safari too.

#### 🧭 Save from Safari (new)
- **Right-click any image → Save Image to Magpie.** A submenu lists your two most
  recent collections, Unsorted, every collection and **New Collection…**, so a
  reference lands exactly where it belongs in one move.
- **Right-click a page or a link → Save Page / Save Link to Magpie** — saved as a web
  link with an automatic screenshot.
- **Toolbar button**: see every image on the page as a grid, pick several, choose
  the library and collection, and save them in one go.
- A small **"Saved to …" toast** confirms each save, with **Undo** and **Open in
  Magpie**. With an AI provider connected, new images are **auto-tagged** and the
  tags appear right in the toast.
- Images behind a login save too: Safari fetches them with your own session.
  Optionally keeps the page link on each saved image.
- If Magpie isn't running, the extension opens it for you.
- Turn it on in **Safari → Settings → Extensions → Magpie**, or from Magpie's
  **Settings → General → Save from Safari**. It only talks to Magpie on your own
  Mac — websites can't reach your library.

#### 🎨 A fresh look
- New Magpie app icon and brand mark.
- Redesigned toolbar with centred tabs, an always-open search field and compact
  menus that open right under the pointer.
- New **Collections** and **Boards** pages, a redesigned **asset detail** view and
  a dark glass **Settings** window with a new AI Providers layout.
- Board canvas: new header, arrow tool and labels on frames.
- New installer window: drag Magpie onto Applications over a sky of clouds.

#### 🛠 Fixes
- ←/→ arrow keys browse assets again in the detail view.
- Web link titles no longer show raw HTML entities (`&amp;` and friends).
- Fixed a crash at launch and the toolbar layout in full screen.
- Minimum window size of 720 × 480 so the layout never breaks.

#### Under the hood
- Forked from Manather 0.1.12 (including the disk thumbnail cache, derived gallery
  cache and off-main-thread file I/O).
- Renamed to Magpie: app, Xcode project, bundle ID `com.manath.magpie`, data folder
  `~/Library/Application Support/MagpieAssets/`, Keychain service and MCP server
  name. Magpie keeps its own library, separate from Manather's.
