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

## Where things stand (2026-12-28)

- **Shortcuts round 1 (22 and 23 December), committed.** A
  plain key over the picture does what it does with Command: `\` Reset to
  1.1, `/` Tap Tempo (neither has a Shift version), `;` Tempo Modulation (Shift Audio), `'`
  Beat Sync (a toggle, no hold; these two swapped after the user played), `=` Origin Random (Shift Drag). Automatic
  Quality has no shortcut. Saved Key Maps keep their keys.
- **Round 2 (built 23 December, committed 24 December): one beat
  source** (Link, Sync or Manual) in place of the separate Link and Beat Sync
  switches.
  - `WHBeatClock.source` and `lastSource` (`Beat_sSource`, `Beat_sLastSource`;
    migrated from `Link_bEnabled` and `Beat_bFollowMusic`, both on: Link).
    `WHLink.drivesBeat` also needs `followed` now. `TapTempoFeed`
    (`ContentView.swift`) has the app's side: `setSource`, `toggleSource`,
    `swapSource`, `switchLink`, `scale`, and `state` for the icon.
  - If the source drops out, Whorld's own clock holds the tempo; it never
    falls over to the other source. Manual stays connected to Link. The
    bar count carries on across a change, to the nearest bar.
  - `'` is Manual or the last source; Shift-`'` swaps Link and Sync (in
    Manual it picks which `'` returns to, shown as "Next: Link").
  - x2 and /2 in the BPM's menu (`BeatTracker::ScaleTempo`, 70 to 180 BPM).
  - MIDI and OSC: `BeatSource`, `/w/tempo/source` (0 Manual, 1 Sync, 2 Link).
  - Checked in isolated copies with a kick on BlackHole and a small Link
    peer; not with Ableton Live itself.
  - After rc.3, if wanted: Tempo Modulation easing out in real silence.
