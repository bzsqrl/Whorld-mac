// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// The key map (new in the Mac port): which key, held over the picture,
// makes scrolling move which control (OutputKeys.swift), and which key,
// pressed over the picture, does an action (KeyAction). Kept
// in Whorld's settings, not in patches or playlists; edited in the Key Map
// window (Window > Key Map...).

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A key and the control it moves, or the action it does. Targets are
/// stored by their mapping tag (as playlists store MIDI mappings), so the
/// map survives changes to the order of targets. An action row (2026-12-09)
/// has `action` and an empty target: an older Whorld reads the file and
/// finds a row with no control it knows, which it leaves alone.
struct KeyBinding: Codable, Identifiable, Equatable {
	var id = UUID()
	var key: String		// the character the key types, lowercased; "" for none
	var target: String	// MappingBase target tag, e.g. "RingSpacing", "Speed", "OriginX"; "" for an action
	var prop = 0		// a parameter target's column (WHParamProperty raw value)
	var speed = 1.0		// times the usual step
	var action: String?	// a KeyAction's raw value: the key does that instead (absent in older maps)

	init(_ key: String, _ target: String, _ prop: WHParamProperty = .val, speed: Double = 1) {
		self.key = key
		self.target = target
		self.prop = prop.rawValue
		self.speed = speed
	}

	init(_ key: String, action: KeyAction) {
		self.init(key, "")
		self.action = action.rawValue
	}

	/// the control it moves: none for an action row
	var targetIndex: Int? {
		guard action == nil else { return nil }
		let i = WHMappingInfo.target(forTag: target)
		return i >= 0 ? i : nil
	}

	/// the action it does, if it's an action row this Whorld knows
	var keyAction: KeyAction? { action.flatMap(KeyAction.init(rawValue:)) }

	/// a control or an action this Whorld knows
	var isUsable: Bool { targetIndex != nil || keyAction != nil }

	/// as the Key Map and the readout show it
	var displayName: String {
		if let action { return keyAction?.title ?? action + " (unknown)" }
		return KeyMap.name(target: target, prop: prop)
	}

	/// as the Key column shows it
	var keyLabel: String { key.isEmpty ? "—" : key.uppercased() }
}

@MainActor
final class KeyMap: ObservableObject {
	static let shared = KeyMap()
	private static let defaultsKey = "KeyMap_v1"

	@Published var bindings: [KeyBinding] {
		didSet {
			save()
			undo.note()
		}
	}
	/// Edit > Undo for the map's changes (the user's request, 2026-11-25)
	private lazy var undo = AppModel.SnapshotUndo<[KeyBinding]>(
		read: { [unowned self] in self.bindings },
		write: { [unowned self] in self.bindings = $0 },
		describe: { old, new in Self.describe(old, new) })

	/// what changed, to name the undo step and to tell one edit from the next
	private static func describe(_ old: [KeyBinding], _ new: [KeyBinding]) -> (key: String, title: String) {
		if old.map(\.id) == new.map(\.id),
			let i = old.indices.first(where: { old[$0] != new[$0] }),
			!old.indices.contains(where: { $0 != i && old[$0] != new[$0] }) {
			let a = old[i], b = new[i]
			if a.key != b.key { return ("km key \(a.id)", b.key.isEmpty ? "Remove Key" : "Change Key") }
			if a.speed != b.speed { return ("km speed \(a.id)", "Key Speed") }
			return ("km control \(a.id)", "Key Control")
		}
		if new.count > old.count { return ("km add", "Add Key") }
		if new.count < old.count { return ("km remove", "Remove Keys") }
		return ("km", "Key Map")
	}
	/// the last conflict resolved, for the window to say
	@Published var notice: String?
	/// the row whose key is being captured (the Key Map window); here, not in
	/// the view, because a Table redraws a cell only for its own row's data
	@Published var capturing: KeyBinding.ID?

