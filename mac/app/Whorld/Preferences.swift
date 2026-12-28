// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Options from OptionsDef.h, stored in UserDefaults under the Windows
/// names (group_name). MIDI options arrive in Phase 5; the recent-files
/// count is managed by macOS.
enum Preferences {
	static let defaults = UserDefaults.standard

	static func register() {
		rebaseSwipeSense()
		defaults.register(defaults: [
			"Input_fWheelSense": defaultWheelSense,
			"Input_fSwipeSense": 1.0,
			"Export_sImageFolder": "",
			"Export_nImageWidth": 1920,
			"Export_nImageHeight": 1080,
			"Export_bUseViewSize": true,
			"Export_bFullResolution": true,	// ExportOptions.fullKey
			"Export_nScaleToFit": 0,
			"Export_bPromptUser": true,
			"Record_iWhenDone": 1,	// Record Movie (Phase 10.2): when a recording ends, ask to export it
			"Record_bKeepMovie": true,
			"Snapshot_bLetterbox": true,
			"Snapshot_iLegacySize": 1,
			"Midi_sInputDevice": "",
			"Render_bMetal": true,
			"General_bReopenLast": true,
			"General_bCheckUpdates": true,
			"General_sAuthorName": "",
			"Playlist_bSaveLayout": true,
			"Playlist_bApplyLayout": true,
			"General_bControlTips": true,
			KeyBadge.defaultsKey: false,
			"Render_nMaxFrameRate": 0,
			"Render_fScale": 1.0,
			"Render_bSmoothUpscale": true,
			"Render_fCurveQuality": 1.0,
			"Render_bAutoQuality": true,	// on at first (the user's request, 2026-12-08)
			"Render_bTrimRings": true,	// automatic quality trims rings (2026-12-08)
			"Render_nTrimOrder": 2,	// after lowering resolution to 50%
			"Render_nMinFrameRate": 30,	// never below 30 fps
			"Rings_bFadeEased": true,
			"Rings_bOldestFirst": false,	// as on Windows
			"Rings_bHueFromPatch": false,
			geometryKey: "",	// Geometry mode takes its default items
			"OSC_bEnabled": true,
			"OSC_nReceivePort": 8000,
			"OSC_nSendPort": 8001,
			"OSC_sHost": "",
			"Syphon_bEnabled": false,
			"Syphon_bFixedSize": false,
			"Syphon_nWidth": 1920,
			"Syphon_nHeight": 1080,
		])
	}

	/// Live view renderer: Metal (true) or Core Graphics (new in the Mac port)
	static var preferMetal: Bool {
		register()
		return defaults.bool(forKey: "Render_bMetal")
	}

	/// MIDI input device, by name (the Windows option stores an index)
	static var midiInputName: String? {
		register()
		let s = defaults.string(forKey: "Midi_sInputDevice") ?? ""
		return s.isEmpty ? nil : s
	}

	static var wheelSense: Double {
		register()
		return defaults.double(forKey: "Input_fWheelSense")
	}
	static let defaultWheelSense = 6.25
	/// Settings > Input > Function keys (on at first): F2 to F9 and F11 act
	/// as on Windows (SecondKeys)
	static let functionKeysKey = "Input_bFunctionKeys"
	static var functionKeys: Bool { defaults.object(forKey: functionKeysKey) as? Bool ?? true }
	/// Settings > Input > Action keys (on at first; the user's choice,
	/// 2026-12-09): the Key Map's action keys over the picture (KeyAction)
	static let actionKeysKey = "Input_bActionKeys"
	static var actionKeys: Bool { defaults.object(forKey: actionKeysKey) as? Bool ?? true }

	/// Settings > Input > Single keys (the user's request, 2026-12-28; off
	/// at first): the Key Map's keys, Space and ~ over the panels too (KeysAnywhere)
	static let keysAnywhereKey = "Input_bKeysAnywhere"
	static var keysAnywhere: Bool { defaults.bool(forKey: keysAnywhereKey) }

	/// a mouse wheel over a slider or number box, as Wheel sensitivity says
	/// (1 at its default), with the modifiers as everywhere (ModifierLadder)
	static var panelWheelScale: Double { wheelSense / defaultWheelSense }

	/// Trackpad sensitivity (Mac addition, the user's request, 2026-11-19):
	/// how far every two-finger swipe moves a value, over the picture, on a
	/// slider or in a number box, as a multiple of the usual (1)
	static var swipeSense: Double {
		register()
		let v = defaults.double(forKey: "Input_fSwipeSense")
		return (v > 0 ? v : 1) * swipeBase
	}
	/// what ×1 is, of a swipe's first rate (finger travel 1:1 on a slider,
	/// a number box's step every 2 points): an eighth, for finer adjustments
	/// (the user's requests: half, 2026-11-19; a quarter of that, 2026-11-24,
	/// where the setting's ×0.25 had been ×1); the setting scales from here
	static let swipeBase = 0.125

	/// a swipe on a slider or in a number box: half the picture's, at every
	/// setting of Trackpad sensitivity (the user's request, 2026-12-08: too
	/// sensitive there); the picture's zoom and held keys are unchanged
	static var panelSwipeSense: Double { swipeSense * 0.5 }

	/// Trackpad sensitivity moved down two octaves on 2026-11-24 (swipeBase
	/// 0.5 to 0.125): a value set before is multiplied by 4 once, up to the
	/// new top, so swipes feel as they did
	private static var rebased = false
	private static func rebaseSwipeSense() {
		guard !rebased else { return }
		rebased = true
		let key = "Input_fSwipeSense", done = "Input_bSwipeSenseRebased"
		guard !defaults.bool(forKey: done) else { return }
		let set = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0)?[key] as? Double }
		if let v = set, v > 0 { defaults.set(min(v * 4, 4), forKey: key) }
		defaults.set(true, forKey: done)
	}

	/// Live view frame rate limit, or 0 for the display's refresh rate (new in the Mac port)
	static var maxFrameRate: Int {
		register()
		return defaults.integer(forKey: "Render_nMaxFrameRate")
	}

	/// Check GitHub for a newer release once a day (Updates.swift; new in the Mac port)
	static var checkForUpdates: Bool {
		register()
		return defaults.bool(forKey: "General_bCheckUpdates")
	}

	/// OSC remote control (new in the Mac port): on, the port Whorld listens
	/// on, the port it sends to, and a host it always sends to ("" for none;
	/// it also answers every device that has sent it something lately)
	static var osc: (enabled: Bool, receivePort: Int, sendPort: Int, host: String) {
		register()
		return (defaults.bool(forKey: "OSC_bEnabled"), defaults.integer(forKey: "OSC_nReceivePort"),
			defaults.integer(forKey: "OSC_nSendPort"),
			(defaults.string(forKey: "OSC_sHost") ?? "").trimmingCharacters(in: .whitespaces))
	}

	/// Syphon output (new in the Mac port): on, and a fixed size in pixels
	/// (nil: the output's own size)
	/// the fixed size last chosen, used or not
	static var syphonStoredSize: (width: Int, height: Int) {
		register()
		return (defaults.integer(forKey: "Syphon_nWidth"), defaults.integer(forKey: "Syphon_nHeight"))
	}

	static var syphon: (enabled: Bool, fixedSize: (width: Int, height: Int)?) {
		register()
		let fixed = defaults.bool(forKey: "Syphon_bFixedSize")
		return (defaults.bool(forKey: "Syphon_bEnabled"),
			fixed ? (defaults.integer(forKey: "Syphon_nWidth"), defaults.integer(forKey: "Syphon_nHeight")) : nil)
	}

	/// Ring fade curve (new in the Mac port): eased (an S-curve) or linear.
	/// How far rings fade is the patch's Fade (Master pane).
	static var ringFadeEased: Bool {
		register()
		return defaults.bool(forKey: "Rings_bFadeEased")
	}

	/// Remove rings (new in the Mac port, 2026-12-22): strictly oldest first,
	/// or as each leaves the canvas, as on Windows.
	static var oldestFirst: Bool {
		register()
		return defaults.bool(forKey: "Rings_bOldestFirst")
	}

	/// Settings > Picture > Patch colors on load (Mac addition): true, a
	/// loaded patch starts from its own Hue; false, the hue carries on from
	/// the previous patch (as Windows V2)
	static var hueFromPatch: Bool {
		register()
		return defaults.bool(forKey: "Rings_bHueFromPatch")
	}

	/// Settings > Picture > Geometry mode (the user's request, 2026-12-09):
	/// the items whose choice differs from the default, as space-separated
	/// tags (WHEngine setGeometryChangedTags:), so items added later get
	/// their default
	static let geometryKey = "Geometry_sChanged"
	/// how long Blackout's fade takes, seconds; 0: at once (the user's
	/// request, 2026-12-28; a second before)
	static let blackoutFadeKey = "Image_fBlackoutFade"
	static let blackoutFades: [Double] = [0, 0.25, 0.5, 1, 2, 4, 8]
	static var blackoutFade: Double { min(max(defaults.object(forKey: blackoutFadeKey) as? Double ?? 1, 0), 60) }
	static func setBlackoutFade(_ v: Double) {
		defaults.set(v, forKey: blackoutFadeKey)
		WHEngine.blackoutFadeSeconds = blackoutFade
	}
	static func blackoutFadeText(_ v: Double) -> String {
		switch v {
		case 0: "At once"
		case 0.25: "Over ¼ second"
		case 0.5: "Over ½ second"
		case 1: "Over 1 second"
		default: "Over \(v.formatted()) seconds"
		}
	}
	static var geometryChangedTags: [String] {
		register()
		return (defaults.string(forKey: geometryKey) ?? "").split(separator: " ").map(String.init)
	}

	/// Reopen the last playlist and patch at launch (Session; new in the Mac port)
	static var reopenLast: Bool {
		register()
		return defaults.bool(forKey: "General_bReopenLast")
	}

	/// Save Playlist As > Include the panel layout (remembered; Mac addition)
	static var playlistSavesLayout: Bool {
		register()
		return defaults.bool(forKey: "Playlist_bSaveLayout")
	}

	/// Settings > General > Apply playlist layouts (Mac addition): opening a
	/// playlist that has a layout arranges the panels as it says
	static var applyPlaylistLayouts: Bool {
		register()
		return defaults.bool(forKey: "Playlist_bApplyLayout")
	}

	/// Settings > General > Your name (Mac addition): suggested as the Author
	/// of patches that have none, when saving or naming the author
	static var authorName: String {
		register()
		return (defaults.string(forKey: "General_sAuthorName") ?? "").trimmingCharacters(in: .whitespaces)
	}

	static var snapshotLetterbox: Bool {
		register()
		return defaults.bool(forKey: "Snapshot_bLetterbox")
	}
}

