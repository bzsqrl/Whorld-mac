// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Audio modulation (new in the Mac port; AUDIO_PLAN.md): the Modulation
// window (Window > Modulation...). At the top, the audio input
// (WHAudioInput) and a live meter of what the analysis hears; below, the
// routing rows (ModMap): which sound moves which control, and by how much.
// Everything here is a setting, the same for every patch and playlist, and
// the patches themselves never change (the engine adds the offsets as it
// draws).

import AppKit
import SwiftUI
import Observation

/// The audio input's settings, kept in Whorld's settings.
enum AudioSettings {
	/// Ableton Link's state, for its row (and Settings > Connections)
	static var linkStatus: String {
		let link = WHLink.shared
		guard UserDefaults.standard.bool(forKey: linkKey) else { return "" }
		let n = link.peers
		// short (the user's request, 2026-12-16: "No other Link apps yet:
		// the beat comes from the music" was a sentence); the rest is in the tip
		if link.reconnecting {
			return "Reconnecting…"
		}
		if n == 0 {
			return "No peers"
		}
		let apps = n == 1 ? "1 peer" : "\(n) peers"
		let transport = UserDefaults.standard.bool(forKey: linkSyncKey) ? (link.playing ? " · playing" : " · stopped") : ""
		return apps + String(format: " · %.1f BPM", link.tempo) + transport
	}

	static let inputKey = "Audio_sInputUID"	// "" none, "default", or a device uid
	static let firstKey = "Audio_nChannelFirst"
	static let countKey = "Audio_nChannelCount"	// 0: all channels, mixed
	static let gainKey = "Audio_fGainDb"
	static let rangeKey = "Audio_fRangeDb"
	static let autoLevelKey = "Audio_bAutoLevel"
	static let hitThresholdKey = "Audio_fHitThreshold"
	static let linkKey = "Link_bEnabled"
	static let linkSyncKey = "Link_bStartStopSync"
	static let resetOnKey = "Audio_bResetOnModOn"	// Audio > Reset to 1.1 When Turned On (2026-12-09)
	static let followOnKey = "Audio_bFollowOnModOn"	// Audio > Follow the Beat When Turned On (2026-12-27)

	static func register() {
		UserDefaults.standard.register(defaults: [
			inputKey: "", firstKey: 0, countKey: 0, gainKey: 0.0, rangeKey: 36.0, autoLevelKey: false, hitThresholdKey: 4.0, linkKey: false, linkSyncKey: false,
			resetOnKey: false, followOnKey: false,
		])
	}

	/// At launch: the analysis settings, then the input chosen last time.
	@MainActor static func apply() {
		register()
		let d = UserDefaults.standard
		let input = WHAudioInput.shared
		input.gainDb = d.double(forKey: gainKey)
		input.rangeDb = d.double(forKey: rangeKey)
		input.autoLevel = d.bool(forKey: autoLevelKey)
		input.hitThreshold = d.double(forKey: hitThresholdKey)
		selectInput()
		WHLink.shared.startStopSync = d.bool(forKey: linkSyncKey)
		// connected as it was, or if it's the beat's source
		let link = d.bool(forKey: linkKey) || WHBeatClock.shared.source == .link
		if link { d.set(true, forKey: linkKey) }
		WHLink.shared.enabled = link
	}

	@MainActor static func selectInput() {
		let d = UserDefaults.standard
		WHAudioInput.shared.selectDevice(d.string(forKey: inputKey) ?? "",
			channelFirst: d.integer(forKey: firstKey), count: d.integer(forKey: countKey))
	}
}

/// The Modulation panel (View > Panels > Modulation, ⌥⌘7), floating or docked. As
/// wide as two columns allow, the input's settings and Hearing side by
/// side; narrower (docked, say), one above the other, and narrower than
/// that, the top half scrolls sideways (the rows table scrolls itself). As
/// short as the top half and one row of the table.
struct ModulationView: View {
	@State private var size = CGSize(width: 1300, height: 800)
	@State private var topHeight: CGFloat = 0

	/// widths the layouts need (measured at their fixed sizes, with padding;
	/// the two columns side by side are measured as they're drawn)
	static let oneRowTopBar: CGFloat = 780
	static let oneColumn: CGFloat = 640
	/// shorter than the top half and half this much table (a short pane):
	/// the top half scrolls on its own, the table up to this tall
	static let tableInScroll: CGFloat = 260

	// the space it's given, not its own size: measured on itself, content
	// wider or taller than the pane made it bigger, so it kept the wide
	// layout and spilled out, and the docked pane, taller than its place,
	// lost its title bar off the top (the user's report, 2026-12-16)
	var body: some View {
		GeometryReader { g in
			layout
				.frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
				.clipped()
				.onAppear { size = g.size }
				.onChange(of: g.size) { _, s in size = s }
		}
		.background(NoSliderFocus())
		.onAppear { AudioSettings.register() }
	}

	@ViewBuilder private var layout: some View {
		Group {
			if topHeight > 0 && size.height < topHeight + 1 + Self.tableInScroll / 2 {
				// short: the top half scrolls in its own place, and the table
				// below has the rest and scrolls its rows (2026-12-16: all of
				// it scrolled together, the table a fixed height inside; a
				// swipe over the table went to the table, which had nothing
				// to scroll, so nothing moved and the rest stayed cut off)
				let table = min(Self.tableInScroll, max(size.height / 2, ModTablesSection.oneRowHeight + 44))
				VStack(alignment: .leading, spacing: 0) {
					ScrollView(.vertical) {
						topRow
					}
					.frame(height: max(size.height - 1 - table, 0))
					Divider()
					ModTablesSection()
						.frame(height: table)
				}
			} else {
				VStack(alignment: .leading, spacing: 0) {
					topRow
					Divider()
					// the rest, exactly: offered it, the table kept all its
					// rows' height and was cut off at the bottom with nothing
					// to scroll (2026-12-16); held to it, it scrolls its rows
					ModTablesSection()
						.frame(height: topHeight > 0 ? max(size.height - topHeight - 1, ModTablesSection.oneRowHeight + 44) : nil)
				}
			}
		}
	}