	private init() {
		if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
			let saved = try? JSONDecoder().decode([KeyBinding].self, from: data) {
			bindings = saved
		} else {
			bindings = Self.standard
		}
		undo.start()
	}

	private func save() {
		if let data = try? JSONEncoder().encode(bindings) {
			UserDefaults.standard.set(data, forKey: Self.defaultsKey)
		}
	}

	/// the control a key moves, if it's in the map
	func binding(for key: String) -> KeyBinding? {
		guard !key.isEmpty else { return nil }
		return bindings.first { $0.key == key && $0.targetIndex != nil }
	}

	/// the action a key does, if it's in the map
	func action(for key: String) -> KeyAction? {
		guard !key.isEmpty else { return nil }
		return bindings.first { $0.key == key && $0.keyAction != nil }?.keyAction
	}

	/// Gives a row a key; a row that had the key loses it (and says so)
	func assign(_ key: String, to id: KeyBinding.ID) {
		notice = nil
		undo.batch("Assign Key \(key.uppercased())") {	// one step, the key moved included
			for i in bindings.indices where bindings[i].key == key && bindings[i].id != id {
				notice = "\(key.uppercased()) moved here from \(bindings[i].displayName), which now has no key."
				bindings[i].key = ""
			}
			if let i = bindings.firstIndex(where: { $0.id == id }) {
				bindings[i].key = key
			}
		}
	}

	/// The row for a control (a parameter's column, or 0), made with no
	/// key if there's none, for a key badge to capture into
	func row(target: String, prop: Int) -> (id: KeyBinding.ID, made: Bool) {
		if let b = bindings.first(where: { $0.target == target && $0.prop == prop }) { return (b.id, false) }
		var b = KeyBinding("", target)
		b.prop = prop
		undo.quietly { bindings.append(b) }	// a step only with its key (assign), else dropped again
		return (b.id, true)
	}

	/// A row without its key (Delete while capturing, or Remove Key)
	func clearKey(_ id: KeyBinding.ID) {
		notice = nil
		if let i = bindings.firstIndex(where: { $0.id == id }) { bindings[i].key = "" }
	}

	/// a row made for a capture that ended without a key: gone again
	func dropIfEmpty(_ id: KeyBinding.ID) {
		undo.quietly { bindings.removeAll { $0.id == id && $0.key.isEmpty } }
	}

	func restoreDefaults() {
		undo.batch("Restore Key Map Defaults") { bindings = Self.standard }
		notice = nil
	}

