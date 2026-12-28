// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Keys taken before the menus and controls: the Key Map keys held over
// the picture and its action keys (and Delete, Space, the arrows, Tab), Shift-Space, Delete, ` (the info overlay), ~ (the cheat sheet) (OutputKeys), number-box
// selection, the View menu tidy-up and the second keys (split out of
// WhorldApp.swift on 2026-11-22; no change in behavior).

import AppKit
import SwiftUI

/// Keys held over the picture (Mac addition): while a key in the key map
/// (KeyMap.swift) is held with the pointer over the output (docked,
/// detached or full screen), a trackpad swipe up or down, or the mouse
/// wheel, moves that key's control instead of zooming. Shift, Option and
/// Command make it coarser or finer, and Control makes it a Bend (below);
/// a key pressed with Command is a shortcut (Command-S Save...), and with the pointer elsewhere they
/// type as usual.
@MainActor
final class OutputKeys {

	private(set) var held: String? {
		didSet { if held != oldValue { bend.end() } }	// the key let go, or another
	}
	/// Bend: the held key's control pushed away until the key's let go
	let bend = Bend()
	/// the cheat sheet's key went down here, so its repeats and key-up are taken too
	private var sheetKeyTaken = false
	private var heldCode: CGKeyCode = 0
	/// a held action's key (Pitch Bend), until it's let go
	private var actionHeldCode: CGKeyCode?
	private var actionHeld: KeyAction?	// its action (the bend keys' chord)
	/// the held key's control, if the key is still down (a key-up can be
	/// missed, e.g. released while a menu tracks: then ask the keyboard)
	var heldTarget: KeyBinding? {
		guard let held else { return nil }
		if !CGEventSource.keyState(.combinedSessionState, key: heldCode) {
			self.held = nil
			return nil
		}
		return KeyMap.shared.binding(for: held)
	}
	/// the last wheel event moved a key's control (so its coasting is ignored)
	var lastWheelWasKeyed = false
	private var monitor: Any?
	private var resign: Any?
	private var swipeMonitor: Any?