	/// the top half, scrolling sideways if the panel is narrower than one column
	@ViewBuilder private var topRow: some View {
		Group {
			if size.width < Self.oneColumn {
				ScrollView(.horizontal) {
					top
						.frame(width: Self.oneColumn)
				}
				.fixedSize(horizontal: false, vertical: true)
			} else {
				top
			}
		}
		.background(GeometryReader { g in	// its height, to know when the table wouldn't fit
			Color.clear
				.onAppear { topHeight = g.size.height }
				.onChange(of: g.size.height) { _, h in topHeight = h }
		})
	}

	private var top: some View {
		VStack(alignment: .leading, spacing: 0) {
			ModTopBar(twoRows: max(size.width, Self.oneColumn) < Self.oneRowTopBar)
				.padding(.horizontal, 16)
				.padding(.vertical, 10)
			Divider()
			AudioInputSection(width: size.width - 32)
				.padding(16)
		}
	}
}

/// The top row: Audio and Tempo Modulation, each on or off with its depth
/// (the user's request, 2026-12-17: one switch and depth before), then the
/// rows' files.
private struct ModTopBar: View {
	let twoRows: Bool	// narrow: Tempo Modulation and the files' buttons under Audio
	@Bindable private var map = ModMap.shared

	var body: some View {
		if twoRows {
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 12) { audio }
				HStack(spacing: 12) {
					tempo
					Spacer(minLength: 12)
					files
				}
			}
		} else {
			HStack(spacing: 12) {
				audio
				tempo
					.padding(.leading, 12)
				Spacer()
				files
			}
		}
	}

	@ViewBuilder private var audio: some View {
		Toggle("Audio", isOn: Binding(get: { map.audioOn }, set: { map.switchAudio($0) }))
			.toggleStyle(.switch)
			.fixedSize()	// its label on one line
			.accessibilityLabel("Audio Modulation")
			.midiLearnable("ModOn")	// MIDI Learn mode
			.hoverTip("Audio Modulation: the rows on Sound (Level, the bands, Brightness) and Hits (Hit, Kick, Hats) on or off. Audio > Audio Modulation (⇧⌘;), the note in the Perform Bar, OSC /w/mod/on.")
		depthSlider(map.audioDepth, label: "Audio Depth", tag: "ModDepth", tip: "Scales every audio row at once. OSC /w/mod/depth.") { map.audioDepth = $0 }
	}

	@ViewBuilder private var tempo: some View {
		Toggle("Tempo", isOn: Binding(get: { map.tempoOn }, set: { map.switchTempo($0) }))
		.toggleStyle(.switch)
		.fixedSize()
		.accessibilityLabel("Tempo Modulation")
		.midiLearnable("TempoModOn")	// MIDI Learn mode
		.hoverTip("Tempo Modulation: the rows on Beat, Bars and the Beat LFO, and the oscillators locked to the beat, on or off. The Tempo keeps running either way, so they come back in step. Audio > Tempo Modulation (⌘;), the metronome in the Perform Bar, OSC /w/tempo/modon. With Audio > Reset to 1.1 When Turned On, turning it on makes the next beat 1.1; with Follow the Beat When Turned On, it goes from Manual to Link or Sync, the last one used, if that has a beat.")
		depthSlider(map.tempoDepth, label: "Tempo Depth", tag: "TempoModDepth", tip: "Scales every tempo row at once. OSC /w/tempo/depth.") { map.tempoDepth = $0 }
	}

	private func depthSlider(_ value: Double, label: String, tag: String, tip: String, set: @escaping (Double) -> Void) -> some View {
		HStack(spacing: 8) {
		StepSlider(value: value, range: 0...1, step: 0.01, defaultValue: 1, set: set)
			.accessibilityLabel(label)
			.accessibilityValue(String(format: "%.0f%%", value * 100))
			.midiLearnable(tag)	// MIDI Learn mode
			.frame(width: 110)
			.hoverTip(tip)
		Text(String(format: "%.0f%%", value * 100))
			.monospacedDigit()
			.frame(width: 40, alignment: .trailing)
		}
	}

	@ViewBuilder private var files: some View {
		Button("Restore Defaults") { map.restoreDefaults() }
			.hoverTip("The starting rows: bass widens the lines, a kick pulses the zoom.")
		Button("Import…") { map.importFile() }
			.hoverTip("Replace the rows with a saved file's.")
		Button("Export…") { map.export() }
			.hoverTip("Save the rows, and Audio and Tempo Modulation's switches and depths, in a file.")
	}
}

/// The Tempo's row: its BPM (typed; in the accent colour with Link or Beat
/// Sync, as the Perform Bar's) and Tap; the Beat row above it has where the
/// beat comes from, the Step row under it the rest
private struct TempoRow: View {
	@ObservedObject private var feed = TapTempoFeed.shared
	@State private var text = ""
	@FocusState private var focused: Bool

	var body: some View {
		HStack(spacing: 8) { tempo }
	}

	@ViewBuilder private var tempo: some View {
		TextField("", text: $text)
			.multilineTextAlignment(.trailing)
			.monospacedDigit()
			.foregroundStyle(feed.source != .manual ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
			.frame(width: 56)
			.focused($focused)
			.onSubmit { if let v = Double(text.trimmingCharacters(in: .whitespaces)) { feed.set(v) }; sync() }
			.onChange(of: feed.tempo) { if !focused { sync() } }
			.onChange(of: focused) { if !focused { sync() } }
			.onAppear { sync() }
			.accessibilityLabel("Tempo")
			.hoverTip("The Tempo, BPM, which everything timed in beats follows: Tempo Modulation, Origin Random, Auto Advance in beats and bars, recordings in bars. In the accent colour with Link or Beat Sync, plain in Manual. Type it while Whorld keeps the beat: in Manual, or while there's no beat from Link or the music yet, when it holds until there is. MIDI and OSC's Tempo (/w/m/tp) set it too.")
		Text("BPM").foregroundStyle(.secondary)
		FlashButton { feed.tap() } label: { Text("Tap") }
			.controlSize(.small)
			.fixedSize()
			.midiLearnable("TapTempo")	// MIDI Learn mode
			.hoverTip("Click in time, two taps or more, to set the Tempo; the beat lands on your last tap. The beat's source stays as it is: with no beat from it yet, the tapped Tempo holds until there is one. While the music or Ableton Link sets the beat, it's Tap to Align instead, moving Live Offset. Audio > Tap Tempo (⇧⌘\\), the / key over the picture, OSC /w/tempo/tap.")
	}

	private func sync() { text = String(format: "%.1f", feed.tempo) }
}

/// Where the beat comes from, one of three: the Perform Bar's icon and the
/// Audio menu's Beat Source (the user's design, 2026-12-23)
private struct BeatSourcePicker: View {
	@ObservedObject private var feed = TapTempoFeed.shared