	/// The starting map (approved 2026-11-12; redrawn 2026-12-17, the
	/// user's design): letters are held and swiped, other keys pressed.
	/// The letters follow the Parameters list's order where they can, the
	/// most used on their first letters (Rings, Aspect Ratio, Speed,
	/// Damping, Hue, Zoom, Copies), and controls that work together side
	/// by side: the top row ring shape (Skew Radius and Angle, Star Factor
	/// and Pinwheel), the home row motion and color (Damping, Trail, Fade),
	/// the bottom row Zoom, Spread and Copies, then the curves and shears.
	/// No key at first: the Bk colors, Lightness, Canvas, Hue Span, the
	/// Tempo (its own keys below) and Origin X and Y (dragging on the
	/// picture). The digits, Minus and Equals do what the same key does
	/// with Command (Image menu); the brackets move the beat, as with
	/// Command; Backslash is Reset to 1.1; comma
	/// and period bend the beat (with Shift, step the Tempo); slash taps
	/// it; semicolon is Tempo Modulation (with
	/// Shift, Audio), the apostrophe the beat's source: Manual
	/// or back (with Shift, Link or Beat Sync). A saved map keeps its
	/// keys: only a new one, or Restore Defaults, starts with these.
	static let standard: [KeyBinding] = [
		KeyBinding("q", "RingGrowth"), KeyBinding("w", "RingSpacing"), KeyBinding("e", "LineWidth"),
		KeyBinding("r", "Rings"), KeyBinding("t", "PolySides"), KeyBinding("y", "RotateSpeed"),
		KeyBinding("u", "SkewRadius"), KeyBinding("i", "SkewAngle"), KeyBinding("o", "StarFactor"),
		KeyBinding("p", "Pinwheel"),
		KeyBinding("a", "AspectRatio"), KeyBinding("s", "Speed"), KeyBinding("d", "Damping"),
		KeyBinding("f", "Trail"), KeyBinding("g", "Fade"), KeyBinding("h", "Hue"),
		KeyBinding("j", "ColorSpeed"), KeyBinding("k", "Saturation"), KeyBinding("l", "Alpha"),
		KeyBinding("z", "Zoom"), KeyBinding("x", "Spread"), KeyBinding("c", "Copies"),
		KeyBinding("v", "EvenCurve"), KeyBinding("b", "OddCurve"), KeyBinding("n", "EvenShear"),
		KeyBinding("m", "OddShear"),
		KeyBinding("", "OriginX"), KeyBinding("", "OriginY"),
		KeyBinding("1", action: .fill), KeyBinding("2", action: .outline), KeyBinding("3", action: .xray),
		KeyBinding("4", action: .mirror), KeyBinding("5", action: .convex), KeyBinding("6", action: .reverse),
		KeyBinding("7", action: .invertColor), KeyBinding("8", action: .rotateHue), KeyBinding("9", action: .loopHue),
		KeyBinding("0", action: .randomPhase), KeyBinding("-", action: .originCenter), KeyBinding("=", action: .originRandom),
		// the beat keys (the user's design, 2026-12-18): , . / bend, step and
		// tap the Tempo, or Live Offset while the music or Link sets the beat;
		// the rest as with Command (the user's design, 2026-12-22): \\ Reset to
		// 1.1, ; Tempo Modulation (Shift Audio), ' the beat's source
		KeyBinding("[", action: .beatBack), KeyBinding("]", action: .beatForward), KeyBinding("\\", action: .resetToOne),
		KeyBinding(",", action: .pitchBendDown), KeyBinding(".", action: .pitchBendUp),
		KeyBinding("/", action: .tapTempo), KeyBinding(";", action: .tempoModulation),
		KeyBinding("'", action: .followMusic),
	]

	// MARK: Targets

	/// the columns of a control a key can move: Value, Amplitude, Frequency
	/// and Pulse Width (not Waveform, a list); of the others, a range (Origin
	/// X and Y, Modulation Depth), not Patch, which picks one
	nonisolated static func columns(_ c: PanelControl) -> [WHParamProperty] {
		if case .other(let t) = c {
			return WHMappingInfo.targetIsRange(t) && WHMappingInfo.targetTag(t) != "Patch" ? [.val] : []
		}
		return [.val, .amp, .freq, .PW]
	}

	/// as MIDI Mapping and the panels name it: "Ring Growth", "Speed · Amplitude"
	nonisolated static func name(target: String, prop: Int) -> String {
		let i = WHMappingInfo.target(forTag: target)
		guard i >= 0 else { return target + " (unknown)" }
		return ControlCatalog.text(target: i, prop: prop)
	}

	// MARK: Files

	func export() {
		let panel = NSSavePanel()
		panel.allowedContentTypes = [.json]
		panel.nameFieldStringValue = "Whorld Key Map.json"
		guard panel.runModal() == .OK, let url = panel.url else { return }
		let e = JSONEncoder()
		e.outputFormatting = [.prettyPrinted, .sortedKeys]
		do {
			try e.encode(bindings).write(to: url, options: .atomic)
		} catch {
			NSAlert(error: error).runModal()
		}
	}

	func importMap() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.json]
		guard panel.runModal() == .OK, let url = panel.url else { return }
		guard let data = try? Data(contentsOf: url),
			let map = try? JSONDecoder().decode([KeyBinding].self, from: data) else {
			let a = NSAlert()
			a.messageText = "Can't import \"\(url.lastPathComponent)\"."
			a.informativeText = "It isn't a Whorld key map."
			a.runModal()
			return
		}
		undo.batch("Import Key Map") { bindings = map }
		notice = nil
	}
}

