<!--
This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
Copyright 2026 Jeff Matson.
Written with Claude (Anthropic).

This program is free software: you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option)
any later version. See the LICENSE file at the repository root.
-->

# Resuming development

Where the work stands and how it is done, so that a new session, another agent
or a new person can pick it up. Read `AGENTS.md` first (the rules), then this,
then the parts of `PORT_PLAN.md` you need (the plan, with every phase's status
and what was checked). `HANDOFF_HISTORY.md` has what was built, measured and
decided before: search it for the part you're changing. When you stop, update
"Where things stand" here, and move what's finished to the top of the history.

## Where things stand (2026-12-31)

- **1.0.0-rc.4 is released** (28 December 2026, build 14, tag on b0c916d): a
  GitHub pre-release, signed and notarized. It is rc.3 with one fix, dialogs
  that opened behind a full-screen picture on a second display. GitHub's
  checks passed.
- **Next:** 1.0.0, if nothing serious turns up while the user and others use
  rc.4. The steps are in `AGENTS.md` ("Making a release"). Edit `Info.plist`
  as text: PlistBuddy rewrites the whole file's indentation. Draft the release
  notes for the user's approval first; earlier ones are in
  `build/release-notes/` (git-ignored).
- **On `main` but not released:** a fix for a crash about 2 seconds after
  launch (a0425b7, 31 December), seen now and then at first launches; the
  user tested recording, playing and pausing a movie with it. rc.3 and rc.4
  have the same code, so an rc.5 before 1.0.0 was suggested: the user's
  call, not decided yet.
- **C structs that SwiftUI sees must not end in padding.** SwiftUI compares
  what a view or its closures hold, and misplaces whatever follows a C
  struct with tail padding, so it can read the padding as a pointer and
  crash (`swift_retain` under `AGGraphSetOutputValue`). It has happened
  twice: `WHMappingData` (26 November) and `WHMovieState`, captured by the
  Record button's right-click (31 December). In a struct in `WHEngine.h` or
  `WHAudioInput.h`, put a `BOOL`, `int` or `float` before the 8-byte
  fields, not last.
- **The website** (its own repository) matches rc.4. After a release, rebuild
  its tour from the new tag, never from `main`; its `main` deploys, pushed
  only when the user says so.
- **Steady over a long run:** rc.3 ran for 2 h 15 min with patches changing;
  memory settled at about 373-392 MB from the first half hour to the last.
- **A red run on GitHub** often means only that no Mac was free ("not acquired
  by Runner"): look at its annotations before reading it as a broken build,
  and rerun it (`gh run rerun <id> -R bzsqrl/Whorld-mac --failed`).
- **Phases 0 to 10 are done** (see the checkboxes in `PORT_PLAN.md`).

## Open items

- **Seamless loops: err a frame long.** The user asked whether a loop should
  rather be a frame too long than too short, then chose to do nothing until
  they had run more tests (2026-11-29). Ask before changing it. The code:
  `startPendingRecord` and `recordMovieToPath:…` in `WHEngine.mm`, the export
  in `VideoWriter` (`fDuration`, `nCrossfade`).
- **The website's app screenshot** is from 28 November and shows the old
  Perform Bar: waiting for a new one from the user.
- **A NoTap connection for Whorld,** later: take the beat from the hub as GLim
  does (`src/notap.py` there), and stay out of the Link session meanwhile.
- **HAP playback in VJ software** (Resolume, VDMX, TouchDesigner…) hasn't
  been checked; none is installed on the development Mac. ffmpeg decodes Hap,
  Hap Alpha and Hap Q correctly; it has no Hap R decoder.
- **Not done, offered as later work in `PORT_PLAN.md`:** a crossfade inside
  Whorld's own movie playback (10.6).
- **Flaky test, fixed 2026-12-21:** `test_modulation`
  `ZeroModulationIsBitIdentical` (24 vs 25 on Linux CI, three times). It
  drew two engines in turns from one random sequence, so the one sample
  patch with Origin Random (swirligig) differed; whether it was among the 25
  tested depended on the folder's order. The test's fault, not the engine's.
- **On hold, the user's call:** the Modulation key, and Ring Sides from 2
  (tried and reverted: the user prefers Windows' 1-sided line from a
  negative Global).
- **Tested by the user (2026-12-10), not by hand in the harness:** clicks
  in the Movies panel, hearing movie sound, recording sound from a real
  input: all work.
- **The user's own stress patch:** they were asked for it (or its
  settings) to measure the exact case.