	var body: some View {
		Picker("", selection: Binding(get: { feed.source }, set: { feed.setSource($0) })) {
			Text("Link").tag(WHBeatSource.link)
			Text("Sync").tag(WHBeatSource.sync)
			Text("Manual").tag(WHBeatSource.manual)
		}
		.pickerStyle(.segmented)
		.labelsHidden()
		.fixedSize()
		.accessibilityLabel("Beat source")
		.midiLearnable("BeatSource")	// MIDI Learn mode
		.hoverTip("Where the beat comes from. Link: Ableton Live and other Link apps on this Mac or the network, their tempo, beats and bars"
			+ (feed.source == .link ? " (now: " + feed.sourceNote + ")" : "")
			+ ". Sync (Beat Sync): the beat Whorld hears. Manual: Whorld's own, tapped or typed. While Link or the music gives no beat, Whorld keeps the last tempo, in step; it never turns to the other by itself. Audio > Follow or Manual (⌘', or ' over the picture) and Swap Link and Sync (⇧⌘'), OSC /w/tempo/source.")
	}
}

/// The Tempo's second row, "Step" (the user's request, 2026-12-18, for a
/// narrower window): the Key Map's Tempo Up and Down step and Pitch Bend
/// amount, and Beat Offset (Live Offset is on the Beat line)
private struct TempoAmountsRow: View {
	@AppStorage(TapTempoFeed.stepKey) private var step = 1.0
	@AppStorage(TapTempoFeed.bendKey) private var bend = 4.0
	@AppStorage("Beat_fOffsetMs") private var offsetMs = 0.0	// Beat Offset (WHBeatClock.offsetMs)

	var body: some View {
		HStack(spacing: 8) {
			Picker("Step", selection: $step) {
				ForEach(TapTempoFeed.steps, id: \.self) { Text("\($0.formatted()) BPM").tag($0) }
			}
			.labelsHidden()
			.accessibilityLabel("Step")
			.fixedSize()
			.hoverTip("How far a press of Tempo Up or Tempo Down moves the Tempo (Key Map actions: ⇧, and ⇧. over the picture at first). Held, they repeat. While the music or Ableton Link sets the beat, those keys step Live Offset 10 ms instead.")
			Picker("Bend", selection: $bend) {
				ForEach(TapTempoFeed.bends, id: \.self) { Text("\($0.formatted())%").tag($0) }
			}
			.fixedSize()
			.hoverTip("How much faster or slower the beat runs while a Pitch Bend key is held (Key Map actions: , and . over the picture at first), to line Whorld's beat up with music it isn't following. Letting go leaves the Tempo as it was, and the beat earlier or later. While the music or Ableton Link sets the beat, those keys slide Live Offset instead, as fast as a bend would move the beat.")
			// Beat Offset (the user's request, 2026-12-18): everything on the
			// beat early or late, added to each row's Offset
			Text("Offset")
			RowNumber(value: Binding(get: { offsetMs }, set: { WHBeatClock.shared.offsetMs = $0; offsetMs = WHBeatClock.shared.offsetMs }),
				lo: -300, hi: 300, fine: 1, defaultValue: 0, width: 52)
				.accessibilityLabel("Beat Offset, milliseconds")
				.hoverTip("Beat Offset: milliseconds everything on the beat comes early (negative) or late, −300 to 300, added to each row's own Offset: Tempo Modulation's rows, Origin Random, Auto Advance, Go on the beat, and the beat lights. For the picture's delay on its way to the screen (a projector, a TV): −80 makes pulses land on the kick as the audience sees them. Hits can only be late. Not recordings. Right-click for 0.")
			Text("ms").foregroundStyle(.secondary)
		}
	}
}

/// Redraws when the audio input's state or device list changes.
@MainActor
final class AudioInputWatch: ObservableObject {
	static let shared = AudioInputWatch()
	private init() {
		WHAudioInput.shared.changeHandler = { [weak self] in self?.objectWillChange.send() }
		WHLink.shared.changeHandler = { [weak self] in self?.objectWillChange.send() }
	}
}

/// The input: device, channels, gain, auto-level, hit sensitivity, status
/// and meter.
private struct AudioInputSection: View {
	/// the width it has: narrower than its two columns side by side need,
	/// the settings go above Hearing (measured, not a fixed width: the
	/// user's request, 2026-12-16, to narrow the window further before
	/// they fold; the fixed 1240 folded them with 85 points to spare)
	let width: CGFloat
	@State private var settingsWidth: CGFloat = 0
	/// either side of the divider (20 until 2026-12-18: the user's request,
	/// to keep the columns side by side in a narrower window)
	static let gap: CGFloat = 12
	private var stacked: Bool {
		guard settingsWidth > 0 else { return width < 900 }	// until measured
		return width < settingsWidth + AudioMeter.leastWidth + 2 * Self.gap + 1
	}
	@ObservedObject private var watch = AudioInputWatch.shared
	@AppStorage(AudioSettings.inputKey) private var inputUID = ""
	@AppStorage(AudioSettings.firstKey) private var channelFirst = 0
	@AppStorage(AudioSettings.countKey) private var channelCount = 0
	@AppStorage(AudioSettings.gainKey) private var gainDb = 0.0
	@AppStorage(AudioSettings.rangeKey) private var rangeDb = 36.0	// mastered music lives in the top 15 to 20 dB
	@AppStorage(AudioSettings.autoLevelKey) private var autoLevel = false
	@AppStorage(AudioSettings.hitThresholdKey) private var hitThreshold = 4.0
	@AppStorage(AudioSettings.linkKey) private var linkEnabled = false
	@AppStorage(AudioSettings.linkSyncKey) private var linkSync = false
	// not ModMap: a view that observes it redraws on every step of a slider,
	// and this one lists the audio devices as it draws