// MARK: The Key Map panel

struct KeyMapView: View {
	@Environment(\.palette) private var palette
	@AppStorage(KeyBadge.defaultsKey) private var keyBadges = false
	@ObservedObject private var map = KeyMap.shared
	@State private var selection = Set<KeyBinding.ID>()

	var body: some View {
		VStack(spacing: 0) {
			Table($map.bindings, selection: $selection) {
				TableColumn("Key") { $b in
					KeyCaptureButton(id: b.id, label: b.key.isEmpty ? "" : b.keyLabel)
				}
				.width(min: 60, ideal: 70, max: 90)
				TableColumn("Control") { $b in
					ControlMenu(binding: $b)
				}
				TableColumn("Speed") { $b in
					if b.action != nil {
						Text("—").foregroundStyle(.tertiary)	// an action has no speed
							.hoverTip("An action key fires once on the press, so it has no speed")
					} else {
						Picker("", selection: $b.speed) {
							ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { s in
								Text("×\(s.formatted())").tag(s)
							}
						}
						.labelsHidden()
						.accessibilityLabel("Speed")
					}
				}
				.width(min: 70, ideal: 80, max: 100)
			}
			.background(FitColumns())	// columns to the pane's width (2026-11-27)
			Divider()
			VStack(alignment: .leading, spacing: 6) {
				if let notice = map.notice {
					Text(notice).font(.caption).foregroundStyle(palette.color("warning"))
				}
				// how the keys work is behind the ⓘ by the panel's title (PanelID.summary),
				// clicking a key the Key cell's; Import and
				// Export are in File > Key Map (the user's request, 2026-11-18)
				HStack {
					Button {
						let b = KeyBinding("", "RingGrowth")
						map.bindings.append(b)
						selection = [b.id]
					} label: { Image(systemName: "plus") }
						.hoverTip("Add a key")
					Button {
						map.bindings.removeAll { selection.contains($0.id) }
						selection = []
					} label: { Image(systemName: "minus") }
						.hoverTip("Remove the selected keys")
						.disabled(selection.isEmpty)
					// View > Show Key Map in Panels, here too
					// (the user's request, 2026-11-25)
					Toggle("Show in Panels", isOn: $keyBadges)
						.toggleStyle(.checkbox)
						.padding(.leading, 8)
						.fixedSize()
						.hoverTip("Show each control's key in Parameters, Master and Globals, or an empty box to click and give it one (also View > Show Key Map in Panels)")
					Spacer()
					// File > Key Map > Restore Defaults, here too (the user's
					// request, 2026-12-17); Edit > Undo takes it back
					Button("Restore Defaults") { map.restoreDefaults() }
						.fixedSize()
						.hoverTip("Replace these keys with the starting map (also File > Key Map > Restore Defaults). Edit > Undo brings yours back; File > Key Map > Export… keeps a copy.")
				}
			}
			.padding(8)	// as the Playlist panel's foot
		}
		.onDisappear { map.capturing = nil }	// (its size: PanelID.keymap.floatingMinSize, floating)
	}
}

/// The Control cell: the controls a key can move, in the panels' groups
/// and order (ControlCatalog), each a submenu of its columns, then the
/// actions a key can do; the key's checked
private struct ControlMenu: View {
	@Binding var binding: KeyBinding

	var body: some View {
		let isAction = binding.action != nil
		let current = PanelControl.from(target: WHMappingInfo.target(forTag: binding.target), prop: binding.prop)
		Menu {
			CatalogMenuItems(columns: KeyMap.columns, isCurrent: { c, col in !isAction && c == current.control && col == current.column }) { c, col in
				let t = c.target(col)
				binding.action = nil
				binding.target = WHMappingInfo.targetTag(t.target)
				binding.prop = t.prop
			}
			Section("Actions (on the press)") {
				ForEach(KeyAction.allCases, id: \.self) { a in
					Toggle(a.title, isOn: Binding(get: { binding.keyAction == a }, set: { _ in
						binding.action = a.rawValue
						binding.target = ""
						binding.prop = 0
						binding.speed = 1
					}))
				}
			}
		} label: {
			Text(binding.displayName)
		}
	}
}