- **Audio > Follow the Beat When Turned On** (27 December, the user's idea;
  `Audio_bFollowOnModOn`, off at first; also in Settings > Input): turning
  Tempo Modulation on in Manual goes back to the source last used, if it has a
  beat at that moment (`TapTempoFeed.followLast`). With Reset to 1.1 When
  Turned On, Whorld's own count takes the new one before the source changes
  (`WHBeatClock.takeCount`), since a followed source is numbered to go on from
  it. Checked in an isolated copy with a kick on BlackHole (30 resets, all
  within .01 of a beat), then tried by the user in their own copy. The
  isolated checks left Link out (it would have joined the user's real session).
- **- = [ ] with a Key Map key held work its oscillator** (28 December, the
  user's idea, for playing full screen): = on the beat
  (as Frequency's double-click), - off with its settings kept, [ ] half and
  twice the cycle. `AppModel.heldOscKey`, `HeldOscKey` in `OutputKeys.swift`.
- **OSC sends the real Tempo** (28 December): `/w/m/tp`
  sent the patch's old Tempo since the one Tempo (17 December, not in rc.2),
  and `/w/tempo/bpm` was never sent. (`/w/m/tp 100` giving 300 is right: it
  takes 0 to 1.) The user checked the TouchOSC layout's fader: it follows.
- **1.0.0-rc.4 is released** (28 December, build 14, tag on b0c916d, GitHub
  pre-release, signed, notarized and stapled DMG with its SHA-256; notes
  approved by the user): rc.3 with one fix, the dialogs below. The plan is
  1.0.0 next, if nothing serious turns up. The website's app screenshot is
  still the one of 28 November, with the old Perform Bar.
- **Dialogs no longer open behind a full-screen picture** (28 December, the
  user's report in rc.3): on a second display the picture
  sits at the status bar's level, so Quit's save question opened behind it
  and Whorld seemed frozen. `DialogPlacement` (`FullScreen.swift`) moves any
  modal dialog to the main display. Released in rc.4.
- **1.0.0-rc.3 is released** (28 December, build 13, tag on 2276042, GitHub
  pre-release, signed, notarized and stapled DMG with its SHA-256; notes
  approved by the user, kept in `build/release-notes/`, git-ignored). GitHub's
  app build passed on a second try (no Mac was free at first). The user ran
  the released app for 2 h 15 min, patches changing: memory settled at about
  373-392 MB from the first half hour to the last.
- **Delete with a Key Map key held puts its control back** to its saved
  value (28 December, the user's idea), as a right-click
  then: `OutputKeys` calls `resetHeldKeyControl`, whatever the modifiers, so
  Shift-Delete can't revert the whole patch by accident. Both are now an
  Undo step of their own.
- **Show Tips on Hover is a Key Map action** (28 December): `KeyAction.tipsOnHover`, no key at first. An ⓘ button for it on the
  Perform Bar was tried and taken out: the user finds the menu enough.
- **Option-comma and Option-period halve and double the Tempo** (28
  December, the user's request), and Audio > Halve Tempo
  and Double Tempo: `TapTempoFeed.scaleOrSay`, the Perform Bar's ÷2 and ×2.
- **Shift-Delete is Revert to Saved, Option-Delete Clear** (28 December, the
  user's choice; Shift-Delete was Clear since 25 November,
  as the older notes below say). `OutputKeys` takes both before the menus and
  leaves text being edited its own. `KeyAction.revertToSaved`, no key at
  first. The Perform Bar says when there's nothing to revert.
- **Show in Finder in the Playlist's right-click menu** (28 December, the
  user's request), as in the Patches panel.
- **Right-clicks on six Perform Bar buttons** (28 December, the user's
  choice from a review of the bar): `BarMenus` in
  `ContentView.swift` (Syphon's size, displays for Detach and Full Screen,
  Geometry mode's groups, Blackout's fade), and the readout puts its control
  back (`AppModel.resetReadoutControl`, its own Undo step).
  - New setting: `Image_fBlackoutFade`, seconds, 1 at first, 0 at once
    (`WHEngine.blackoutFadeSeconds`; also Settings > Picture).
    `GeometryChoice` holds Geometry mode's checklist for Settings and the menu.
  - The rule: a right-click resets a simple control, as on sliders, and opens
    related options on a button. The bar's other buttons have suggestions,
    not built: the user chose these six first.
  - Checked in an isolated copy with one display. Not checked: a second
    display, full screen from the menu, the fade by eye.
- **Single keys anywhere in Whorld** (28 December, the user's request,
  who tried it and said it works): Settings > Input > Single keys (`Input_bKeysAnywhere`, off
  at first). The Key Map's holds and actions, Space and ~ work over the
  panels too; plain arrows, Tab and Delete (`pictureKeys`) don't.
  - `KeysAnywhere` in `OutputKeys.swift`: `act()` says whether a key acts (the
    main window, a panel's or a picture's is key, and no text is edited);
    `releaseBox` leaves a box on Return or Esc; a window that opens loses its
    first box's focus. `OutputKeys.takesPointer` gives a held key's control the
    swipes, wheel and right-clicks over the panels, by where a swipe began.
  - Fixed with it: Space typed in a Frequency box showing a length ("2 bars")
    could pause instead.
  - Checked in an isolated copy with made-up keys, swipes and pointer place.
    Not checked: a real trackpad, a window's focus as it opens, Keyboard
    Navigation.
- **Oscillators on the beat from the panels** (28 December, the user's idea,
  who tried it and said it works): a double-click on a Frequency box locks its oscillator
  to the beat, the top of its swing on the one; the box then shows a length.
  - In the patch: `Patch::GetOscBeats`, an "OscBeats" line of tags and beats
    (as OscOff's), only when one is locked. Setting a frequency by any route
    unlocks it (`SetParamRC`, `SetOscProp`, `OnSetFrequency`), so set the
    beats after it. A frequency at the same speed is kept for Windows, and
    saving puts it at the Tempo then (`Patch::SetOscBeatsTempo`).
  - The engine does the locking itself (`WhorldEngine::LockToBeat`) from the
    beat in `ModOutput`, so exports have it too and Tempo Modulation doesn't
    matter; a row's lock (`aOscFreq`) wins.
  - The app: `OscBeats`, `AppModel.toggleOscBeat` and `setOscTiming`,
    `FrequencyBox` in `Panels.swift`.
  - Checked in an isolated copy at 120 BPM on Whorld's own clock. Not
    checked: an audio-reactive export, real MIDI or OSC, Link.
- **Bend** (27 December, the user's idea): Pitch Bend for
  any Key Map control. Its key held, a swipe with Control, or ← → held (a
  fifth of the range), pushes the control away; let go and it springs back
  over a quarter beat. Control and a swipe with no key bends Zoom.
  - `whorld::Bender` (`Modulation.h`) adds offsets to `ModOutput` after the
    rows, so the patch never changes; `WHEngine bendTarget:`; the app's side
    is `Bend` in `OutputKeys.swift` and `AppModel.bend` and `bendRoom`.
  - A hold that has bent bends all its swipes, and the rest of a swipe after
    the key is let go does nothing (it would zoom, and stay).
  - Not bendable: the Tempo, an oscillator's Frequency and Pulse Width.
  - Checked in an isolated copy with key and swipe events made in the app;
    then the user tried it and said it works (they didn't say whether that
    included a movie).
  - Settings > Input > Bend (27 December, the user's request): Arrow amount (`Input_fBendArrow`, percent, 20 at first), Glide
    forward (`Input_fBendGlideOut`, beats, 0, at once, at first; the arrows
    only) and Glide back (`Input_fBendGlide`, beats, 0.25 at first). Read at
    each push and release, so a change acts at once. A swipe while an arrow
    glides moves where the glide ends (`Bender::kKeepGlide`).
  - Not Bend, committed 28 December, as are the next ones: the Perform Bar's Random Phase now comes right
    after Loop Hue, as 0 after 9 (the Properties panel's order is unchanged).
  - Automatic quality's icon in the Perform Bar is a gauge
    (`GaugeIcon`), its needle dropped while quality is lowered; a Q before.
  - The Perform Bar's readout takes the bar's spare width
    (`barGrows`) and shows the control's whole name where it fits; Geometry
    Only is a chip left of Blackout (on the second row while the Properties
    row is hidden).
  - The user's choices, 28 December: more room for the
    readout. It hides fourth, after the frame rate, gauge, count and Tempo
    (first before), and shrinks to 100 points at least; the frame rate shows only from
    a missed refresh until 5 seconds without one (`StripFeed.fpsShown`),
    after the readout so no button moves; the statistics are the gauge's
    right-click, with a button for Settings > Performance; gaps are 6 points
    (8 before); the playlist place fits the playlist's length; the Layouts
    button is gone (and `NamedLayouts.recent`, only its). In Edit at 1512
    points the readout went from 102 to 241.
  - 28 December: Geometry mode's icon is a set square
    (`SetSquareIcon`), and the Playlist's bottom bar has the Perform Bar's own
    chip (`GeometryToggle(chip: true)`); its icon was violet in both modes, as
    a borderless button tints `.primary`.
  - 28 December: Clear on Patch Change is a chip left of
    Geometry Only on the Properties row (`ClearOnChangeToggle`; not on the
    second row while that row is hidden) and has ⌘K. No MIDI or OSC target.
  - 28 December: the title was drawn twice, macOS's own
    over `PatchTitleView`'s (the user saw it too): SwiftUI sets
    `titleVisibility` back to visible whenever it updates the title.
    `PatchTitleView` observes it and hides it again.
  - Ideas put to the user, not built: Return keeps a bend; plain ← → for
    Geometry and Full, or to bend Speed.
- Everything below is pushed, each Whorld commit with an entry on the
  user's audit page.
- **Six Whorld commits on 21 December** (each state built on its own; ctest
  21 of 21 on the last; checked in isolated copies):
  - **337576a:** Live Offset (`ModMatrix::SetLiveOffset`, `WHBeatClock`
    `liveOffset`/`bendLive`/`alignTap`): beats, up to half a beat either
    way, added to Beat Offset, not saved. **The beat keys** (, . / over the
    picture): while Whorld keeps the beat, Pitch Bend (held), Tempo Down and
    Up (Shift), Tap Tempo; while the music or Link sets it, Live Offset
    later and earlier (held), 10 ms steps (Shift), Tap to Align; both bend
    keys at once: Live Offset 0. **Follow the Music made sticky:** only
    choosing Manual turns it off; taps, typing and steps leave it on; `;`
    a plain on/off toggle since 22 December (a hold for Manual before). The Perform Bar's Tempo is in the
    accent colour while following, plain in Manual, with an ear while no
    beat is heard yet (no Manual badge: the user's choice). **The
    Modulation window narrower** before Hearing folds (it now stays side by
    side down to about 960 points): a Step row (Step, Bend, Offset),
    shorter captions, status text in tips, Hearing's columns flexible
    (`AudioMeter.leastWidth`).
  - **67368e6:** the Playlist's bottom bar in one row, else two, else two
    small (`bottomBar(rows:compact:)`); unit as a word menu, Go as "↩ Now"
    with an eraser while Clear When a Patch Plays is on, the icosahedron for
    the patch mode; + beside the playlist's name, − gone.
  - **dab0a6b:** the Perform Bar shows Live Offset's value as it moves while
    a bend key is held (a 20 Hz timer in `startBend`).
  - **c624d72:** Step and Bend submenus in the Perform Bar Tempo's
    right-click menu.
  - **f99d998:** the overlay keys swapped: ` toggles the Info Overlay
    (anywhere but dialogs), ~ the Key Map cheat sheet (over the picture).
  - **8c3dba3:** **Beat Sync** is the new name for Follow the Music (menus,
    Key Map, MIDI Mapping's target name, readouts, Help; "Sync" in the
    Tempo row, VoiceOver "Beat Sync"). Unchanged: `Beat_bFollowMusic`, the
    MIDI tag `FollowMusic`, OSC `/w/tempo/follow`, Swift names
    (`followsMusic`, `.followMusic`).
- **GLim:** f0fea4c (SQRL_NAMES.md: Beat Sync, Beat and Live Offset, the
  beat keys, Tap to Align) and d29fafd (GLim's Info Overlay on `, as
  Whorld's).
- **CI** for 8c3dba3 wasn't watched: check `gh run list -R bzsqrl/Whorld-mac -L 3`.
- **The website needs updating** (the user knows): the beat keys, Live and
  Beat Offset, Beat Sync and its stickiness, the Tempo menu's Step and
  Bend, the Playlist bar, ` and ~. Its tour is built from
  `mac/app/Help/tour.html`, which now says ~ for the Key Map.
- **Left open:**
  - (Settled 21 December: the Tempo row's switch stays "Sync"; GLim's
    double-click enters full screen too, GLim 1152a5d, names list updated.)
  - Origin Rate on the Perform Bar's Properties row: offered, not asked for.
- **Test helpers** are kept in `build/testtools/` (git-ignored; its
  README says what each does): an isolated-copy runner with a kick drum
  into BlackHole, key and mouse event posting, window screenshots.
- **Next:** the user's testing; then rc.3 (release notes drafted for the
  user's approval first).

### Earlier (2026-12-18)

- **Seven commits on 18 December, all pushed** (each with an entry on the
  user's audit page). Checked in isolated copies (see "Testing without
  touching the user's own Whorld") and, for the engine, by ctest (21 of
  21). CI passed on 9780ab3; 83aab07's run was in progress at the time of
  writing: check `gh run list -R bzsqrl/Whorld-mac -L 3`.
  - **b5cc2dd:** a Restore Defaults button in the Key Map window.
  - **0c5e897:** double-clicking the picture enters full screen (no longer
    detaches); the detached window's title bar, double-clicked, docks it
    again; in full screen a double-click does nothing new; the swipe pad
    still detaches (`outputDoubleClick(pad:)` in `AppModel+Display.swift`).
  - **d6b9b3b:** Clear on Patch Change (Image menu, and the Playlist's
    launch-timing menu as "Clear When a Patch Plays"; key
    `Playlist_bClearOnPatchChange`; a Key Map action): app-wide, a clean
    cut (`clearForNewPatch()` in `WhorldApp.swift`).
  - **9780ab3:** the Zoom swipe with no key held goes the same way as with
    Zoom's key held: up zooms in.
  - **963c06d:** Origin Rate is a menu after the Origin switch in the
    Properties panel (`OriginRateMenu`, `PropertyChips.swift`), out of
    Master; Master's Tempo slot shows nothing. Not on the Perform Bar's
    Properties row: offered to the user as an option, not asked for yet.
  - **6e5f4de:** Origin Random stays on the beat when the music comes
    back. `UpdateOrigin` jumps only as the beat moves into a new span
    (a small step back is ignored; a count that restarts resyncs without
    a jump). When the beat is heard again after the Tempo carried on,
    `WHBeatClock` numbers the tracker's beats to go on from its own count
    (`BeatTracker::AlignBeats`, through `WHAudioInput alignBeats:`), so
    bars and Reset to 1.1 hold. Measured with a kick that stopped and came
    back shifted: one jump a bar on the music's beat. Seen in passing: the
    tracker reads a steady 120 BPM kick as 119.875 (left as is).
  - **83aab07: Beat Offset**, the user's design: one setting, −300 to
    +300 ms (`Beat_fOffsetMs`, `WHBeatClock.offsetMs`; Offset in the
    Modulation window's Tempo row), not in patches or modulation files.
    Added to every row's Offset (`Modulator::SetBeatOffset`; hits only
    late) and moving Origin Random, Auto Advance in beats and bars, Go on
    the beat and the beat as the Perform Bar and meter show it
    (`ShownBeat` in `AppModel+Cue.swift`, which reads the tracker's
    `WHAudioReading.beatPos`). Not recordings, taps or Reset to 1.1. The
    meter's Beat line ends "· −80 ms" while it isn't 0. Checked: engine
    tests; in a copy at −100 ms, 120 BPM, the beat reached the engine 0.2
    beat ahead. Not checked on screen: Go on the beat and the Perform
    Bar's count with an offset (same function as the meter).
- **The website needs updating** for these too: double-click for full
  screen, Clear on Patch Change, the zoom direction, Origin Rate's new
  place, Beat Offset. Help and its tips are updated.
- **Next:** the user's testing; then rc.3 (release notes drafted for the
  user's approval first).

### Earlier (2026-12-17)

- **One Tempo, committed and pushed** (f36f28b engine, cc101d6 app,
  17 December; CI passed on cc101d6). The user's design: the patch's
  Tempo and the beat's tempo became one Tempo, a beat always running
  (`WHBeatClock`, new), which Tempo Modulation, Origin Random, Auto
  Advance in beats, recordings in bars and Go on the beat follow.
  - **Sources:** Ableton Link when it drives the beat; else the heard
    beat while **Follow the Music** is on (the default); else the clock
    itself, **Manual**, at a tapped or typed tempo (kept in
    `Beat_fTapTempo`). Tapping or typing makes it Manual. When following
    ends, the clock carries on in step at the last tempo.
  - **Two kinds of modulation**, each with its switch and depth: Audio
    (Sound and Hits) and Tempo (Beat, the bars, the Beat LFO, Beats, and
    oscillators locked to the beat). `Modulator::KindOf`,
    `SetKindOn`/`SetKindDepth`; `ModMap.audioOn`/`tempoOn` (the
    Modulation_v1 file, version 2; version 1's one switch and depth go to
    both). Menu: one Audio menu (the user's choice).
  - **Origin Rate** (Master then; in Properties since 963c06d): Origin Random's
    jumps in beats, on the Tempo's beat. A new `.whp` line, `OriginBeats`,
    written only when set (the user approved the format change; Windows
    Whorld skips it, and the patch's own Tempo line stays as it was). A
    patch without it takes the nearest power of two of 120 / its Tempo.
  - **MIDI, OSC, keys:** new targets Tempo Modulation, Tempo Depth, Tap
    Tempo, Follow the Music (appended; mappings are saved by tag).
    `/w/tempo/modon|depth|tap|follow|bpm`; the Master Tempo target, `/w/m/tp`
    (0..1 across 20..300 BPM) and the B key set the app's Tempo.
  - **The audio-reactive export** starts as the Tempo is live: Manual
    ticks "Set the tempo" at the Tempo; Follow finds the beat in the file.
  - Checked in isolated copies (migration of old settings, OSC, taps,
    the right-click menu, the export dialog) and by engine tests. Not
    watched on screen: Origin Random jumping on the beat in the app.
- **Perform Bar rearranged (cc101d6).** Bottom row: Q, fps, Record,
  Play, the info area (readout), the playlist place, Geometry (an outlined
  icosahedron, `IcosahedronIcon`, the user's third choice after a triangle
  and a dome), the note (Audio Modulation), the metronome (Tempo
  Modulation, with the beat's dot), the count, the Tempo, Layouts, the
  outputs. Blackout is a chip on the Properties row after Clear, and on
  the bar's left end only while that row is hidden.
  - **The bar's text items now show tips** (`StripTips`): AppKit tooltips
    on views inside the bar never showed; SwiftUI's `.help` does, but
    keeps its first text, so the item is made again (`.id`) when its tip
    changes. The readout's tip leaves out the value so it doesn't change
    at every step of a swipe.
  - **A click on the info area** shows what it names (`ControlReveal`):
    the control's panel comes forward or opens, scrolls to its row and
    lights it; idle, the playing patch is selected in the Playlist, only
    when the open patch is the playlist's (`playingFromPlaylist`: File >
    Open leaves the playlist's place where it was). Not checked: the
    Playlist scrolling back to the patch after scrolling away (the test
    tool couldn't scroll that list).
- **Also committed in cc101d6 (16-17 December):** the layouts menu in the
  bar and the layout's name in the title; panels docked the window's
  whole height at its left or right edge; double-click Amplitude for a
  middle value; the info overlay greying a control that does nothing; the
  Modulation table's scrolling and fold; seamless loop recordings keeping
  their lead-in sound, and the loop's sound crossfading (67056ec).
- **GLim's `SQRL_NAMES.md`** has the new names (cc42b68 on bzsqrl/GLim, CI
  passed).
- **The website needs updating** (not done; its own repository): the
  Tempo, the two modulation switches, Origin Rate, the Perform Bar's new
  order and icons, full-height docking, loop behaviour, the Record button,
  and the Themes card at rc.3. The tour is built from a release tag, so it
  follows with rc.3.
- **Next:** the user's testing of the one Tempo; then rc.3 (release notes
  drafted for the user's approval first).

- **Shared themes with GLim, committed and pushed** (7656db2, 14 December;
  ccd000a and ae6fa8c, 15 December). Settings > Appearance and
  `Theme.swift`: Whorld reads the sqrl theme GLim chooses
  (`~/Library/Application Support/sqrl`), and changes at once when either
  app changes it. The user's decisions: in 1.0 (so rc.3 before 1.0),
  Night as the first theme, and mode, accent and backgrounds followed
  (macOS's own controls keep macOS's drawing). Checked for 7656db2: Swift
  and GLim's Python resolve 240 choices to identical colours; screenshots
  in Night, Day, Graphite with a pink tint, a live change from a file
  written while running, and the Settings tab; its buttons pressed through
  accessibility; 120 fps, 0 missed while changing theme.
  - **ccd000a:** four more built-in themes, Midnight Blue, Ember, Neon and
    High Contrast (all dark), and GLim Night / GLim Day renamed Night and
    Day (`SqrlTheme.renamed`: a saved choice under an old name loads as the
    new one; GLim does the same). `builtInNames` and the colours must stay
    identical to GLim's `glim/themes.py` `BUILT_IN`, in the same order:
    checked with a parity script, and every theme passes
    `SQRL_THEMES.md`'s contrast rule (text on window, row, control and
    border_strong at least 4.5; text_dim on panel at least 3.5).
  - **ae6fa8c:** choosing another theme (or deleting the chosen one) resets
    the accent and Background to the theme's own, as Import already did
    and as GLim does; choosing the same theme changes nothing. From the
    user's testing: a saved custom accent and full tint made the new
    themes look alike.
  - **Not tried in the running app** for ccd000a and ae6fa8c: the theme
    file is shared with the user's own Whorld and GLim, so the Settings UI
    can only be tried in a test copy with `SQRL_DIR` (see "Testing without
    touching the user's own Whorld"). The Release build succeeded; GLim's
    matching reset test passed 10 of 10.
  - **CI:** the app job of d14312d and ae6fa8c was cancelled for runner
    capacity (the engine jobs passed); ae6fa8c's, re-run on 2026-12-15,
    passed (app, engine-macos, engine-linux), so the themes code through
    ae6fa8c has been through the full checks.
- **GLim 0.9.0 beta 6 is out (2026-12-15)**, a pre-release on
  bzsqrl/GLim, so GLim users now have what it shares with Whorld: the
  eight themes, Whorld's names, keys, menus and Perform Bar
  (SQRL_NAMES.md), and OSC on 8010/8011, so it no longer clashes with
  Whorld's 8000/8001. GLim's own app now changes theme at once too, so a
  change in either app shows in both while both run.
- **Paused (2026-12-10), resumed 2026-12-14.** The user had stepped away;
  rc.2 is out and the website's tour matches it. Next, when the user
  returns: their feedback from using rc.2, then 1.0.0 (same steps as
  rc.2: version, build number, DMG, tag, notes for the user to approve,
  then the tour rebuilt from the new tag). Snapshots keep no default
  keys (the user's decision, 2026-12-10); don't reopen it unless asked.
  CI on f87355b..f069806 showed red for runner capacity only (macOS
  jobs "not acquired by Runner"); the only code after the last green
  run (811fd16) is the version bump in 4c2f7af. A rerun of f069806's
  cancelled jobs was started on 2026-12-10: check
  `gh run list -R bzsqrl/Whorld-mac -L 3` when back.
- **Branch `main`, clean and pushed** (last code commit 83aab07, 2026-12-18;
  the rc.2 version was 4c2f7af). CI
  (`.github/workflows/mac.yml`: engine-macos, engine-linux, app with the DMG)
  passed in full on 9345632, 95b9e8f, dd3f86d, 0b0b864, e535bfd, 65e52dc,
  ce6b70f (with d024165, pushed together), 851712d, c9c0731, 18b69a9,
  c35ff0e, fa848e3, 182fc50, e8d85e7, 6fb9647 and daf7865 (which
  carries c5ddb3d's code: c5ddb3d's own app job wasn't placed, its engine
  jobs passed) and a3d8ad2 (which carries 35f303e and 7acd585, whose own
  engine-macos jobs were cancelled for capacity) and 157330e (which
  carries 5ffb2d0, whose own app job was cancelled), b36708d, 1d36b2e and
  d0dadda (which carries 6284285 and 8a35022, whose app jobs were
  cancelled) and 811fd16 (which carries 00bf695, c3a705a and 8b33b01,
  whose engine-macos jobs were cancelled for capacity), so everything up
  to the faster span building has been through it.
  Runs whose macOS job GitHub couldn't place ("not acquired by Runner",
  capacity: 71b90ef, 7830b00, 9f45fee, dabe85d, 2516505's app job,
  c5ddb3d's app job, 35f303e, 0ba4620) show as failed without a test
  failing. Look
  at a red run's annotations before reading it as a broken build, and
  re-run it (`gh run rerun <id> -R bzsqrl/Whorld-mac`) if it's capacity.
- **Half rate: tried and removed (2026-12-08).** A temporary switch,
  never committed, showed a new picture every other refresh (60 fps at
  120 Hz), the engine drawing the frame in between into a renderer that
  kept nothing, so patches kept their full-rate pace and each picture was
  the full-rate frame (checked: steady 60 fps, rings arriving as fast as
  at full rate). Removed at the user's request; that's the way to do it if
  it ever comes back.
- **Released:** `v1.0.0-rc.2` (2026-12-10, build 12, tag on 4c2f7af,
  GitHub pre-release, signed, notarized and stapled DMG with its SHA-256;
  notes approved by the user), after `v1.0.0-rc.1` (2026-11-28). The plan
  is 1.0.0 once the RC has had some use. rc.2's notes dropped rc.1's
  "boomer_cvx runs below 60 fps" (not measured since the speedups) and
  added "HAP checked with ffmpeg, not in VJ software".
- **The website moved out (2026-12-07).** whorld.sqrl.biz is kept in its own
  repository; this one holds no website code (see "Website" in
  `CLAUDE.md`). The site's tour page is built there from
  `mac/app/Help/tour.html`.
  The tour is rebuilt from a release tag, not `main`, so it never claims
  keys the downloadable app lacks (`python3 scripts/build_tour.py --ref
  v<version>` on a `claude/...` branch there; its `main` deploys, pushed
  only when the user says so). **Live from `v1.0.0-rc.2`** (website
  585e20a, deployed 2026-12-10 at the user's go-ahead; checked on
  https://whorld.sqrl.biz/tour).
- **The next release** needs the steps in `CLAUDE.md` ("Making a release"):
  `WhorldReleaseVersion` and `CFBundleVersion` in `Info.plist` (edit the
  text: PlistBuddy rewrites the whole file's indentation),
  `CURRENT_PROJECT_VERSION` in the Xcode project and
  `mac/app/generate_project.py`; test; DMG; tag; GitHub release with the
  DMG and its SHA-256 (draft the notes for the user's approval first);
  then the website's tour from the new tag.
  **Website for rc.3:** a Themes card and the tour rebuilt from
  `v1.0.0-rc.3` went live on 28 December (website 603cc8e), the tour again
  from `v1.0.0-rc.4` (website c12b238);
  its `main` deploys, pushed only when the user says so.
  rc.2 brought (since rc.1): Help's "A First Tour of Whorld"; Phase 10,
  recording and video export (10.1 to 10.7, HAP included); bar.beat in the
  Perform Bar; Automatic Quality on at first launch, with ring trimming,
  a minimum frame rate and no hitch on a resolution step; the Metal
  renderer's faster ring building (clipping, spans, aliased fills in one
  draw, faster span building); oscillators on Master, Hue and the
  Globals; dimmed controls; press and drag on the windowed picture; the
  action keys and the keys over the picture; the shortcut changes (Pause
  ⇧Space, Step ⌥Space, Info Overlay ?, no snapshot keys).
- **Oscillators on Master, Hue and Globals** (9345632, the user's request
  and choices): every master property (Tempo, Rings, Copies included), Hue
  and every global has a parameter-style oscillator (`Patch::OSC_ROW`,
  `Patch::OSC_Master/Global/Hue`), run a tick a frame. A master's output
  goes into the effective master in `ComputeModulation`, within the
  property's edit range; a global's is added after its damping (moves
  every ring at once); Hue's offsets new rings. Patch format extended
  (approved): four more numbers on the line, written only when set; Windows
  Whorld ignores them and drops them on save. Panels: Master, Hue and
  Globals rows use Parameters' columns and `FormFit` (`OscColumns`,
  `OscColumnHeader`, `ExtraOscMark`, the shared `WaveMenu` in
  `Panels.swift`); the bridge's `oscValue`/`setOscValue`. Tests:
  `ExtraOscillatorsAreWrittenOnlyWhenSet`, `ExtraOscillatorsMoveTheirControls`.
  Not yet tried by hand: typing in the new boxes, Undo on them, saving from
  the app, a panel wide enough for Frequency and Pulse Width.
- **MIDI and OSC for those oscillators** (dd3f86d, 2026-12-08): one
  target per oscillator (`SpeedOsc` "Speed Osc", `HueOsc`,
  `LineWidthGlobalOsc` "Line Width Global Osc"), after every other target
  (`MappingBase::TARGET_OSC_FIRST`, `IsOscTarget`, `GetOscTarget`,
  `FindOscTarget`), the column as the mapping's property (Wave, Amp, Freq,
  PW only; Value or Global read back as Amp). Saved by tag in
  `[MacMapping]`. MIDI pushes `RC_SET_OSC` (the render thread at once) and
  posts `OSC_CHANGE` (the document; the app's handler kind 15). Scaling in
  `MidiManager::OscDenorm`/`OscNorm`: Amp at 1 swings as wide as the
  control's slider (Hue 360 degrees), Freq 0 to 1 Hz, PW 0 to 1. OSC:
  `/w/m/sp/a`, `/w/hue/f`, `/w/p/lw/gw`. In MIDI Mapping an oscillator is
  its control's Amplitude, Frequency... (see "Menus in the panels'
  order"); MIDI Learn works on the columns. Fixed on the way: the oscillator boxes didn't redraw for changes
  made elsewhere (MIDI, OSC, Undo). Tests `OscillatorTargets`,
  `OscillatorAddressesActAndComeBack`. Checked in a test copy over OSC and
  with a playlist holding two such mappings; not yet with a MIDI device.
- **Beat-locking for those oscillators** (e535bfd, 2026-12-08, the user's
  request): a Modulation row on an oscillator target's Frequency locks it
  as a parameter's (`ModRow::IsOscillatorLock` takes the oscillator
  targets; `ModSync::iOscTarget`; `ModOutput::aXOscFreq`/`aXOscCycle`, by
  target from `TARGET_OSC_FIRST`; `AdvanceExtraOscillators` sets frequency
  and clock so the tick ends at the beat's place, `m_abXOscLocked`, and on
  release `SetFreq` back to the patch's from the current phase). Modulation
  panel: Target menu › Master › Speed › Frequency (or a global's); rows
  read "Speed · Frequency"; the Amount column (`PatchOscillator(target:)`)
  shows the oscillator's wave and amplitude. Video export reads such rows
  too (`AudioVideoExport.mm` checks `IsOscillatorLock`). Test
  `ExtraOscillatorsLockToo`. Not yet seen in the app with a beat: in the
  test copy the Modulation panel didn't come forward from View, and with
  no audio the lock couldn't be told apart in screenshots. To try: Speed's
  oscillator at a small Amplitude, a row Master › Speed › Frequency, and
  music or Link.
- **Audio modulation of their Amplitude** (d024165, 2026-12-08): a row on
  an oscillator target's Amp widens or narrows its swing
  (`ModRow::IsModulatable`; `ModOutput::aXOscAmp`, a share of the
  control's slider; `ComputeModulation` makes `m_aXOscAmpMod` = offset ×
  2·`OscAmpMax`; `WhorldEngine::GetExtraOscAmp` = the patch's + that,
  used wherever the oscillators run, so it swings at the patch's
  amplitude 0). `WHModState` `masterOscAmps`/`globalOscAmps`/`hueOscAmp`
  feed the panels' teal band. Test `ExtraOscillatorAmplitudeModulates`;
  checked with an audio-reactive export (Hue swings with the row, not
  without).
- **Menus in the panels' order** (ce6b70f, the user's principle: lists of
  controls follow the panels, so what's learned in one place holds in
  the others). `mac/app/Whorld/ControlCatalog.swift`: `PanelControl`
  (a Parameters, Master, Hue, Globals row, or `.other` target) with its
  columns, mapping each control+column to the stored target+property and
  back (`target(_:)`, `from(target:prop:)`); `ControlCatalog.groups`:
  Parameters, Master (Hue after Hue Span), Globals, Properties (Drawing,
  Shape, Color, Actions, Origin, Quality), Playlist (Cue, Then Go a
  submenu), Audio, Output; `check()` asserts in a debug build that every
  target has a place (add a new target there); `text(target:prop:)`
  names it ("Speed · Amplitude", "Line Width Global"). `CatalogMenuItems`
  draws it for MIDI Mapping's Target (controls only; the column is the
  Property cell, kept when the target changes), the Key Map's Control
  (`KeyMap.columns`) and Modulation's Target (`ModMap.columns`, then
  `ModMap.actionTags`, the actions in the panels' order), each control a
  submenu of its columns there. Files and settings unchanged. The Key Map
  can now hold an oscillator's Amplitude, Frequency or Pulse Width
  (`adjustOsc` in `WhorldApp.swift`: a whole swipe is `OscAmpMax`).
  Help's OSC table is grouped the same way. Checked in a test copy: all
  three menus scrolled, checks and labels right. Not yet tried by hand:
  oscillator keys with real swipes.
- **Trackpad swipes on the panels half as far** (c9c0731, the user's
  request: too sensitive). `Preferences.panelSwipeSense` = half of
  Trackpad sensitivity at every setting, used by the panels' sliders and
  number boxes (the two `scrollWheel`s in `Panels.swift`); the picture's
  swipes (`AppModel.wheel`: zoom, a held key) and the mouse wheel are
  unchanged, and so is the saved setting. Both sensitivity settings act on
  the panels and the picture alike; the user chose not to split them
  (2026-12-08). The release copy was rebuilt with it for the user to try.
- **Oscillators off and on** (c35ff0e, the user's request and choices):
  the wave at a row's end (`OscSwitch` in `Panels.swift`, for Parameters,
  Master with Hue, and Globals) is a button: off greys it and hides the
  band, the settings kept; right-click switches the panel's all off or
  on; Undo (`AppModel.setOscOff`/`setOscsOff`, one step per click, a
  panel's at once one). The oscillator keeps running while off, so it
  comes back in step. Engine: `Patch::m_abParamOscOff` and
  `OSC_ROW::bOff` (`IsOscOff`/`SetOscOff`, owner `OSC_Param` =
  `WHOscOwnerParam` for a parameter's own); `ParamOscGain` in TimerHook,
  `GetExtraOscAmp` 0 while off. **Patch format (approved):** an `OscOff`
  line of MIDI target tags (`StarFactor SpeedOsc HueOsc
  LineWidthGlobalOsc`), written only when one is off; Windows skips it.
  MIDI/OSC: a switch target per oscillator after all others
  (`TARGET_SWITCH_FIRST`..`TARGETS`, tags `RingGrowthOscOn`, `SpeedOscOn`,
  `HueOscOn`, `LineWidthGlobalOscOn`; TT_BOOL, so Toggle and OSC's
  no-argument flip work through `toggleTarget`), `RC_SET_OSC_OFF`,
  `Post::OSC_SWITCH` (app kind 16). Note `IsOscTarget` now ends at
  `TARGET_SWITCH_FIRST`, not `TARGETS`. OSC `/w/p/sf/on`, `/w/m/sp/on`,
  `/w/hue/on`, `/w/p/lw/gon`. In the menus it's the column
  `WHParamPropertyOscOn` (100, the app's alone; MIDI Mapping only, not
  the Key Map or Modulation); MIDI Learn maps it from the wave. Tests
  `OscillatorsOffAreWrittenOnlyWhenOff`, `OscillatorsOffKeepRunningSilently`,
  `OscillatorSwitchTargets`, `OscillatorSwitchAddressesActAndComeBack`.
  Checked in a test copy (click, right-click, Undo, save, OSC, the MIDI
  Property menu). Not yet: a real MIDI device, reopening a saved patch in
  the app, a locked oscillator coming back on the beat; the TouchOSC
  layout has no buttons for it.
- **Geometry mode chosen in Settings** (182fc50, the user's request):
  Settings > Picture > Geometry mode (the tab's last section,
  `GeometrySection` in `Preferences.swift`) picks what playing a patch in
  Geometry mode takes: groups Motion, Shape, Ring color, Background,
  Drawing, Copies, Rings, View, Color cycle (checkboxes, mixed when part
  is on; the arrow shows each control), Global values, and Oscillators
  with their controls (off: values only, your oscillators kept). Speed,
  Tempo and Antialiasing aren't offered (always kept). App-wide, no file
  change: `Geometry_sChanged` holds the tags that differ from the default
  (shape and motion, the old behavior), so new controls get their
  default. Engine `Patch::GeometryMask` (`Get`/`Set` by tag: parameter,
  master and main tags, `Fill`/`Outline`/`XRay` as DrawMode bits,
  `Globals`, `Oscillators`), `MergeGeometry(src, mask)`; bridge
  `setGeometryChangedTags:`, `geometryTakesOrigin` (the app's
  `originFromPatch`); taking Hue sends the patch without keeping the
  running hue. Test `MergeGeometryTakesWhatTheMaskChooses`. Checked in a
  test copy with two patches over OSC (Fill and Lightness followed, Zoom
  and Reverse kept; a change applied at once). Not tried by hand: Hue,
  Origin, Globals, the oscillators switch off.
- **Reset to 1.1, the next beat** (e8d85e7, the user's request: press it
  on the music's "one" as heard): `BeatTracker::MarkDownbeat` makes the
  next beat 1.1, or the last if less than `kMarkGraceSeconds` (100 ms)
  ago (was the nearest beat); WHLink's `markDownbeat` the same. Pressed
  before the beat is found (about 5 s of music: 4 s for the tempo, 9
  beats for the phase), it's remembered (`m_nMarkHop`, up to 16 s) and
  `MarkFromHop` numbers the beats from it once locked, over the tempo
  found (was: the first beat after locking, 1 time in 4 the right one).
  `ResetBars` unlocked does the same. **Audio > Reset to 1.1 When Turned
  On** (`Audio_bResetOnModOn`, off by default): `ModMap.switchOn`, used by
  the switch, menu, Perform Bar and MIDI/OSC (not loads), resets on
  turning on. Latency, measured from the code: once locked the reset is
  immediate; the count shows 20 to 40 ms after the sound (device buffer,
  an 11 ms hop, a frame). Tests: `MarkDownbeatMovesTheOne` (50 ms late,
  150 ms, three quarters), `MarkDownbeatBeforeTheLockCountsFromThePress`
  (within 0.01 beat 20 s on). Not tried with live music, nor the Link
  rule or the turn-on option. Video export's `--downbeat` keeps the
  nearest beat (a typed time, exact).
- **ProRes 4444 alpha, straight** (c5ddb3d, the user's choice after
  looking into it): Whorld's frames are premultiplied BGRA; they went to
  the ProRes 4444 encoder as they were, and AVFoundation labeled the file
  straight alpha, so see-through parts were too dark wherever the video
  was layered (half as bright at Alpha 0.5, dark fringes on ring edges
  over a clear background). Telling the encoder the frames are
  premultiplied (`kCVImageBufferAlphaChannelModeKey`) was tried first: it
  only changes the label (an Apple-only `almo` box that ffmpeg and many
  apps ignore), not the colors. So `VideoWriter` now makes ProRes 4444
  frames straight before encoding (`MakeAlphaStraight`, rows on all
  cores, as `HapEncoder` does) and labels them straight. Opaque frames and
  the other formats are unchanged. Checked: on a patch with Bk Alpha 0 and
  Alpha 0.5, ffmpeg's colors match Hap Alpha's (ratio 1.008, was 0.506);
  no measurable cost at 4K. Test `ProRes4444AlphaIsStraight` (Metal and
  Core Graphics; label and colors; fails without the fix). Help and the
  Format tooltip say ProRes 4444 keeps transparency. Not checked: Final
  Cut, Premiere, Resolume (none installed).
- **Controls that do nothing now are dimmed** (35f303e, the user's
  request and choice: dimming plus tips, all the cases). The rules are in
  `mac/app/Whorld/ControlDependencies.swift`, following WhorldEngine.cpp:
  Shear without its Curve (value and Global), Skew Angle without Skew
  Radius (in Globals, its Global), Spread at Copies 1 and Copies at Spread
  0, Rotate Speed without Ring Growth, Ring Growth/Rotate Speed/Color
  Speed at Master Speed 0, ring color that can't be seen (Alpha 0,
  Lightness 0 or 1, Saturation 0: Saturation, Lightness, Color Speed,
  Hue), Color Speed with Loop Hue and Hue Span 0, Bk Hue/Bk Saturation
  likewise, Line Width with Fill and no Outline, Outline without Fill
  (the chip), Hue Span without Loop Hue, Tempo unless Origin is Random,
  and an oscillator's columns at Amplitude 0 or switched off. Dimmed:
  name (tertiary), slider and menus at `dimmedOpacity`, number boxes
  through `NumberField`'s `dimmed` (the Pulse Width precedent); still
  editable; the reason first in the name's tip (`withReason`). A control
  dims only while what it depends on can't move: value, oscillator,
  Global, audio modulation rows (on, not actions, amount not 0). **A
  stopped oscillator (Frequency 0) sits at position 0** (`Resync`: Random
  Phase doesn't move it) and still adds amp x its wave there (ramps -1/+1,
  square and pulse +1, random its last value), so `OscillatorRest` reads
  `sliderState` four times a second and publishes only changes; the rules
  add that offset. Rows observe their controller's change counter by
  reading it in the rule. Tip notes only (they depend on what's
  happening): Pinwheel at Star 0 (bends the sides slightly, measured),
  Trail, Damping, Zoom Center, Convex, Bk Alpha. Help: "Controls that
  depend on others" (`#depends`). Checked in a test copy by screenshot
  (cross_cvx; OSC: Fill, Origin Random, Spread, Loop Hue off; Skew
  Radius's oscillator on a stopped Square wave, then Amplitude 0). Not
  checked: hovering the tips; the color, background and Speed rules in
  the app; modulation rows excluding a control.
- **Press and drag moves the origin in a window too** (7acd585, the
  user's request): the picture in the Whorld window and the detached
  window take the mouse button as full screen does (`RenderView` sets
  `mouseButtonHandler` to `AppModel.outputMouse`: Origin Drag while held,
  Park on release, one undo). A double-click still docks or detaches,
  through `outputDoubleClick`, which undoes its first press (as the swipe
  pad did). The user's choice: a click into a window that isn't key only
  brings it forward, so `WHRenderView acceptsFirstMouse` is YES only for
  the full-screen picture (panels in use on another display), and the
  swipe pad no longer takes the first click either. Help's "Hold the mouse
  button" item says so. Checked in a test copy: drags in the main and
  detached windows, a double-click (origin kept), and first drags into a
  non-key window on the detached picture and on the swipe pad (origin
  kept; the second drag moved it). Not checked: Undo after a windowed
  press (same code as full screen). Watch out when testing with synthetic
  events: the test copy's floating Modulation and Key Map windows can sit
  over the picture and swallow clicks (check what's under the point).
- **Action keys** (5ffb2d0, the user's request and choices, 2026-12-09):
  a Key Map row can hold an action (`KeyBinding.action`, a `KeyAction`
  raw value, at the end of `KeyMap.swift`) instead of a control. Pressed
  over the picture or swipe pad it acts once (repeats swallowed; Shift
  gives `KeyAction.shifted`: Center → Park, Drag → Random; other
  modifiers pass through to the menus). `OutputKeys.takesActionKeys()`
  holds the conditions: Settings > Input > Action keys
  (`Input_bActionKeys`, on by default), not MIDI Learn, no modal window
  or sheet, not capturing a key, no text field as first responder, the
  pointer over the picture; keypad codes never act. New standard map:
  1–0 are the ⌘1–⌘0 actions, - Origin Center, = Origin Drag; Even/Odd
  Curve and Shear moved to ; ' ] \; Origin X/Y have no key. Saved maps
  keep their keys (Restore Defaults gives the new ones; the user's own
  Whorld has a saved map). Format addition (approved): `action` is
  decoded if present; action rows also write target "", prop 0 and speed
  1 so rc.1 loads them as unknown rows. The Key Map's Control menu has an
  "Actions (on the press)" section with every action (also Clear, Pause,
  Zoom Center, Antialiasing, Audio Modulation, Previous/Next Snapshot);
  action rows show Speed "—", and an empty key reads "none". Cheat sheet:
  gray "Press" keys. Help, tips and tour updated (the website's tour needs
  rebuilding). Checked in a test copy: 4, Shift-=, - over the picture; 4
  over the panels (nothing); typing 5 in a number box over the picture
  (went to the box); keypad 5 (nothing); ; held with a swipe; the setting
  off; the cheat sheet and Key Map rows. The user checked (2026-12-10):
  Restore Defaults, choosing actions from the Control menu, and importing
  an rc.1-format map (rc.1's starting map, no action field, one speed
  changed: all 36 rows kept). Watch out
  when testing: the cmdkey helper can leave ⌘⌥ stuck in the HID state
  (flags 0x180000), which makes plain keys look like they don't fire;
  post key-ups for codes 55, 58, 56 and 59 first.
- **Info Overlay on ? (Shift-/)** (b36708d, the user's choice,
  2026-12-09; was ⌥⌘`): the View menu shows "?" (`keyboardShortcut("?",
  modifiers: [])`), and `OutputKeys` takes Shift-/ first, as it does
  Shift-Delete: anywhere but in a dialog or while the Key Map waits for a
  key; a text view being edited gets the ? inserted instead. Taken before
  the Key Map holds, so Shift then / no longer starts a coarse Bk Alpha
  hold (press / first, then Shift). Help and tips updated; the tour
  doesn't mention it. Checked in a test copy: over the picture (on), over
  the panels (off), with a number box being edited (no toggle), and the
  menu's label.
- **Keys over the picture** (6284285, the user's choices, 2026-12-10):
  `OutputKeys.pictureKeys`, with the action keys' conditions
  (`takesActionKeys`) and Settings switch, once a press: Delete and
  Forward Delete Clear; Down and Up Next and Previous Patch (not while a
  Key Map key is held: its control's steps); Tab Random Patch; Right and
  Left Cue Next and Previous, Shift ten (Return is Go). Taken before the
  lists' Delete, so the pointer wins over a focused playlist. The
  Perform Bar's playlist place keeps its own Left/Right (play) under the
  pointer. Command-Left/Right no longer step the snapshots (the user's
  request: not part of their live play; File > Snapshots keeps the
  items, without keys, and the Key Map's actions have Previous and Next
  Snapshot). New `KeyAction`s, none on a key by default: Go, Next,
  Previous and Random Patch, Auto Advance, Geometry Only, Blackout,
  Step, Cue Next/Previous (⇧ ten), Beat Forward/Back (⇧ a bar). The
  user's principle for defaults (not enforced: users may put anything
  anywhere): letters and the punctuation around them are swipe holds;
  presses go on the number row, - and =, and keys that type no
  character. Help, tips, the tour (website needs rebuilding), Settings
  and the Key Map's ⓘ updated. Checked in a test copy: Down, Up, Tab,
  Delete over the picture (and nothing over the panels), Delete with a
  playlist row just clicked (cleared, no patch removed), Right, Shift-
  Right, Left and Return (Cued 3, 13, 12, then played), Blackout from a
  map with it on L (test map only). The user checked (2026-12-10): the
  keys over the picture live, Down/Up stepping a held key's control, the
  new actions from the Control menu.
- **Shift anywhere, plain over the picture** (the user's pattern, settled
  2026-12-10): Clear is Shift-Delete anywhere and plain Delete over the
  picture (6284285); Pause the same with Space (00bf695): Shift-Space is
  the Image menu's key and works anywhere `takesSpace` allows, plain
  Space only with the pointer over the picture or swipe pad, under
  Settings > Input > Action keys; elsewhere plain Space does its usual
  job (a focused button). Step moved from Shift-Space to Option-Space
  (the user's pick), repeating while held. In an editable text view
  `OutputKeys` inserts the space (Option: no-break space) itself, as it
  deletes for Shift-Delete, so the menu doesn't take it. The Pause chip
  shows ⇧Space. Checked in a test copy: Space over the picture and over
  the panels, Shift-Space twice over the panels (the Pause chip each
  time), and three Option-Spaces while paused (frames identical before,
  changed after). The user checked (2026-12-10): Shift-Space in a number
  box, Option-Space typed into the Movies panel's Search field (a
  no-break space, no step).
- **Phases:** 0 to 10 are done (see the checkboxes in `PORT_PLAN.md`).

## Frame rate work (2026-12-08), from the user's own testing

The user is working through improvements one at a time; this was the first.
What was learned, so it isn't measured again:

- **The sample patches** that miss frames at 120 Hz full screen (rockCandy,
  boomer, vortex, cutouts, neural leaves) are GPU-bound: the screen area their
  rings fill, not the ring count. Rings that can't be seen are few on them.
- **Many rings with a large Canvas and strong curves** (the user's stress
  test) cost per ring on the CPU: each ring's outline, and finding each
  pixel row's span of each filled ring. Six pixel-identical changes to
  `gpu/Tessellator.cpp` and `MetalRenderer::Tessellate`, each checked by
  comparing full-screen frames of all 111 test and sample patches and two
  stress patches, aliased and antialiased, with the previous code:
  - clipping to the screen (6cb95c9): curve segments wholly off screen
    become chords, stroke pieces that can't reach it are skipped;
  - fills (71b90ef): each row's crossings clamped to pixel columns, left
    ones only counted, right ones dropped, the rest sorted as integers; no
    fan triangles for aliased fills (the box comes from the points);
  - off-screen work (be07b50): edges wholly left of the screen flip a run
    of rows' parity at once, ones wholly right are skipped; partly visible
    curves thinned far off screen (a point goes only if the four segments
    each side are outside the clip, kept points never move);
  - (c23dc07) far stretches found by halving the curve on its control
    points, so their points are never computed; each row's crossings
    swept from the row above's order instead of sorted afresh;
  - (7830b00) spans packed for the GPU (`gpu::Span`, 8 bytes, equal rows
    merged into one taller span), and an aliased fill's cover drawn over
    its spans instead of its bounding box when that's cheaper (a huge
    ring's box is the whole screen; cost = width x (rows + 1) per span plus
    256, tried from 64 to 16384). GPU full screen: rockCandy 18.7 to 3.9 ms,
    the 25 samples together 100 to 83.

  Live, 1000 curved rings: as lines 17 to 120 fps (no missed refreshes),
  filled and outlined 8 to 50 fps (CPU 20 ms, GPU 17 ms per frame). What's
  left is mostly inherent: a big filled ring crossing the screen needs two
  spans on each of its ~2,000 rows, millions per frame, and the filled
  stress patch is CPU-bound (about 18 ms per frame live). Anything
  approximate was avoided on purpose (the user cares about identical
  pictures). The test switches (`WHORLD_MTL_ABLATE`, listed in
  `MetalRenderer.mm`): 32768 no clipping, 65536 cover the box always.
- **Lower render scale helps the CPU too** in the app (about 26% less CPU on
  the stress patch at 50%), since fills are built row by row. So "don't
  lower resolution when CPU-bound" was wrong (tried, lost frames), and
  judging each step by its result only churned while rings built up: both
  dropped.
- **Ring trimming and a minimum frame rate** (d6335c9, the user's choices):
  Automatic Quality's last kind of step caps the rings below the patch's
  limit (`WhorldEngine::SetRingCap`: eases about a ring a frame, the rings
  near the cap fade over 16 rings and go only once drawn faded out, raising
  it lets new rings fill back; never saved, exports untouched, recordings
  keep what was shown). On by default, no floor; placed before, between or
  after the resolution steps (Settings > Performance > Automatic quality;
  before a step it first stops at half the rings); undone in reverse.
  Below the minimum frame rate (30 at first, 10 to 60; never above 90% of
  the rate drawn) every step is taken at once and the cap lowered fast.
  Settles a 1000-ring filled stress patch at 116 to 120 fps (curves 1 px,
  50%, 790 rings). The new Settings group wasn't seen on screen by Claude:
  the user should look. Canvas isn't lowered (it would move Fade inward).
- **A hitch on every resolution step** (fixed in 9f45fee): each made a new
  `MetalRenderer`, compiling its shaders again (94 and 77 ms stalls at 75%
  and 50% under load). `MetalRenderer::Resize` now remakes only the
  size's textures; a test checks it draws what a new renderer does.
- **Second round (2026-12-10), all pixel-identical** (113 test, sample
  and stress patches, full screen, aliased and antialiased: 226 frames
  compared each time):
  - **Aliased fills in one draw** (8b33b01): an aliased or XOR fill's
    spans are exact and apart, so `fsSpanBlend` blends them directly
    (the cover's own arithmetic, reading the clear mask and flipping it)
    instead of flipping them into the mask and covering. Overlapped
    frame time (below): boomer 5.3 to 3.7 ms, rockCandy 3.1 to 2.7, the
    1000-ring filled stress patch 48 to 36.5. `WHORLD_MTL_ABLATE` bit
    262144 draws them the old way.
  - **Faster span building** (811fd16): `SpanContoursT` keeps each active
    edge with its crossing, drops ended edges while working out the next
    row, orders edges by first row with a counting sort; ops reuse the
    last frame's geometry storage by index (`m_aPool*`); the upload is
    parallel when large; `StrokeContours` keeps its scratch per thread.
    Tessellation 24.8 to 18.0 ms on the stress patch, 75 to 55 on a
    2000-ring one. A structure-of-arrays sweep was slower (reverted).
  - **Tried and dropped** (don't repeat without a new idea):
    - Antialiased thin strokes (vortex, cutouts, neural leaves, about 9 to
      10 ms GPU at 120 Hz full screen): the cost isn't the coverage math
      (off: -0.9 ms) or the edge growth (-1.6 ms), it's each ring being
      its own draws across many tiles (all rings in one draw, wrong
      colors: -3 ms). Batching rings exactly failed three ways: a
      ring-annulus or per-sector disjointness test finds almost nothing
      (pinwheel and star rings interleave); one mask attachment per ring
      in the batch (2 to 7 slots) costs about 3 ms by itself, even unused
      (tile memory); quads and joins in one draw (2 draws a ring, not 4)
      is slightly slower. For aliased frames a mask bit per ring would
      allow 64 rings a batch at no memory cost (not tried; 20 of the 25
      samples are antialiased).
    - Span runs for fills (rows of a fill's spans as one rectangle each,
      each row's span looked up per fragment): GPU 43 to 31.5 ms on the
      stress patch, but building them cost CPU (18 to 24 ms) and overlapped
      frame times came out even or worse (s1 36.8 to 38.1, boomer 3.8 to
      4.5, the 2000-ring patch 93 to 107). Reverted. A per-fragment lookup
      in uniform runs cost about 2 ms on rockCandy: keep plain spans
      lookup-free if this comes back.
  - **Measure throughput overlapped:** `spike_metal --overlap --surface`
    (three frames in flight into IOSurfaces, as the app) prints the wall
    clock per frame. Serial timings (the default) overstate the GPU,
    which slows its clock waiting between frames: boomer read 5.9 ms GPU
    serially but ran at 3.7 ms a frame overlapped. In the app, the stats
    line's "draw" includes waiting for a free buffer (`fWaitMs`), so it
    isn't CPU time alone. `spike_metal` takes patch paths as well as
    names (an absolute path replaces the testdata folder). Beware zsh
    in sweep loops: `set -- $var` doesn't split words.
- **Ideas not yet done:** remembering the level each patch settled at, to
  start there; heaviness marks in the patch lists; lower resolutions or a
  third of the frame rate only if the user finds them acceptable.
- **How it was measured:** a throwaway tool (not in the repository) linking
  `build-release`'s engine and renderer libraries, with an `IRenderer` that
  recorded each frame's ops and replayed them into `MetalRenderer`, timing
  CPU tessellation, encoding and GPU, and comparing last frames pixel for
  pixel. Warm up rings by running `Draw` into the recorder without
  replaying (heavy patches otherwise take minutes). To compare two builds,
  save each frame as a PNG and use `whorld-render --compare` ("max 0" means
  identical). `kaleid` and `swirligig` have random elements: two runs in
  one process differ, while separate processes match. In the app,
  `WHORLD_STATS=1` prints the stats line once a second on standard error.

## Performance review and Automatic Quality (2026-12-21)

- **Reviewed at 120 Hz full screen, M1 Max:** all 86 sample patches hold it
  at full quality (boomer, the heaviest, 3.7 ms a frame). Those are the test
  copies, all saved with antialiasing off: of the 25 shipped samples (20 have
  it on), at the moments timed Neural leaves was just over (9.2 ms) and the
  rest held it; at other moments (2026-12-22) cutouts takes 9.6 ms and vortex
  up to 11. Of 60 random
  settings, 39 did, 11 more with the quality steps, 10 needed rings trimmed.
- **Automatic Quality rewritten** (`AutoQuality`): goes straight to the first
  step predicted to fit (from the frame's cost; when frames are missed, the
  time between frames, as overlapped GPU times overstate it), reacts in a
  quarter second to heavy misses, steps down for over 2% missed across 4 s,
  ignores misses while frames are cheap, and comes back in one go. A new
  patch gets one try at everything as set. Syphon's fixed-size drawing now
  counts in the cost (not tried live with a Syphon client). Live, the same
  heavy random patch: worst second 56 fps before, 92 to 101 after; about 9 s
  to settle before, about 2 after, then one more dip of a second or two as
  its rings built up; back to full quality 16 s before, 4 after.
- **Memory given back** (`MetalRenderer::TrimMemory`, every 240 frames): most
  of it was the GPU driver's, kept while the command queue lives, so a much
  lighter patch gets a new queue; old ones are freed on another thread
  (80 ms). Live: 1.1 GB, then 380 MB a few seconds after a light patch.
- **A damaged patch's waveform number** no longer crashes the app
  (`GetWaveformName`); the number is kept, and drawn as no wave.
- **Antialiasing off is a late step** (2026-12-22, the user's decision after
  seeing comparison pictures): only when 50% resolution isn't enough, at the
  highest resolution that then keeps up, before rings are trimmed (unless the
  trim order puts them earlier). The renderers do it
  (`SetAntialiasingAllowed`), as with the curve tolerance; the patch, exports
  and movies aren't touched. It can change a patch's look (Neural leaves'
  faint line texture is made by antialiasing). At full resolution it costs
  0.13 to 0.55 of antialiased, so it can be dearer than 50% antialiased;
  what antialiasing last cost the patch is remembered, so it isn't retried in
  vain (at most after 1, then 2, 4, 8 minutes). A GPU with little to do slows
  its clock and reads about 55% busy however little it has, so when times are
  that low one step up is tried although it isn't predicted to fit.
- **How rings go** (2026-12-22, the user's report: digi smoke2, horn smoke).
  A ring dies when all its vertices are off the canvas, whatever its age, and
  takes the older ones after it a ring a frame (one such run at a time), as
  on Windows. Rings drifting different ways (Skew Radius) leave out of order:
  about half or more do in 18 of the 25 samples. Settings > Picture > Remove
  rings (`Rings_bOldestFirst`, off at first, the user's choice; app-wide, not
  in the patch; exports follow it) is `WhorldEngine::SetOldestFirst`: strictly
  by age, but once over a quarter of the rings wait, the oldest fade out
  early, or one that never leaves (Neural leaves) holds up all the rest. It
  keeps up to 70% more rings, mostly off screen, for almost no draw time.
  Each ring fades out over half a second as it leaves (`RING::fLeave`), and
  those one old ring held up start a few a frame, over a couple of seconds
  (the user's report, same day: at first they all went in one frame, 208
  visible ones at worst in vortex; now it loses about 4 rings' worth).
- **Fade piled rings up** (fixed 2026-12-22): its end at the canvas moved in
  by at most 0.05 x Fade rings a frame while each ring born moves it out by
  one, so at a low Fade it never caught up and rings went on far past the
  canvas (digi smoke2 at Fade 1: 4600 in 40 s, now 740). It now moves in at
  the birth rate as well, and rings faded out go at once, not one a frame.
- **Rings at 1000 is no limit** (Windows' rule; 20 of the 25 samples rely on
  it), and shows as ∞ (2026-12-22, the user's choice; `masterText`). Files,
  MIDI and OSC keep 0 to 1000. Behind it is a ceiling of 5000
  (`kMostRings`), over anything measured: 1745 rings on this Mac's screen,
  3369 at 3840 x 2160 (kaleid). Enforcing 1000 would show in 6 samples.
- **The window's title** (2026-12-22, the user's choice of three): the
  patch's name in bold, then its author and "Edited", smaller and lighter
  (`TitleBar.swift`, drawn in the title bar in place of the window's own
  text). The layout's name went; the Perform Bar's layout button has it in
  its tip and menu.
- **Menus and settings reviewed** (2026-12-22, the user's request). Round 1
  built: image exports at the display's pixels at first (`Export_bFullResolution`,
  drawn at `viewScale`, so lines are as thick as on screen; "View, standard"
  is Windows' size); Automatic quality's switch in Settings > Performance too;
  "When to trim"; Clear on Patch Change by one name; Wheel sensitivity shown
  as a multiple of the usual (`Input_fWheelSense` still stored as before).
  Round 2 built (2026-12-22): Settings >
  Connections (tab 6: MIDI, OSC, Syphon, Link, each still in its menus);
  Launch timing, Clear on patch change, Tempo step, Pitch bend and Reset to
  1.1 in Settings too; Geometry mode's list in a sheet. Tips on hover and
  Key Map in Panels stay in View only (the user's request, 2026-11-25).
  Round 3 built (2026-12-22): a Playlist menu
  (playing, Go and Cue, Launch Timing, Geometry Only, Clear on Patch Change,
  the playlist's files) out of Image and File; View > Panels, with Show All
  Panels from Window; Syphon beside Detach; File > Take Snapshot; a Layouts
  heading. No shortcut changed. Key Map's files stay in File (the user's
  choice). Proposed, not decided: a search field in Settings.
- **Suggested, not decided by the user:** keeping motion at full speed when
  frames are missed (stepping the engine without drawing, under 0.3 ms a
  step; not what Windows does).
- **Refreshes macOS skips** (2026-12-22; `SkipCounter.h`): their own line in
  the frame rate's pop-up only (the user's choice); Automatic Quality ignores
  them and the frame rate isn't orange for them. They (0 to 4 a second in the
  window) are macOS's: a bare test app changing a color has them too, and
  Whorld with no drawing at all. Full screen with nothing over the picture
  has none.
- **A file opened in full screen** (2026-12-22): SwiftUI brought the main
  window up over the picture, which also brought the skips (the review's
  "about 5 a second with boomer full screen"). Every window scene now has
  `.handlesExternalEvents(matching: [])` (on the main one alone, SwiftUI
  shows the next scene, Parameters), and `application(_:open:)` brings the
  main window up itself, except in full screen. A new Window scene needs the
  modifier too.

## Open items

- **Seamless loops: err a frame long.** The user asked whether a loop should
  rather be a frame too long than too short, then chose to do nothing until
  they had run more tests (2026-11-29). Ask before changing it. The code:
  `startPendingRecord` and `recordMovieToPath:…` in `WHEngine.mm`, the export
  in `VideoWriter` (`fDuration`, `nCrossfade`).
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

- The loop is: Claude builds and checks a change; the user tests the
  Release app; then "commit it", which (since 2026-12-08) means commit,
  push and update the audit page, all in one step. Don't commit or push
  before being asked. Commit specific files, never `git add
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