	private var input: WHAudioInput { .shared }

	var body: some View {
		let devices = WHAudioInput.devices
		let apps = WHAudioInput.apps
		let selected = selectedDevice(devices)
		// two columns: the input's settings, and what Whorld hears with the
		// beat's buttons (the user's request, 2026-11-18: the window's top half
		// was mostly empty)
		// (one layout or the other, keeping the views, so the meter's host stays)
		let columns = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
			: AnyLayout(HStackLayout(alignment: .top, spacing: Self.gap))
		columns {
		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
			GridRow {
				Text("Input").gridColumnAlignment(.trailing)
				HStack {
					Picker("", selection: $inputUID) {
						Text("None").tag("")
						Text("System default" + (WHAudioInput.defaultDevice.map { " (\($0.name))" } ?? "")).tag("default")
						if !devices.isEmpty {
							Divider()
						}
						ForEach(devices, id: \.uid) { d in
							Text(d.name).tag(d.uid)
						}
						if WHAudioInput.tapsAvailable {
							Section("Sound from apps") {
								Text("Everything the Mac plays").tag("tap:all")
								ForEach(apps, id: \.bundleID) { a in
									Text(a.name + (a.playing ? "" : " (quiet)")).tag("tap:app:" + a.bundleID)
								}
								if inputUID.hasPrefix("tap:app:"), !apps.contains(where: { "tap:app:" + $0.bundleID == inputUID }) {
									Text(WHAudioInput.appName(String(inputUID.dropFirst("tap:app:".count))) + " (not using sound)").tag(inputUID)
								}
							}
						}
						if !inputUID.isEmpty, inputUID != "default", !inputUID.hasPrefix("tap:"), !devices.contains(where: { $0.uid == inputUID }) {
							Text("Not connected").tag(inputUID)
						}
					}
					.labelsHidden()
					.accessibilityLabel("Input")
					.frame(width: 130)	// 220, then 170 until 2026-12-18, for a narrower window
					// the input's state in the tip (the line under the Step row
					// until 2026-12-18, the user's request: a narrower window)
					.hoverTip("The sound Whorld hears: a device, or the sound from apps. Now: " + input.statusText + ".")
					Picker("", selection: channelBinding) {
						Text("All channels, mixed").tag(ChannelChoice(first: 0, count: 0))
						let n = selected?.channels ?? 0
						if n > 2 {
							ForEach(Array(stride(from: 0, to: n - 1, by: 2)), id: \.self) { i in
								Text("Channels \(i + 1)–\(i + 2), mixed").tag(ChannelChoice(first: i, count: 2))
							}
						}
						if n > 1 {
							ForEach(0..<n, id: \.self) { i in
								Text("Channel \(i + 1)").tag(ChannelChoice(first: i, count: 1))
							}
						}
					}
					.labelsHidden()
					.accessibilityLabel("Channels")
					.frame(width: 158)	// "All channels, mixed" whole
					.disabled((selected?.channels ?? 0) < 2)
				}
			}
			GridRow {
				Text("Gain")
				HStack {
					StepSlider(value: gainDb, range: -24...24, step: 0.5, defaultValue: 0) { gainDb = $0 }	// half-dB steps, no tick marks
						.accessibilityLabel("Gain")
						.accessibilityValue(String(format: "%+.1f dB", gainDb + 0))
						.frame(width: 160)	// 220 until 2026-12-16: steps, so as exact shorter
					Text(String(format: "%+.1f dB", gainDb + 0))	// + 0: never "-0.0"
						.monospacedDigit()
						.frame(width: 64, alignment: .trailing)
					Toggle("Auto-level", isOn: $autoLevel)
						.hoverTip("Follows the music's recent peak, so quiet and loud material both use the whole range.")
				}
			}
			GridRow {
				Text("Range")
				HStack {
					StepSlider(value: rangeDb, range: 12...60, step: 1, defaultValue: 36) { rangeDb = $0 }
						.accessibilityLabel("Range")
						.accessibilityValue(String(format: "%.0f dB", rangeDb))
						.frame(width: 160)
					Text(String(format: "%.0f dB", rangeDb))
						.monospacedDigit()
						.frame(width: 64, alignment: .trailing)
					Text(autoLevel ? "below peak" : "below full")	// short (2026-12-18; "the recent peak", "full scale" in the tip)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				.hoverTip("How far below the top a sound can be and still move the meters and rows: below full scale, or with Auto-level below the music's recent peak. Mastered music sits in the top 15 to 20 dB, so a smaller range makes it move more.")
			}
			GridRow {
				Text("Hit sensitivity")
				HStack {
					// the analyzer's threshold, in deviations: lower is more sensitive
					StepSlider(value: 10 - hitThreshold, range: 2...8, step: 0.1, defaultValue: 6) { hitThreshold = 10 - $0 }
						.accessibilityLabel("Hit sensitivity")
						.accessibilityValue(String(format: "%.1f", 10 - hitThreshold))
						.frame(width: 160)
				}
				.hoverTip("How readily a sound counts as a hit (Hit, Kick, Hats): left, fewer, only the clear ones; right, more.")
			}
			// where the beat comes from (the user's design, 2026-12-23: one of
			// three; Ableton Link and Beat Sync had switches of their own)
			GridRow {
				Text("Beat")
				HStack(spacing: 14) {
					BeatSourcePicker()
					Toggle("Start/Stop sync", isOn: $linkSync)
						.disabled(!linkEnabled)
						.hoverTip("With Link: beats only while the Link session plays (Ableton Live's transport, for one).")
				}
			}
			// the Tempo (the user's request, 2026-12-17): typed or tapped
			GridRow {
				Text("Tempo")
				TempoRow()
			}
			GridRow {	// its own row, aligned with the others (2026-12-18)
				Text("Step")
				TempoAmountsRow()
			}
			// the sound's state and Link's are in the Input and Link rows' tips
			// (a line here until 2026-12-18, the user's request: a narrower
			// window); a problem still shows, with its button, wrapping
			if input.state == .denied || input.state == .unavailable {
				GridRow {
					Text("")
					AudioStatus(state: input.state, text: input.statusText)
						.frame(width: 300, alignment: .leading)
				}
			}
		}
		.fixedSize()
		.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { settingsWidth = $0 }
		Rectangle()	// a divider between the two, across or down
			.fill(Color(nsColor: .separatorColor))
			.frame(width: stacked ? nil : 1, height: stacked ? 1 : nil)
		VStack(alignment: .leading, spacing: 10) {
			Text("Hearing")
				.hoverTip("What Whorld hears, live: the level and bands, the hits (lights and hits a second), and the beat. The beat tracker learns the tempo from the hits and keeps a steady beat through kicks it can't hear (a busy mix, a breakdown).")
			AudioMeter()
			beatButtons
		}
		.fixedSize(horizontal: false, vertical: true)
		// it gives way to the window down to its least (the user's request,
		// 2026-12-18), before the columns stack
		.frame(minWidth: AudioMeter.leastWidth, maxWidth: AudioMeter.fullWidth, alignment: .leading)
		}
		.frame(maxWidth: .infinity, alignment: .leading)	// (a Spacer until 2026-12-18 cost a gap)
		.fixedSize(horizontal: false, vertical: true)	// as tall as its columns: the divider would take all it's offered
		.onChange(of: inputUID) { AudioSettings.selectInput() }
		.onChange(of: channelFirst) { AudioSettings.selectInput() }
		.onChange(of: channelCount) { AudioSettings.selectInput() }
		.onChange(of: gainDb) { _, v in input.gainDb = v }
		.onChange(of: rangeDb) { _, v in input.rangeDb = v }
		.onChange(of: autoLevel) { _, v in input.autoLevel = v }
		.onChange(of: hitThreshold) { _, v in input.hitThreshold = v }
		.onChange(of: linkSync) { _, v in WHLink.shared.startStopSync = v }
	}