/// Waiting for a key to assign: the next plain printable key is it; Delete
/// (or Forward Delete) removes the key ("", the user's request, 2026-11-24);
/// Esc, a click anywhere but on `anchor`, or switching to another app
/// cancels (nil). Shared by the Key Map's Key cells and the panels' key badges.
@MainActor
final class KeyCaptureSession {
	private var monitor: Any?
	private var clickMonitor: Any?
	private var resignObserver: Any?

	func start(anchor: ViewAnchor, done: @escaping (String?) -> Void) {
		stop()
		// A click anywhere else in the app cancels, before the click goes on
		// (so a click on another Key button starts that one instead); a
		// click on the anchor is left to it, which toggles.
		clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
			let w = e.window, p = e.locationInWindow
			MainActor.assumeIsolated {
				if !anchor.contains(window: w, point: p) {
					done(nil)
				}
			}
			return e
		}
		resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { done(nil) }
		}
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
			if e.keyCode == 53 {	// Esc
				MainActor.assumeIsolated { done(nil) }
				return nil
			}
			if e.keyCode == 51 || e.keyCode == 117,	// Delete, Forward Delete: no key
				e.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty {
				MainActor.assumeIsolated { done("") }
				return nil
			}
			let mods = e.modifierFlags.intersection([.shift, .command, .control, .option])
			guard mods.isEmpty, !KeyCheatSheet.keyCodes.contains(e.keyCode),	// the key left of 1: the info overlay, and with Shift the cheat sheet
				let c = e.charactersIgnoringModifiers?.lowercased(), c.count == 1,
				let scalar = c.unicodeScalars.first,
				!CharacterSet.whitespacesAndNewlines.contains(scalar), !CharacterSet.controlCharacters.contains(scalar),
				scalar.value < 0xF700	// function and arrow keys
			else {
				NSSound.beep()
				return nil
			}
			MainActor.assumeIsolated { done(c) }
			return nil
		}
	}

	func stop() {
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
		if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
		clickMonitor = nil
		if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
		resignObserver = nil
	}
}

/// The Key cell: click, then press a key. Plain printable keys only; Esc,
/// a click anywhere else (or on the button again), or switching to another
/// app cancels.
private struct KeyCaptureButton: View {
	let id: KeyBinding.ID
	let label: String
	@ObservedObject private var map = KeyMap.shared
	@State private var session = KeyCaptureSession()
	@State private var anchor = ViewAnchor()	// the button's view, to tell clicks on it from clicks elsewhere

	private var capturing: Bool { map.capturing == id }

	private func onKey(_ key: String?) {
		map.capturing = nil
		if let key {
			if key.isEmpty { map.clearKey(id) } else { map.assign(key, to: id) }
		}
	}

	var body: some View {
		Button {
			map.capturing = capturing ? nil : id
		} label: {
			// no key: "none", apart from the Minus key's "-" (an em dash looked like it)
			Text(capturing ? "Press a key" : label.isEmpty ? "none" : label)
				.font(capturing || label.isEmpty ? .caption : .body.monospaced().weight(.semibold))
				.foregroundStyle(label.isEmpty && !capturing ? .secondary : .primary)
				.frame(minWidth: 44)
		}
		.buttonStyle(.bordered)	// looks clickable, and takes the click from the table row
		.background(ViewAnchor.Probe(anchor: anchor))
		.tint(capturing ? .accentColor : nil)
		.accessibilityLabel(capturing ? "Press a key" : label.isEmpty ? "No key" : "Key " + label)
		.hoverTip(capturing ? "Press the new key (a plain key, no Shift, Command, Control or Option), Delete for none, or Esc to cancel" : "Click, then press a key to assign it, or Delete to remove it")
		.onChange(of: capturing) { _, on in on ? session.start(anchor: anchor, done: onKey) : session.stop() }
		.onDisappear { session.stop() }
	}
}