## How the user likes to work

- The loop is: the agent builds and checks a change; the user tests the
  Release app; then "commit it", which (since 2026-12-08) means commit,
  push and update the audit page, all in one step. Don't commit or push
  before being asked. Commit specific files, never `git add
  -A`. Small commits ending with the `Co-Authored-By` line.
- Explain in plain words what the user will notice; the user decides on
  anything visible (1.0 is near: changes are allowed, but say what changes).
- Ask before adding a dependency, changing a file format or the
  architecture (`AGENTS.md`). When there are real choices, ask with a
  recommendation.
- **No personal information in the repository:** no names beyond the
  copyright line, no home paths, e-mail addresses or signing team
  identifiers, in files, commit messages or pasted command output.
- **The audit page** is a private claude.ai artifact the user keeps of every
  change and its status (Claude's memory has the link; other agents can't
  update it). Each change gets an
  entry with what it is, why, how it was checked and its status; the
  statuses the user sets are stored with the page.
- Smooth rendering comes first: after a rendering change, check for missed
  frames. Time CPU work in `build-release/`, not the Debug `build/`.
- Never put Whorld's GPL code into Conduit, the user's separate MIT app.

## Testing without touching the user's own Whorld

`HOME` and `CFFIXED_USER_HOME` don't isolate a test: a run with them read and
saved the user's real settings. Use the recipe below, and compare the real
settings file's checksum before and after. Ready-made helpers are in
`build/testtools/` (git-ignored; its README says what each does).

The user runs their own copy of Whorld (bundle id
`io.github.bzsqrl.Whorld`) from `build/release`. Never quit it, never change
its settings (reading them is fine), never answer macOS permission prompts.

- Rebuild `build/release` only when that app isn't running:

  ```sh
  ps -axo comm | grep -q "Release/Whorld.app/Contents/MacOS/Whorld$" && { echo RUNNING; exit 1; }; xcodebuild -project mac/app/Whorld.xcodeproj -scheme Whorld -configuration Release -derivedDataPath build/release build
  ```

  Otherwise build into `build/diag` (Debug) or `build/diag-rel` (Release).
  (Not `pgrep -f`: it also matches any shell whose command line holds the
  pattern, such as a background job started with this very command.)
- **The user's test copy has a short path:** `dist/Whorld.app` is a link
  (`ln -sfn ../build/release/Build/Products/Release/Whorld.app dist/Whorld.app`,
  `/dist/` ignored by git) to that Release build, as GLim's `dist/GLim.app`;
  give the user that path. A rebuild shows there with no other step.
- **An isolated test copy:** copy the built app into a scratch folder, give
  it its own bundle id and an ad hoc signature, and point it at a scratch
  Whorld folder, so it has its own settings and files:

  ```sh
  cp -R build/diag-rel/Build/Products/Release/Whorld.app "$S/repro/"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.bzsqrl.Whorld.repro" "$S/repro/Whorld.app/Contents/Info.plist"
  codesign --force --deep -s - "$S/repro/Whorld.app"
  defaults write io.github.bzsqrl.Whorld.repro General_sWhorldFolder "$S/repro/root"
  defaults write io.github.bzsqrl.Whorld.repro General_bCheckUpdates -bool false
  defaults write io.github.bzsqrl.Whorld.repro OSC_nReceivePort -int 9100
  defaults write io.github.bzsqrl.Whorld.repro OSC_nSendPort -int 9101
  perl -e 'alarm 20; exec @ARGV' "$S/repro/Whorld.app/Contents/MacOS/Whorld"
  ```

  (`Link_bEnabled -bool true` for Link tests.) Afterwards: `defaults delete
  io.github.bzsqrl.Whorld.repro`, remove its plist from
  `~/Library/Preferences`, and remove the copy with `rm -rf "${S:?}/repro"`.
- **Driving the app in a test:** a temporary block in `WhorldApp.swift`, just
  before `NumberBoxSelect.install()`, marked `REPRO-TEMP`, that acts after a
  delay and prints or saves what it finds (helpers need `@MainActor`). Remove
  it before committing; `git diff` should show none.