	private struct ChannelChoice: Hashable {
		var first: Int
		var count: Int
	}

	private var channelBinding: Binding<ChannelChoice> {
		Binding(get: { ChannelChoice(first: channelCount == 0 ? 0 : channelFirst, count: channelCount) },
			set: { channelFirst = $0.first; channelCount = $0.count })
	}

	private func selectedDevice(_ devices: [WHAudioDevice]) -> WHAudioDevice? {
		if inputUID == "default" {
			return WHAudioInput.defaultDevice
		}
		return devices.first { $0.uid == inputUID }
	}
}

/// A button that blinks in the accent colour when pressed, long enough to
/// see (the user's request, 2026-12-16: the beat's buttons gave no sign the
/// press had taken). In its action, so a click, a key or VoiceOver all blink it.
private struct FlashButton<Label: View>: View {
	let action: () -> Void
	@ViewBuilder let label: () -> Label
	@State private var lit = false
	@State private var generation = 0

	var body: some View {
		Button {
			generation += 1
			let g = generation
			withAnimation(.easeOut(duration: 0.05)) { lit = true }
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
				guard g == generation else { return }
				withAnimation(.easeOut(duration: 0.25)) { lit = false }
			}
			action()
		} label: { label() }
		.overlay {
			RoundedRectangle(cornerRadius: 5)
				.fill(.tint.opacity(lit ? 0.75 : 0))
				.allowsHitTesting(false)
		}
	}
}

private struct AudioStatus: View {
	let state: WHAudioState
	let text: String

	var body: some View {
		HStack(spacing: 8) {
			Text(text)
				.font(.caption)
				.foregroundStyle(state == .denied || state == .unavailable ? Color.red : Color.secondary)
				.fixedSize(horizontal: false, vertical: true)
			if state == .denied {
				Button("Open Privacy Settings") {
					if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
						NSWorkspace.shared.open(url)
					}
				}
				.controlSize(.small)
			}
		}
	}
}

extension AudioInputSection {
	/// Reset to 1.1, the count a beat back or on (with Shift, a bar), and
	/// with Option half a beat: beside the meter, to keep the rows'
	/// phrases with the music's
	/// − or + with its modifiers: a beat, with Shift a bar, with Option
	/// half a beat (none under Ableton Link, which moves by bars)
	private static func step(_ dir: Int, _ mods: NSEvent.ModifierFlags, _ link: Bool) {
		if mods.contains(.option) && !link {
			ModMap.shiftHalfBeats(dir)
		} else {
			ModMap.nudge(beats: dir * (link || mods.contains(.shift) ? 4 : 1))
		}
	}

	private var beatButtons: some View {
		let link = WHLink.shared.drivesBeat	// whose beat within the bar is the session's
		// with Shift a bar, with Option half a beat, as the Audio menu's keys
		let mods = { NSEvent.modifierFlags.intersection([.shift, .option]) }
		return HStack(spacing: 6) {
			FlashButton { ModMap.markDownbeat() } label: { Text("Reset to 1.1") }
				.controlSize(.small)
				.fixedSize()	// the text gives way, not the button
				.hoverTip("Press just before the \"one\" (a drop, the start of a phrase): the next beat becomes beat 1 of bar 1; a press up to 100 ms late makes the beat just gone 1.1. Before the beat is found, the press is remembered and the count starts from it. Audio > Reset to 1.1 (⌘\\), OSC /w/mod/downbeat.")
			FlashButton { Self.step(-1, mods(), link) } label: { Text("\u{2212}").frame(minWidth: 10) }	// text, not a symbol: docked, the symbols sometimes didn't draw
				.controlSize(.small)
				.accessibilityLabel(link ? "Bar Back" : "Beat Back")
				.hoverTip(link ? "The count a bar back (Ableton Link sets the beat within the bar). Audio > Bar Back (⇧⌘[), OSC /w/mod/barback."
					: "The count a beat back, so the music's \"one\" comes a beat later in it; with ⇧, a bar back; with ⌥, half a beat back (for a beat Whorld found on the off-beats). Nothing fires, and waves ease to their new place. Audio > Beat Back (⌘[), Bar Back (⇧⌘[), Half Beat Back (⌥⌘[).")
			FlashButton { Self.step(1, mods(), link) } label: { Text("+").frame(minWidth: 10) }
				.controlSize(.small)
				.accessibilityLabel(link ? "Bar Forward" : "Beat Forward")
				.hoverTip(link ? "The count a bar on (Ableton Link sets the beat within the bar). Audio > Bar Forward (⇧⌘]), OSC /w/mod/barfwd."
					: "The count a beat on; with ⇧, a bar on; with ⌥, half a beat on. Nothing fires, and waves ease to their new place. Audio > Beat Forward (⌘]), Bar Forward (⇧⌘]), Half Beat Forward (⌥⌘]).")
		}
	}
}

