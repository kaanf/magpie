<p align="center"><img src="docs/icon.png" alt="cumulus's icon, an old photo of clouds" width="128"></p>

<h1 align="center">cumulus</h1>

<p align="center">a little mac library for the things you build with ai agents.</p>

<p align="center"><img src="docs/hero.jpg" alt="cumulus's library: collections on top, a masonry grid of saved references below" width="100%"></p>

a cumulus is the cloud that piles up, and the latin word for a heap. this one collects the pieces your projects are made of: design references, screenshots, background videos, claude code skills, mcp server configs, code snippets, links and prompts.

put them in a collection, and when you start a new project, export that collection as a context pack. it's a folder with a `CLAUDE.md` (or `AGENTS.md`), a catalogue of every asset and the files themselves, so you can drop it into a repo, type "start", and the agent builds from your references instead of guessing. agents can also reach the library directly through the built-in mcp server.

## what it does

- a masonry grid of everything you saved: images, gifs, videos, web links (with an automatic screenshot of the page), code snippets, skills and mcp configs
- search across names, prompts, notes, tags and code. filter by one of seven colours, which are picked out of every image when you save it
- collections, and an asset can sit in more than one.
- a detail view with the colour palette (click to copy hex), the generation prompt, notes, tags and collections
- several libraries, each one exportable as a zip
- imports your skills and mcp servers from `~/.claude` in one click

<p align="center"><img src="docs/library-light.jpg" alt="the library in the light theme, with a code snippet, a skill and an mcp server among the images" width="100%"></p>

<p align="center"><img src="docs/collections.jpg" alt="collections page, with the export menu open: claude code, agents.md or generic" width="100%"></p>

### context packs

right click a collection, pick **export for…** and choose claude code, agents.md or generic. cumulus asks what you're building (a site, an app, a bot, the stack, who it's for), and you can leave it empty and let the agent work it out from the material.

what you get:

- `CLAUDE.md` / `AGENTS.md` / `README.md`: what this is, where things are, and a **start** section
- `context.md`: every asset with its description, prompt, palette, size, tags, source and path
- `images/` and `snippets/` with the files
- for claude code, skills go straight into `.claude/skills/` and mcp servers into `.mcp.json`, so a claude code session in that folder is set up already
- `manifest.json` for anything that wants to read it
- optionally a `git init` and a first commit

### the mcp server

turn it on in settings and cumulus serves its library at `http://127.0.0.1:4319/mcp`. an agent can search the library and read assets (it gets the file path for media), create libraries and collections, add images, snippets, links, skills and mcp configs, and export a collection as a context pack. everything shows up in the grid as it happens.

it's off by default, it only listens on your own mac, it needs a token, and you can switch off each group of tools (browse, create, add, edit, export) on its own.

### ai, if you want it

connect a provider in settings (openrouter, openai, anthropic, gemini, xai, deepseek, mistral, or ollama running locally) and cumulus can tag images by looking at them, make variations of an image, and sharpen your export brief. keys are kept in the macos keychain. nothing here needs ai, it's all optional.

<p align="center"><img src="docs/detail.jpg" alt="detail view: an aerial photo of the sea with its palette, name and tags beside it" width="49%"> <img src="docs/settings.jpg" alt="settings, ai providers tab, with anthropic connected" width="49%"></p>

## save from safari

cumulus comes with a safari extension. right click any image and choose **save image to cumulus**, then the collection it belongs in. right click a page or a link to save that instead. a little toast tells you where it went, with undo, and shows the tags when auto-tag is on.

the toolbar button shows every image on the page, so you can pick a few and save them together.

<p align="center"><img src="docs/safari-right-click.jpg" alt="right click menu in safari with save image to cumulus and a list of collections" width="49%"> <img src="docs/safari-toolbar.jpg" alt="the extension's popover in safari with three images picked" width="49%"></p>

it saves images behind a login too, since safari fetches them with your own session. if cumulus isn't running, the extension opens it.

turn it on in **safari › settings › extensions › cumulus**, or from cumulus's **settings › general › save from safari**.

### built, but not tried in safari yet

the extension builds, signs and is embedded in the app, but i haven't run it in real safari yet. if something's off, please [open an issue](https://github.com/kaanf/magpie/issues).

## installing

grab `Cumulus-vx.y.z.dmg` from the [releases page](https://github.com/kaanf/magpie/releases), open it and drag cumulus into applications. it runs on macos 26.5 or later, on apple silicon and intel macs.

## building

```sh
xcodebuild -project Magpie.xcodeproj -scheme Magpie -configuration Debug \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
open build/Build/Products/Debug/Cumulus.app
```

you need xcode 27 (the macos 26.5 sdk). with ad-hoc signing safari treats the extension as unsigned, so turn on **develop › allow unsigned extensions** (safari forgets it every time it quits). to make the styled installer dmg: `dmg/make-dmg.sh path/to/Cumulus.app Magpie.dmg`.

## project layout

```text
Magpie/GalleryGridView.swift          the main window: toolbar, grid, filters, import
Magpie/AssetItem.swift                the asset model (swiftdata)
Magpie/AssetDetailView.swift          full screen view, with InspectorView beside it
Magpie/ContextPackExporter.swift      collection → context pack
Magpie/MCPServer.swift                json-rpc / mcp tools, MCPLibraryService does the work
Magpie/BrowserExtensionBridge.swift   where the safari extension talks to the app
Magpie/AIClient.swift                 tags, variations and briefs from your provider
MagpieSafariExtension/                the safari extension (manifest, menus, popover, toast)
dmg/                                  installer background and the script that builds the dmg
```

## privacy

your library stays on your mac, in `~/Library/Application Support/MagpieAssets/`. no accounts and no analytics. the app only goes online when you ask it to: saving a link or an image from a url, or talking to the ai provider you connected. the mcp server and the safari bridge only listen on `127.0.0.1`.

## license

mit, see [LICENSE](LICENSE). cumulus started from the [manather](https://github.com/Manath-iq/Manather) codebase and includes its code, © 2026 Manath-iq. ai provider logos come from [lobe icons](https://github.com/lobehub/lobe-icons) (mit); the logos themselves belong to their owners. the welcome sky is rendered from [jangafx's cloud pack](https://jangafx.com/software/embergen/download/free-vdb-animations) (cc0) and nasa's deep star maps 2020; the name in it follows the ems allure font (sil ofl).

---

made by Kaan Fırat