	func install() {
		guard monitor == nil else { return }
		KeysAnywhere.watchWindows()
		swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .rightMouseDown]) { e in
			MainActor.assumeIsolated { AppModel.shared.outputKeys.takesPointer(e) } ? nil : e
		}
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
			// plain values across to the main actor (we're on the main thread)
			// the key as typed with no modifier (Shift-[ is [), so a hold can
			// start with Shift or Option already down
			let key = (e.characters(byApplyingModifiers: []) ?? e.charactersIgnoringModifiers)?.lowercased()
			let code = e.keyCode
			let up = e.type == .keyUp
			let mods = e.modifierFlags.intersection([.shift, .command, .control, .option]).rawValue
			let isRepeat = e.type == .keyDown && e.isARepeat
			let take = MainActor.assumeIsolated {
				AppModel.shared.outputKeys.takes(key: key, code: code, up: up, modifiers: mods, isRepeat: isRepeat)
			}
			return take ? nil : e
		}
		resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
			object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {	// its key-up goes to another app (the cheat sheet stays, hidden with the app)
				self?.held = nil
				self?.endHeldAction()
			}
		}
	}

	/// a two-finger swipe that began over a panel with a key held: that
	/// key's until the next one begins
	private var panelSwipe = false
	private var panelWheelAt = -Double.infinity	// the wheel's last click that was a held key's

	/// Keys anywhere (KeysAnywhere): with a key held away from the picture,
	/// swipes, the wheel and a right-click are its control's, not the
	/// slider's or list's under the pointer. A swipe belongs to what it
	/// began on: one begun with the key held does nothing more once the key
	/// is let go (it would move what's under the pointer), and one begun
	/// without stays with the panel. Over the picture, the swipe pad and the
	/// Perform Bar their own handling goes on. True: taken.
	private func takesPointer(_ e: NSEvent) -> Bool {
		if e.type == .rightMouseDown {
			guard heldAwayFromPicture() else { return false }
			_ = AppModel.shared.resetHeldKeyControl()
			return true
		}
		if !e.phase.isEmpty || !e.momentumPhase.isEmpty {	// a trackpad's
			if e.phase.contains(.began) || e.phase.contains(.mayBegin) { panelSwipe = heldAwayFromPicture() }
			guard panelSwipe else { return false }
		} else if heldAwayFromPicture() {
			panelWheelAt = e.timestamp
		} else {	// the rest of a wheel's turn, as of a swipe
			guard e.timestamp - panelWheelAt < TrackpadSwipe.wheelGap, Self.outputViewUnderPointer() == nil else { return false }
			panelWheelAt = e.timestamp
			return true
		}
		guard heldTarget != nil, e.momentumPhase.isEmpty else { return true }
		// as SwipePadView's
		let shift = e.modifierFlags.contains(.shift)
		let delta = e.scrollingDeltaY != 0 ? e.scrollingDeltaY : (shift ? e.scrollingDeltaX : 0)
		let notches = e.hasPreciseScrollingDeltas ? delta / 10 : delta
		if notches != 0 {
			AppModel.shared.wheel(notches: Double(notches), shift: shift,
				inverted: e.isDirectionInvertedFromDevice, trackpad: e.hasPreciseScrollingDeltas)
		}
		return true
	}

	private func heldAwayFromPicture() -> Bool {
		held != nil && Preferences.keysAnywhere && NSApp.modalWindow == nil && heldTarget != nil
			&& Self.outputViewUnderPointer() == nil
	}

	/// The cue's keys (AppModel+Cue.swift; the user's design, 2026-11-25),
	/// anywhere but while text is edited, a list has focus, or a dialog
	/// is up; nil: not one of them
	private func cueKeys(key: String, code: CGKeyCode, up: Bool, modifiers: UInt) -> Bool? {
		let m = AppModel.shared
		let opt = NSEvent.ModifierFlags.option.rawValue
		let optShift = NSEvent.ModifierFlags([.option, .shift]).rawValue
		let optCmd = NSEvent.ModifierFlags([.option, .command]).rawValue
		let cmd = NSEvent.ModifierFlags.command.rawValue
		let optShiftCmd = NSEvent.ModifierFlags([.option, .shift, .command]).rawValue
		// typing a number after Option-Command-G: digits cue as they're
		// typed, Delete takes one back, Return goes, Esc puts the cue back;
		// any other key ends it and does its own job
		if let typed = m.cueEntry {
			if up { return digit(code) != nil || [36, 76, 51, 53].contains(code) ? true : nil }
			if let d = digit(code), modifiers == 0 {
				let t = String((typed + d).prefix(4))
				m.cueEntry = t
				if let n = Int(t), n >= 1 { m.cue(n - 1) }
				m.showCue(typing: t)
				return true
			}
			switch code {
			case 51:
				let t = String(typed.dropLast())
				m.cueEntry = t
				if let n = Int(t), n >= 1 { m.cue(n - 1) } else { m.cuedPatch = m.cueBeforeEntry }
				m.showCue(typing: t)
				return true
			case 53:
				m.cueEntry = nil
				m.cuedPatch = m.cueBeforeEntry
				m.showCue()
				return true
			case 36, 76:
				m.cueEntry = nil
				m.go(now: modifiers == cmd)
				return true
			default:
				m.cueEntry = nil
				m.showCue()
			}
		}
		guard !up, !m.playlistPatches.isEmpty, held == nil, Self.takesCueKeys() else { return nil }
		switch (code, modifiers) {
		case (126, opt): m.cueStep(-1)	// Option-Up, Option-Down
		case (125, opt): m.cueStep(1)
		case (126, optShift): m.cueStep(-10)	// with Shift: ten
		case (125, optShift): m.cueStep(10)
		case (126, optShiftCmd): m.cue(0)	// Shift-Option-Command-Up, -Down: first and last (as a number box's
		case (125, optShiftCmd): m.cue(m.playlistPatches.count - 1)	// Shift-Command: to an end; the user's choice, 2026-11-25)
		case (_, optCmd) where key == "g":
			m.cueEntry = ""
			m.cueBeforeEntry = m.cuedPatch
			m.showCue(typing: "")
		case (_, opt) where key == "/": m.cueRandom()	// Option-/, as Command-/ plays one (taken before / as a Key Map hold)
		case (36, 0), (76, 0): m.go()	// Return (or Enter): Go, on Launch Timing
		case (36, cmd), (76, cmd): m.go(now: true)	// Command-Return: Go Now (Command plays now; the user's choice, 2026-11-25)
		default: return nil
		}
		return true
	}

	private func digit(_ code: CGKeyCode) -> String? {
		let top: [CGKeyCode: String] = [29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9"]
		let pad: [CGKeyCode: String] = [82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9"]
		return top[code] ?? pad[code]
	}

	/// not while text is edited, a list has focus (Return plays its row),
	/// a dialog or sheet is up, or the Key Map waits for a key
	private static func takesCueKeys() -> Bool {
		guard NSApp.modalWindow == nil, KeyMap.shared.capturing == nil,
			let w = NSApp.keyWindow, w.attachedSheet == nil, !w.isSheet else { return false }
		switch w.firstResponder {
		case is NSTextView, is NSTextField, is NSTableView, is NSOutlineView: return false
		default: return true
		}
	}

	/// a held action ends (Pitch Bend's key let go)
	private func endHeldAction() {
		guard actionHeldCode != nil else { return }
		actionHeldCode = nil
		actionHeld = nil
		TapTempoFeed.shared.endBend()
	}

	/// true: the key event is this feature's (not passed on)
	func takes(key: String?, code: CGKeyCode, up: Bool, modifiers: UInt, isRepeat: Bool = false) -> Bool {
		guard let key else { return false }
		if !up, modifiers == 0, code == 36 || code == 76 || code == 53 { KeysAnywhere.releaseBox() }	// Return, Enter, Esc
		// a held action's key (Pitch Bend): its repeats taken, whatever the
		// modifiers, and its release ends it, wherever the pointer is
		if code == actionHeldCode {
			if up { endHeldAction() }
			return true
		}
		// Shift-Space: Pause, anywhere, and plain Space with the pointer over
		// the picture (under the action keys' switch), as Option-Delete and
		// Delete clear (the user's choice, 2026-12-10; plain Space anywhere
		// before); Option-Space: Step (Shift-Space before). Taken before the
		// focused control, which could otherwise swallow them (a number box,
		// focused when the window opens, or the playlist; the user's menu
		// audit, 2026-11-18). Held, Pause toggles once; Step keeps stepping.
		let shiftFlag = NSEvent.ModifierFlags.shift.rawValue, optFlag = NSEvent.ModifierFlags.option.rawValue
		if !up, code == 49, modifiers == 0 || modifiers == shiftFlag || modifiers == optFlag {
			if Self.takesSpace(), modifiers != 0 || (Preferences.actionKeys && (Self.pointerOverOutput() || KeysAnywhere.takesSpace())) {
				let m = AppModel.shared
				if modifiers == optFlag {
					m.engine.singleStep()
				} else if !isRepeat {
					m.togglePause()	// (the Properties' Pause chip redraws)
				}
				return true
			}
			// text being edited keeps its space (Option: the no-break
			// space), which the menu's Shift-Space or Option-Space would
			// otherwise take
			if modifiers != 0, NSApp.modalWindow == nil, let text = NSApp.keyWindow?.firstResponder as? NSTextView,
				text.isEditable {
				text.insertText(modifiers == optFlag ? "\u{00A0}" : " ", replacementRange: text.selectedRange())
				return true
			}
		}
		// MIDI Learn mode: Esc ends it (not while text is edited or a key
		// is captured, which keep their Esc)
		if !up, code == 53, modifiers == 0, AppModel.shared.midiLearn, KeyMap.shared.capturing == nil,
			NSApp.modalWindow == nil, !(NSApp.keyWindow?.firstResponder is NSTextView) {
			AppModel.shared.setMidiLearn(false)
			return true
		}
		// MIDI Learn mode: Delete removes the selected mappings (not in a
		// text box or a list, which keep their Delete)
		if !up, code == 51 || code == 117, modifiers == 0, AppModel.shared.midiLearn, !AppModel.shared.mappingSelection.isEmpty,
			NSApp.modalWindow == nil, let w = NSApp.keyWindow,
			!(w.firstResponder is NSTextView || w.firstResponder is NSTableView || w.firstResponder is NSOutlineView) {
			if !isRepeat { AppModel.shared.deleteMappings() }
			return true
		}
		// ← → with a Key Map key held: Bend (the user's request, 2026-12-27),
		// its control pushed down or up while the arrow is held, whatever
		// the pointer is over by then. Before the cue's ← →, just below.
		if code == 123 || code == 124 {
			if up {
				if bend.arrowUp(code) { return true }
			} else if let b = heldTarget {
				if !isRepeat { bend.arrowDown(code, b, NSEvent.ModifierFlags(rawValue: modifiers)) }
				return true
			}
		}
		// Delete (or Forward Delete) with a Key Map key held: its control back
		// to its saved value, as a right-click then (the user's idea,
		// 2026-12-28). Whatever the modifiers, which the hand may still hold
		// from a swipe: Shift-Delete would put the whole patch back. Before
		// the picture's and the lists' Delete.
		if !up, code == 51 || code == 117, heldTarget != nil {
			if !isRepeat { _ = AppModel.shared.resetHeldKeyControl() }
			return true
		}
		// - = [ ] with a Key Map key held: its control's oscillator off, on
		// the beat, and its cycle half or twice as long (the user's idea,
		// 2026-12-28). Before their own actions (the origin and the beat);
		// whatever the modifiers, as Delete; once a press.
		if !up, code != heldCode, let k = HeldOscKey(rawValue: key), let b = heldTarget {
			if !isRepeat { AppModel.shared.heldOscKey(k, b) }
			return true
		}
		// keys of their own over the picture (the user's choices,
		// 2026-12-10), with the action keys' conditions and switch: Delete
		// (or Forward Delete) clears, as Option-Delete does anywhere; Down and
		// Up are Next and Previous Patch (Command-Down, -Up), unless a Key
		// Map key is held (its control's steps, below); Tab is Random Patch
		// (Command-/); Right and Left move the cue (Option-Down, -Up), with
		// Shift ten. Once a press. Before the lists' Delete: a list keeps
		// focus while the pointer goes to the picture, and the pointer wins.
		if !up, let a = Self.pictureKeys[code], !(held != nil && (code == 125 || code == 126)),
			let fire = modifiers == 0 ? a : modifiers == NSEvent.ModifierFlags.shift.rawValue ? a.shifted : nil,
			Self.takesActionKeys() {
			if !isRepeat { fire.perform(AppModel.shared) }
			return true
		}
		// Delete in the Patches or Playlist list: removes the selected patches
		// from it (NoTypeSelect's onDelete; the user's request, 2026-11-25)
		if !up, code == 51 || code == 117, modifiers == 0, NSApp.modalWindow == nil,
			let w = NSApp.keyWindow, w.attachedSheet == nil,
			let remove = NoTypeSelect.deleteAction(for: w.firstResponder) {
			if !isRepeat { remove() }
			return true
		}
		// Shift-Delete: File > Revert to Saved, and Option-Delete: Image >
		// Clear (the user's choices, 2026-12-28; Shift-Delete was Clear from
		// 2026-11-25, plain Delete before, too easily pressed working in the
		// panels). Held, once. While text is being edited they keep their
		// usual jobs, deleting backward a character and a word, which the
		// menu would otherwise take.
		if !up, code == 51, modifiers == shiftFlag || modifiers == optFlag {
			if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
				text.doCommand(by: modifiers == optFlag ? #selector(NSResponder.deleteWordBackward(_:)) : #selector(NSResponder.deleteBackward(_:)))
				return true
			}
			guard NSApp.modalWindow == nil, KeyMap.shared.capturing == nil else { return false }
			if !isRepeat {
				if modifiers == optFlag { AppModel.shared.clear() } else { AppModel.shared.revertToSaved() }
			}
			return true
		}
		// Option-comma and Option-period: Halve and Double Tempo (the user's
		// request, 2026-12-28), anywhere but in a dialog or while the Key
		// Map waits for a key; once a press. Text being edited keeps its
		// character, which the menu would otherwise take, and a key put on
		// a control keeps its hold, which can start with Option down.
		if !up, key == "," || key == ".", modifiers == optFlag, KeyMap.shared.binding(for: key) == nil,
			NSApp.modalWindow == nil, KeyMap.shared.capturing == nil {
			if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
				if let c = NSApp.currentEvent?.characters { text.insertText(c, replacementRange: text.selectedRange()) }
			} else if !isRepeat {
				TapTempoFeed.shared.scaleOrSay(key == "." ? 1 : -1)
			}
			return true
		}
		// ` (the key left of 1, since 2026-12-19, the user's request: it
		// was the cheat sheet's, and this ~ from 2026-12-17, ? from
		// 2026-12-09): View > Show Info Overlay, kept apart from the action
		// keys, as it shows over the picture, anywhere but in a dialog or
		// while the Key Map waits for a key. Held, it toggles once. Text
		// being edited still gets its character, which the menu would
		// otherwise take.
		if KeyCheatSheet.keyCodes.contains(code), modifiers == 0, KeyMap.shared.capturing == nil {
			if up { return false }
			if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
				if let c = NSApp.currentEvent?.characters { text.insertText(c, replacementRange: text.selectedRange()) }
				return true
			}
			guard NSApp.modalWindow == nil else { return false }
			if !isRepeat { AppModel.shared.showInfoOverlay.toggle() }
			return true
		}
		if let taken = cueKeys(key: key, code: code, up: up, modifiers: modifiers) { return taken }
		// (Command-Left and Command-Right stepped the snapshots over the
		// picture until 2026-12-10: removed at the user's request, for
		// Left and Right's cue; File > Snapshots and the Key Map's actions
		// still have them)
		// the Key Map cheat sheet (KeyCheatSheet; the user's requests,
		// 2026-11-22): ~ (Shift and the key left of 1, since 2026-12-19, the
		// user's request; the key alone before), over the picture, shows it;
		// pressed again (anywhere), or Esc, hides it
		let sheet = KeyCheatSheet.shared
		if KeyCheatSheet.keyCodes.contains(code), KeyMap.shared.capturing == nil {
			if up || isRepeat { return sheetKeyTaken }
			sheetKeyTaken = false
			guard modifiers == NSEvent.ModifierFlags.shift.rawValue else { return false }
			if sheet.isShown {
				sheet.hide()
			} else if let view = Self.outputViewUnderPointer() ?? (KeysAnywhere.act() ? KeysAnywhere.sheetView : nil) {
				sheet.show(over: view)
			} else {
				return false
			}
			sheetKeyTaken = true
			return true
		}
		if !up, code == 53, modifiers == 0, sheet.isShown, NSApp.modalWindow == nil {	// Esc
			sheet.hide()
			return true
		}
		if up {
			if held != nil, key == held || code == heldCode {
				held = nil
				return true
			}
			return false
		}
		// ↑ ↓ with a key held: its control steps, as a number box's arrows
		// (the user's request, 2026-11-25), Command's finest step and
		// Shift-Command's end included (taken before the menus' Command-Up
		// and Command-Down, the patches)
		if !up, held != nil, code == 126 || code == 125, let b = heldTarget {
			if let k = KeyStep(NSEvent.ModifierFlags(rawValue: modifiers)) {
				AppModel.shared.keyStep(b, up: code == 126, k)
			}
			return true
		}
		// the held key's repeats, whatever the modifiers: they now scale the
		// swipe (ModifierLadder), and Command plus the repeat mustn't reach
		// the menus (Command-W)
		if held != nil, code == heldCode {	// by key code: Shift turns [ into {
			return true	// key repeat
		}
		// an action key (KeyAction; the user's design, 2026-12-09): on the
		// press, once (its repeats taken, doing nothing), plain, or with
		// Shift where the action has a second (Origin Center's Park); over
		// the picture only, and not the numeric keypad's digits, left free.
		// Tempo Up and Down repeat while held; Pitch Bend lasts until its
		// key is let go (2026-12-17).
		if let a = KeyMap.shared.action(for: key), !Self.keypadCodes.contains(code), Self.takesActionKeys(anywhere: true) {
			let shift = NSEvent.ModifierFlags.shift.rawValue
			let fire: KeyAction? = modifiers == 0 ? a : modifiers == shift ? a.shifted : nil
			if let fire {
				if fire.isHeld {	// until the key's let go (above)
					// the other bend key held too (the beat keys' chord, the user's
					// design, 2026-12-18): Live Offset back to 0, no bend
					let chord = Set([actionHeld, fire]) == Set<KeyAction?>([.pitchBendDown, .pitchBendUp])
					endHeldAction()
					actionHeldCode = code
					if chord {
						TapTempoFeed.shared.zeroLive()
					} else {
						actionHeld = fire
						fire.perform(AppModel.shared)
					}
				} else if !isRepeat || fire.repeats {
					fire.perform(AppModel.shared)
				}
				return true
			}
		}
		// not while the Key Map waits for a key (docked beside the picture,
		// the pointer may be over it): the key is the new one, not a hold
		// a hold starts plain, or with Shift or Option already down (the
		// ladder's coarse and fine steps; the user's report, 2026-11-24:
		// Shift first, then the key, zoomed instead), or Control (Bend's,
		// 2026-12-27), never with Command, which makes the key a shortcut
		guard modifiers & NSEvent.ModifierFlags.command.rawValue == 0, KeyMap.shared.capturing == nil, KeyMap.shared.binding(for: key) != nil else { return false }
		guard Self.pointerOverOutput() || KeysAnywhere.act() else { return false }
		held = key
		heldCode = code
		if let b = KeyMap.shared.binding(for: key) {
			AppModel.shared.showKeyControl(b)	// named on the press, before any swipe
		}
		return true
	}

	/// Whether Space is Pause's here: not in a dialog, nor while the Key Map
	/// waits for a key, nor where a space is typed (a text field other than
	/// a number box, which takes no spaces) or presses something (a focused
	/// button or menu, with Full Keyboard Access).
	private static func takesSpace() -> Bool {
		guard NSApp.modalWindow == nil, KeyMap.shared.capturing == nil,
			let w = NSApp.keyWindow, w.attachedSheet == nil, !w.isSheet else { return false }
		switch w.firstResponder {
		case let text as NSTextView:
			guard text.isFieldEditor, let box = (text.delegate as AnyObject?) as? KeyTextField.Field else { return false }	// via AnyObject: Swift takes the cast from the delegate protocol to fail
			return (box.formatter as? NumberCharsFormatter)?.words != true	// a length has spaces ("2 bars")
		case is NSTableView, is NSSlider:
			return true
		case is NSButton, is NSSegmentedControl, is NSTextField:
			return false
		default:
			return true
		}
	}

	/// the keys that act over the picture whatever the Key Map says:
	/// Delete, Forward Delete, Down, Up, Tab, Right, Left
	private static let pictureKeys: [CGKeyCode: KeyAction] = [51: .clear, 117: .clear, 125: .nextPatch,
		126: .previousPatch, 48: .randomPatch, 124: .cueNext, 123: .cuePrevious]

	/// the numeric keypad's digits and point (never action keys)
	private static let keypadCodes: Set<CGKeyCode> = [65, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]

	/// Whether an action key fires: Settings > Input > Action keys on, the
	/// pointer over the picture or swipe pad, and not in a dialog or sheet,
	/// while text is edited (a number box typing digits), in MIDI Learn mode,
	/// or while the Key Map waits for a key. `anywhere`: over the panels too,
	/// with Settings > Input > Single keys (not pictureKeys: the lists,
	/// sliders and boxes there have uses for the arrows, Tab and Delete).
	private static func takesActionKeys(anywhere: Bool = false) -> Bool {
		guard Preferences.actionKeys, !AppModel.shared.midiLearn, NSApp.modalWindow == nil,
			KeyMap.shared.capturing == nil else { return false }
		if let w = NSApp.keyWindow {
			if w.attachedSheet != nil || w.isSheet { return false }
			if w.firstResponder is NSTextView || w.firstResponder is NSTextField { return false }
		}
		return pointerOverOutput() || (anywhere && KeysAnywhere.act())
	}

	/// the pointer is over a picture (WHRenderView), the swipe pad standing
	/// for it, or the Perform Bar (2026-12-16), in the topmost window under it
	private static func pointerOverOutput() -> Bool { outputViewUnderPointer() != nil }

	/// that picture or swipe pad (the bar's window's, over the bar)
	static func outputViewUnderPointer() -> NSView? {
		let p = NSEvent.mouseLocation
		var n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
		if let sheet = KeyCheatSheet.shared.windowNumber, n == sheet {	// the cheat sheet lets the pointer through
			n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: sheet)
		}
		guard let w = NSApp.window(withWindowNumber: n), let content = w.contentView else { return nil }
		var v = content.hitTest(w.convertPoint(fromScreen: p))	// hitTest takes its superview's (the window's) coordinates
		while let view = v {
			if view is WHRenderView || view is SwipePadView { return view }
			v = view.superview
		}
		return PerformBarAreaView.under(p, in: w)?.output
	}
}