/// Holds a SwiftUI view's backing NSView, to hit-test events against it
@MainActor
final class ViewAnchor {
	weak var view: NSView?

	/// whether a point in a window's coordinates is on the view
	func contains(window: NSWindow?, point: NSPoint) -> Bool {
		guard let v = view, let window, v.window === window else { return false }
		return v.bounds.contains(v.convert(point, from: nil))
	}

	/// an empty view the size of the one it's behind
	struct Probe: NSViewRepresentable {
		let anchor: ViewAnchor
		func makeNSView(context: Context) -> NSView {
			let v = PassThroughView()	// a place to point at, never in the way
			anchor.view = v
			return v
		}
		func updateNSView(_ v: NSView, context: Context) { anchor.view = v }
	}
}

// MARK: Actions

/// What an action key does (the user's design, 2026-12-09): pressed with the
/// pointer over the picture or the swipe pad, a key with an action does it
/// once, on the press, as the menu item the same key has with Command (the
/// digits, Minus and Equals at first). With Shift, Origin Center's key is
/// Park and Origin Random's is Drag, as the menu's Shift-Command keys.
/// Settings > Input > Action keys turns them off. (OutputKeys.takes)
enum KeyAction: String, CaseIterable {
	case fill, outline, xray, mirror, convex, reverse, invertColor, rotateHue, loopHue, randomPhase
	case originCenter, originDrag, originPark, originRandom
	case clear, pause, zoomCenter, antialiasing, audioModulation, snapshotPrevious, snapshotNext
	// the Tempo (the user's design, 2026-12-17): Pitch Bend acts while its
	// key is held; Tempo Up and Down repeat while held
	case tempoModulation, followMusic, swapSource, tapTempo, resetToOne, pitchBendDown, pitchBendUp, tempoDown, tempoUp
	// the playlist and the show (the user's choice, 2026-12-10): none in
	// the standard map, for the user to place (Blackout on one key is
	// easily pressed by accident in front of an audience)
	case go, nextPatch, previousPatch, randomPatch, autoAdvance, clearOnPatchChange, geometryOnly, blackout, step
	case revertToSaved, tipsOnHover	// (2026-12-28)
	// the cue (← → over the picture, Shift ten) and the beat (Image >
	// Audio's Beat Back and Forward, Shift a bar)
	case cueNext, cuePrevious, cueNextTen, cuePreviousTen, beatForward, beatBack, barForward, barBack

	/// the Properties chip it's the same as
	private var item: PropItem? {
		switch self {
		case .fill: .fill
		case .outline: .outline
		case .xray: .xor
		case .mirror: .mirror
		case .convex: .convex
		case .reverse: .reverse
		case .invertColor: .invertColor
		case .rotateHue: .rotateHue
		case .loopHue: .loopHue
		case .randomPhase: .randomPhase
		case .clear: .clear
		case .pause: .pause
		case .zoomCenter: .zoomCenter
		case .antialiasing: .antialiasing
		default: nil
		}
	}