/// The Whorld folder in Documents, with Patches and Playlists folders in it,
/// made at the first launch (the user's request, 2026-11-22: patches and
/// playlists kept apart). The patch dialogs start in Patches and the playlist
/// dialogs in Playlists, and after that each where its kind was last opened
/// or saved, instead of macOS's one last folder for every dialog. A Mac
/// addition; files already elsewhere stay where they are.
@MainActor
enum WhorldFolders {
	enum Kind: String {
		case patches = "Patches", playlists = "Playlists"
		/// Take Snapshot's and Load Snapshot's (the user's request, 2026-11-22)
		case snapshots = "Snapshots"
		/// Record Movie's and Play Movie's (the user's request, 2026-11-22)
		case movies = "Movies"
		/// images, videos and image sequences, unless Settings > Export names
		/// a folder (the user's request, 2026-11-22; Pictures before, as Windows)
		case exports = "Exports"
		/// Export Layout's and Import Layout's (the user's request, 2026-11-22)
		case layouts = "Layouts"
		static let all: [Kind] = [.patches, .playlists, .snapshots, .movies, .exports, .layouts]
		/// the folder last used for this kind (`Folder_sPatches`, `Folder_sPlaylists`, `Folder_sSnapshots`, `Folder_sMovies`, `Folder_sLayouts`)
		var lastKey: String { "Folder_s" + rawValue }
	}

	/// the folders made, so a deleted one isn't made again (each kind once:
	/// Snapshots, Movies, Exports and Layouts came later); `General_bMadeFolders` stands for the first two
	private static let madeKey = "General_sMadeFolders"
	private static let madeKeyV1 = "General_bMadeFolders"

	/// where the Whorld folder is, if not Documents (Settings > General >
	/// Whorld folder; the user's request, 2026-11-23)
	static let rootKey = "General_sWhorldFolder"

	/// ~/Documents/Whorld, or the folder chosen in Settings (`rootKey`)
	static var root: URL {
		if let p = Preferences.defaults.string(forKey: rootKey), !p.isEmpty {
			return URL(fileURLWithPath: (p as NSString).expandingTildeInPath, isDirectory: true)
		}
		return defaultRoot
	}

	static var defaultRoot: URL {
		let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
			?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
		return docs.appendingPathComponent("Whorld", isDirectory: true)
	}

	static func folder(_ kind: Kind) -> URL { root.appendingPathComponent(kind.rawValue, isDirectory: true) }

	/// Settings > General > Whorld folder: another folder, or nil for
	/// Documents › Whorld. Its Patches, Playlists and the rest are made in it
	/// where missing; files already saved stay where they are. A dialog whose
	/// last folder was in the old Whorld folder starts in the new one, and the
	/// Patches panel follows unless it lists a folder of its own.
	static func setRoot(_ url: URL?) {
		let old = root.standardizedFileURL.path
		if let url, url.standardizedFileURL.path != defaultRoot.standardizedFileURL.path {
			Preferences.defaults.set(url.path, forKey: rootKey)
		} else {
			Preferences.defaults.removeObject(forKey: rootKey)
		}
		for kind in Kind.all {
			if let last = Preferences.defaults.string(forKey: kind.lastKey),
				(URL(fileURLWithPath: last).standardizedFileURL.path + "/").hasPrefix(old + "/") {
				Preferences.defaults.removeObject(forKey: kind.lastKey)
			}
			do {
				try FileManager.default.createDirectory(at: folder(kind), withIntermediateDirectories: true)
			} catch {
				NSLog("Whorld: can't make the \(kind.rawValue) folder in \(root.path): \(error.localizedDescription)")
			}
		}
		PatchBrowserStore.shared.whorldFolderMoved()
		MovieBrowserStore.shared.whorldFolderMoved()
		AppModel.shared.forgetPatchPaths()	// entries are looked for in its Patches folder
		AppModel.shared.changes.playlist.bump()
	}

	/// the kind's folder, made again (after it was deleted): nil if it can't be
	static func remake(_ kind: Kind) -> URL? {
		let f = folder(kind)
		do {
			try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
		} catch {
			NSLog("Whorld: can't make the \(kind.rawValue) folder: \(error.localizedDescription)")
			return nil
		}
		MovieBrowserStore.shared.reload()
		return f
	}

	/// the kind's folder, if it's there (deleted: nil)
	static func existing(_ kind: Kind) -> URL? {
		var isDir: ObjCBool = false
		let f = folder(kind)
		return FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir) && isDir.boolValue ? f : nil
	}

	/// At launch: makes each kind's folder, the first time only (an existing
	/// Whorld folder is kept as it is, with the folders added; one added in a
	/// later version is made when it first runs). If that fails, the next
	/// launch tries again.
	static func makeOnce() {
		let d = Preferences.defaults
		var made = Set(d.stringArray(forKey: madeKey) ?? [])
		if d.bool(forKey: madeKeyV1) { made.formUnion([Kind.patches.rawValue, Kind.playlists.rawValue]) }
		let before = made
		isFirstLaunch = before.isEmpty
		for kind in Kind.all where !made.contains(kind.rawValue) {
			do {
				try FileManager.default.createDirectory(at: folder(kind), withIntermediateDirectories: true)
				made.insert(kind.rawValue)
			} catch {
				NSLog("Whorld: can't make the \(kind.rawValue) folder in Documents/Whorld: \(error.localizedDescription)")
			}
		}
		if made != before { d.set(made.sorted(), forKey: madeKey) }
	}

	/// where a dialog for this kind starts: where it was last used, else its
	/// Whorld folder; nil (macOS's choice) if neither is there
	static func start(_ kind: Kind) -> URL? {
		var isDir: ObjCBool = false
		if let p = Preferences.defaults.string(forKey: kind.lastKey),
			FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
			return URL(fileURLWithPath: p, isDirectory: true)
		}
		let f = folder(kind)
		return FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir) && isDir.boolValue ? f : nil
	}

	/// Whorld had never made its folders before this launch: a new install
	/// (set by makeOnce)
	private(set) static var isFirstLaunch = false

	/// the sample playlist the build makes from the sample patches
	/// (generate_project.py), opened at the first launch
	static let samplePlaylistName = "Whorld Samples.whl"

	/// the sample files already copied, as "Patches/name.whp"
	private static let samplesKey = "General_sInstalledSamples"

	/// At launch, after makeOnce: copies the sample patches and playlists
	/// that come with the app (Contents/Resources/Samples, from
	/// mac/app/Samples) into Patches and Playlists (the user's request,
	/// 2026-11-22). Each file once: never over a file of the same name, never
	/// again once it's been deleted, and not into a folder that's gone; a
	/// later version's new samples are copied when it first runs.
	static func installSamples() {
		guard let src = Bundle.main.resourceURL?.appendingPathComponent("Samples", isDirectory: true) else { return }
		let fm = FileManager.default
		var installed = Set(Preferences.defaults.stringArray(forKey: samplesKey) ?? [])
		let before = installed.count
		for kind in [Kind.patches, .playlists] {
			let from = src.appendingPathComponent(kind.rawValue, isDirectory: true)
			let to = folder(kind)
			guard let names = try? fm.contentsOfDirectory(atPath: from.path),
				fm.fileExists(atPath: to.path) else { continue }
			for name in names.sorted() where !name.hasPrefix(".") {
				let id = kind.rawValue + "/" + name
				guard !installed.contains(id) else { continue }
				let dest = to.appendingPathComponent(name)
				if !fm.fileExists(atPath: dest.path) {
					do {
						try fm.copyItem(at: from.appendingPathComponent(name), to: dest)
					} catch {
						NSLog("Whorld: can't copy the sample \(id): \(error.localizedDescription)")
						continue	// tried again next launch
					}
				}
				installed.insert(id)
			}
		}
		if installed.count != before {
			Preferences.defaults.set(installed.sorted(), forKey: samplesKey)
		}
	}

	/// a file of this kind, chosen in a dialog: its folder is where the next starts
	static func used(_ kind: Kind, _ url: URL) {
		Preferences.defaults.set(url.deletingLastPathComponent().path, forKey: kind.lastKey)
	}
}