/// Settings > Input > Single keys: Anywhere in Whorld (the user's request,
/// 2026-12-28; off at first). The Key Map's holds and action keys, Space and
/// ~ work with the pointer over the panels too, docked or floating, except
/// while something is typed. Not in Settings, dialogs or popovers, nor while
/// the Key Map waits for a key. Return and Esc then leave the box they're
/// typed in, which would otherwise go on taking the keys.
@MainActor
enum KeysAnywhere {
	/// a single key acts now, wherever the pointer is
	static func act() -> Bool {
		guard let w = NSApp.keyWindow, reaches(w) else { return false }
		return !(w.firstResponder is NSText || w.firstResponder is NSTextField)
	}

	/// the setting is on, and the window is one it covers: the main one, a
	/// panel's, or a picture's
	private static func reaches(_ w: NSWindow) -> Bool {
		guard Preferences.keysAnywhere, NSApp.modalWindow == nil, KeyMap.shared.capturing == nil,
			w.attachedSheet == nil, !w.isSheet else { return false }
		return w === AppModel.shared.mainWindow || PanelID.allCases.contains { AppModel.shared.panelWindow($0) === w }
			|| output(in: w) != nil
	}

	/// Space too, but a button focused with Keyboard Navigation keeps it
	static func takesSpace() -> Bool {
		guard act(), let w = NSApp.keyWindow, let r = w.firstResponder else { return false }
		return !NSApp.isFullKeyboardAccessEnabled || r === w || r is NSTableView || r is NSSlider || r is WHRenderView
	}