- **A test copy on a given patch, with its stats:** start the copy's binary
  directly, standard error to a file (`env WHORLD_STATS=1 perl -e 'alarm 40;
  exec @ARGV' "$S/repro/Whorld.app/Contents/MacOS/Whorld" > "$S/out.txt"
  2>&1 &`), wait a few seconds, then `open -a "$S/repro/Whorld.app"
  file.whp` hands it the patch. (`open --stdout` loses the output.)
  Automatic Quality is on at first launch now: write `Render_bAutoQuality
  -bool false` for runs that compare timings.
- **Link tests:** build Ableton Link's LinkHut example from
  `mac/third_party/link` into a scratch folder and run it as the peer; its
  keys set the tempo (125 BPM was used for the loop checks).
- **Themes:** the sqrl folder is shared by every copy of Whorld and GLim, so
  a test copy must not use it: start the binary with `SQRL_DIR="$S/repro/sqrl"`
  (Theme.swift reads it) to give it a scratch one.
- **Video files:** `ffprobe`/`ffmpeg` (if installed) check what other players
  will see; `whorld-render --compare` compares images.

## Map of the recent work

- Recording and export: `mac/app/Whorld/Recording.swift` (Record dialog),
  `Media.swift` (export dialogs, Format menus), `Movies.swift` (Movies panel,
  `MovieSound`), `WHEngine.mm` (the bridge: recording on the render thread,
  thumbnails), `mac/renderer/VideoWriter.{h,mm}` and `RenderJobs.mm` (export),
  `mac/renderer/HapEncoder.{h,cpp}` and `hap/HapLibraries.cpp` (HAP), tests in
  `mac/renderer/tests/test_video.mm`, command line in
  `mac/tools/whorld-render.mm`.
- Perform Bar: `ContentView.swift` (`StripFeed`, the bar's items;
  `StripTips`, its text items' tips; `IcosahedronIcon`); the info area's
  click: `ControlReveal` and `revealRow` in `Panels.swift`, the scroll in
  `FormScroller` (`DockedPanels.swift`), `revealPlayingPatch` in
  `AppModel+Playlist.swift`.
- The one Tempo: `WHBeatClock.{h,mm}` (the clock, taps, `WHBeatClockRead`
  after each `WHLinkRead` in `WHEngine.mm`); `TapTempoFeed` and
  `TapTempoButton` in `ContentView.swift`; the Tempo row in
  `Modulation.swift`; the two kinds in `ModRouting.swift` (`ModMap`) and
  the engine's `Modulation.{h,cpp}`; Origin Rate in `Patch.{h,cpp}`,
  `WhorldEngine.cpp` (`UpdateOrigin`) and `OriginRateMenu`
  (`PropertyChips.swift`); Beat Offset in `WHBeatClock` (`offsetMs`,
  `WHBeatClockOffset`), `Modulation.{h,cpp}` (`SetBeatOffset`) and
  `ShownBeat` (`AppModel+Cue.swift`).
- Automatic Quality: the engine library's `AutoQuality.{h,cpp}` decides
  (windows, steps, predictions, ring trimming's place, the minimum frame
  rate), tested against a simulated renderer in `test_autoquality`;
  `autoQualityRefresh:now:` in `WHEngine.mm` feeds it and passes on what it
  says; the cap itself is `WhorldEngine::SetRingCap`.
- Ring building for the Metal renderer: `mac/renderer/gpu/Tessellator.cpp`
  (`FlattenFigure` with its `ClipRect` and `AddThinned`, `StrokeContours`,
  `SpanContours`), called from `MetalRenderer::Tessellate` with each
  figure's reach; `WHORLD_MTL_ABLATE=32768` turns clipping off for
  comparisons; tests `ClippingChangesNothingOnTarget`,
  `SpansOfHugeFiguresAreThePixelCentersInside` and
  `PackedSpansCoverTheSamePixels`. `AliasedRaster` (Core Graphics' aliased
  drawing) uses the per-row form of `SpanContours`; Metal the packed one.
- The Xcode project is generated: edit `mac/app/generate_project.py` and run
  it, rather than editing `project.pbxproj` by hand.
- `test_metal` compares Metal with Core Graphics on every sample patch;
  on failure it writes the pictures to `$TMPDIR/whorld_metal`, and CI keeps
  them as the `whorld-metal-diffs` artifact. Oil Sheen has its own
  antialiased limit (moiré of 1-pixel lines; see the comment there).