/// AppKit gives the window's first slider (Depth) focus as the window
/// opens, with its focus ring; this clears it. A slider takes focus when
/// it's clicked, as usual.
private struct NoSliderFocus: NSViewRepresentable {
	func makeNSView(context: Context) -> Probe { Probe() }
	func updateNSView(_ view: Probe, context: Context) {}

	final class Probe: PassThroughView {	// never in the way of the table's swipes
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			DispatchQueue.main.async { [weak self] in	// after AppKit has picked the key view
				guard let window = self?.window, window.firstResponder is KeySlider.Slider else { return }
				window.makeFirstResponder(nil)
			}
		}
	}
}

/// A slider in steps, on the panels' slider (KeySlider), so it works as
/// theirs do: a sideways two-finger swipe or a mouse wheel over it moves it,
/// clicking gives it focus for the left and right arrows, and right-clicking
/// restores `defaultValue`. (SwiftUI's Slider ignores swipes.)
struct StepSlider: View {
	let value: Double
	let range: ClosedRange<Double>
	let step: Double	// the value of one position
	let defaultValue: Double
	let set: (Double) -> Void

	var body: some View {
		let perUnit = 1 / step	// whole (100, 10, 2), so values come out as 0.29, not 0.29000000000000004
		let lo = (range.lowerBound * perUnit).rounded(), hi = (range.upperBound * perUnit).rounded()
		KeySlider(position: value * perUnit, range: lo...hi,
			set: { set(min(max($0, lo), hi) / perUnit + 0) },	// + 0: never -0 ("-0%")
			reset: { set(defaultValue) },
			controlSize: .regular)
	}
}

/// What the analysis hears: bars for the level, bands and brightness,
/// lights that flash on hits, the beat and the phrase. The labels are
/// SwiftUI and never change; what moves is drawn by small AppKit views
/// that MeterFeed redraws, thirty times a second while shown. (Mac
/// addition, the user's report, 2026-11-18: any SwiftUI update in the
/// meter, however it was driven, laid out every pane of the Whorld window
/// again, and each layout dropped that pane's tooltips, so with Modulation
/// docked no tooltip in the window stayed up while music played. An AppKit
/// redraw lays out nothing.)
private struct AudioMeter: View {
	/// the names' column: "Brightness" whole (70 until 2026-12-18)
	static let nameWidth: CGFloat = ceil(("Brightness" as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: .caption1)]).width) + 2
	static let levelsWidth = nameWidth + 8 + MeterFeed.barWidth + 8 + MeterFeed.detailWidth
	/// the hits' column, at its least (the Beat line's tail truncated) and whole
	static let hitsLeast = max(12 + 6 + 34 + 6 + MeterFeed.beatLeast, 12 + 6 + 34 + 6 + MeterFeed.phraseWidth + 6 + MeterFeed.phraseTextWidth)
	static let hitsFull = max(12 + 6 + 34 + 6 + MeterFeed.beatWidth, hitsLeast)
	/// Hearing's width: the two columns closer and the Beat line shorter as
	/// the window narrows (the user's request, 2026-12-18), 8 to 16 apart
	static let leastWidth = levelsWidth + 8 + hitsLeast
	static let fullWidth = levelsWidth + 16 + hitsFull

	var body: some View {
		HStack(alignment: .top, spacing: 0) {	// 24 until 2026-12-16, 16 until 2026-12-18
			VStack(alignment: .leading, spacing: 4) {
				bar("Level", 0, detail: true)
				bar("Bass", 1)
				bar("Low Mid", 2)
				bar("High Mid", 3)
				bar("Treble", 4)
				bar("Brightness", 5)
			}
			.fixedSize()
			Spacer(minLength: 8).frame(maxWidth: 16)
			VStack(alignment: .leading, spacing: 8) {
				light("Hit", 0)
				light("Kick", 1)
				light("Hats", 2)
				Text("hits a second, over 4 s")
					.font(.caption2)
					.foregroundStyle(.secondary)
				beatRow
				phraseRow
			}
		}
	}

	private func bar(_ name: String, _ i: Int, detail: Bool = false) -> some View {
		HStack(spacing: 8) {
			Text(name)
				.font(.caption)
				.frame(width: Self.nameWidth, alignment: .trailing)
			MeterLive(part: .bar(i))
				.frame(width: MeterFeed.barWidth, height: 8)
			// a fixed width (the widest reading, "-150 dB"), so the column
			// beside doesn't move as the reading's length changes
			MeterLive(part: detail ? .levelDb : .none)
				.frame(width: MeterFeed.detailWidth, height: MeterFeed.textHeight)
		}
	}

	private func light(_ name: String, _ i: Int) -> some View {
		HStack(spacing: 6) {
			MeterLive(part: .light(i))
				.frame(width: 12, height: 12)
			Text(name).font(.caption)
				.frame(width: 34, alignment: .leading)
			MeterLive(part: .rate(i))
				.frame(width: 44, height: MeterFeed.textHeight)
		}
	}

	/// the beat's light (the tracker's, or Ableton Link's while it drives
	/// the beat), its tempo and place
	private var beatRow: some View {
		HStack(spacing: 6) {
			MeterLive(part: .light(3))
				.frame(width: 12, height: 12)
			Text("Beat").font(.caption)
				.frame(width: 34, alignment: .leading)
			MeterLive(part: .beatText)	// its tail cut short as the window narrows
				.frame(minWidth: MeterFeed.beatLeast, maxWidth: MeterFeed.beatWidth, minHeight: MeterFeed.textHeight, maxHeight: MeterFeed.textHeight)
		}
		.padding(.top, 4)
	}

	/// Where the count is in an 8-bar phrase: a box a bar, the current one
	/// lit, orange on the phrase's one (1.1), so you can see whether the
	/// rows' phrases start where the music's do
	private var phraseRow: some View {
		HStack(spacing: 6) {
			Color.clear.frame(width: 12, height: 12)	// under the lights
			Text("Phrase").font(.caption)
				.frame(width: 34, alignment: .leading)
			MeterLive(part: .phrase)
				.frame(width: MeterFeed.phraseWidth, height: 8)
			MeterLive(part: .phraseText)
				.frame(width: MeterFeed.phraseTextWidth, height: MeterFeed.textHeight)
		}
	}
}