	/// what ~ covers: the picture or swipe pad in the main window, or the detached picture
	static var sheetView: NSView? {
		if let w = AppModel.shared.mainWindow, w.isVisible, !w.isMiniaturized, let v = output(in: w) { return v }
		return NSApp.keyWindow.flatMap(output)
	}

	private static func output(in w: NSWindow) -> NSView? {
		func find(_ v: NSView) -> NSView? {
			if v is WHRenderView || v is SwipePadView { return v }
			for s in v.subviews { if let f = find(s) { return f } }
			return nil
		}
		return w.contentView.flatMap(find)
	}

	/// Return, Enter or Esc in a box: once the box has had the key (and
	/// applied what's typed, or dropped it), the box is left
	static func releaseBox() {
		guard let w = NSApp.keyWindow, reaches(w), let editor = w.firstResponder as? NSTextView,
			editor.isFieldEditor, !editor.hasMarkedText() else { return }
		let box = editor.delegate as AnyObject?
		DispatchQueue.main.async {
			guard w.firstResponder === editor, editor.delegate as AnyObject? === box else { return }	// not one it went on to
			w.makeFirstResponder(nil)
		}
	}

	/// A window that opens gives its first box the focus by itself, which
	/// would take the keys: left again, unless a click put it there
	static func watchWindows() {
		guard opened == nil else { return }
		opened = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
			let w = note.object as? NSWindow
			MainActor.assumeIsolated {
				guard let w, !seen.contains(w), reaches(w) else { return }
				seen.add(w)
				let e = NSApp.currentEvent
				if e?.type == .leftMouseDown, e?.window === w { return }
				DispatchQueue.main.async {
					if let editor = w.firstResponder as? NSTextView, editor.isFieldEditor { w.makeFirstResponder(nil) }
				}
			}
		}
		closed = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
			let w = note.object as? NSWindow
			MainActor.assumeIsolated { seen.remove(w) }
		}
	}
	private static var opened: Any?, closed: Any?
	private static let seen = NSHashTable<NSWindow>.weakObjects()
}