struct PreferencesView: View {
	@EnvironmentObject private var model: AppModel
	@AppStorage("Input_fWheelSense") private var wheelSense = 6.25
	@AppStorage("Input_fSwipeSense") private var swipeSense = 1.0
	@AppStorage(ModifierLadder.finestKey) private var ladderFinest = ModifierLadder.defaults.finest
	@AppStorage(ModifierLadder.fineKey) private var ladderFine = ModifierLadder.defaults.fine
	@AppStorage(ModifierLadder.coarseKey) private var ladderCoarse = ModifierLadder.defaults.coarse
	@AppStorage(ModifierLadder.normalKey) private var ladderNormal = ModifierLadder.defaults.normal
	@AppStorage(Preferences.functionKeysKey) private var functionKeys = true
	@AppStorage(Preferences.actionKeysKey) private var actionKeys = true
	@AppStorage(Preferences.keysAnywhereKey) private var keysAnywhere = false
	@AppStorage("Export_sImageFolder") private var imageFolder = ""
	@AppStorage(WhorldFolders.rootKey) private var whorldFolder = ""	// redraws when it changes
	@AppStorage("Export_nImageWidth") private var imageWidth = 1920
	@AppStorage("Export_nImageHeight") private var imageHeight = 1080
	@AppStorage("Export_bUseViewSize") private var useViewSize = true
	@AppStorage(ExportOptions.fullKey) private var fullResolution = true
	@AppStorage("Export_nScaleToFit") private var scaleToFit = 0
	@AppStorage("Export_bPromptUser") private var promptUser = true
	@AppStorage("Record_iWhenDone") private var recordWhenDone = 1
	@AppStorage("Snapshot_bLetterbox") private var letterbox = true
	@AppStorage("Snapshot_iLegacySize") private var legacySize = 1

	@AppStorage("Midi_sInputDevice") private var midiInput = ""
	@AppStorage("Render_bMetal") private var useMetal = true
	@AppStorage("General_bReopenLast") private var reopenLast = true
	@AppStorage("General_bCheckUpdates") private var checkUpdates = true
	@AppStorage("General_sAuthorName") private var authorName = ""
	@AppStorage("Playlist_bApplyLayout") private var applyPlaylistLayouts = true
	@AppStorage(ModMarkers.oscDefaultsKey) private var oscMarkers = true
	@AppStorage("Render_nMaxFrameRate") private var maxFrameRate = 0
	@AppStorage("Rings_bFadeEased") private var ringFadeEased = true
	@AppStorage("Rings_bOldestFirst") private var oldestFirst = false
	@AppStorage("Rings_bHueFromPatch") private var hueFromPatch = false
	@AppStorage("OSC_bEnabled") private var oscEnabled = true
	@AppStorage("OSC_nReceivePort") private var oscReceivePort = 8000
	@AppStorage("OSC_nSendPort") private var oscSendPort = 8001
	@AppStorage("OSC_sHost") private var oscHost = ""

	@AppStorage(AudioSettings.linkKey) private var linkEnabled = false
	@AppStorage(AudioSettings.linkSyncKey) private var linkSync = false
	@AppStorage(AudioSettings.resetOnKey) private var resetOnModOn = false
	@AppStorage(AudioSettings.followOnKey) private var followOnModOn = false
	@AppStorage(TapTempoFeed.stepKey) private var tempoStep = 1.0
	@AppStorage(TapTempoFeed.bendKey) private var tempoBend = 4.0
	@AppStorage(Bend.arrowKey) private var bendArrow = Bend.arrowDefault
	@AppStorage(Bend.outKey) private var bendOut = Bend.outDefault
	@AppStorage(Bend.glideKey) private var bendGlide = Bend.glideDefault
	@AppStorage(LaunchTiming.key) private var launchTiming = 0
	@AppStorage(Preferences.blackoutFadeKey) private var blackoutFade = 1.0

	@AppStorage("Settings_nTab") private var tab = 0	// the tab last shown