/// The meter's moving parts, read from the analysis (and Ableton Link)
/// thirty times a second while a meter shows; the parts' views redraw when
/// what they show changes.
@MainActor
private final class MeterFeed {
	static let shared = MeterFeed()

	static let barWidth: CGFloat = 100	// (220 until the meter moved beside the settings, 130 until 2026-12-16)
	static let phraseWidth: CGFloat = 8 * 14 + 7 * 3
	static let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
	static let textHeight: CGFloat = ceil(font.ascender - font.descender + font.leading)
	/// the phrase's readout's widest text (70 points until 2026-12-16)
	static let phraseTextWidth: CGFloat = ceil(("bar 8 of 8" as NSString).size(withAttributes: [.font: font]).width) + 2
	/// the Beat readout's widest text (230 points until 2026-12-16; with
	/// Beat Offset's milliseconds from 2026-12-18)
	static let beatWidth: CGFloat = ceil(("Manual · 188.8 BPM · bar 32 · beat 4 · −300 ms · live −999 ms" as NSString).size(withAttributes: [.font: font]).width) + 2
	/// the Beat line at its least: the beat whole, the offsets cut short
	static let beatLeast: CGFloat = ceil(("Manual · 188.8 BPM · bar 32 · beat 4" as NSString).size(withAttributes: [.font: font]).width) + 2
	static let detailWidth: CGFloat = ceil(("-150 dB" as NSString).size(withAttributes: [.font: font]).width) + 2

	struct Shown: Equatable {
		var bars = [Float](repeating: 0, count: 6)
		var levelDb = ""
		var lit = [false, false, false, false]	// hit, kick, hats, beat
		var rates = ["", "", ""]
		var beatText = ""
		var phraseBox = -1		// the bar lit, 0 to 7; -1: no count
		var phraseOne = false	// on the phrase's one: orange
		var phraseText = ""
	}
	private(set) var shown = Shown()

	private let views = NSHashTable<MeterLive.View>.weakObjects()
	private var timer: Timer?
	private var lastCounts: [UInt32]?
	private var lastLinkBeat: Int?
	private var flashUntil = [Date](repeating: .distantPast, count: 4)
	private var history: [(time: Date, counts: [UInt32])] = []	// the last few seconds, for rates
	private var lastQuarter = 0