/// The keys that work a held key's oscillator (AppModel.heldOscKey)
enum HeldOscKey: String {
	case off = "-", onBeat = "=", shorter = "[", longer = "]"
}

/// Bend (the user's request, 2026-12-27): Pitch Bend for any control in the
/// Key Map. With its key held over the picture, a swipe with Control, or ←
/// → held, pushes the control away from its value; let go of the key (or
/// the arrow) and it springs back over a quarter beat (whorld::Bender). It
/// sits on top of the patch, as modulation does: nothing is edited, and
/// there's nothing to undo. Once a hold has bent, all its swipes bend, so
/// letting go of Control first doesn't leave a change behind. With no key
/// held, Control bends what a swipe there moves, Zoom, until it's let go.
@MainActor
final class Bend {
	// Settings > Input > Bend (the user's request, 2026-12-27)
	static let arrowKey = "Input_fBendArrow", glideKey = "Input_fBendGlide", outKey = "Input_fBendGlideOut"
	static let arrowDefault = 20.0, glideDefault = 0.25, outDefault = 0.0
	/// the choices in Settings: percent of the range, and beats
	static let arrowChoices: [Double] = [5, 10, 20, 30, 50, 100]
	static let glideChoices: [(Double, String)] = [(0, "At once"), (0.125, "1/8 beat"), (0.25, "1/4 beat"),
		(0.5, "1/2 beat"), (1, "1 beat"), (2, "2 beats"), (4, "4 beats"), (8, "8 beats")]
	/// how far an arrow pushes, of the slider's travel, times the modifiers' step
	static var arrowAmount: Double {
		let v = UserDefaults.standard.double(forKey: arrowKey)
		return (v > 0 ? min(v, 100) : arrowDefault) / 100
	}
	/// how long a control takes to spring back; 0: at once
	static var glideBeats: Double { beats(glideKey, glideDefault) }
	/// how long an arrow's push takes to get there; 0: at once. Swipes don't
	/// glide out: the hand sets their pace, and a glide would only lag it.
	static var outBeats: Double { beats(outKey, outDefault) }
	private static func beats(_ key: String, _ fallback: Double) -> Double {
		guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
		return min(max(UserDefaults.standard.double(forKey: key), 0), 16)
	}

