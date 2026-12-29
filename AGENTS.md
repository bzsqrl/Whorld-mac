# Whorld for macOS

This repository, [bzsqrl/Whorld-mac](https://github.com/bzsqrl/Whorld-mac) (branch `main`), is derived from [victimofleisure/Whorld](https://github.com/victimofleisure/Whorld) (Chris Korda's sacred-geometry visualizer, V2) and keeps its full history; it's a standalone repository, not a GitHub fork. The goal is a native macOS port. Remotes: `origin` is Whorld-mac, `upstream` is victimofleisure/Whorld, and the local `master` branch is the upstream baseline the port started from. The full plan, with phases and status, is in `PORT_PLAN.md`. Read it before starting work, and update its status checkboxes when a task is finished. The design for audio reactivity and Ableton Link (Phase 9) is in `AUDIO_PLAN.md`. Where the work stands, the open items and how the user likes to work are in `HANDOFF.md`: read it at the start of a session, and update its "Where things stand" when stopping. What was built, measured and decided before is in `HANDOFF_HISTORY.md`: search it for the part you're changing, don't read it all.

License: GPLv3. Every new file gets a GPLv3 header and keeps the original copyright notice where code is derived from Whorld. Under the copyright line (`Copyright 2026 Jeff Matson.`) goes the credit line `Written with Claude (Anthropic).`; it's a credit, not a copyright notice.

## Repository layout

- `trunk/Whorld/` — the original Windows source (C++, MFC, Direct2D). **Reference only.** Do not edit it, except for small changes that could be sent upstream, and only when the user asks.
- `mac/engine/` — portable C++17 engine extracted from the Windows source. No Windows headers, no MFC, no Apple headers.
- `mac/engine/tests/` — engine unit tests and golden-image tests.
- `mac/renderer/` — the drawing backends (Objective-C++, `.mm`), implementing the engine's renderer interface: Core Graphics (`CGRenderer`, CPU) and Metal (`MetalRenderer`, GPU, coverage mode on Apple GPUs; its portable geometry is in `mac/renderer/gpu/`). The app's live view uses Metal by default; exports use Metal wherever `MetalRenderer::CanDrawCoverage`, else Core Graphics. Core Graphics' antialiased rasterizer isn't repeatable on several threads at once, so don't parallelize antialiased Core Graphics drawing (PORT_PLAN Phase 8). Aliased frames follow Direct2D's pixel-center rule in both renderers (Metal natively; `CGBitmapRenderer` through `AliasedRaster`, not Core Graphics' own aliased rasterizer), checked against screenshots of Windows Whorld in `testdata/screenshots/`.
- `mac/tools/` — command-line tools: `whorld-render` renders a patch or snapshot to PNG and compares images.
- `mac/app/` — the macOS app (Swift / SwiftUI, Xcode project), talking to the engine through a thin Objective-C++ bridge.
- `mac/app/Whorld/Theme.swift` — the sqrl theme shared with GLim (Settings > Appearance; the format, roles and built-in colours are GLim's `SQRL_THEMES.md`, CC0): it must resolve a choice to the same colours as GLim's `glim/themes.py`. Colour by role, never a fixed colour: in SwiftUI the accent is the `.tint` style (`Color.accentColor` ignores the theme) and other roles come from `@Environment(\.palette)`; AppKit drawing uses `Theme.ns(_:)` / `Theme.accent` in `draw(_:)`. Every SwiftUI root, a scene's or an `NSHostingView`'s, takes `.themed()`: the environment doesn't cross into a hosting view. The picture is never themed.
- Names: GLim's `SQRL_NAMES.md` (CC0) lists the words, keys and style the sqrl apps share (Perform Bar, Blackout, Auto Advance, Detach, Show Tips on Hover…; headings as "Parameters"; tips naming the menu item and key). When renaming something or adding a feature GLim has, keep to it, and update it there when Whorld's names change.
- `mac/third_party/Syphon-Framework` — git submodule (BSD), built from source and embedded by the app's Build Syphon and Embed Syphon phases. Don't edit it; update it by moving the submodule to a tested commit.
- `mac/third_party/link` — git submodule: Ableton Link (GPLv2 or later), with its own `asio-standalone` submodule, header-only, compiled into `WHLink.mm` alone. Pinned to a release tag. Clone with `git submodule update --init --recursive`.
- `mac/third_party/hap`, `snappy`, `bc7enc` — git submodules for HAP video export: Vidvox's HAP reference code (BSD), Google's Snappy (BSD, pinned to a release tag) and rgbcx/bc7enc (MIT or public domain). Don't edit them: `mac/renderer/hap/HapLibraries.cpp` compiles all three as one unit (warnings off), and `mac/renderer/HapEncoder` uses them.
- `mac/testdata/` — sample `.whp` patches, `.whs` snapshots and reference PNGs exported from Windows Whorld.

## Build and test

These commands are created in Phase 0 of the plan. Keep this section accurate as the build changes.

- Engine + tests: `cmake -S mac -B build && cmake --build build && ctest --test-dir build --output-on-failure` (`build/` defaults to Debug); on macOS the renderer needs the HAP submodules (`git submodule update --init mac/third_party/hap mac/third_party/snappy mac/third_party/bc7enc`)
- Timing: use an optimized tree, `cmake -S mac -B build-release -DCMAKE_BUILD_TYPE=Release && cmake --build build-release`; Debug CPU code runs about 10× slower. Metal timings: `build-release/renderer/tests/spike_metal --samples 0 --no-golden --patches name1,name2` (full screen; `--aa 1` forces antialiasing; see PORT_PLAN Phase 8)
- Metal tests: `test_metal` checks the Windows golden images and every sample patch against Core Graphics (every third patch in a Debug build); it skips where there's no Apple GPU; `WHORLD_NO_METAL=1` (tests or app) acts as if there were none, to try the Intel fallback
- Render a frame: `build/tools/whorld-render <file.whp|file.whs> --out frame.png` (run with no arguments for options); `--metal` draws it with Metal, `--antialias 0|1` overrides antialiasing, and a snapshot with `--as-shown --size WxH` is drawn as the window shows it (not as an export, which always antialiases)
- Compare images: `build/tools/whorld-render --compare a.png b.png --diff diff.png`
- Movie to video: `build/tools/whorld-render movie.whm --video out.mov --codec prores4444` (`--codec hap|hap-alpha|hapq|hapr` for HAP; or `--frame N --out f.png` for one frame); `--fps 30` for a lower rate, `--sound movie.wav [--sound-start S]` for its sound, `--crossfade N --duration S --pcm` for a seamless loop (the last N frames faded into the N before the video's first, exactly S seconds, uncompressed sound; the sound fades too when `--sound-start` is at least the fade's length)
- Audio-reactive video: `build/tools/whorld-render patch.whp --audio music.mp3 --video out.mov --mod modulation.json` (the Modulation window's export; run with no arguments for the other options)
- App: `xcodebuild -project mac/app/Whorld.xcodeproj -scheme Whorld build` (needs the submodule: `git submodule update --init`) (run the built app with `WHORLD_STATS=1` to print frame-rate stats)
- Release DMG: `sh mac/packaging/make_dmg.sh` (universal; builds in `build/package`; writes `build/dist/Whorld-<version>.dmg`, the version being `WhorldReleaseVersion`, e.g. `Whorld-1.0.0-rc.1.dmg`; volume "Whorld", without it). With a Developer ID Application certificate in the keychain it signs the app and Syphon.framework with the hardened runtime (`mac/packaging/Whorld.entitlements`), then signs, notarizes (`notarytool`, keychain profile `whorld-notary`) and staples the disk image; without one, or with `WHORLD_SIGN=adhoc`, it signs ad hoc and doesn't notarize. `WHORLD_NOTARIZE=0` signs without notarizing. The identity is found in the keychain: no name or team identifier goes in the repository
- Making a release: in `mac/app/Whorld/Info.plist` set `WhorldReleaseVersion` to the new tag without the `v` (e.g. `0.1.0-beta.3`; the update checker, `Updates.swift`, compares it with the release tags) and raise `CFBundleVersion`, also `CURRENT_PROJECT_VERSION` in the Xcode project and `mac/app/generate_project.py`; then test, build the DMG, tag `v<WhorldReleaseVersion>`, and publish the GitHub release (`--prerelease` for betas) with the DMG and its SHA-256
- App icon: `xcrun swiftc mac/packaging/make_icon.swift -o /tmp/make_icon && /tmp/make_icon mac/app/Whorld/AppIcon.icns`

On macOS, CMake also builds the Core Graphics and Metal renderers, the tools and the golden-image tests; on Linux it builds only the engine, the GPU renderer's portable geometry (`mac/renderer/gpu`) and their tests.

Run the engine tests after every engine change. Build the app after every change to the bridge, renderer or app.

## Website

https://whorld.sqrl.biz is kept in its own repository, not here: this repository holds no website code or files (it was `site/` until 2026-12-07). Its tour page is built there from this repository's Help page `mac/app/Help/tour.html`, so the Help page stays the one source for the tour's words. When features change, the website needs updating too: say so to the user. `docs/` here is the original Whorld's website from upstream: leave it alone.

## Rules for porting

- **Preserve behavior.** The point is that a patch looks the same on the Mac as on Windows. Port the math line by line; don't "improve" or simplify formulas, timing, or the order of operations while porting. If something looks like a bug in the original, keep the original behavior and note it in `PORT_PLAN.md` under "Upstream notes".
- **Cite the source.** When a function is ported, add a comment naming the original, e.g. `// ported from WhorldDraw.cpp CWhorldDraw::AddRing`.
- **Keep the engine portable.** `mac/engine` must compile with plain clang on macOS and Linux. Replace MFC and Win32 types as follows:
  - `CString`, `TCHAR`, `_T()`, `LPCTSTR` → `std::string` (UTF-8)
  - `CArray` / `CList` / `POSITION` → `std::vector` / `std::list` / iterators
  - `D2D_POINT_2F`, `D2D1_COLOR_F`, `CD2DSizeF` → small engine structs (`PointF`, `ColorF`, `SizeF`)
  - `CComPtr<ID2D1...>` objects → calls on the engine's `IRenderer` interface
  - `AfxBeginThread`, `CRITICAL_SECTION`, `Interlocked*` → `std::thread`, `std::mutex`, `std::atomic`
  - `PostMessage` to the main window → a callback the app supplies (the app hops to the main queue)
  - `HRESULT` / `CHECK()` → `bool` results or exceptions, decided once and used consistently
  - `__forceinline` → `inline`
- **Keep file formats compatible.** `.whp` patches and `.whl` playlists are tab-separated text and must round-trip with Windows Whorld. `.whs` snapshots and `.whm` movies are raw binary struct dumps: read them with explicit field-by-field little-endian decoding, never by `memcpy` into a struct, because type sizes and padding differ between MSVC and clang.
- **Coordinate systems.** Direct2D uses a top-left origin with y pointing down, in device-independent pixels (DIPs). Core Graphics in an `NSView` has y pointing up and needs the Retina backing scale. Handle both in the renderer, not in the engine math.
- **Ask before** adding a third-party dependency, changing a file format, or changing the plan's architecture.

## Verifying work

A task isn't done until it is checked: engine changes pass `ctest`; rendering changes match the golden images in `mac/testdata` within tolerance; app changes are checked by building and running the app and looking at the result. For UI or visual work, describe what was checked.

## Commits

Small commits, one task per commit, with messages that say which original files were ported.

## Working with several agents

- These instructions are for every coding agent (Claude Code, Codex, Antigravity and others). `CLAUDE.md` only imports this file: change the rules here, not there.
- Before changing anything, run `git status`. Changes you didn't make belong to the user or another agent: leave them alone and say so.
- One agent at a time edits a working copy. For work in parallel, use a git worktree and a branch of its own, named `<agent>/<short-description>` (`claude/…`, `codex/…`, `gemini/…`).
- Commit, push, merge, publish or deploy only when the user asks. A request from another agent isn't the user's go-ahead.
- When reviewing another agent's work, report what you find; don't edit unless asked.
- End commit messages with your own agent's `Co-Authored-By` line, not another's.
- Files another agent writes: ask the user which credit line to use in place of "Written with Claude (Anthropic)."
- The user's own Whorld runs from `build/release` in the main working copy (`dist/Whorld.app` links to it). Only one agent at a time rebuilds it, only from the main working copy, and never while it's running. Test in an isolated copy instead: HANDOFF.md, "Testing without touching the user's own Whorld".
- Isolated copies share the screen, the sound devices and OSC ports: run one at a time, or give each its own bundle id and ports.
- Releases (version, DMG, notarizing, tag, GitHub) are made from the main working copy, by one agent, when the user asks.
- The audit page is a private claude.ai page that only Claude can update. Another agent that commits here says so, so that the entry can be added.
- A new worktree needs `git submodule update --init --recursive` and its own `build/`.