	func add(_ v: MeterLive.View) {
		views.add(v)
		guard timer == nil else { return }
		let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
			MainActor.assumeIsolated { MeterFeed.shared.tick() }
		}
		RunLoop.main.add(t, forMode: .common)	// also while a slider is dragged
		timer = t
		tick()
	}

	func remove(_ v: MeterLive.View) {
		views.remove(v)
		if views.allObjects.isEmpty {
			timer?.invalidate()
			timer = nil
		}
	}

	private func tick() {
		guard views.allObjects.contains(where: { $0.isShowing }) else { return }	// behind full screen, say
		let r = WHAudioInput.shared.reading()
		let now = Date()
		let link = Self.linkBeat()
		// the tracker's beat as the picture has it (Beat Offset, 2026-12-18)
		let heard = link == nil ? ShownBeat.now().flatMap { $0.source == .heard ? $0.beat : nil } : nil
		// a light flashes on each new hit, and on the beat (shifted)
		let counts = [r.hits, r.kicks, r.hats, heard.map { UInt32(truncatingIfNeeded: $0) } ?? r.beats]
		if let last = lastCounts {
			for i in 0..<4 where counts[i] != last[i] {
				flashUntil[i] = now.addingTimeInterval(0.12)
			}
		}
		lastCounts = counts
		if let b = link?.beat, b != lastLinkBeat {
			flashUntil[3] = now.addingTimeInterval(0.12)
		}
		lastLinkBeat = link?.beat
		let quarter = Int(now.timeIntervalSinceReferenceDate * 4)	// four times a second
		if quarter != lastQuarter {
			lastQuarter = quarter
			history.append((now, counts))
			history.removeAll { now.timeIntervalSince($0.time) > 4.1 }
		}

		var s = Shown()
		s.bars = [r.level, r.bass, r.lowMid, r.highMid, r.treble, r.brightness]
		s.levelDb = r.levelDb > -150 ? String(format: "%.0f dB", r.levelDb) : ""
		s.lit = flashUntil.map { now < $0 }
		s.rates = (0..<3).map { i in rate(i).map { String(format: "%.1f/s", $0) } ?? "" }
		let place = heard.map { b in String(format: " · bar %d · beat %d", (b / 4) % 32 + 1, b % 4 + 1) } ?? ""
		let heardText: String = r.beatLocked.boolValue ? String(format: "%.1f BPM", r.tempo) + place + ShownBeat.offsetText
			: (r.level > 0 ? "finding the beat…" : "")
		s.beatText = link?.text ?? heardText
		var bar = -1, beat = -1	// 0 to 31, 0 to 3; -1: no count
		if let link {
			if let b = link.beat {
				bar = (b >> 2) & 31	// (rounds down below 0 too)
				beat = (b % 4 + 4) % 4
			}
		} else if let b = heard {
			bar = (b / 4) % 32
			beat = b % 4
		}
		s.phraseBox = bar >= 0 ? bar % 8 : -1
		s.phraseOne = s.phraseBox == 0 && beat == 0
		s.phraseText = s.phraseBox >= 0 ? "bar \(s.phraseBox + 1) of 8" : ""
		guard s != shown else { return }
		let old = shown
		shown = s
		for v in views.allObjects where v.window != nil && v.part.changed(old, s) {
			v.needsDisplay = true
		}
	}

	/// hits a second of one kind over the last 4 seconds (nil until there's enough)
	private func rate(_ i: Int) -> Double? {
		guard let first = history.first, let last = history.last else { return nil }
		let dt = last.time.timeIntervalSince(first.time)
		guard dt > 1 else { return nil }
		return Double(last.counts[i] &- first.counts[i]) / dt
	}

	/// Ableton Link's beat now, while it drives the beat, or Tap Tempo's
	/// clock's, while it does (nil otherwise; a nil beat while Link is stopped)
	private static func linkBeat() -> (beat: Int?, text: String)? {
		let link = WHLink.shared
		// moved by Beat Offset (2026-12-18), as the picture's beat, and saying so
		if !link.drivesBeat, WHBeatClock.shared.drivesBeat {	// Tap Tempo's clock, with no beat heard (2026-12-17)
			let clock = WHBeatClock.shared
			let beat = Int(clock.shifted(clock.beatPosition(), tempo: clock.tempo).rounded(.down))
			let inBar = beat & 3, bar = (beat >> 2) & 31	// (rounds down below 0 too)
			return (beat, String(format: "%@%.1f BPM · bar %d · beat %d", clock.source != .manual ? "" : "Manual · ", clock.tempo, bar + 1, inBar + 1) + ShownBeat.offsetText)
		}
		guard link.drivesBeat else { return nil }
		var pos = 0.0
		guard link.beatPosition(&pos) else { return (nil, "Ableton Link · stopped") }
		let beat = Int(WHBeatClock.shared.shifted(pos, tempo: link.tempo).rounded(.down))
		let inBar = beat & 3, bar = (beat >> 2) & 31	// (pos may be below 0)
		return (beat, String(format: "Link · %.1f BPM · bar %d · beat %d", link.tempo, bar + 1, inBar + 1) + ShownBeat.offsetText)
	}
}

/// One of the meter's moving parts (MeterFeed), drawn in AppKit
private struct MeterLive: NSViewRepresentable {
	enum Part: Equatable {
		case none, bar(Int), levelDb, light(Int), rate(Int), beatText, phrase, phraseText

		/// whether it shows something else from `a` to `b`
		func changed(_ a: MeterFeed.Shown, _ b: MeterFeed.Shown) -> Bool {
			switch self {
			case .none: false
			case .bar(let i): a.bars[i] != b.bars[i]
			case .levelDb: a.levelDb != b.levelDb
			case .light(let i): a.lit[i] != b.lit[i]
			case .rate(let i): a.rates[i] != b.rates[i]
			case .beatText: a.beatText != b.beatText
			case .phrase: a.phraseBox != b.phraseBox || a.phraseOne != b.phraseOne
			case .phraseText: a.phraseText != b.phraseText
			}
		}
	}
	let part: Part

	final class View: NSView {
		var part: Part = .none {
			didSet { if part != oldValue { needsDisplay = true } }
		}

		override var isFlipped: Bool { true }
		override func hitTest(_ point: NSPoint) -> NSView? { nil }	// the meter's tips are its labels'

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if window != nil { MeterFeed.shared.add(self) } else { MeterFeed.shared.remove(self) }
		}

		override func viewDidChangeEffectiveAppearance() {
			super.viewDidChangeEffectiveAppearance()
			needsDisplay = true
		}

		/// as SwiftUI's Color.secondary.opacity(f)
		private func secondary(_ f: CGFloat) -> NSColor {
			let c = NSColor.secondaryLabelColor.usingColorSpace(.sRGB) ?? .gray
			return c.withAlphaComponent(c.alphaComponent * f)
		}

		private func text(_ s: String) {
			guard !s.isEmpty else { return }
			let style = NSMutableParagraphStyle()
			style.lineBreakMode = .byTruncatingTail
			let attrs: [NSAttributedString.Key: Any] = [.font: MeterFeed.font,
				.foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]
			(s as NSString).draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
		}

		override func draw(_ dirtyRect: NSRect) {
			let s = MeterFeed.shared.shown
			switch part {
			case .none:
				break
			case .bar(let i):
				secondary(0.2).setFill()
				NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()
				let w = CGFloat(min(max(s.bars[i], 0), 1)) * bounds.width
				if w > 0 {
					Theme.accent.setFill()
					NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: bounds.height), xRadius: 2, yRadius: 2).fill()
				}
			case .levelDb:
				text(s.levelDb)
			case .light(let i):
				(s.lit[i] ? (i == 3 ? Theme.warning : Theme.accent) : secondary(0.25)).setFill()
				NSBezierPath(ovalIn: bounds).fill()
			case .rate(let i):
				text(s.rates[i])
			case .beatText:
				text(s.beatText)
			case .phrase:
				for i in 0..<8 {
					let color = i == s.phraseBox ? (s.phraseOne ? Theme.warning : Theme.accent)
						: secondary(i == 0 ? 0.45 : 0.2)	// its first bar a little brighter
					color.setFill()
					NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * 17, y: 0, width: 14, height: bounds.height),
						xRadius: 2, yRadius: 2).fill()
				}
			case .phraseText:
				text(s.phraseText)
			}
		}
	}

	func makeNSView(context: Context) -> View {
		let v = View()
		v.part = part
		return v
	}

	func updateNSView(_ v: View, context: Context) {
		v.part = part
	}
}