	private var binding: KeyBinding?
	private var isZoom = false	// no key: Control alone holds it
	private var swiped = 0.0	// the swipes' part of the offset, slider travel
	private var pushed = 0.0	// the arrow's
	private var arrows: [CGKeyCode: Double] = [:]	// the arrows down, and how far each pushes
	private var latest: CGKeyCode = 0
	private var timer: Timer?
	private var lastWheel = Date.distantPast	// the last wheel event of a bend, or of the swipe that made it

	var isOn: Bool { binding != nil }

	/// A swipe or the wheel over the picture; true if it was Bend's.
	/// `target`: the held key's control, if any; `delta` up positive.
	func wheel(_ target: KeyBinding?, by delta: Double, control: Bool) -> Bool {
		let now = Date()
		if !isOn {
			// the rest of a swipe whose bend has ended does nothing: it would
			// zoom, and that would stay
			if target == nil, now.timeIntervalSince(lastWheel) < 0.15 {
				lastWheel = now
				return true
			}
			guard control else { return false }
			guard start(target) else { return true }	// it can't bend: nothing moves
		}
		lastWheel = now
		guard let b = binding else { return true }
		let room = AppModel.shared.bendRoom(b)
		swiped = min(max(swiped + delta * b.speed, room.lowerBound), room.upperBound)	// so turning back acts at once
		apply(glideBeats: arrows.isEmpty ? 0 : WHBendKeepGlide)	// an arrow's push may be on its way
		return true
	}