	/// as the Key Map lists it
	var title: String {
		switch self {
		case .originCenter: "Origin Center (⇧ Park)"
		case .originDrag: "Origin Drag (⇧ Random)"
		case .originPark: "Origin Park"
		case .originRandom: "Origin Random (⇧ Drag)"
		case .audioModulation: "Audio Modulation (⇧ Tempo)"
		case .tempoModulation: "Tempo Modulation (⇧ Audio)"
		case .followMusic: "Follow or Manual (⇧ Link or Sync)"
		case .swapSource: "Link or Sync"
		case .tapTempo: "Tap Tempo or Align"
		case .resetToOne: "Reset to 1.1"
		case .pitchBendDown: "Bend Down or Later (⇧ Tempo Down or 10 ms Later)"
		case .pitchBendUp: "Bend Up or Earlier (⇧ Tempo Up or 10 ms Earlier)"
		case .tempoDown: "Tempo Down or 10 ms Later"
		case .tempoUp: "Tempo Up or 10 ms Earlier"
		case .snapshotPrevious: "Previous Snapshot"
		case .snapshotNext: "Next Snapshot"
		case .go: "Go (the Cue)"
		case .nextPatch: "Next Patch"
		case .previousPatch: "Previous Patch"
		case .randomPatch: "Random Patch"
		case .autoAdvance: "Auto Advance"
		case .clearOnPatchChange: "Clear on Patch Change"
		case .revertToSaved: "Revert to Saved"
		case .tipsOnHover: "Show Tips on Hover"
		case .geometryOnly: "Geometry Only"
		case .blackout: "Blackout"
		case .step: "Step"
		case .cueNext: "Cue Next (⇧ Ten)"
		case .cuePrevious: "Cue Previous (⇧ Ten)"
		case .cueNextTen: "Cue Ten On"
		case .cuePreviousTen: "Cue Ten Back"
		case .beatForward: "Beat Forward (⇧ Bar)"
		case .beatBack: "Beat Back (⇧ Bar)"
		case .barForward: "Bar Forward"
		case .barBack: "Bar Back"
		default: item?.name ?? rawValue
		}
	}

	/// as the cheat sheet's key shows it
	var shortTitle: String {
		switch self {
		case .originCenter: "Center ⇧Park"
		case .originDrag: "Drag ⇧Random"
		case .originPark: "Park"
		case .originRandom: "Random ⇧Drag"
		case .audioModulation: "Audio Mod ⇧Tempo"
		case .tempoModulation: "Tempo Mod ⇧Audio"
		case .followMusic: "Follow ⇧Link/Sync"
		case .swapSource: "Link/Sync"
		case .tapTempo: "Tap/Align"
		case .resetToOne: "Reset 1.1"
		case .pitchBendDown: "Bend − ⇧Tempo −"
		case .pitchBendUp: "Bend + ⇧Tempo +"
		case .tempoDown: "Tempo −"
		case .tempoUp: "Tempo +"
		case .snapshotPrevious: "Prev Snap"
		case .snapshotNext: "Next Snap"
		case .go: "Go"
		case .nextPatch: "Next Patch"
		case .previousPatch: "Prev Patch"
		case .randomPatch: "Random Patch"
		case .autoAdvance: "Auto Adv"
		case .clearOnPatchChange: "Clear on Change"
		case .revertToSaved: "Revert"
		case .tipsOnHover: "Tips"
		case .geometryOnly: "Geometry"
		case .cueNext: "Cue Next ⇧10"
		case .cuePrevious: "Cue Prev ⇧10"
		case .cueNextTen: "Cue +10"
		case .cuePreviousTen: "Cue −10"
		case .beatForward: "Beat → ⇧Bar"
		case .beatBack: "Beat ← ⇧Bar"
		case .barForward: "Bar →"
		case .barBack: "Bar ←"
		default: item?.shortName ?? title
		}
	}

	/// with Shift: the second of the menu's pair (Shift-Command-Minus is
	/// Park, Shift-Command-Equals Drag); nil: Shift does nothing
	var shifted: KeyAction? {
		switch self {
		case .originCenter: .originPark
		case .originDrag: .originRandom	// a map from before 2026-12-22
		case .originRandom: .originDrag
		case .cueNext: .cueNextTen
		case .cuePrevious: .cuePreviousTen
		case .beatForward: .barForward
		case .beatBack: .barBack
		case .audioModulation: .tempoModulation
		case .tempoModulation: .audioModulation
		case .followMusic: .swapSource	// the beat's source (2026-12-23)
		case .pitchBendDown: .tempoDown
		case .pitchBendUp: .tempoUp
		default: nil
		}
	}

