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

Where the work stands and how it has been done, so that a new session (or a
new person) can pick it up. Written 2026-11-30, at the end of a long Claude
Code session. Read `CLAUDE.md` first (the rules), then this, then the parts of
`PORT_PLAN.md` you need (the plan, with every phase's status and what was
checked). Update the "Where things stand" section when you stop again.

## Where things stand (2026-12-07)

- **Branch `main`.** CI
  (`.github/workflows/mac.yml`) passes in all three jobs, engine-macos,
  engine-linux and app (which builds the DMG), for the first time since
  2026-11-24.
- **Released:** `v1.0.0-rc.1` (2026-11-28, GitHub pre-release, signed and
  notarized DMG). The plan is 1.0.0 once the RC has had some use.
- **The website moved out (2026-12-07).** whorld.sqrl.biz is kept in its own
  repository; this one holds no website code (see "Website" in
  `CLAUDE.md`). The site's tour page is built there from
  `mac/app/Help/tour.html`.
- **On `main` but not yet released** (since `v1.0.0-rc.1`): Help's "A First
  Tour of Whorld"; Phase 10, the whole recording and video-export work: export
  without playing (10.1), the Record dialog (10.2), recorded sound and real
  time (10.3), in/out points, frame stepping, music, remote Record (10.4),
  the Movies panel and movie sound (10.5), seamless loops (10.6), HAP export
  (10.7); bar.beat in the Perform Bar (click: Reset to 1.1); CI fixes. The
  next release needs the steps in `CLAUDE.md` ("Making a release"): the
  version in `Info.plist`, `CFBundleVersion`, `CURRENT_PROJECT_VERSION` in the
  Xcode project and `mac/app/generate_project.py`; test; DMG; tag; GitHub
  release with the DMG and its SHA-256.
- **Phases:** 0 to 10 are done (see the checkboxes in `PORT_PLAN.md`).

## Open items

- **Seamless loops: err a frame long.** The user asked whether a loop should
  rather be a frame too long than too short, then chose to do nothing until
  they had run more tests (2026-11-29). Ask before changing it. The code:
  `startPendingRecord` and `recordMovieToPath:…` in `WHEngine.mm`, the export
  in `VideoWriter` (`fDuration`, `nCrossfade`).
- **HAP playback in VJ software** (Resolume, VDMX, TouchDesigner…) hasn't
  been checked; none is installed on the development Mac. ffmpeg decodes Hap,
  Hap Alpha and Hap Q correctly; it has no Hap R decoder.
- **ProRes 4444 alpha:** possibly premultiplied where players expect straight
  alpha; mentioned to the user, not investigated.
- **Not done, offered as later work in `PORT_PLAN.md`:** a crossfade inside
  Whorld's own movie playback (10.6); ProRes 4444 with a transparent
  background (10.4).
- **Flaky test, seen twice on Linux CI** (2026-11-22, 2026-11-24, not since):
  `test_modulation` `ZeroModulationIsBitIdentical` (24 vs 25). Not
  reproduced; look at it if it comes back.
- **On hold, the user's call:** the Modulation key, and Ring Sides from 2
  (tried and reverted: the user prefers Windows' 1-sided line from a
  negative Global).
- **Tested by the user, not by hand in the harness:** clicks in the Movies
  panel, hearing movie sound, recording sound from a real input.

## How the user likes to work

- The loop is: Claude builds and checks a change; the user tests the
  Release app; then "commit it", "push", and "update the audit page". Don't
  commit or push before being asked. Commit specific files, never `git add
  -A`. Small commits ending with the `Co-Authored-By` line.
- Explain in plain words what the user will notice; the user decides on
  anything visible (1.0 is near: changes are allowed, but say what changes).
- Ask before adding a dependency, changing a file format or the
  architecture (`CLAUDE.md`). When there are real choices, ask with a
  recommendation.
- **No personal information in the repository:** no names beyond the
  copyright line, no home paths, e-mail addresses or signing team
  identifiers, in files, commit messages or pasted command output.
- **The audit page** is a private claude.ai artifact the user keeps of every
  change and its status (Claude's memory has the link). Each change gets an
  entry with what it is, why, how it was checked and its status; the
  statuses the user sets are stored with the page.
- Smooth rendering comes first: after a rendering change, check for missed
  frames. Time CPU work in `build-release/`, not the Debug `build/`.
- Never put Whorld's GPL code into Conduit, the user's separate MIT app.

## Testing without touching the user's own Whorld

The user runs their own copy of Whorld (bundle id
`io.github.bzsqrl.Whorld`) from `build/release`. Never quit it, never change
its settings (reading them is fine), never answer macOS permission prompts.

- Rebuild `build/release` only when that app isn't running:

  ```sh
  pgrep -f "Release/Whorld.app/Contents/MacOS" && { echo RUNNING; exit 1; }; xcodebuild -project mac/app/Whorld.xcodeproj -scheme Whorld -configuration Release -derivedDataPath build/release build
  ```

  Otherwise build into `build/diag` (Debug) or `build/diag-rel` (Release).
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
- **Link tests:** build Ableton Link's LinkHut example from
  `mac/third_party/link` into a scratch folder and run it as the peer; its
  keys set the tempo (125 BPM was used for the loop checks).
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
- Perform Bar: `ContentView.swift` (`StripFeed`, the bar's items and tips).
- The Xcode project is generated: edit `mac/app/generate_project.py` and run
  it, rather than editing `project.pbxproj` by hand.
- `test_metal` compares Metal with Core Graphics on every sample patch;
  on failure it writes the pictures to `$TMPDIR/whorld_metal`, and CI keeps
  them as the `whorld-metal-diffs` artifact. Oil Sheen has its own
  antialiased limit (moiré of 1-pixel lines; see the comment there).