	func arrowDown(_ code: CGKeyCode, _ target: KeyBinding, _ flags: NSEvent.ModifierFlags) {
		guard isOn || start(target) else { return }
		arrows[code] = (code == 124 ? 1 : -1) * Self.arrowAmount * ModifierLadder.factor(flags) * target.speed
		latest = code
		pushed = arrows[code] ?? 0
		apply(glideBeats: Self.outBeats)
	}

	/// true: the arrow was pushing
	func arrowUp(_ code: CGKeyCode) -> Bool {
		guard arrows.removeValue(forKey: code) != nil else { return false }
		if code == latest, let other = arrows.first {	// the other's still down
			latest = other.key
			pushed = other.value
			apply(glideBeats: Self.outBeats)
		} else if arrows.isEmpty {
			pushed = 0
			apply(glideBeats: Self.glideBeats)
		}
		return true
	}

	/// let go: back to the control's own value
	func end() {
		timer?.invalidate()
		timer = nil
		guard let b = binding else { return }
		swiped = 0
		pushed = 0
		arrows = [:]
		apply(glideBeats: Self.glideBeats)
		binding = nil
		isZoom = false
	}

	private func start(_ target: KeyBinding?) -> Bool {
		let b = target ?? KeyBinding("", "Zoom")
		guard AppModel.shared.canBend(b) else {
			AppModel.shared.showCannotBend(b)
			return false
		}
		binding = b
		isZoom = target == nil
		// a key-up can be missed (OutputKeys.heldTarget), and Control has
		// none: ask the keyboard, so nothing stays bent
		let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
			MainActor.assumeIsolated {
				let bend = AppModel.shared.outputKeys.bend
				if bend.isZoom {
					if !NSEvent.modifierFlags.contains(.control) { bend.end() }
				} else {
					_ = AppModel.shared.outputKeys.heldTarget	// ends it, if the key is up
				}
			}
		}
		RunLoop.main.add(t, forMode: .common)
		timer = t
		return true
	}

	private func apply(glideBeats: Double) {
		guard let b = binding else { return }
		AppModel.shared.bend(b, by: swiped + pushed, glideBeats: glideBeats)
	}
}

/// A click into a number box selects its number, ready to type over (the
/// user's request, 2026-11-18): the panels' boxes and the dialogs' and
/// Settings' number fields alike. Only the click that starts editing: a
/// click in a box already being edited places the caret, to change part
/// of it. A field holding text that isn't a number (a name) is left alone.
/// On the press (the user's request, 2026-11-27: it came after the button
/// came up): the panels' boxes (KeyTextField.Field) select themselves; a
/// plain click on another number field in the key window is taken here,
/// the field focused and its number selected, and not passed on (AppKit
/// would put the caret where the button comes up). Other clicks that start
/// editing a number are selected after the click, as before.
@MainActor
enum NumberBoxSelect {
	private static var monitor: Any?

	static func install() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
			if MainActor.assumeIsolated({ selectOnPress(e) }) { return nil }
			let before = MainActor.assumeIsolated { editedField(in: e.window) }
			let window = e.window
			// after the click's own handling: the text field tracks the mouse
			// until it's up, then places the caret, so not while tracking
			// (the main queue would run there), only back in the default mode
			RunLoop.main.perform(inModes: [.default]) {
				MainActor.assumeIsolated {
					guard let field = editedField(in: window), field !== before,
						let editor = field.currentEditor(), isNumber(field.stringValue) else { return }
					editor.selectAll(nil)
				}
			}
			return e
		}
	}

	/// a plain click on a number field not being edited, in the key window:
	/// focused and selected now; true if it was
	private static func selectOnPress(_ e: NSEvent) -> Bool {
		guard e.clickCount == 1, e.modifierFlags.intersection([.shift, .option, .command, .control]).isEmpty,
			let w = e.window, w.isKeyWindow, let content = w.contentView?.superview,
			let field = textField(at: content.hitTest(content.convert(e.locationInWindow, from: nil))),
			!(field is KeyTextField.Field),	// they do it themselves
			field.isEditable, field.isEnabled, field.currentEditor() == nil, isNumber(field.stringValue),
			w.makeFirstResponder(field), let editor = field.currentEditor() else { return false }
		editor.selectAll(nil)
		return true
	}

	/// the text field at a click: the hit view or one just around it
	private static func textField(at hit: NSView?) -> NSTextField? {
		var v = hit
		for _ in 0..<3 {
			if let f = v as? NSTextField { return f }
			v = v?.superview
		}
		return nil
	}

	/// the text field the window is editing now, if any
	private static func editedField(in window: NSWindow?) -> NSTextField? {
		guard let text = window?.firstResponder as? NSTextView, text.isFieldEditor else { return nil }
		return text.delegate as? NSTextField
	}

	private static func isNumber(_ s: String) -> Bool {
		let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
		return !t.isEmpty && (Double(t) != nil || NumberField.fraction(t) != nil)
	}
}

/// A click on something that isn't a control (a panel's background, a
/// label, the picture) takes the focus away from the control that had it,
/// leaving none (the user's request, 2026-11-24); AppKit leaves it where it
/// was. Checked when the button comes up, once the click has been handled:
/// a click that gave something focus (another box, a slider, a Properties
/// row), or landed in the focused control or on any AppKit control (a
/// button or stepper beside a box), leaves the focus alone.
@MainActor
enum ClickAway {
	private static var monitor: Any?
	private static var pending: (window: NSWindow, before: NSResponder, point: NSPoint, onControl: Bool)?
	/// set by SwiftUI views that take focus with a tap gesture (the
	/// Properties rows), which the responder chain doesn't show
	static var claimed = false