	/// it acts while its key is held, and stops on the key's release
	var isHeld: Bool { self == .pitchBendDown || self == .pitchBendUp }

	/// held, its key repeats it (as Step's Option-Space does)
	var repeats: Bool { self == .tempoDown || self == .tempoUp }

	/// as its menu item does it, named in the Perform Bar's readout
	@MainActor func perform(_ m: AppModel) {
		switch self {
		case .originCenter: m.originCenter()
		case .originDrag: m.toggleOriginDrag()
		case .originPark: m.setOriginMotion(.park)
		case .originRandom: m.toggleOriginRandom()
		case .audioModulation:
			let map = ModMap.shared
			map.switchAudio(!map.audioOn)
			StripFeed.shared.setReadout("Audio Modulation  " + (map.audioOn ? "On" : "Off"))
		case .tempoModulation:
			let map = ModMap.shared
			if !map.switchTempo(!map.tempoOn) { StripFeed.shared.setReadout("Tempo Modulation  " + (map.tempoOn ? "On" : "Off")) }
		case .followMusic: TapTempoFeed.shared.toggleSource()
		case .swapSource: TapTempoFeed.shared.swapSource()
		case .tapTempo: TapTempoFeed.shared.tap()	// or Tap to Align (the beat keys)
		case .resetToOne:
			ModMap.markDownbeat()
			StripFeed.shared.setReadout("Reset to 1.1")
		case .pitchBendDown: TapTempoFeed.shared.startBend(-1)
		case .pitchBendUp: TapTempoFeed.shared.startBend(1)
		case .tempoDown: TapTempoFeed.shared.step(-1)
		case .tempoUp: TapTempoFeed.shared.step(1)
		case .snapshotPrevious: m.snapshotPrev()
		case .snapshotNext: m.snapshotNext()
		case .clear:
			m.clear()
			StripFeed.shared.setReadout("Clear")
		case .pause:
			m.togglePause()
			StripFeed.shared.setReadout("Pause  " + (m.engine.paused ? "On" : "Off"))
		case .go: m.go()
		case .nextPatch: m.stepPatch(1)
		case .previousPatch: m.stepPatch(-1)
		case .randomPatch: m.playRandomPatch()
		case .autoAdvance:
			m.setAutoAdvance(!m.engine.autoAdvancing)
			StripFeed.shared.setReadout("Auto Advance  " + (m.engine.autoAdvancing ? "On" : "Off"))
		case .clearOnPatchChange:
			m.clearOnPatchChange.toggle()
			StripFeed.shared.setReadout("Clear on Patch Change  " + (m.clearOnPatchChange ? "On" : "Off"))
		case .revertToSaved: m.revertToSaved()	// it names itself
		case .tipsOnHover:
			HoverTips.set(!HoverTips.on)
			StripFeed.shared.setReadout("Tips on Hover  " + (HoverTips.on ? "On" : "Off"))
		case .geometryOnly:
			m.setGeometryMode(!m.engine.geometryMode)
			StripFeed.shared.setReadout("Geometry Only  " + (m.engine.geometryMode ? "On" : "Off"))
		case .blackout:
			m.setBlackout(!m.engine.blackout)
			StripFeed.shared.setReadout("Blackout  " + (m.engine.blackout ? "On" : "Off"))
		case .step:
			m.engine.singleStep()
			StripFeed.shared.setReadout("Step")
		case .cueNext: m.cueStep(1)
		case .cuePrevious: m.cueStep(-1)
		case .cueNextTen: m.cueStep(10)
		case .cuePreviousTen: m.cueStep(-10)
		case .beatForward, .beatBack, .barForward, .barBack:
			let beats = self == .beatForward ? 1 : self == .beatBack ? -1 : self == .barForward ? 4 : -4
			ModMap.nudge(beats: beats)
			StripFeed.shared.setReadout(title.replacingOccurrences(of: " (⇧ Bar)", with: ""))
		default: item?.perform(m)
		}
	}
}