	var body: some View {
		// Tabs by task (the user's request, 2026-11-22, from the big-picture
		// review): what Whorld does at launch and in the panels, how the
		// picture looks, how fast it runs, how you play it, and what it
		// saves. Each section says what it's for underneath.
		TabView(selection: $tab) {
			Form { generalTab }
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("General", systemImage: "gearshape") }
				.tag(0)
			Form { AppearanceSettings() }	// the sqrl theme, shared with GLim (Theme.swift)
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
				.tag(5)	// second, as GLim's; a new number, so the saved tab numbers keep their tabs
			Form { pictureTab }
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("Picture", systemImage: "paintpalette") }
				.tag(1)
			Form { performanceTab }
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("Performance", systemImage: "gauge.medium") }
				.tag(2)
			Form { inputTab }
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("Input", systemImage: "hand.point.up.left") }
				.tag(3)
			Form { connectionsTab }
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("Connections", systemImage: "cable.connector") }
				.tag(6)	// a new number, as Appearance's
			Form { exportTab }
				.formStyle(.grouped)
				.themedForm()
				.tabItem { Label("Export", systemImage: "square.and.arrow.up") }
				.tag(4)
		}
		.frame(width: 540, height: 600)
		.background(NoInitialFocus(tab: tab))
		.onAppear { Preferences.register() }
	}

	@ViewBuilder private var generalTab: some View {
			Section {
				Toggle("Reopen the last playlist and patch at launch", isOn: $reopenLast)
				HStack {
					Toggle(isOn: $checkUpdates) {
						InfoLabel("Check for updates automatically", info: "Once a day, Whorld asks GitHub whether a newer version has been released; only Whorld's version number is sent. Updates are never installed by themselves, and never announced in full screen.")
					}
					Spacer()
					Button("Check Now") { UpdateChecker.shared.checkNow() }
				}
			} header: {
				Text("Starting up")
			}
			Section {
				LabeledContent {
					TextField("Your name", text: $authorName, prompt: Text("optional"))
						.labelsHidden()
						.multilineTextAlignment(.trailing)
						.frame(width: 180)
				} label: {
					InfoLabel("Your name", info: "Suggested as the Author in the Save As dialog for a patch that doesn't name one yet. A patch's existing author is never replaced unless you change it.")
				}
				Toggle(isOn: $applyPlaylistLayouts) {
					InfoLabel("Open playlists with their layout", info: "A playlist saved with its panel layout (Save Playlist As > Include the panel layout) arranges the panels and windows that way when it's opened. It changes the current layout (Window menu).")
				}
				LabeledContent {
					HStack {
						let _ = whorldFolder
						Text((WhorldFolders.root.path as NSString).abbreviatingWithTildeInPath)
							.lineLimit(1)
							.truncationMode(.middle)
							.foregroundStyle(.secondary)
							.hoverTip(WhorldFolders.root.path)
						Button("Choose…", action: chooseWhorldFolder)
						Button("Show in Finder") {
							NSWorkspace.shared.activateFileViewerSelecting([WhorldFolders.root])
						}
					}
				} label: {
					InfoLabel("Whorld folder", info: "Choosing another makes its Patches, Playlists, Snapshots, Movies, Exports and Layouts folders where they're missing. Files already saved stay where they are: move them in the Finder if you want them there.")
				}
				if !whorldFolder.isEmpty {
					LabeledContent("") {
						Button("Use Documents › Whorld") { WhorldFolders.setRoot(nil) }
					}
				}
			} header: {
				Text("Your files")
			} footer: {
				Text("The Whorld folder holds Patches, Playlists, Snapshots, Movies, Exports and Layouts, where Whorld saves each kind of file and its dialogs start. The Patches panel lists its Patches folder unless you choose another there.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {
				Toggle(isOn: $oscMarkers) {
					InfoLabel("Show oscillators on sliders", info: "A parameter whose oscillator is moving (Amplitude and Frequency not 0) shows its swing in teal along its Value slider's track, and a teal second knob where the oscillator has it now. With audio modulation on too, the band follows the modulated value and the knob shows both together. An oscillator faster than 2 cycles a second is too quick to follow: its second knob sits still on the slider's own.")
				}
			} header: {
				Text("Panels")
			}
	}

	@ViewBuilder private var pictureTab: some View {
			Section {
				Picker(selection: $hueFromPatch) {
					Text("Continue").tag(false)
					Text("Start from the patch").tag(true)
				} label: {
					InfoLabel("Patch colors", info: "When a patch is loaded. Continue: the hue carries on from the previous patch, as on Windows, so a patch's colors depend on what played before. Start from the patch: colors start from the patch's Hue (Master pane), so a patch looks the same each time it's opened.")
				}
				.onChange(of: hueFromPatch) { _, on in model.engine.setHueFromPatch(on) }
				Picker(selection: $ringFadeEased) {
					Text("Linear").tag(false)
					Text("Eased").tag(true)
				} label: {
					InfoLabel("Ring fade curve", info: "How old rings fade out when Master > Fade is above 0: Linear fades evenly; Eased starts and ends the fade gently.")
				}
				.onChange(of: ringFadeEased) { _, eased in model.engine.setRingFadeEased(eased) }
				Picker(selection: $oldestFirst) {
					Text("As they leave the canvas").tag(false)
					Text("Oldest first").tag(true)
				} label: {
					InfoLabel("Remove rings", info: "Which rings go when they leave the canvas. As they leave the canvas: each goes as soon as it's off, as on Windows. In patches whose rings drift different ways (Skew Radius), that can leave gaps, with older rings beyond them. Oldest first: a ring waits until every older one has left, then fades out, a few at a time. It fills those gaps, keeping more rings, mostly out of sight; if more than a quarter of the rings are waiting, the oldest fade out early. A patch's Rings limit holds either way. Exports follow this setting.")
				}
				.onChange(of: oldestFirst) { _, on in model.engine.setOldestFirst(on) }
			} header: {
				Text("Look")
			} footer: {
				Text("How patches look as they change and as rings fade and go.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {
				Picker(selection: $maxFrameRate) {
					Text("Display refresh rate").tag(0)
					Text("60 fps").tag(60)
				} label: {
					InfoLabel("Frame rate", info: "Rings move a step each frame, so at 120 Hz patches run twice as fast as on a 60 Hz display. 60 fps matches Windows on a typical monitor and uses about half the power.")
				}
				.onChange(of: maxFrameRate) { _, rate in model.engine.maxFrameRate = rate }
			} header: {
				Text("Speed")
			} footer: {
				Text("Patches move a step each frame, so the frame rate sets how fast they run.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {	// the Playlist menu's and panel's, here too (2026-12-22)
				Picker(selection: $launchTiming) {
					ForEach(LaunchTiming.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
				} label: {
					InfoLabel("Launch timing", info: "When Go plays the cued patch: now, or on the next beat, bar or 4 bars of the Tempo (at once without a beat).")
				}
				Toggle(isOn: $model.clearOnPatchChange) {
					InfoLabel("Clear on patch change", info: "Every patch starts on an empty screen, as if Clear were pressed as it plays, instead of the rings already there turning into the new patch.")
				}
				GeometryRow()
				Picker(selection: Binding(get: { blackoutFade }, set: { Preferences.setBlackoutFade($0) })) {
					ForEach(Preferences.blackoutFades, id: \.self) { Text(Preferences.blackoutFadeText($0)).tag($0) }
					if !Preferences.blackoutFades.contains(blackoutFade) {	// set some other way
						Text(Preferences.blackoutFadeText(blackoutFade)).tag(blackoutFade)
					}
				} label: {
					InfoLabel("Blackout", info: "How long the picture takes to go black, and to come back (Image > Blackout, ⌘B, or the eye in the Perform Bar, whose right-click has this too). MIDI and OSC fade it the same way.")
				}
			} header: {
				Text("Playing patches")
			} footer: {
				Text("Launch timing and Clear (⌘K) are also in the Playlist menu and the Playlist panel's Go menu, and Clear in the Perform Bar.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
	}

	@ViewBuilder private var performanceTab: some View {
			Section {
				Picker(selection: $useMetal) {
					Text("Metal (GPU)").tag(true)
					Text("Core Graphics (CPU)").tag(false)
				} label: {
					InfoLabel("Renderer", info: WHEngine.metalAvailable
						? "Draws the live view. Exports use Metal whatever this says, so they come out the same every time."
						: "Draws the live view. Metal needs a Mac with Apple silicon, so this Mac uses Core Graphics, for exports too.")
				}
				.onChange(of: useMetal) { _, on in model.engine.preferMetal = on }
			} header: {
				Text("Drawing")
			}
			Section {
				Picker(selection: $model.renderScale) {
					ForEach(AppModel.renderScales, id: \.value) { s in
						Text(s.name).tag(s.value)
					}
				} label: {
					InfoLabel("Render quality", info: "Lower quality for higher frame rates on heavy patches or a slower Mac: the picture is drawn with fewer pixels (75%, 50% or 33% of the display's) and scaled up to fill the window or screen. Ring sizes and line widths stay the same; edges get coarser. At 50%, the GPU's work is about a third to a half of full resolution's. Syphon gets the smaller frames too, unless its size is fixed; exports aren't affected.")
				}
				Picker(selection: $model.smoothUpscaling) {
					Text("Smooth").tag(true)
					Text("Sharp pixels").tag(false)
				} label: {
					InfoLabel("Upscaling", info: "How a picture drawn below 100% is scaled up. Smooth blends neighboring pixels; Sharp pixels keeps them square and crisp, which suits patches drawn without antialiasing and looks most even at 50%.")
				}
				.disabled(model.renderScale >= 1 && !model.autoQuality)	// automatic quality may scale too
				LabeledContent {
					HStack(spacing: 6) {
						Text("Low").font(.caption).foregroundStyle(.secondary)
						Slider(value: $model.curveQuality, in: 0...1)
							.frame(width: 140)
							.accessibilityValue(String(format: "%.0f%%", model.curveQuality * 100))
						Text("High").font(.caption).foregroundStyle(.secondary)
					}
				} label: {
					InfoLabel("Curve quality", info: "How smoothly curved rings are drawn. Curves are drawn as many short straight segments; lower quality uses fewer, which speeds up patches with large curved rings (bloom, typhoon, boomer) and helps where Render quality doesn't, since the work is in the rings, not the pixels. At the lowest setting curves may look slightly faceted, by up to a pixel. Straight-sided patches aren't affected. Exports always use High.")
				}
			} header: {
				Text("Quality")
			} footer: {
				Text("Trading detail for a smoother picture on heavy patches or a slower Mac. Automatic quality, below, lowers it only while frames are missed. Exports always draw at full quality.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {
				Toggle(isOn: $model.autoQuality) {	// here too (the user's choice, 2026-12-22)
					InfoLabel("Automatic quality", info: "When the picture can't keep up, Whorld lowers curve quality, then resolution, then turns antialiasing off, and trims rings if that's on below; it raises them again once there's room, never above the settings above.")
				}
				Toggle(isOn: $model.trimRings) {
					InfoLabel("Trim rings when a patch is too heavy", info: "When lowering curve and render quality and turning antialiasing off isn't enough, Automatic quality draws fewer rings: the outermost fade out over a second or so, and they fill back out as new rings are born once there's room again. The patch itself isn't changed: its Rings setting, MIDI and OSC keep their value, and exports draw every ring. No rings are trimmed while recording a movie, so movies have them all.")
				}
				.disabled(!model.autoQuality)
				Picker(selection: $model.trimOrder) {
					Text("Before lowering resolution").tag(0)
					Text("Between 75% and 50% resolution").tag(1)
					Text("After everything else").tag(2)
				} label: {
					InfoLabel("When to trim", info: "When ring trimming comes among Automatic quality's steps: curves, then 75% resolution, then 50%, then antialiasing off. Trimming placed before a resolution step goes down to half the rings, then that step is taken, and trimming goes on only after the last step. Steps are undone in the reverse order.")
				}
				.disabled(!model.autoQuality || !model.trimRings)
				Stepper(value: $model.minFrameRate, in: 10...60) {
					InfoLabel("Minimum frame rate: \(model.minFrameRate) fps", info: "Automatic quality aims for the display's full frame rate, lowering no more than it should take. If the picture falls below this rate, it acts at once: every quality step it should take, and as many fewer rings as it takes (with trimming on) to get back above it. Patches move a step each frame, so a lower frame rate also slows them down.")
				}
				.disabled(!model.autoQuality)
			} header: {
				Text("Automatic quality")
			} footer: {
				Text("Also View › Automatic Quality, and the gauge in the Perform Bar.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
	}

	/// Settings > Input > Modifier steps (the user's request, 2026-11-24):
	/// the modifier ladder's multiples, from fixed choices so finest < fine
	/// < normal < coarse always holds, and an arrow key's normal step
	@ViewBuilder private var modifierSteps: some View {
		Section {
			ladderPicker("⌘  Finest", $ladderFinest, ModifierLadder.finestChoices,
				info: "Command with an arrow key, a swipe or the mouse wheel: this much of the normal step.")
			ladderPicker("⌥  Fine", $ladderFine, ModifierLadder.fineChoices,
				info: "Option with an arrow key, a swipe or the mouse wheel: this much of the normal step.")
			ladderPicker("⇧  Coarse", $ladderCoarse, ModifierLadder.coarseChoices, prefix: "×",
				info: "Shift with an arrow key, a swipe or the mouse wheel: this many normal steps.")
			ladderPicker("Arrow key step", $ladderNormal, ModifierLadder.normalChoices,
				info: "How far a plain arrow key moves a slider or number box: a share of the slider's range (a number box without a slider, such as Amplitude, its own increment times as much). The modifiers scale it. Swipes and the wheel keep their speed: Trackpad sensitivity sets it.")
			LabeledContent("Line Width, one arrow press") {
				Text(ladderExample)
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
			HStack {
				Spacer()
				Button("Restore Defaults") {
					ladderFinest = ModifierLadder.defaults.finest
					ladderFine = ModifierLadder.defaults.fine
					ladderCoarse = ModifierLadder.defaults.coarse
					ladderNormal = ModifierLadder.defaults.normal
				}
				.disabled(ladderFinest == ModifierLadder.defaults.finest && ladderFine == ModifierLadder.defaults.fine
					&& ladderCoarse == ModifierLadder.defaults.coarse && ladderNormal == ModifierLadder.defaults.normal)
			}
		} header: {
			Text("Modifier steps")
		} footer: {
			Text("The same on every slider and number box, and for swipes with a Key Map key held over the picture. ⇧⌘ with an arrow goes to either end.").font(.caption).foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
	}

	private func ladderPicker(_ title: String, _ value: Binding<Double>, _ choices: [(Double, String)],
		prefix: String = "", info: String) -> some View {
		Picker(selection: value) {
			ForEach(choices, id: \.0) { c in
				Text(prefix + c.1).tag(c.0)
			}
			// a value set some other way: shown, so the menu isn't blank
			if !choices.contains(where: { $0.0 == value.wrappedValue }) {
				Text(prefix + String(format: "%g", value.wrappedValue)).tag(value.wrappedValue)
			}
		} label: {
			InfoLabel(title, info: info)
		}
	}

	private func glidePicker(_ title: String, _ value: Binding<Double>, info: String) -> some View {
		Picker(selection: value) {
			ForEach(Bend.glideChoices, id: \.0) { Text($0.1).tag($0.0) }
			// a value set some other way: shown, so the menu isn't blank
			if !Bend.glideChoices.contains(where: { $0.0 == value.wrappedValue }) {
				Text("\(value.wrappedValue.formatted()) beats").tag(value.wrappedValue)
			}
		} label: {
			InfoLabel(title, info: info)
		}
	}

	/// What each modifier does to Line Width with an arrow key: its Value
	/// slider's positions in value units
	private var ladderExample: String {
		let i = 2	// PARAM_LineWidth (WhorldDef.h)
		let ci = WHControls.paramControl(i, column: 0)
		let perPosition = WHControls.paramValue(i, position: 1) - WHControls.paramValue(i, position: 0)
		let normal = Double(ci.rangeMax - ci.rangeMin) / 100 * ladderNormal * perPosition
		func f(_ x: Double) -> String { String(format: x < 0.1 ? "%.3g" : "%.2f", x) }
		return "⌘ \(f(normal * ladderFinest))  ·  ⌥ \(f(normal * ladderFine))  ·  \(f(normal))  ·  ⇧ \(f(normal * ladderCoarse))"
	}

	private var wheelTimes: Double { wheelSense / Preferences.defaultWheelSense }

	@ViewBuilder private var inputTab: some View {
			Section {
				LabeledContent {
					HStack {
						// halves and doubles evenly: the slider is the power of two
						Slider(value: Binding(get: { log2(swipeSense) }, set: { swipeSense = pow(2, ($0 * 4).rounded() / 4) }),
							in: -2...2)
							.accessibilityValue(String(format: "times %.2f", swipeSense))	// what's shown, not the slider's log scale
						Text(String(format: "×%.2f", swipeSense))
							.monospacedDigit()
							.frame(width: 44, alignment: .trailing)
					}
				} label: {
					InfoLabel("Trackpad sensitivity", info: "How far a two-finger swipe moves a value: over the picture (zoom, or a held key's control), on a slider, and in a number box. ×1 is the usual; ×2 goes twice as far for the same swipe, ×0.5 half as far. The modifiers (Modifier steps) scale it further on sliders, number boxes and a held key's control.")
				}
				LabeledContent {
					HStack {
						// as the trackpad's, a multiple of the usual (2026-12-22;
						// 0.1 to 10 before, 6.25 the usual, as it's still stored)
						Slider(value: Binding(get: { log2(max(wheelTimes, 0.01)) }, set: { wheelSense = pow(2, ($0 * 4).rounded() / 4) * Preferences.defaultWheelSense }),
							in: -4...2)	// ×0.06 to ×4: a fast wheel may need far less
							.accessibilityValue(String(format: "times %.2f", wheelTimes))
						Text(String(format: "×%.2f", wheelTimes))
							.monospacedDigit()
							.frame(width: 44, alignment: .trailing)
					}
				} label: {
					InfoLabel("Wheel sensitivity", info: "How far each click of a mouse wheel moves a value: over the picture (zoom, or a held key's control), on a slider, and in a number box. ×1 is the usual; ×2 goes twice as far for the same click, ×0.5 half as far. The modifiers (Modifier steps) scale it further on sliders, number boxes and a held key's control. Trackpad swipes have their own setting above.")
				}
				Picker(selection: $keysAnywhere) {
					Text("Over the picture").tag(false)
					Text("Anywhere in Whorld").tag(true)
				} label: {
					InfoLabel("Single keys", info: "Where the Key Map's keys work: held for a swipe, or pressed for an action. Over the picture includes the swipe pad and the Perform Bar. Anywhere in Whorld adds the panels, docked or floating, and Space (Pause) and ~ (the Key Map) with them: while a key is held, swipes, ↑ ↓, ← → and a right-click are its control's, whatever the pointer is over. Not while you type in a box; Return or Esc then leaves the box, so the keys work again. The arrows, Tab and Delete by themselves, and swipes with no key held, stay as they are.")
				}
				Toggle(isOn: $actionKeys) {
					InfoLabel("Action keys", info: "With the pointer over the picture (or anywhere, with Single keys above), a Key Map key with an action does it once when pressed, with no ⌘: at first 1 to 0 are Fill, Outline, XRay, Mirror, Convex, Reverse, Invert Color, Rotate Hue, Loop Hue and Random Phase, − is Origin Center (⇧ Park) and = Origin Random (⇧ Drag), as with ⌘ in the Image menu. Space pauses, Delete clears, ↓ and ↑ play the next and previous patch, Tab a random one, and → and ← move the cue (⇧ ten). Not while you type in a box. Off, those keys do nothing over the picture (the menus' ⌘ keys still work).")
				}
				Toggle(isOn: $functionKeys) {
					InfoLabel("Function keys", info: "Windows Whorld's keys, each a single press: F2 Loop Hue, F3 Rotate Hue, F4 Invert Color, F5 Mirror, F6 Fill, F7 Outline, F8 XRay, F9 Random Phase, F11 full screen. Off, they do nothing in Whorld (the menus' ⌘ keys still work). On a Mac laptop, hold fn with them.")
				}
			} header: {
				Text("Trackpad, mouse and keys")
			} footer: {
				Text("Swiping over the picture, the swipe pad, sliders and number boxes; the Key Map's action keys, and Space, Delete, the arrows and Tab over the picture; and Windows Whorld's function keys.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			modifierSteps
			Section {	// the user's request, 2026-12-27
				Picker(selection: $bendArrow) {
					ForEach(Bend.arrowChoices, id: \.self) { Text("\($0.formatted())% of the range").tag($0) }
					// a value set some other way: shown, so the menu isn't blank
					if !Bend.arrowChoices.contains(bendArrow) {
						Text("\(bendArrow.formatted())% of the range").tag(bendArrow)
					}
				} label: {
					InfoLabel("Arrow amount", info: "How far → or ← pushes a control while its Key Map key is held, never past the slider's ends. The modifiers (Modifier steps) scale it: ⇧ further, ⌥ and ⌘ less. Swipes with ⌃ keep their own speed: Trackpad sensitivity sets it.")
				}
				glidePicker("Glide forward", $bendOut, info: "How long an arrow's push takes to get all the way there, at the Tempo, while you hold it: 4 beats at 120 BPM is two seconds. Let go sooner and it turns back from where it is. Swipes with ⌃ follow your fingers instead.")
				glidePicker("Glide back", $bendGlide, info: "How long a control takes to return to its own value when you let go, at the Tempo: a quarter beat at 120 BPM is an eighth of a second. Zoom, the origin and the Globals also go through Damping, so they may take longer.")
			} header: {
				Text("Bend")
			} footer: {
				Text("A control pushed away for a moment, over the picture: hold its Key Map key, and swipe with ⌃ or hold → or ←.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {	// the Modulation window's and the Audio menu's, here too (2026-12-22)
				Picker(selection: $tempoStep) {
					ForEach(TapTempoFeed.steps, id: \.self) { Text("\($0.formatted()) BPM").tag($0) }
				} label: {
					InfoLabel("Tempo step", info: "How far a press of Tempo Up or Tempo Down moves the Tempo (Key Map actions: ⇧, and ⇧. over the picture at first). While the music or Ableton Link sets the beat, those keys step Live Offset 10 ms instead.")
				}
				Picker(selection: $tempoBend) {
					ForEach(TapTempoFeed.bends, id: \.self) { Text("\($0.formatted())%").tag($0) }
				} label: {
					InfoLabel("Pitch bend", info: "How much faster or slower the beat runs while a Pitch Bend key is held (Key Map actions: , and . over the picture at first), to line Whorld's beat up with music it isn't following. While the music or Ableton Link sets the beat, those keys slide Live Offset instead.")
				}
				Toggle(isOn: $resetOnModOn) {
					InfoLabel("Reset to 1.1 when turned on", info: "Turning Tempo Modulation on starts the count at bar 1, beat 1, as Audio › Reset to 1.1 would: turn it on just before the one.")
				}
				Toggle(isOn: $followOnModOn) {
					InfoLabel("Follow the beat when turned on", info: "Turning Tempo Modulation on in Manual goes back to Ableton Link or Beat Sync, the last one used, if it has a beat at that moment. If not, it stays in Manual, at your Tempo. Turning it off leaves the beat's source as it is.")
				}
			} header: {
				Text("Tempo keys and count")
			} footer: {
				Text("Also Step and Bend in the Modulation window, and Audio › Reset to 1.1 and Follow the Beat When Turned On.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
	}

	private static let syphonCustom = 100, syphonAsk = 101

	/// View › Syphon's sizes as a menu: -1 the output's own, a preset, or a
	/// custom one, asked for
	private var syphonChoice: Binding<Int> {
		Binding(get: {
			guard let s = model.syphonSize else { return -1 }
			return AppModel.syphonPresets.firstIndex { $0 == s } ?? Self.syphonCustom
		}, set: { i in
			if i == Self.syphonAsk {
				DispatchQueue.main.async { model.askSyphonSize() }	// once the menu has closed
			} else if i == -1 {
				model.setSyphonSize(nil)
			} else if AppModel.syphonPresets.indices.contains(i) {
				model.setSyphonSize(AppModel.syphonPresets[i])
			}
		})
	}

	/// What Whorld connects to (the menus and settings review, 2026-12-22):
	/// MIDI and OSC were under Input, Syphon and Link in menus alone
	@ViewBuilder private var connectionsTab: some View {
			Section {
				let _ = model.changes.midi.n
				Picker("MIDI input", selection: $midiInput) {
					Text("None").tag("")
					ForEach(model.engine.midiInputNames, id: \.self) { name in
						Text(name).tag(name)
					}
					if !midiInput.isEmpty && !model.engine.midiInputNames.contains(midiInput) {
						Text(midiInput + " (not connected)").tag(midiInput)
					}
				}
				.onChange(of: midiInput) { _, name in
					model.engine.midiInputName = name.isEmpty ? nil : name
				}
			} header: {
				Text("MIDI")
			} footer: {
				Text("Map controls to MIDI in View › MIDI Mapping.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {
				Toggle(isOn: $oscEnabled) {
					InfoLabel("OSC remote control", info: "Every control MIDI can map has an OSC address, such as /w/m/sp for Speed; see Help > Whorld Help. Whorld answers each device that has sent it something in the last 30 seconds, on the send port, with the values as they change and the frame statistics (/w/stat/...). \"Also send to\" adds a fixed address, for a monitor that never sends.\n\nTouchOSC: open Whorld.tosc, and set a connection to this Mac's address, send port \(oscReceivePort), receive port \(oscSendPort).")
					OSCStatus()
				}
				Group {
					LabeledContent("Ports") {
						HStack(spacing: 6) {
							Text("receive").foregroundStyle(.secondary)
							IntField(value: $oscReceivePort, width: 56)
								.accessibilityLabel("OSC receive port")
							Text("send").foregroundStyle(.secondary)
								.padding(.leading, 4)
							IntField(value: $oscSendPort, width: 56)
								.accessibilityLabel("OSC send port")
						}
					}
					LabeledContent("Also send to") {
						TextField("Also send to", text: $oscHost, prompt: Text("host (optional)"))
							.labelsHidden()
							.multilineTextAlignment(.trailing)
							.frame(width: 160)
							.onSubmit { model.restartOSC() }
					}
				}
				.disabled(!oscEnabled)
			} header: {
				Text("OSC")
			} footer: {
				Text("Remote control over the network, from TouchOSC or another app.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.onChange(of: oscEnabled) { model.restartOSC() }
			.onChange(of: oscReceivePort) { model.restartOSC() }
			.onChange(of: oscSendPort) { model.restartOSC() }
			Section {	// also View › Syphon and the Perform Bar (here since 2026-12-22)
				Toggle(isOn: Binding(get: { model.syphonEnabled }, set: { model.setSyphonEnabled($0) })) {
					InfoLabel("Syphon output", info: "Sends Whorld's picture to other apps on this Mac, such as Resolume, MadMapper, OBS and TouchDesigner, where it's listed as Whorld.")
					SyphonStatus()
				}
				Picker(selection: syphonChoice) {
					Text("Match the output").tag(-1)
					ForEach(AppModel.syphonPresets.indices, id: \.self) { i in
						Text(verbatim: "\(AppModel.syphonPresets[i].width) × \(AppModel.syphonPresets[i].height)").tag(i)
					}
					Divider()
					if syphonChoice.wrappedValue == Self.syphonCustom, let s = model.syphonSize {
						Text(verbatim: "Custom (\(s.width) × \(s.height))").tag(Self.syphonCustom)
					}
					Text("Custom size…").tag(Self.syphonAsk)
				} label: {
					InfoLabel("Size", info: "Match the output sends the frames Whorld shows, at their size. A fixed size is drawn a second time for Syphon, the picture scaled to fit, with more of the pattern on the longer side.")
				}
				.disabled(!model.syphonEnabled)
			} header: {
				Text("Syphon")
			} footer: {
				Text("The picture, to other apps on this Mac. Also View › Syphon (⇧⌘Y), and its logo in the Perform Bar.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {	// also the Audio menu and the Modulation window
				Toggle(isOn: Binding(get: { linkEnabled }, set: { TapTempoFeed.shared.switchLink($0) })) {
					InfoLabel("Ableton Link", info: "Connects to Ableton Live and other Link apps on this Mac or the network, and makes Link the beat's source: the session's tempo, beats and bars. Choosing Sync or Manual later leaves it connected, so Link is back at once; turn it off here to disconnect.")
					LinkStatus()
				}
				Toggle(isOn: $linkSync) {
					InfoLabel("Start/Stop sync", info: "Beats only while the Link session plays (Ableton Live's transport, for one).")
				}
				.onChange(of: linkSync) { _, on in WHLink.shared.startStopSync = on }
				.disabled(!linkEnabled)
			} header: {
				Text("Ableton Link")
			} footer: {
				Text("The beat, shared with other music apps. The beat's source, Link, Sync or Manual, is in the Audio menu, the Modulation window and the Perform Bar.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
	}

	@ViewBuilder private var exportTab: some View {
			Section {
				LabeledContent("Export folder") {
					HStack {
						Text(imageFolder.isEmpty ? (WhorldFolders.existing(.exports) != nil ? "Whorld › Exports" : "Pictures")
							: (imageFolder as NSString).abbreviatingWithTildeInPath)
							.lineLimit(1)
							.truncationMode(.middle)
						Button("Choose…", action: chooseFolder)
					}
				}
				FrameSizePicker(title: "Image size", specials: ExportOptions.viewSizes(model.engine),
					special: ExportOptions.special($useViewSize, $fullResolution),
					width: $imageWidth, height: $imageHeight)
				Picker("Scale to fit", selection: $scaleToFit) {
					Text("None").tag(0)
					Text("Width").tag(1)
					Text("Height").tag(2)
					Text("Both").tag(3)
				}
				Toggle("Ask for export options each time", isOn: $promptUser)
				Picker("When a recording ends", selection: $recordWhenDone) {	// as Record Movie's When It Ends
					Text("Do nothing").tag(0)
					Text("Ask to export a video").tag(1)
					Text("Export a video").tag(2)
				}
			} header: {
				Text("Images and videos")
			} footer: {
				Text("File › Export saves the picture as an image, and a movie as a video or an image sequence, in the export folder: Whorld › Exports unless you choose another.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			Section {
				Toggle("Letterbox", isOn: $letterbox)
					.onChange(of: letterbox) { _, on in model.engine.setSnapshotLetterbox(on) }
				Picker("Legacy snapshot size", selection: $legacySize) {
					Text("640 × 480 (VGA)").tag(0)
					Text("800 × 600 (SVGA)").tag(1)
					Text("1024 × 768 (XGA)").tag(2)
				}
			} header: {
				Text("Snapshots")
			} footer: {
				Text("How a snapshot fits a window of another shape (exported videos and image sequences always fill their frame), and the size assumed for snapshots from older versions of Whorld, which don't record one.").font(.caption).foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
	}

	private func chooseWhorldFolder() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.canCreateDirectories = true
		panel.prompt = "Use This Folder"
		panel.message = "Choose a new Whorld folder. Files already saved stay where they are."
		panel.directoryURL = WhorldFolders.root.deletingLastPathComponent()
		if panel.runModal() == .OK, let url = panel.url {
			WhorldFolders.setRoot(url)
		}
	}

	private func chooseFolder() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.canCreateDirectories = true
		if panel.runModal() == .OK, let url = panel.url {
			imageFolder = url.path
		}
	}
}

/// Geometry mode in Settings > Picture: its checklist opens from a button
/// (2026-12-22; it filled the tab before)
private struct GeometryRow: View {
	@AppStorage(Preferences.geometryKey) private var changed = ""
	@State private var choosing = false
	@Environment(\.palette) private var palette

	var body: some View {
		LabeledContent {
			HStack {
				Text(changed.isEmpty ? "Shape and motion" : "Your choice").foregroundStyle(.secondary)
				Button("Choose…") { choosing = true }
					.accessibilityLabel("Choose what Geometry mode changes")
			}
		} label: {
			InfoLabel("Geometry mode", info: "What playing a patch in Geometry mode (Image › Geometry Only, ⌘G) takes from the patch; everything else stays as it is. By default its shape and motion.")
		}
		.sheet(isPresented: $choosing) {
			VStack(spacing: 0) {
				Form { GeometrySection() }
					.formStyle(.grouped)
					.themedForm()
				Divider()
				HStack {
					Spacer()
					Button("Done") { choosing = false }
						.keyboardShortcut(.defaultAction)
				}
				.padding(12)
			}
			.frame(width: 460, height: 640)
			.background(palette.color("window"))
			.themed()
		}
	}
}

/// What Geometry mode takes from a patch: the choices, for Settings and the
/// Perform Bar's menu. Kept as the tags that differ from the default.
@MainActor
enum GeometryChoice {
	struct Item {
		let tag: String
		let name: String
	}

	struct Group {
		let title: String
		let items: [Item]
	}

	private static func params(_ tags: [String]) -> [Item] {
		tags.map { Item(tag: $0, name: WHControls.paramName(WHMappingInfo.target(forTag: $0))) }
	}

	private static func masters(_ tags: [String]) -> [Item] {
		tags.map { Item(tag: $0, name: WHControls.masterName(WHMappingInfo.target(forTag: $0) - WHMappingInfo.paramTargetCount)) }
	}

	static let groups: [Group] = [
		Group(title: "Motion", items: params(["RingGrowth", "RingSpacing", "RotateSpeed"])),
		Group(title: "Shape", items: params(["PolySides", "LineWidth", "AspectRatio", "SkewRadius", "SkewAngle",
			"StarFactor", "Pinwheel", "EvenCurve", "OddCurve", "EvenShear", "OddShear"])),
		Group(title: "Ring color", items: params(["ColorSpeed", "Lightness", "Saturation", "Alpha"])),
		Group(title: "Background", items: params(["BkHue", "BkLightness", "BkSaturation", "BkAlpha"])),
		Group(title: "Drawing", items: [Item(tag: "Fill", name: "Fill"), Item(tag: "Outline", name: "Outline"),
			Item(tag: "XRay", name: "XRay"), Item(tag: "Mirror", name: "Mirror"), Item(tag: "Convex", name: "Convex"),
			Item(tag: "Reverse", name: "Reverse")]),
		Group(title: "Copies", items: masters(["Copies", "Spread"])),
		Group(title: "Rings", items: masters(["Rings", "Fade", "Trail", "Damping"])),
		Group(title: "View", items: masters(["Zoom", "CanvasScale"]) + [Item(tag: "ZoomCenter", name: "Zoom Center"),
			Item(tag: "Origin", name: "Origin"), Item(tag: "OrgMotion", name: "Origin Motion")]),
		Group(title: "Color cycle", items: [Item(tag: "Hue", name: "Hue")] + masters(["HueSpan"])
			+ [Item(tag: "LoopHue", name: "Loop Hue"), Item(tag: "InvertColor", name: "Invert Color")]),
	]

	static var changed: Set<String> {
		Set((Preferences.defaults.string(forKey: Preferences.geometryKey) ?? "").split(separator: " ").map(String.init))
	}

	static func isOn(_ tag: String) -> Bool {
		WHEngine.geometryDefault(forTag: tag) != changed.contains(tag)
	}

	static func set(_ tags: [String], _ on: Bool, _ model: AppModel) {
		var s = changed
		for t in tags {
			if on == WHEngine.geometryDefault(forTag: t) { s.remove(t) } else { s.insert(t) }
		}
		store(s, model)
	}

	static func restore(_ model: AppModel) { store([], model) }

	private static func store(_ s: Set<String>, _ model: AppModel) {
		Preferences.defaults.set(s.sorted().joined(separator: " "), forKey: Preferences.geometryKey)
		model.engine.setGeometryChangedTags(Array(s))
	}
}

/// Geometry mode's checklist (the user's request, 2026-12-09): what
/// playing a patch in Geometry mode takes from it (whorld::Patch::
/// GeometryMask), in groups that switch together. Speed, Tempo and
/// Antialiasing aren't offered: they're always kept.
private struct GeometrySection: View {
	@EnvironmentObject private var model: AppModel
	@AppStorage(Preferences.geometryKey) private var changed = ""

	private func binding(_ tag: String) -> Binding<Bool> {
		Binding(get: { let _ = changed; return GeometryChoice.isOn(tag) }, set: { GeometryChoice.set([tag], $0, model) })
	}

	var body: some View {
		Section {
			ForEach(GeometryChoice.groups, id: \.title) { group in
				DisclosureGroup {
					ForEach(group.items, id: \.tag) { item in
						Toggle(item.name, isOn: binding(item.tag))
							.frame(maxWidth: .infinity, alignment: .leading)	// under the group's name, not centered
							.padding(.leading, 20)
					}
				} label: {
					// on, off or mixed: a click takes or keeps the whole group
					Toggle(group.title, sources: group.items.map { binding($0.tag) }, isOn: \.self)
				}
			}
			.toggleStyle(.checkbox)	// a group partly taken shows a dash (a switch can't)
			Toggle(isOn: binding("Globals")) {
				InfoLabel("Global values", info: "The Globals panel's values, which shift a parameter on every patch alike. Off, they stay as they are, belonging to the performance rather than the patch.")
			}
			.toggleStyle(.checkbox)
			Toggle(isOn: binding("Oscillators")) {
				InfoLabel("Oscillators with their controls", info: "On: a control taken from the patch takes its oscillator too (Waveform, Amplitude, Frequency, Pulse Width, and whether it's switched on). Off: only its value is taken, and the oscillator you have keeps running.")
			}
			.toggleStyle(.checkbox)
			HStack {
				Spacer()
				Button("Restore Defaults") { GeometryChoice.restore(model) }
					.disabled(changed.isEmpty)
			}
		} header: {
			Text("Geometry mode")
		} footer: {
			Text("What playing a patch in Geometry mode (the Playlist's Geom, Image › Geometry Only, ⌘G) takes from the patch; everything else stays as it is. By default the shape and motion. Speed, Tempo and Antialiasing always stay.").font(.caption).foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}

/// A setting's title followed by an InfoButton with its explanation.
// MARK: Appearance

/// Settings > Appearance: the sqrl theme, shared with GLim (Theme.swift;
/// GLim's SQRL_THEMES.md). The same names and order as GLim's tab. Whorld
/// shows each change at once; GLim at its next launch.
private struct AppearanceSettings: View {
	@ObservedObject private var store = ThemeStore.shared
	@State private var naming = false
	@State private var newName = ""
	@State private var note = ""

	private var choice: SqrlTheme.Choice { store.choice }
	private var isOwn: Bool { SqrlTheme.builtIn[choice.theme] == nil && choice.theme != SqrlTheme.system }

	private func change(_ f: (inout SqrlTheme.Choice) -> Void) {
		var c = store.choice
		f(&c)
		note = ""
		store.set(c)
	}

	var body: some View {
		Section {
			Picker("Theme", selection: Binding(get: { choice.theme }, set: { n in if n != choice.theme { change { $0 = SqrlTheme.Choice(theme: n) } } })) {
				ForEach(SqrlTheme.names(), id: \.self) { Text($0).tag($0) }
			}
			LabeledContent("") {
				HStack {
					Button("Save As…") { newName = ""; naming = true }
					Button("Delete") {
						if SqrlTheme.deleteTheme(choice.theme) { change { $0 = SqrlTheme.Choice(theme: SqrlTheme.defaultName) } }
					}
					.disabled(!isOwn)
				}
			}
		} header: {
			Text("Theme")
		} footer: {
			Text("Night and Day are the sqrl look, navy greys and indigo, dark and light; Graphite and Graphite Light are neutral greys and blue, as macOS. Midnight Blue, Ember, Neon and High Contrast are dark: navy and cyan, charcoal and orange, violet and pink, and black with white text for dark rooms. System follows your Mac's light or dark mode and its accent color.")
				.font(.caption).foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		Section {
			LabeledContent {
				HStack(spacing: 6) {
					ForEach(SqrlTheme.accents, id: \.hex) { a in
						let on = store.palette.colors["accent"]?.lowercased() == a.hex
						Button { change { $0.accent = a.hex } } label: {
							Circle().fill(ThemeStore.Palette.nsColor(a.hex).swiftUI)
								.frame(width: 16, height: 16)
								.padding(2)
								.overlay(Circle().strokeBorder(on ? Color.primary : .clear, lineWidth: 2))
						}
						.buttonStyle(.plain)
						.hoverTip(a.name)
						.accessibilityLabel(a.name)
					}
					ColorPicker("", selection: Binding(
						get: { store.palette.color("accent") },
						set: { c in
							guard let ns = NSColor(c).usingColorSpace(.sRGB) else { return }
							change { $0.accent = SqrlTheme.hex((Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))) }
						}), supportsOpacity: false)
						.labelsHidden()
						.hoverTip("Any color")
				}
			} label: {
				InfoLabel("Accent", info: "The color of Whorld's highlights: the panels' headers and tabs, the sliders' tracks, the chips that are on, the beat lights, MIDI Learn.")
			}
			LabeledContent("") {
				Button("Use Theme's Color") { change { $0.accent = nil } }.disabled(choice.accent == nil)
			}
			LabeledContent {
				HStack {
					Text("Neutral").font(.caption).foregroundStyle(.secondary)
					Slider(value: Binding(get: { choice.tint ?? 0 }, set: { v in change { $0.tint = (v * 100).rounded() / 100 } }), in: 0...1)
						.frame(width: 180)
					Text("Tinted").font(.caption).foregroundStyle(.secondary)
				}
			} label: {
				InfoLabel("Background", info: "How much of the accent's color the greys carry. Use Theme's Greys goes back to the theme's own.")
			}
			LabeledContent("") {
				Button("Use Theme's Greys") { change { $0.tint = nil } }.disabled(choice.tint == nil)
			}
		} header: {
			Text("Colors")
		}
		Section {
			LabeledContent("") {
				HStack {
					Button("Import…", action: importTheme)
					Button("Export…", action: exportTheme)
					Button("Show Themes Folder") {
						try? FileManager.default.createDirectory(at: SqrlTheme.themesDir, withIntermediateDirectories: true)
						NSWorkspace.shared.open(SqrlTheme.themesDir)
					}
				}
			}
			if !note.isEmpty {
				Text(note).font(.caption).foregroundStyle(store.palette.color("error_text"))
			}
		} header: {
			Text("Theme files")
		} footer: {
			Text("The theme is shared by the sqrl apps (Whorld, GLim): choosing one here chooses it there too. Whorld changes at once; GLim the next time it opens. Save As keeps what you see (the theme with your accent and background) as a theme of your own.")
				.font(.caption).foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.alert("Save Theme", isPresented: $naming) {
			TextField("Name", text: $newName)
			Button("Save") { saveAs() }
			Button("Cancel", role: .cancel) {}
		} message: {
			Text("A name for the new theme.")
		}
	}

	private func saveAs() {
		var name = newName.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty else { return }
		if SqrlTheme.builtIn[name] != nil || name == SqrlTheme.system { name += " (mine)" }
		let t = SqrlTheme.Theme(mode: store.palette.mode, colors: store.palette.colors)
		do { try SqrlTheme.saveTheme(name, t) } catch { note = "Not saved: \(error.localizedDescription)"; return }
		change { $0 = SqrlTheme.Choice(theme: name) }
	}

	private func importTheme() {
		let p = NSOpenPanel()
		p.allowedContentTypes = [.json]
		p.message = "A sqrl theme (.json), as Export makes in Whorld or GLim"
		guard p.runModal() == .OK, let url = p.url else { return }
		let r = SqrlTheme.importTheme(url)
		if let name = r.name { change { $0 = SqrlTheme.Choice(theme: name) } }
		else { note = "Not imported: " + r.problems.prefix(3).joined(separator: "; ") + "." }
	}

	private func exportTheme() {
		let p = NSSavePanel()
		p.allowedContentTypes = [.json]
		p.nameFieldStringValue = choice.theme + ".json"
		guard p.runModal() == .OK, let url = p.url else { return }
		let t = SqrlTheme.Theme(mode: store.palette.mode, colors: store.palette.colors)	// with the accent and background chosen
		do { try SqrlTheme.writeTheme(url, name: choice.theme, t) } catch { note = "Not exported: \(error.localizedDescription)" }
	}
}

private extension NSColor {
	var swiftUI: Color { Color(nsColor: self) }
}

private struct InfoLabel: View {
	let title: String
	let info: String

	init(_ title: String, info: String) {
		self.title = title
		self.info = info
	}

	var body: some View {
		HStack(spacing: 4) {
			Text(title)
			InfoButton(text: info)
		}
	}
}

/// Clears the Settings window's first responder when it opens and when the
/// tab changes: AppKit gives the first text field on the page focus, which
/// selects its text (the author name, an OSC port) as if it were about to be
/// typed over. A field takes focus when it's clicked, as usual.
private struct NoInitialFocus: NSViewRepresentable {
	let tab: Int

	func makeNSView(context: Context) -> Probe { Probe() }

	func updateNSView(_ view: Probe, context: Context) {
		guard view.tab != tab else { return }
		view.tab = tab
		view.clearSoon()
	}

	final class Probe: PassThroughView {
		var tab: Int?
		private var observer: NSObjectProtocol?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let observer { NotificationCenter.default.removeObserver(observer) }
			observer = nil
			guard let window else { return }
			// the window is kept when closed, so clear again each time it opens
			observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
				object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.clearSoon() }
			}
			clearSoon()
		}

		/// After AppKit has picked the key view for the page
		func clearSoon() {
			DispatchQueue.main.async { [weak self] in
				guard let window = self?.window, window.firstResponder is NSText else { return }
				window.makeFirstResponder(nil)
			}
		}

		deinit {
			if let observer { NotificationCenter.default.removeObserver(observer) }
		}
	}
}

/// A whole-number field, right-aligned
private struct IntField: View {
	@Binding var value: Int
	var width: CGFloat = 64

	var body: some View {
		TextField("", value: $value, format: .number.grouping(.never))
			.labelsHidden()
			.multilineTextAlignment(.trailing)
			.frame(width: width)
	}
}

/// Settings > Connections > OSC's status line: listening where, and who's connected,
/// checked once a second while Settings is open.
private struct OSCStatus: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		TimelineView(.periodic(from: .now, by: 1)) { _ in
			let e = model.engine
			let ips = WHEngine.localIPv4Addresses.joined(separator: ", ")
			let text: String = {
				if let err = model.oscError { return "Not running: " + err }
				guard e.oscRunning else { return "Off" }
				let here = "Listening on " + (ips.isEmpty ? "this Mac" : ips) + ", port \(Preferences.osc.receivePort)"
				let clients = e.oscClients
				return here + (clients.isEmpty ? " · no devices yet" : " · sending to " + clients.joined(separator: ", "))
			}()
			Text(text)
				.font(.caption)
				.foregroundStyle(model.oscError == nil ? Color.secondary : Color.red)
				.textSelection(.enabled)
		}
	}
}

/// Settings > Connections > Syphon's status line, checked once a second
private struct SyphonStatus: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		TimelineView(.periodic(from: .now, by: 1)) { _ in
			Text(["Off", "On · no app receiving", "On · an app is receiving"][model.syphonState])
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}
}

/// Settings > Connections > Ableton Link's status line, as the Modulation
/// window's tip, checked once a second
private struct LinkStatus: View {
	@AppStorage(AudioSettings.linkKey) private var on = false

	var body: some View {
		TimelineView(.periodic(from: .now, by: 1)) { _ in
			Text(on ? AudioSettings.linkStatus : "Off")
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}
}