	static func install() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { e in
			MainActor.assumeIsolated {
				if e.type == .leftMouseDown { down(e) } else { up() }
			}
			return e
		}
	}

	private static func down(_ e: NSEvent) {
		pending = nil
		claimed = false
		guard let w = e.window, let before = w.firstResponder, before !== w,
			let content = w.contentView?.superview else { return }
		let p = e.locationInWindow
		pending = (w, before, p, isControl(content.hitTest(content.convert(p, from: nil))))
	}

	private static func up() {
		guard let c = pending else { return }
		pending = nil
		// after SwiftUI's tap gestures, which end on this mouse-up
		DispatchQueue.main.async {
			MainActor.assumeIsolated {
				guard !claimed, !c.onControl, c.window.firstResponder === c.before else { return }
				if let v = focusedView(c.before), !isSwiftUI(v),
					v.convert(v.bounds, to: nil).contains(c.point) { return }	// in the focused control
				c.window.makeFirstResponder(nil)
			}
		}
	}

	/// the view that shows the focus: a text field for its field editor
	private static func focusedView(_ r: NSResponder) -> NSView? {
		if let t = r as? NSTextView, t.isFieldEditor { return t.delegate as? NSView ?? t }
		return r as? NSView
	}

	/// SwiftUI's own views (a hosting view and what's inside it), which
	/// take clicks for gestures as well as controls
	private static func isSwiftUI(_ v: NSView) -> Bool {
		let name = NSStringFromClass(type(of: v))
		return name.contains("SwiftUI") || name.contains("Hosting")
	}

	/// an AppKit control, text, table or other view that takes focus, at
	/// the click or around it (not a plain label)
	private static func isControl(_ hit: NSView?) -> Bool {
		var v = hit
		while let view = v {
			if let field = view as? NSTextField, !field.isEditable, !field.isSelectable {
				// a label: not a control
			} else if view is NSControl || view is NSText || view is NSTableView || view is NSScroller {
				return true
			} else if !isSwiftUI(view), view.acceptsFirstResponder {
				return true
			}
			v = view.superview
		}
		return false
	}
}

/// The View menu is Whorld's own, after Audio (WhorldCommands, the user's
/// choice, 2026-11-18); SwiftUI keeps the standard one after Edit even with
/// its groups emptied (it holds a separator), so that one is taken out of
/// the menu bar whenever SwiftUI builds or rebuilds it.
@MainActor
enum StandardViewMenu {
	private static var observer: Any?

	static func removeWhenAdded() {
		remove()
		guard observer == nil, let bar = NSApp.mainMenu else { return }
		observer = NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification,
			object: bar, queue: .main) { _ in
			MainActor.assumeIsolated { remove() }
		}
	}

	/// a View menu with nothing in it but separators
	private static func remove() {
		guard let bar = NSApp.mainMenu else { return }
		for item in bar.items where item.title == "View" {
			if let sub = item.submenu, sub.items.allSatisfy(\.isSeparatorItem) {
				bar.removeItem(item)
			}
		}
	}
}

/// Keys that do what a menu item does, besides the item's own shortcut: the
/// Windows Whorld keys where the menu shows a Mac one (the F-keys need fn
/// on a Mac keyboard; laptops have no Forward Delete), and macOS's usual
/// full-screen key. Not shown in the menus; listed in Help.
@MainActor
enum SecondKeys {
	private typealias Mods = NSEvent.ModifierFlags
	private static let none: UInt = 0
	private static let cmd = Mods.command.rawValue
	private static let ctrlCmd = Mods([.control, .command]).rawValue

	/// true: the key was one of these, and its command ran
	static func perform(code: UInt16, modifiers: UInt) -> Bool {
		guard NSApp.modalWindow == nil else { return false }	// a dialog is up
		let m = AppModel.shared
		let e = m.engine
		// the function keys, Windows Whorld's plain keys, only while
		// Settings > Input > Function keys is on (the user's request,
		// 2026-11-24: plain keys shouldn't change the picture unawares)
		let fKeys: Set<UInt16> = [103, 97, 98, 96, 120, 99, 118, 101, 100]
		if fKeys.contains(code), modifiers == none, !Preferences.functionKeys { return false }
		switch (code, modifiers) {
		case (103, none): m.toggleFullScreen()	// F11, Windows' full screen
		case (3, ctrlCmd): m.toggleFullScreen()	// Ctrl-Cmd-F, macOS's (Cmd-F in the menu)
		case (117, cmd): m.clear()	// Cmd-Forward Delete, Windows' Ctrl+Delete (Option-Delete in the menu)
		case (97, none): m.toggleFill()	// F6 (Cmd-1)
		case (98, none): m.toggleOutline()	// F7 (Cmd-2)
		case (96, none): m.toggle(.mirror)	// F5 (Cmd-4)
		case (120, none): m.toggle(.loopHue)	// F2 (Cmd-9)
		case (99, none): m.rotateHue()	// F3 (Cmd-8)
		case (118, none): m.toggle(.invertColor)	// F4 (Cmd-7)
		case (101, none): m.randomPhase()	// F9 (Cmd-0)
		case (100, none): m.toggleXRay()	// F8 (Cmd-3), Whorld V1's X-Ray key
		default: return false
		}
		return true
	}
}
