# Magpie

A native macOS library for everything you build with AI agents: references, skills,
MCP servers, code snippets, web links and prompts. Collect them into collections and
boards, then hand them to an agent through the built-in MCP server or a context pack.

Magpie is built with SwiftUI and SwiftData (with a few AppKit bridges) and started
from the [Manather](https://github.com/Manath-iq/Manather) codebase.

## Build

Requires Xcode 27 / macOS 26.5 SDK or newer.

```sh
xcodebuild -project Magpie.xcodeproj -scheme Magpie -configuration Debug \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

## License

[MIT](LICENSE). Includes code from Manather, © 2026 Manath-iq.
