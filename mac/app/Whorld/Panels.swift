// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

import SwiftUI
import Combine

// Panels ported from the Windows panes: Parameters (ParamsBar,
// ParamsRowDlg), Master (MasterBar, MasterRowDlg), Globals (GlobalsBar,
// GlobalsRowDlg) and Properties (the main properties). The slider and
// edit-box math comes from the engine (WHControls).

// MARK: Components

/// The modifier ladder (the user's request, 2026-11-24): each modifier
/// means the same everywhere, on every slider and number box, with the
/// arrow keys, a swipe and the mouse wheel alike. Command finest, Option
/// fine, none normal, Shift coarse, as multiples of the control's normal
/// step; Command-Shift with an arrow goes to the end of the range.
/// Settings > Input > Modifier steps sets the multiples, from the choices
/// below (so they stay in order), and how big an arrow key's normal step is.
enum ModifierLadder {
	static let finestKey = "Input_fLadderFinest"
	static let fineKey = "Input_fLadderFine"
	static let coarseKey = "Input_fLadderCoarse"
	static let normalKey = "Input_fLadderNormal"
	static let defaults: (finest: Double, fine: Double, coarse: Double, normal: Double) = (0.1, 1.0 / 3, 3, 1)
	/// the choices in Settings (value, title)
	static let finestChoices: [(Double, String)] = [(0.01, "1/100"), (1.0 / 30, "1/30"), (0.1, "1/10"), (0.2, "1/5")]
	static let fineChoices: [(Double, String)] = [(0.2, "1/5"), (0.25, "1/4"), (1.0 / 3, "1/3"), (0.5, "1/2")]
	static let coarseChoices: [(Double, String)] = [(2, "2"), (3, "3"), (5, "5"), (10, "10")]
	/// an arrow key's normal step, as a multiple of 1% of a slider's range
	/// (or a box's increment)
	static let normalChoices: [(Double, String)] = [(0.5, "0.5%"), (1, "1%"), (2, "2%")]

	private static func read(_ key: String, _ fallback: Double) -> Double {
		let v = UserDefaults.standard.double(forKey: key)
		return v > 0 ? v : fallback
	}
	static var finest: Double { read(finestKey, defaults.finest) }
	static var fine: Double { read(fineKey, defaults.fine) }
	static var coarse: Double { read(coarseKey, defaults.coarse) }
	static var normal: Double { read(normalKey, defaults.normal) }

	/// a swipe's or the wheel's multiple for these modifiers (Command-Shift:
	/// coarse). Not the arrows' normal step: swipes and the wheel have their
	/// own speed (Trackpad sensitivity). Control isn't a step: over the
	/// picture it makes a swipe a Bend (OutputKeys, 2026-12-27).
	static func factor(_ flags: NSEvent.ModifierFlags) -> Double {
		switch flags.intersection([.shift, .command, .option]) {
		case [.command]: return finest
		case [.option]: return fine
		case [.shift], [.shift, .command]: return coarse
		default: return 1
		}
	}
}

/// How far an arrow key, or one step of a swipe or the wheel, moves a slider
/// or number box: a multiple of the control's normal step (1% of a
/// slider's range, and its number box's the same; a box without a slider,
/// its own increment), from the modifiers (ModifierLadder), or to the end.
/// `init(flags)` is an arrow key's, with the normal step's setting.
enum KeyStep: Equatable {
	case by(Double)
	case end

	init?(_ flags: NSEvent.ModifierFlags) {
		let n = ModifierLadder.normal
		switch flags.intersection([.shift, .command, .option, .control]) {
		case []: self = .by(n)
		case [.command]: self = .by(n * ModifierLadder.finest)
		case [.option]: self = .by(n * ModifierLadder.fine)
		case [.shift]: self = .by(n * ModifierLadder.coarse)
		case [.shift, .command]: self = .end
		default: return nil
		}
	}

	/// the multiple of the normal step (1 for .end, which isn't a step)
	var scale: Double {
		if case .by(let f) = self { return f }
		return 1
	}

	/// base moved `direction` steps of `size` (scaled), on a grid of 1200ths
	/// of a step, so repeated steps of every ladder choice (thirds, quarters,
	/// tenths, hundredths, and halves of them) gather no rounding error
	func apply(_ base: Double, size: Double, direction: Int) -> Double {
		let grid = size / 1200
		return ((base / grid).rounded() + (Double(direction) * scale * 1200).rounded()) * grid
	}
}

/// Swipes and wheels in normal steps: a wheel click is ten, a swipe one per
/// `pointsPerStep` (times Settings > Input > Trackpad sensitivity), then
/// scaled by the modifiers. On a slider with its width at 200 points, a
/// plain swipe across a tenth of it covers the whole range, as calibrated
/// by the user (2026-11-20).
enum SwipeSteps {
	static let perWheelClick = 10.0
	static let pointsPerStep = 0.2
}

/// Two-finger trackpad swipes and mouse wheels on sliders and edit boxes
/// (new in the Mac port): with the pointer over a slider, a sideways swipe
/// (or rolling the wheel) moves it; over an edit box, a swipe up or down (or
/// the wheel) steps its value. A swipe belongs to the control under the
/// pointer when it begins, and only if it goes along that control's axis;
/// any other swipe scrolls as usual, even when scrolling brings a control
/// under the pointer. A wheel has no begin and end, so wheel clicks less
/// than `wheelGap` apart make one turn, which belongs to what was under the
/// pointer at its first click in the same way. The value doesn't coast
/// after the fingers lift.
@MainActor
enum TrackpadSwipe {
	enum Axis { case horizontal, vertical }

	/// Finger travel along the axis, right or up positive, in points
	struct Travel {
		let points: Double
		let first: Bool		// the swipe's first adjustment
	}

	private static weak var candidate: NSView?	// under the pointer as the swipe began
	private static weak var owner: NSView?		// adjusting with this swipe
	private static var beganPassedOn = false	// the scroll view saw the swipe begin
	private static var monitor: Any?
	// mouse wheels
	private static weak var wheelOwner: NSView?	// adjusting with this turn of the wheel
	private static var wheelTurnStarts = false	// this wheel click starts a turn
	private static var lastWheel: TimeInterval = 0
	/// wheel clicks closer than this are one turn
	static let wheelGap: TimeInterval = 0.5

	/// A turn of a mouse wheel: clicks up (away from you) positive, or
	/// down; fractions accumulate. `first`: the turn's first click here.
	struct Wheel {
		let clicks: Double
		let first: Bool
	}

	private static func isWheel(_ e: NSEvent) -> Bool {
		!e.hasPreciseScrollingDeltas && e.phase.isEmpty && e.momentumPhase.isEmpty
	}

	/// Starts watching for the start of each swipe (once; any control may call it).
	static func install() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
			if isWheel(e) {	// a mouse wheel: a pause starts a new turn, with no owner yet
				wheelTurnStarts = e.timestamp - lastWheel > wheelGap
				if wheelTurnStarts {
					wheelOwner = nil
				}
				lastWheel = e.timestamp
			}
			if e.phase.contains(.began) || e.phase.contains(.mayBegin) {	// a new swipe: no owner yet
				candidate = nil
				owner = nil
				beganPassedOn = false
			}
			return e
		}
	}

	/// For a control's scrollWheel: a mouse wheel's clicks if the control
	/// takes this event (the turn began on it), or nil.
	static func wheel(_ e: NSEvent, for view: NSView) -> Wheel? {
		guard isWheel(e) else { return nil }
		var first = false
		if wheelTurnStarts {	// the turn's first click: this control's
			wheelOwner = view
			wheelTurnStarts = false
			first = true
		}
		guard wheelOwner === view else { return nil }	// began elsewhere: scroll
		let dy = Double(e.scrollingDeltaY), dx = Double(e.scrollingDeltaX)
		let d = dy != 0 ? dy : dx	// a wheel turned with Shift scrolls sideways
		return Wheel(clicks: e.isDirectionInvertedFromDevice ? -d : d, first: first)
	}

	/// For a control's scrollWheel: the travel if the control takes this
	/// event, or nil to pass it on (super.scrollWheel). A zero travel means
	/// take the event but don't change anything.
	static func travel(_ e: NSEvent, for view: NSView, axis: Axis) -> Travel? {
		guard e.hasPreciseScrollingDeltas else { return nil }	// a mouse wheel
		if !e.momentumPhase.isEmpty {	// coasting after the fingers lift
			return owner === view ? Travel(points: 0, first: false) : nil
		}
		if e.phase.contains(.began) {
			candidate = view
		}
		if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
			// the scroll view gets the end if it got the beginning
			return owner === view && !beganPassedOn ? Travel(points: 0, first: false) : nil
		}
		let dx = Double(e.scrollingDeltaX), dy = Double(e.scrollingDeltaY)
		var first = false
		if owner !== view {
			guard candidate === view else { return nil }	// began elsewhere: scroll
			if dx == 0 && dy == 0 {	// no direction yet
				if e.phase.contains(.began) { beganPassedOn = true }
				return nil
			}
			let along = axis == .horizontal ? abs(dx) > abs(dy) : abs(dy) > abs(dx)
			guard along else {	// across the control: scroll
				candidate = nil
				if e.phase.contains(.began) { beganPassedOn = true }
				return nil
			}
			owner = view
			first = true
		}
		// with natural scrolling the deltas follow the fingers; otherwise they're reversed
		let inverted = e.isDirectionInvertedFromDevice
		let points = axis == .horizontal ? (inverted ? dx : -dx) : (inverted ? -dy : dy)
		return Travel(points: points, first: first)
	}
}

/// An edit box: shows the formatted value, and on Return or losing focus
/// parses what was typed, if anything was, as CNumEdit does (it commits only
/// if GetModify). Committing unedited text would round the value to what's
/// shown, and a panel's first field loses focus whenever another window
/// opens. While it has focus, the up and down arrows step the value (see
/// KeyStep), which does what Windows' spin buttons do; right-clicking it
/// restores `defaultValue`.
struct NumberField: View {
	let value: Double
	let format: (Double) -> String
	let parse: (String) -> Double
	let commit: (Double) -> Void
	/// the arrow keys: (value, +1 or -1, step) -> new value, clamped; .end isn't passed
	var step: ((Double, Int, KeyStep) -> Double)? = nil
	var lo: Double? = nil	// where Command-Shift-Down goes, if the range has an end there
	var hi: Double? = nil
	var defaultValue: Double? = nil
	var width: CGFloat = NumberField.standardWidth
	/// also takes a fraction, such as 1/3 (Mac addition: the Modulation
	/// window's lengths); `parse` then gets it as typed (see fraction)
	var fractions = false
	/// greyed, still editable: a value that does nothing now (Pulse Width
	/// without the Pulse wave; the user's request, 2026-11-23)
	var dimmed = false
	/// what a double-click does, if anything (Amplitude's: OscMedium;
	/// Frequency's: AppModel.toggleOscBeat)
	var onDoubleClick: (() -> Void)? = nil
	/// what a right-click does instead of `defaultValue`, if anything
	var onReset: (() -> Void)? = nil
	/// a box that shows words (a length on the beat, "2 bars"): reads what's
	/// typed, nil if it can't. Its swipes take a tenth as many steps.
	var words: ((String) -> Double?)? = nil
	/// its tip, while the box shows its whole value
	var tip: String? = nil

	/// a fraction as typed, "1/3" or "3/2", or nil
	static func fraction(_ t: String) -> Double? {
		let parts = t.split(separator: "/", omittingEmptySubsequences: false)
		guard parts.count == 2, let n = Double(parts[0]), let d = Double(parts[1]), d != 0 else { return nil }
		return n / d
	}

	/// fits nine characters in the box's font (the user's request,
	/// 2026-11-18: was ten, 96 points): every value a slider sets (the
	/// longest, "-179.64", "10000.00") and 99.5% of those the sample
	/// patches show; a longer one scrolls in the box
	static let standardWidth: CGFloat = width(characters: 9)

	/// a box that fits so many characters in its font, with the bezel's
	/// and the text's margins (17 points, measured) and a little to spare
	static func width(characters n: Int) -> CGFloat {
		let digit = ("0" as NSString).size(withAttributes: [.font: font]).width
		return ceil(CGFloat(n) * digit) + 20
	}
	static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
	static let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width

	/// the characters a box this wide holds (the inverse of width(characters:))
	static func characters(fitting width: CGFloat) -> Int {
		max(Int((width - 20) / digitWidth), 1)
	}

	/// A number as text, rounded to fewer decimals until it fits in `n`
	/// characters (a narrowed box, FormFit; the user's request, 2026-11-22).
	/// Anything else (an exponent, too many whole digits) is left as it is,
	/// to scroll in the box, with the whole value in its tip.
	static func rounded(_ s: String, toFit n: Int) -> String {
		guard s.count > n, !s.contains("e"), let dot = s.firstIndex(of: "."), let v = Double(s) else { return s }
		var d = s.distance(from: dot, to: s.endIndex) - 1 - (s.count - n)
		while d >= 0 {
			var t = String(format: "%.*f", d, v)
			if t.hasPrefix("-"), Double(t) == 0 { t.removeFirst() }	// no "-0.00"
			if t.count <= n { return t }
			d -= 1
		}
		return s
	}

	var body: some View {
		KeyTextField(value: value, format: format, parse: parse, commit: commit,
			step: step, lo: lo, hi: hi, defaultValue: defaultValue, fractions: fractions, dimmed: dimmed,
			onDoubleClick: onDoubleClick, onReset: onReset, words: words, tip: tip)
			.frame(width: width, height: 22)
	}
}

/// A parameter's value (any column, or its global) as its edit box shows it:
/// always three decimals, so the digits keep their places as it changes
/// (the user's request, 2026-11-20; Windows shows %g, Controls::FormatValue).
/// A value with more digits than that (from a patch, or typed) shows as it
/// did before, as Windows does (%g; the user's clarification, 2026-11-20).
/// In the control's edit units, as FormatValue: value / editScale (Rotate
/// Speed and Skew Angle are radians, shown in degrees).
/// A number shown without trailing zeros: 100.00 as 100, 95.50 as 95.5
/// (the design audit, 2026-11-24: Master showed 100, 100.00, 95.00 and 0.0
/// side by side). The precision kept is the format's; typing is unchanged.
func trimmedZeros(_ s: String) -> String {
	guard s.contains("."), !s.lowercased().contains("e") else { return s }
	var t = s
	while t.hasSuffix("0") { t.removeLast() }
	if t.hasSuffix(".") { t.removeLast() }
	return t == "-0" ? "0" : t
}

/// a Master control's value as shown (Windows' format, without trailing zeros)
/// Rings at its maximum, 1000, is no limit, and shows as ∞ (the user's
/// request, 2026-12-22); patches, MIDI and OSC still have it as 1000.
func masterText(_ i: Int, _ v: Double) -> String {
	if i == MasterProp.rings.rawValue, v.rounded() >= WHControls.masterControl(i).editMax { return "∞" }
	return trimmedZeros(WHControls.formatMaster(i, value: v))
}

/// Hue in degrees, to a tenth, without trailing zeros
func hueText(_ v: Double) -> String { trimmedZeros(String(format: "%.1f", v)) }

func paramText(_ v: Double, _ ci: WHControlInfo) -> String {
	let g = WHControls.format(v, control: ci)	// Windows' %g
	if g.contains("e") { return g }	// very large or small
	if let dot = g.firstIndex(of: "."), g.distance(from: dot, to: g.endIndex) - 1 > 3 { return g }
	let s = String(format: "%.3f", v / ci.editScale)
	return s == "-0.000" ? "0.000" : s
}

/// An edit box's arrow keys for a control with a stepper increment
/// (fSpinDelta), clamped to its edit range if it has one, as CNumEdit::AddSpin.
/// An extra oscillator's column (the user's request, 2026-12-08): its
/// Amplitude in its control's units (a master property's as its box shows
/// them, with a step of 1% of its range; a global's as a parameter's
/// Amplitude; Hue's in degrees), Frequency and Pulse Width as a parameter's
func oscControl(_ owner: WHOscOwner, _ index: Int, _ prop: WHParamProperty) -> WHControlInfo {
	switch prop {
	case .freq: return WHControls.paramControl(0, column: 2)
	case .PW: return WHControls.paramControl(0, column: 3)
	default:
		switch owner {
		case .master:
			var ci = WHControls.masterControl(index)
			ci.editClamp = false	// amplitude: any size, either sign
			ci.spinDelta = (ci.editMax - ci.editMin) / 100
			return ci
		case .global:
			return WHControls.paramControl(index, column: 1)
		default:
			return WHControlInfo(rangeMin: 0, rangeMax: 360, defaultPos: 0, pageSize: 36, editScale: 1, editPrecision: 1,
				editMin: -360, editMax: 360, editClamp: false, spinDelta: 1)
		}
	}
}

func spinStep(_ ci: WHControlInfo) -> (Double, Int, KeyStep) -> Double {
	{ v, d, k in
		var x = k.apply(v, size: ci.spinDelta, direction: d)
		if abs(x) < 1e-10 { x = 0 }	// as AddSpin: infinitesimal is zero
		if ci.editClamp.boolValue { x = min(max(x, ci.editMin), ci.editMax) }
		return x
	}
}

/// A Master row's arrow keys, for its slider and edit box alike: steps in
/// slider positions (normal: 1% of the range), but a step is never smaller
/// than the last digit the edit box shows (for Hue Span, Canvas, Copies and
/// Spread one position is one whole unit, so a fraction of one would change
/// nothing you can see), and the result is rounded to that digit.
func masterStep(_ i: Int, _ ci: WHControlInfo, _ v: Double, _ d: Int, _ k: KeyStep) -> Double {
	let p = WHControls.masterPosition(i, value: v)
	let digits = ci.editPrecision >= 0 ? Double(ci.editPrecision) : nil
	// the value of the shown last digit: the box shows value / editScale,
	// except Damping, shown inverted as a percentage, editScale - value * editScale
	// (Controls::FormatMaster)
	let inverted = i == MasterProp.damping.rawValue
	let unit = digits.map { inverted ? pow(10, -$0) / ci.editScale : pow(10, -$0) * ci.editScale }
	let lo = Double(ci.rangeMin), hi = Double(ci.rangeMax)
	var pos = min(max(k.apply(p, size: max((hi - lo) / 100, 1), direction: d), lo), hi)
	var x = WHControls.masterValue(i, position: pos)
	if let unit {
		x = (x / unit).rounded() * unit
		if abs(x - v) < unit / 2 {	// too small to show: the next shown value that way
			let next = v + Double(d) * unit
			pos = WHControls.masterPosition(i, value: next)
			if pos.isFinite, pos >= lo - 1e-9, pos <= hi + 1e-9 { x = next }
		}
	}
	return x
}

/// A number box for a slider's control (a parameter's Value or Global):
/// steps in the slider's positions, so it moves as its slider does
/// (normal: 1% of the range), clamped to the slider
func sliderStep(_ ci: WHControlInfo, norm: @escaping (Double) -> Double, denorm: @escaping (Double) -> Double) -> (Double, Int, KeyStep) -> Double {
	{ v, d, k in
		let lo = Double(ci.rangeMin), hi = Double(ci.rangeMax)
		let pos = min(max(k.apply(norm(v), size: max((hi - lo) / 100, 1), direction: d), lo), hi)
		var x = denorm(pos)
		if abs(x) < 1e-10 { x = 0 }
		return x
	}
}

/// Only what a number can contain can be typed or pasted into an edit box:
/// ported from NumEdit.cpp CNumEdit::IsValidChar (digits, '-', '.', 'e';
/// Windows has no fraction boxes here, and E is the same as e to atof).
/// Without it, letters reached atof and were committed as 0.
final class NumberCharsFormatter: Formatter {
	static let allowed = CharacterSet(charactersIn: "0123456789-.eE")
	private var allowed = NumberCharsFormatter.allowed

	/// fractions: '/' too (NumberField.fractions); words: a length's (OscBeats.parse)
	convenience init(fractions: Bool, words: Bool = false) {
		self.init()
		if fractions || words { allowed.insert("/") }
		if words { allowed.formUnion(CharacterSet(charactersIn: " ¼½¾beatrsBEATRS")) }
		self.words = words
	}
	private(set) var words = false

	override func string(for obj: Any?) -> String? { obj as? String }

	override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?,
		for string: String, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
		obj?.pointee = string as NSString
		return true
	}

	override func isPartialStringValid(_ partial: String,
		newEditingString: AutoreleasingUnsafeMutablePointer<NSString?>?,
		errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
		partial.unicodeScalars.allSatisfy { allowed.contains($0) }	// as OnChar: an invalid key does nothing
	}
}

/// NumberField's edit box, on NSTextField: SwiftUI's TextField can't see the
/// up and down arrows (its field editor takes them), and the delegate can.
struct KeyTextField: NSViewRepresentable {
	let value: Double
	let format: (Double) -> String
	let parse: (String) -> Double
	let commit: (Double) -> Void
	let step: ((Double, Int, KeyStep) -> Double)?
	let lo: Double?
	let hi: Double?
	let defaultValue: Double?
	var fractions = false
	var dimmed = false
	/// a double-click's action (Amplitude's: the oscillator at medium;
	/// OscMedium), taking the click from the text it would select
	var onDoubleClick: (() -> Void)? = nil
	var onReset: (() -> Void)? = nil	// as NumberField's, with words and tip
	var words: ((String) -> Double?)? = nil
	var tip: String? = nil

	/// Right-clicking (or Control-clicking) restores the default, whether or
	/// not the box is being edited (then the field editor gets the click, and
	/// asks its delegate, this field, for a context menu).
	final class Field: NSTextField {
		var onReset: (() -> Bool)?
		var onDoubleClick: (() -> Void)? {
			didSet {
				if onDoubleClick != nil {
					Self.withDoubleClick.add(self)
					Self.watchDoubleClicks()
				}
			}
		}
		var onResize: (() -> Void)?
		var onBeginEditing: (() -> Void)?

		override func setFrameSize(_ newSize: NSSize) {
			let changed = abs(newSize.width - frame.width) > 0.5
			super.setFrameSize(newSize)
			if changed { onResize?() }
		}

		override func becomeFirstResponder() -> Bool {
			onBeginEditing?()	// before the field editor copies the text
			// focused by a press: that press selects the number (mouseDown)
			let e = NSApp.currentEvent
			focusPress = e?.type == .leftMouseDown ? e?.timestamp : nil
			return super.becomeFirstResponder()
		}
		/// the press that focused the box (the window focuses it before
		/// handing it the press)
		private var focusPress: TimeInterval?
		var onSwipeStep: ((Int, KeyStep) -> Void)?	// steps up (+) or down (-)
		var swipeRate = 1.0	// a box of few steps (words): fewer for the same swipe
		private var swipeTravel = 0.0
		private var wheelClicks = 0.0

		/// the modifiers' step, for a swipe or the wheel (Command-Shift: coarse)
		private static func swipeStep(_ flags: NSEvent.ModifierFlags) -> KeyStep {
			.by(ModifierLadder.factor(flags))
		}

		override func scrollWheel(with event: NSEvent) {
			let k = Self.swipeStep(event.modifierFlags)
			if onSwipeStep != nil, let w = TrackpadSwipe.wheel(event, for: self) {	// ten steps a click (SwipeSteps)
				if w.first { wheelClicks = 0 }
				wheelClicks += w.clicks * SwipeSteps.perWheelClick * Preferences.panelWheelScale * swipeRate	// (Wheel sensitivity)
				let n = Int(wheelClicks + (wheelClicks < 0 ? -1e-9 : 1e-9))	// whole steps, toward zero
				guard n != 0 else { return }
				wheelClicks -= Double(n)
				onSwipeStep?(n, k)
				return
			}
			guard onSwipeStep != nil,
				let t = TrackpadSwipe.travel(event, for: self, axis: .vertical) else {
				super.scrollWheel(with: event)
				return
			}
			if t.first { swipeTravel = 0 }
			swipeTravel += t.points * swipeRate * Preferences.panelSwipeSense	// Settings > Input > Trackpad sensitivity
			let q = swipeTravel / SwipeSteps.pointsPerStep
			let n = Int(q + (q < 0 ? -1e-9 : 1e-9))	// whole steps, toward zero
			guard n != 0 else { return }
			swipeTravel -= Double(n) * SwipeSteps.pointsPerStep
			onSwipeStep?(n, k)
		}

		override func rightMouseDown(with event: NSEvent) {
			if onReset?() != true { super.rightMouseDown(with: event) }
		}

		/// A double-click on a box with an action: the action, the box's
		/// editing ended first. Watched for the window, as the click after
		/// the first goes to the field editor, not the box (once the first
		/// focused it).
		private static var doubleClicks: Any?
		/// the boxes with an action, to find the one under a double-click
		/// (by its frame: the view hit is SwiftUI's focus ring over the
		/// box, or the field editor)
		private static let withDoubleClick = NSHashTable<Field>.weakObjects()
		private static func watchDoubleClicks() {
			guard doubleClicks == nil else { return }
			doubleClicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
				guard e.clickCount == 2, let w = e.window else { return e }
				let box = withDoubleClick.allObjects.first { f in
					f.window === w && f.onDoubleClick != nil && !f.isHiddenOrHasHiddenAncestor
						&& f.convert(f.bounds, to: nil).contains(e.locationInWindow)
				}
				guard let box, let action = box.onDoubleClick else { return e }
				if box.currentEditor() != nil { w.makeFirstResponder(nil) }
				action()
				return nil
			}
		}

		override func mouseDown(with event: NSEvent) {
			if event.modifierFlags.contains(.control), onReset?() == true { return }
			// the plain click that focuses the box: its number selected on
			// the press (the user's report, 2026-11-27: AppKit tracked the
			// click until the button came up, and NumberBoxSelect selected
			// only after that); clicks once editing, or with Shift, Option or
			// Command, go to AppKit to place the caret
			let focusing = focusPress == event.timestamp
			focusPress = nil
			if focusing, event.clickCount == 1,
				event.modifierFlags.intersection([.shift, .option, .command]).isEmpty,
				let editor = currentEditor() {
				editor.selectAll(nil)
				return
			}
			super.mouseDown(with: event)
		}

		// NSTextViewDelegate, asked by the field editor
		@objc(textView:menu:forEvent:atIndex:)
		func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at index: Int) -> NSMenu? {
			onReset?() == true ? nil : menu
		}
	}

	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: KeyTextField
		var shown = ""	// the text as last formatted: unedited if the field still says it
		/// the value `shown` was formatted from, unrounded: swipes step from
		/// it (the text can show fewer digits, paramText; stepping from the
		/// text stuck or jumped, 2026-11-20), and it's current before SwiftUI
		/// hands back the committed value
		var shownValue = 0.0

		init(_ parent: KeyTextField) { self.parent = parent }

		func format(_ v: Double) -> String { parent.format(v) }

		func show(_ field: NSTextField, _ v: Double) {
			shownValue = v
			let full = parent.format(v)
			// a box narrowed to fit its panel (FormFit) shows the value
			// rounded to the digits it has room for; editing shows it whole
			// (Field.becomeFirstResponder)
			shown = field.currentEditor() == nil && field.bounds.width > 0
				? NumberField.rounded(full, toFit: NumberField.characters(fitting: field.bounds.width)) : full
			setFont(field, shown)
			field.stringValue = shown
			// the whole value, if the box is too narrow for it
			// (before the first layout, the box is assumed to hold eight characters)
			let room = field.bounds.width > 0 ? field.bounds.width - 22 : 8 * 7.2
			let fits = shown == full && (shown as NSString).size(withAttributes: [.font: field.font ?? NumberField.font]).width <= room
			field.toolTip = fits ? parent.tip.flatMap { HoverTips.gate($0) } : HoverTips.gate(parent.tip.map { full + ". " + $0 } ?? full)
		}

		/// ∞ is tiny in the digits' fixed-width font: larger, in the system's.
		/// Words are in the system's too, narrower: "32 bars" fits the narrowest box
		private func setFont(_ field: NSTextField, _ text: String) {
			let font = text == "∞" ? Self.infinityFont : text.contains(where: { $0.isLetter && $0 != "e" }) ? Self.wordFont : NumberField.font
			if field.font != font { field.font = font }
		}
		private static let wordFont = NSFont.systemFont(ofSize: NumberField.font.pointSize)
		private static let infinityFont = NSFont.systemFont(ofSize: NumberField.font.pointSize + 4)

		func controlTextDidChange(_ note: Notification) {	// typed over an ∞
			if let field = note.object as? NSTextField { setFont(field, field.stringValue) }
		}

		/// the box was resized: its text again, rounded to the new width
		func resized(_ field: NSTextField) {
			guard field.currentEditor() == nil, field.stringValue == shown else { return }
			show(field, shownValue)
		}

		/// editing starts: the whole value, not a rounded one
		func beginEditing(_ field: NSTextField) {
			let full = parent.format(shownValue)
			guard field.stringValue == shown, shown != full else { return }
			shown = full
			field.stringValue = full
		}

		/// the typed text, if it's a number (Mac: "-" or an empty box, which
		/// Windows' atof reads as 0, keep the value instead)
		func typed(_ field: NSTextField) -> Double? {
			let t = field.stringValue.trimmingCharacters(in: .whitespaces)
			if t == "∞" {	// Rings' maximum (masterText)
				guard let hi = parent.hi, parent.format(hi) == t else { return nil }
				return hi
			}
			if let words = parent.words { return words(t) }
			let number = Double(t) != nil || (parent.fractions && NumberField.fraction(t) != nil)
			return number ? parent.parse(t) : nil
		}

		// ported from NumEdit.cpp CNumEdit::OnKillfocus: commit only if modified
		func apply(_ field: NSTextField) {
			guard field.stringValue != shown else { return }
			guard let v = typed(field) else {	// not a number: back to the value
				show(field, parent.value)
				return
			}
			parent.commit(v)
			show(field, v)
		}

		/// commit v and show it, keeping the text selected if editing
		func set(_ field: NSTextField, _ v: Double) {
			parent.commit(v)
			show(field, v)
			(field.currentEditor() as? NSTextView)?.selectAll(nil)
		}

		/// a trackpad swipe: n arrow-key steps from the value shown
		func swipe(_ field: NSTextField, _ n: Int, _ k: KeyStep) {
			guard let step = parent.step else { return }
			var v = field.stringValue != shown ? typed(field) ?? parent.value : shownValue
			for _ in 0..<abs(n) {
				v = step(v, n > 0 ? 1 : -1, k)
			}
			if field.currentEditor() != nil {
				set(field, v)
			} else {
				parent.commit(v)
				show(field, v)
			}
		}

		func reset(_ field: NSTextField) -> Bool {
			if let onReset = parent.onReset {	// (what was typed, dropped first)
				show(field, parent.value)
				field.currentEditor()?.string = shown
				onReset()
				return true
			}
			guard let v = parent.defaultValue else { return false }
			set(field, v)
			return true
		}

		func controlTextDidEndEditing(_ note: Notification) {
			if let field = note.object as? NSTextField {
				apply(field)
				// rounded to the box again, once the field editor has gone
				DispatchQueue.main.async { [weak self, weak field] in
					guard let self, let field else { return }
					self.resized(field)
				}
			}
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
			guard let field = control as? NSTextField else { return false }
			if sel == #selector(NSResponder.insertNewline(_:)) {	// Return: apply, keep editing
				apply(field)
				textView.selectAll(nil)
				return true
			}
			if sel == #selector(NSResponder.cancelOperation(_:)) {	// Escape (Mac): undo the typing
				show(field, parent.value)
				textView.string = shown
				textView.selectAll(nil)
				return true
			}
			// the up and down arrows, whatever the modifiers bind them to
			guard let step = parent.step, let e = NSApp.currentEvent, e.type == .keyDown,
				e.keyCode == 126 || e.keyCode == 125, let k = KeyStep(e.modifierFlags) else { return false }
			let up = e.keyCode == 126
			if k == .end {
				guard let v = up ? parent.hi : parent.lo else { NSSound.beep(); return true }
				set(field, v)
			} else {
				let base = field.stringValue != shown ? typed(field) ?? parent.value : parent.value
				set(field, step(base, up ? 1 : -1, k))
			}
			return true
		}
	}

	func makeCoordinator() -> Coordinator { Coordinator(self) }

	func makeNSView(context: Context) -> NSTextField {
		let f = Field()
		f.bezelStyle = .roundedBezel
		f.isBezeled = true
		f.font = NumberField.font
		f.alignment = .right
		f.delegate = context.coordinator
		f.formatter = NumberCharsFormatter(fractions: fractions, words: words != nil)
		f.swipeRate = words != nil ? 0.1 : 1
		f.cell?.isScrollable = true
		f.cell?.lineBreakMode = .byClipping
		let c = context.coordinator
		f.onReset = { [weak f, weak c] in
			guard let f, let c else { return false }
			return c.reset(f)
		}
		f.onResize = { [weak f, weak c] in
			guard let f, let c else { return }
			c.resized(f)
		}
		f.onBeginEditing = { [weak f, weak c] in
			guard let f, let c else { return }
			c.beginEditing(f)
		}
		if step != nil {
			TrackpadSwipe.install()
			f.onSwipeStep = { [weak f, weak c] n, k in
				guard let f, let c else { return }
				c.swipe(f, n, k)
			}
		}
		context.coordinator.show(f, value)
		return f
	}

	func updateNSView(_ f: NSTextField, context: Context) {
		let c = context.coordinator
		c.parent = self
		(f as? Field)?.onDoubleClick = onDoubleClick
		(f as? Field)?.swipeRate = words != nil ? 0.1 : 1
		if (f.formatter as? NumberCharsFormatter)?.words != (words != nil) {	// numbers to words, or back
			f.formatter = NumberCharsFormatter(fractions: fractions, words: words != nil)
		}
		let color: NSColor = dimmed ? .tertiaryLabelColor : .controlTextColor
		if f.textColor != color { f.textColor = color }
		if let editor = f.currentEditor() as? NSTextView {
			// focused: follow outside changes (MIDI, OSC, undo) unless something
			// has been typed, keeping the text selected as focus leaves it
			if editor.string == c.shown && c.format(value) != c.shown {
				c.show(f, value)
				editor.string = c.shown
				editor.selectAll(nil)
			} else if editor.string == c.shown {
				c.shownValue = value	// a change too small to show
			}
		} else if f.stringValue == c.shown || c.shown.isEmpty {	// not being edited
			c.show(f, value)
		}
	}

	func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
		CGSize(width: proposal.width ?? NumberField.standardWidth, height: 22)
	}
}

/// A slider in positions, like a Win32 trackbar: it shows norm(value) and
/// dragging sets denorm(Round(position)). Clicking it gives it focus (with
/// the system focus ring); then the left and right arrows move it (see
/// KeyStep: 1% of the range, scaled by the modifiers, or to either end
/// with Command-Shift). Right-clicking it restores `defaultValue`.
struct PositionSlider: View {
	let value: Double
	let control: WHControlInfo
	let norm: (Double) -> Double
	let denorm: (Double) -> Double
	let commit: (Double) -> Void
	let defaultValue: Double
	/// the arrow keys, if not in plain positions: (value, +1 or -1, step) -> new value; .end isn't passed
	var step: ((Double, Int, KeyStep) -> Double)? = nil
	/// the narrowest it gets; it widens to fill its row
	var width: CGFloat = PositionSlider.minWidth
	/// the control audio modulation may move: a marker shows where it is
	var marker: ModMarkers.Target? = nil

	static let minWidth: CGFloat = 120

	var body: some View {
		let lo = Double(control.rangeMin), hi = Double(control.rangeMax)
		// a range around 0 fills from 0 (the Globals, Skew Angle, the curves)
		let vlo = denorm(lo), vhi = denorm(hi)
		KeySlider(position: min(max(norm(value), lo), hi), range: lo...hi,
			set: { commit(denorm($0)) },
			reset: { commit(defaultValue) },
			step: step.map { f in { d, k in commit(f(value, d, k)) } },
			marker: marker,
			origin: min(vlo, vhi) < 0 && max(vlo, vhi) > 0 ? norm(0) : nil)
			.frame(minWidth: width, maxWidth: .infinity, minHeight: 18, maxHeight: 18)
	}
}

struct KeySlider: NSViewRepresentable {
	let position: Double
	let range: ClosedRange<Double>
	let set: (Double) -> Void
	let reset: () -> Void
	var step: ((Int, KeyStep) -> Void)? = nil	// replaces the plain-position step
	var marker: ModMarkers.Target? = nil	// audio modulation's marker (ModMarkers)
	/// where the fill starts, in slider units: nil the left end; a range
	/// around a neutral middle fills from there (Slider.drawFill)
	var origin: Double? = nil
	var controlSize: NSControl.ControlSize = .small	// the panels' size; the Modulation window's are regular

	final class Slider: NSSlider {
		/// Where audio modulation has the control, in slider units, or nil:
		/// drawn as a faint second knob (Mac addition; ModMarkers sets it)
		var markerPosition: Double? {
			didSet {
				if markerPosition != oldValue { needsDisplay = true }
			}
		}
		var markerTarget: ModMarkers.Target?
		/// the marker is an oscillator's (teal, as its band) rather than
		/// modulation's alone (the accent color)
		var markerIsOscillator = false {
			didSet {
				if markerIsOscillator != oldValue { needsDisplay = true }
			}
		}
		/// the oscillators' color: the band, its ticks and their marker (the
		/// user's choice, 2026-11-24), apart from the accent color macOS
		/// fills the track with
		static var oscillatorColor: NSColor { Theme.modulation }	// the theme's (was systemTeal)
		/// draws the oscillator's band between the track and the knob
		override class var cellClass: AnyClass? {
			get { BandCell.self }
			set {}
		}

		final class BandCell: NSSliderCell {
			/// the track drawn here, not by AppKit: its fill would be the
			/// accent color, from the left end only (a clear trackFillColor
			/// paints it black)
			override func drawBar(inside rect: NSRect, flipped: Bool) {
				guard let s = controlView as? Slider else {
					super.drawBar(inside: rect, flipped: flipped)
					return
				}
				s.drawTrack(bar: rect)
				s.drawFill(bar: rect)
				s.drawBand(bar: rect)
			}
		}

		/// where the fill starts, in slider units (nil: the left end)
		var originPosition: Double? {
			didSet {
				if originPosition != oldValue { needsDisplay = true }
			}
		}

		/// The fill: the accent color at two thirds strength, so what's on
		/// (in full accent) still stands out (the design audit, 2026-11-24:
		/// grey was tried and found drab), from the left end to the knob, or
		/// from a neutral middle (originPosition) either way, so a Global at
		/// 0 shows no fill, not half
		/// the track, as AppKit draws it, without its fill
		fileprivate func drawTrack(bar: NSRect) {
			let h = max(bar.height, 3)
			let r = NSRect(x: bar.minX, y: bar.midY - h / 2, width: bar.width, height: h)
			NSColor.labelColor.withAlphaComponent(isEnabled ? 0.14 : 0.07).setFill()
			NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2).fill()
		}

		fileprivate func drawFill(bar: NSRect) {
			guard maxValue > minValue, let cell = cell as? NSSliderCell else { return }
			let knob = cell.knobRect(flipped: isFlipped)
			let travel = max(bar.width - knob.width, 0)
			func x(_ p: Double) -> CGFloat {
				knob.midX + CGFloat((min(max(p, minValue), maxValue) - doubleValue) / (maxValue - minValue)) * travel
			}
			let from = originPosition.map { x($0) } ?? bar.minX
			let a = min(from, knob.midX), b = max(from, knob.midX)
			guard b - a > 0.5 else { return }
			let h = max(bar.height, 3)
			let r = NSRect(x: a, y: bar.midY - h / 2, width: b - a, height: h)
			Theme.accent.withAlphaComponent(0.65).setFill()
			NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2).fill()
		}
		/// An oscillator's swing, in slider units (may run past either end),
		/// or nil: a teal span of the track (Mac addition; ModMarkers)
		var band: ClosedRange<Double>? {
			didSet {
				if band != oldValue { needsDisplay = true }
			}
		}
		/// its height, worked out once: asking AppKit on every layout is slow
		/// enough to matter while a swipe redraws a table of them
		lazy var fitHeight: CGFloat = controlSize == .small ? 18 : intrinsicContentSize.height

		override func draw(_ dirtyRect: NSRect) {
			super.draw(dirtyRect)
			guard let p = markerPosition, maxValue > minValue, let cell = cell as? NSSliderCell else { return }
			// from the knob as drawn, moved along its travel (the bar, less a
			// knob's width), so a marker at the knob's own value rings it exactly
			let bar = cell.barRect(flipped: isFlipped)
			let knob = cell.knobRect(flipped: isFlipped)
			let travel = max(bar.width - knob.width, 0)
			let dx = (min(max(p, minValue), maxValue) - doubleValue) / (maxValue - minValue) * travel
			// the knob's rect is taller than the knob, for its shadow below:
			// a circle as wide as the knob, at its top
			let d = knob.width
			let top = isFlipped ? knob.minY : knob.maxY - d
			let r = NSRect(x: knob.minX + dx, y: top, width: d, height: d).insetBy(dx: 1, dy: 1)
			let accent = markerIsOscillator ? Self.oscillatorColor : Theme.accent
			accent.withAlphaComponent(0.25).setFill()
			NSBezierPath(ovalIn: r).fill()
			let ring = NSBezierPath(ovalIn: r)
			ring.lineWidth = 1.5
			accent.withAlphaComponent(0.8).setStroke()
			ring.stroke()
		}

		/// The oscillator's band, drawn by the cell over the track and under
		/// the knob (the user's choice, 2026-11-24; a faint band behind the
		/// track before; end ticks tried and dropped): the track tinted teal
		/// across the swing. An end past the slider's runs to the track's
		/// end, square, as if cut off.
		fileprivate func drawBand(bar: NSRect) {
			guard let b = band, maxValue > minValue, let cell = cell as? NSSliderCell else { return }
			let knob = cell.knobRect(flipped: isFlipped)
			let travel = max(bar.width - knob.width, 0)
			// along the knob's center's travel, as the marker
			func x(_ p: Double) -> CGFloat {
				knob.midX + CGFloat((min(max(p, minValue), maxValue) - doubleValue) / (maxValue - minValue)) * travel
			}
			let cutLeft = b.lowerBound < minValue, cutRight = b.upperBound > maxValue
			let x0 = cutLeft ? bar.minX : x(b.lowerBound), x1 = cutRight ? bar.maxX : x(b.upperBound)
			let color = Self.oscillatorColor
			// the track's span, as thick as the track
			let h = max(bar.height, 3)
			let r = NSRect(x: x0, y: bar.midY - h / 2, width: max(x1 - x0, 1), height: h)
			let radius = min(h, r.width) / 2
			let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
			if cutLeft { path.appendRect(NSRect(x: r.minX, y: r.minY, width: radius, height: h)) }
			if cutRight { path.appendRect(NSRect(x: r.maxX - radius, y: r.minY, width: radius, height: h)) }
			path.windingRule = .nonZero
			color.withAlphaComponent(0.85).setFill()
			path.fill()
		}

		var onSet: ((Double) -> Void)?
		var onReset: (() -> Void)?
		var onStep: ((Int, KeyStep) -> Void)?
		private var swipePosition = 0.0	// unrounded, during a trackpad swipe

		override var acceptsFirstResponder: Bool { true }

		/// the normal step, in positions: 1% of the range (at least one)
		var normalStep: Double { max((maxValue - minValue) / 100, 1) }

		// a sideways trackpad swipe or the wheel moves the knob in normal
		// steps (SwipeSteps), scaled by the modifiers (ModifierLadder), as
		// the slider's number box moves
		private var wheelPositions = 0.0	// unrounded positions, during a wheel turn

		override func scrollWheel(with event: NSEvent) {
			let rate = ModifierLadder.factor(event.modifierFlags)
			if let w = TrackpadSwipe.wheel(event, for: self) {	// ten normal steps a click
				if w.first { wheelPositions = 0 }
				wheelPositions += w.clicks * SwipeSteps.perWheelClick * Preferences.panelWheelScale * rate * normalStep	// (Wheel sensitivity)
				let n = (wheelPositions + (wheelPositions < 0 ? -1e-9 : 1e-9)).rounded(.towardZero)	// whole positions, as dragging
				guard n != 0 else { return }
				wheelPositions -= n
				let pos = min(max(doubleValue + n, minValue), maxValue)
				if pos != doubleValue {
					doubleValue = pos
					onSet?(pos)
				}
				return
			}
			guard let t = TrackpadSwipe.travel(event, for: self, axis: .horizontal) else {
				super.scrollWheel(with: event)
				return
			}
			if t.first { swipePosition = doubleValue }
			guard t.points != 0 else { return }
			let steps = t.points * Preferences.panelSwipeSense / SwipeSteps.pointsPerStep	// (Trackpad sensitivity)
			swipePosition = min(max(swipePosition + steps * rate * normalStep, minValue), maxValue)
			let pos = swipePosition.rounded()	// whole positions, as dragging
			if pos != doubleValue {
				doubleValue = pos
				onSet?(pos)
			}
		}
		override var canBecomeKeyView: Bool { true }

		override func mouseDown(with event: NSEvent) {
			window?.makeFirstResponder(self)	// clicking gives it focus
			if event.modifierFlags.contains(.control) {	// Control-click is a right click
				onReset?()
				return
			}
			super.mouseDown(with: event)
		}

		override func rightMouseDown(with event: NSEvent) {
			window?.makeFirstResponder(self)
			onReset?()
		}

		override func keyDown(with event: NSEvent) {
			if event.keyCode == 125 || event.keyCode == 126 { return }	// up/down: sliders move with left/right only
			guard event.keyCode == 123 || event.keyCode == 124, let k = KeyStep(event.modifierFlags) else {
				super.keyDown(with: event)
				return
			}
			let up = event.keyCode == 124	// right arrow
			if k != .end, let onStep {
				onStep(up ? 1 : -1, k)	// the view then shows the new value
				return
			}
			let pos = k == .end ? (up ? maxValue : minValue)
				: min(max(k.apply(doubleValue, size: normalStep, direction: up ? 1 : -1), minValue), maxValue)
			doubleValue = pos
			onSet?(pos)
		}

		@objc func changed(_ sender: Any?) {
			onSet?(doubleValue.rounded())	// dragging: whole positions
		}
	}

	func makeNSView(context: Context) -> Slider {
		let s = Slider()	// its track and fill are the cell's (BandCell)
		s.controlSize = controlSize
		s.isContinuous = true
		s.target = s
		s.action = #selector(Slider.changed(_:))
		s.focusRingType = .exterior
		TrackpadSwipe.install()
		updateNSView(s, context: context)
		return s
	}

	func updateNSView(_ s: Slider, context: Context) {
		s.originPosition = origin
		s.onSet = set
		s.onReset = reset
		s.onStep = step
		if s.markerTarget != marker {
			MainActor.assumeIsolated { ModMarkers.shared.register(s, marker) }
		}
		if s.minValue != range.lowerBound || s.maxValue != range.upperBound {
			s.minValue = range.lowerBound
			s.maxValue = range.upperBound
		}
		if abs(s.doubleValue - position) > 1e-6 {
			s.doubleValue = position
		}
	}

	func sizeThatFits(_ proposal: ProposedViewSize, nsView: Slider, context: Context) -> CGSize? {
		CGSize(width: proposal.width ?? PositionSlider.minWidth,
			height: nsView.fitHeight)
	}
}

// MARK: Modulation markers

/// Audio modulation on the panels (Mac addition, at the user's request):
/// while modulation is on, each slider of a control a modulation row
/// targets shows a faint second knob where the control is this frame,
/// beside the patch's own value; in silence it rings the knob itself, so it
/// also shows which controls are modulated (2026-11-14, the user's request). The
/// sliders register themselves; a timer reads the engine's state about 30
/// times a second and sets their markers directly, so only those sliders
/// redraw, never the panels' rows.
@MainActor
final class ModMarkers {
	static let shared = ModMarkers()

	enum Target: Hashable {
		case param(Int)		// a parameter's Val column
		case global(Int)	// a parameter's Global column
		case master(Int)	// a master property
		case hue
	}

	private let sliders = NSHashTable<KeySlider.Slider>.weakObjects()
	private var timer: Timer?
	private var shown = false	// some marker is showing

	func register(_ s: KeySlider.Slider, _ target: Target?) {
		s.markerTarget = target
		if target == nil {
			sliders.remove(s)
			s.markerPosition = nil
			s.band = nil
			return
		}
		sliders.add(s)
		if timer == nil {
			let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
				MainActor.assumeIsolated { ModMarkers.shared.tick() }
			}
			RunLoop.main.add(t, forMode: .common)	// also while a slider is dragged
			timer = t
		}
	}

	/// Settings > General > Show oscillators on sliders (on by default)
	static let oscDefaultsKey = "General_bOscMarkers"
	/// faster than this (Hz), a marker updated 30 times a second can't
	/// follow the oscillator: the band shows alone
	static let fastOscillator = 2.0

	private func tick() {
		guard sliders.allObjects.contains(where: { $0.isShowing }) else { return }	// none on screen: nothing to do
		let e = AppModel.shared.engine
		let state = e.sliderState()
		let showOsc = UserDefaults.standard.object(forKey: Self.oscDefaultsKey) as? Bool ?? true
		guard state.modulating || showOsc else {
			if shown {
				for s in sliders.allObjects {
					s.markerPosition = nil
					s.band = nil
				}
				shown = false
			}
			return
		}
		shown = true
		// a Bend (2026-12-27) modulates too, with the rows' kinds off or on
		let targeted = state.modulating ? Self.targetedControls(running: true) : []
		for s in sliders.allObjects {
			guard let target = s.markerTarget, s.isShowing else { continue }
			let modulated = targeted.contains(target) || (state.modulating && isMoved(target, state, e))
			if showOsc, let osc = oscillatorBand(target, state, e) {
				s.band = osc.band
				s.markerPosition = osc.marker
				s.markerIsOscillator = true
			} else {
				s.band = nil
				s.markerPosition = modulated ? position(target, state, e) : nil
				s.markerIsOscillator = false
			}
		}
	}

	/// A parameter's oscillator on its Val slider (the user's request,
	/// 2026-11-24), nil unless it's moving (Amplitude and Frequency not 0): the band is its swing
	/// about the value (modulated, if it is), and the marker where it has
	/// the value this frame: Val + modulation + output x Amplitude, as the
	/// engine draws it; none for a fast oscillator
	private func oscillator(_ i: Int, _ state: WHModState, _ e: WHEngine) -> (band: ClosedRange<Double>, marker: Double?)? {
		guard !e.oscOff(.param, index: i) else { return nil }	// switched off (OscSwitch)
		let amp = e.paramValue(i, property: .amp) + state.ampOffsets[i].doubleValue
		guard amp != 0, state.oscFreqs[i].doubleValue != 0 else { return nil }	// moving, as OscillatorMark's wave
		let center = e.paramValue(i, property: .val) + state.paramOffsets[i].doubleValue
		let a = WHControls.paramPosition(i, value: center - abs(amp))
		let b = WHControls.paramPosition(i, value: center + abs(amp))
		let fast = abs(state.oscFreqs[i].doubleValue) > Self.fastOscillator
		let now = center + state.oscOutputs[i].doubleValue * amp
		// fast: a still marker on the knob, so the slider still shows it's
		// moved (the user's request, 2026-11-24; it had none)
		return (min(a, b)...max(a, b), WHControls.paramPosition(i, value: fast ? e.paramValue(i, property: .val) : now))
	}

	/// Any slider's oscillator: a parameter's (above), or a master
	/// property's, global's or Hue's (the user's request, 2026-12-08): the
	/// swing about the patch's value, kept to the slider's range, and where
	/// it is this frame; still on the knob for a fast one
	private func oscillatorBand(_ target: Target, _ state: WHModState, _ e: WHEngine) -> (band: ClosedRange<Double>, marker: Double?)? {
		let amp: Double, freq: Double, out: Double, center: Double
		let pos: (Double) -> Double
		switch target {
		case .param(let i):
			return oscillator(i, state, e)
		case .master(let i):
			guard i < state.masterOscFreqs.count else { return nil }
			amp = i < state.masterOscAmps.count ? state.masterOscAmps[i].doubleValue : e.oscValue(.master, index: i, property: .amp)	// with modulation's
			freq = state.masterOscFreqs[i].doubleValue
			out = state.masterOscOutputs[i].doubleValue
			center = e.masterValue(i)
			let ci = WHControls.masterControl(i)
			pos = { WHControls.masterPosition(i, value: min(max($0, ci.editMin), ci.editMax)) }
		case .global(let i):
			guard i < state.globalOscFreqs.count else { return nil }
			amp = i < state.globalOscAmps.count ? state.globalOscAmps[i].doubleValue : e.oscValue(.global, index: i, property: .amp)
			freq = state.globalOscFreqs[i].doubleValue
			out = state.globalOscOutputs[i].doubleValue
			center = e.paramValue(i, property: .global) + state.globalOffsets[i].doubleValue
			pos = { WHControls.globalPosition(i, value: $0) }
		case .hue:
			amp = state.hueOscAmp
			freq = state.hueOscFreq
			out = state.hueOscOutput
			center = e.hue + state.hueOffset
			pos = { min(max($0, 0), 360) }
		}
		guard amp != 0, freq != 0 else { return nil }
		let a = pos(center - abs(amp)), b = pos(center + abs(amp))
		let fast = abs(freq) > Self.fastOscillator
		return (min(a, b)...max(a, b), pos(fast ? center : center + out * amp))
	}

	/// whether something moves it this frame, a row or a Bend
	private func isMoved(_ target: Target, _ state: WHModState, _ e: WHEngine) -> Bool {
		switch target {
		case .param(let i): return state.paramOffsets[i].doubleValue != 0
		case .global(let i): return state.globalOffsets[i].doubleValue != 0
		case .master(let i): return state.masterOscAmps[i].doubleValue == 0 && state.masterValues[i].doubleValue != e.masterValue(i)
		case .hue: return state.hueOffset != 0
		}
	}

	/// The controls the modulation rows that are on move (not actions);
	/// `running`: only the rows whose kind, Audio or Tempo Modulation, is on
	static func targetedControls(running: Bool = false) -> Set<Target> {
		var set = Set<Target>()
		let nParams = WHMappingInfo.paramTargetCount, nMaster = WHMappingInfo.masterTargetCount
		for r in ModMap.shared.rows where r.on && !r.isAction && r.isKnown {
			if running, !(WHModRow.isTempoSource(r.source) ? ModMap.shared.tempoOn : ModMap.shared.audioOn) { continue }
			let i = WHMappingInfo.target(forTag: r.target)
			if i >= 0 && i < nParams {
				if r.prop == WHParamProperty.val.rawValue {
					set.insert(.param(i))
				} else if r.prop == WHParamProperty.global.rawValue {
					set.insert(.global(i))
				}
			} else if i >= nParams && i < nParams + nMaster {
				set.insert(.master(i - nParams))
			} else if r.target == "Hue" {
				set.insert(.hue)
			}
		}
		return set
	}

	/// The marker's place in slider units: where the control is this frame
	/// (the patch's own value while the sound is silent)
	private func position(_ target: Target, _ state: WHModState, _ e: WHEngine) -> Double {
		switch target {
		case .param(let i):
			return WHControls.paramPosition(i, value: e.paramValue(i, property: .val) + state.paramOffsets[i].doubleValue)
		case .global(let i):
			return WHControls.globalPosition(i, value: e.paramValue(i, property: .global) + state.globalOffsets[i].doubleValue)
		case .master(let i):
			return WHControls.masterPosition(i, value: state.masterValues[i].doubleValue)
		case .hue:
			let v = (e.hue + state.hueOffset).truncatingRemainder(dividingBy: 360)
			return v < 0 ? v + 360 : v
		}
	}
}

// MARK: Control tips

/// Hover help on the controls' names (Mac addition; Settings > General >
/// Show tips on hover, HoverTips). Condensed from Whorld's help: the
/// Parameters, Master Controls and Effects pages.
enum ControlTips {
	/// in parameter order (WhorldDef.h PARAMDEF)
	static let params = [
		"How fast rings grow, in pixels per frame; it also sets how often new rings are born. Negative values make rings grow inward from the edges.",
		"The gap between rings, in pixels. Wider spacing means fewer rings, which helps with wide lines or Fill.",
		"The width of each ring's line, in pixels, from 1. Lines are never drawn thinner than 1 pixel, whatever the oscillator, modulation or Global does, so the picture can't go blank.",
		"The number of sides each ring has, from 3 (a triangle) to 50 (nearly a circle).",
		"How much each ring turns per frame, in degrees; positive is counterclockwise.",
		"Stretches rings sideways (positive) or upright (negative): 1 doubles the width, 2 quadruples it.",
		"How far each ring's center drifts per frame, in pixels, for depth like a tunnel. Skew Angle sets the direction.",
		"The direction rings' centers drift (see Skew Radius), in degrees: 0 is down, 90 is right.",
		"Pushes every other corner out or in, turning polygons into stars (positive) or pinched shapes (negative).",
		"Turns the star points to make pinwheel or turbine shapes; use it with Star Factor (at Star Factor 0 it only bends the sides slightly).",
		"How fast the ring color cycles around the hue wheel, in degrees per frame.",
		"The rings' lightness, from 0 (black) to 1 (white).",
		"The rings' saturation, from 0 (gray) to 1 (full color).",
		"The rings' opacity, from 0 (invisible) to 1 (solid).",
		"The background's hue, in degrees. The background color also outlines rings in Outline mode.",
		"The background's lightness, from 0 (black) to 1 (white).",
		"The background's saturation, from 0 (gray) to 1 (full color).",
		"The background's opacity, from 0 (transparent) to 1 (solid). It shows only where the picture is layered over something: Syphon, or a ProRes 4444, Hap Alpha or Hap R export.",
		"Curves the sides at the even corners (those Star Factor doesn't move): positive bulges, negative loops.",
		"Curves the sides at the odd corners (the star points): positive bulges, negative loops.",
		"Makes the curves at the even corners lopsided; needs Even Curve.",
		"Makes the curves at the odd corners lopsided; needs Odd Curve.",
	]

	/// a Globals row: the parameter, for every ring
	static func global(_ iParam: Int) -> String {
		params[iParam] + " Here it changes every ring at once, not just new ones."
	}

	/// in master property order (WhorldDef.h MASTERDEF)
	static let master = [
		"The speed of the whole animation, as a percentage of normal. Pause stops it.",
		"Magnifies the picture, as a percentage of normal; Damping smooths it.",
		"Smooths origin movement, zoom and globals: higher is more fluid but slower to respond. It shows only when one of them changes.",
		"How far rings lag behind a moving origin: 0 keeps them together, higher makes a slinky trail. It shows only while the origin moves.",
		"The most rings at once; beyond it the oldest disappear. At the top, ∞ (or type 1000), nothing but the canvas limits them: rings live until they leave it, up to 5,000, more than patches normally reach. More rings can look fuller but take more work to draw; right-click the gauge in the Perform Bar to see how many there are now.",
		"The patch's own Tempo, from Windows Whorld: Origin Rate (and the app's Tempo) time Origin Random now.",
		"With Loop Hue on, the size of the range of hues rings cycle through, in degrees.",
		"The area rings live in, as a percentage of the window; a ring vanishes once it's wholly outside it.",
		"Draws several groups of rings, evenly spaced in a circle around the origin (see Spread).",
		"How far the Copies sit from the origin, in pixels.",
		"Old rings fade out over this many rings before they leave the picture or are removed (by the Rings limit or at the canvas edge), whichever comes first; 0 is off.",
	]

	static let hue = "Shifts the color of new rings, in degrees (and the looped range, with Loop Hue). Rotate Hue (F3) also turns existing rings."
	static let fill = "Fills the space between rings with color instead of drawing lines. Affects new rings."
	static let outline = "Outlines filled rings in the background color, for a faceted look. Affects new rings."
	static let xor = "Draws rings by XORing their colors with what's under them, as Whorld V1's X-Ray did: where rings cross, colors flip and cancel. Windows Whorld V2 ignores it. Affects new rings."
	static let mirror = "Mirrors the top-left quarter of the picture into the other three, like a kaleidoscope."
	static let reverse = "Reverses ring growth: expanding rings start contracting, and contracting rings expand."
	static let convex = "Draws the smallest rings last, so filled rings look like a worm rather than a tunnel. It shows mostly with Fill; without it, only which line is on top where lines cross."
	static let loopHue = "Limits color cycling to a range of hues (Master > Hue Span) instead of the whole wheel."
	static let zoomCenter = "Zooms about the window's center instead of the origin. It shows only when Zoom changes."
	static let antialiasing = "Smooths jagged edges; off is faster, with a crisper, pixelated look."
	static let invertColor = "Shows the rings as a color negative (hue and lightness flip); the background is unchanged."
	static let originMotion = "How the origin (the rings' center) moves: Center, Drag (follows the mouse), Random (jumps on the beat, as often as the Origin Rate menu beside the switch says), or Park (stays put)."
}

/// A control name's tip, while Settings > General > Show tips on control
/// names is on: on the name only, not its slider, box or checkbox.
/// View > Show Tips on Hover (Settings > General's until 2026-11-25; was Show tips on control
/// names; the user's request, 2026-11-24): every tooltip that isn't behind
/// an ⓘ (those open on a click, whatever this says). SwiftUI's go through
/// `hoverTip`; AppKit views' through `HoverTips.gate`, refreshed on a change.
enum HoverTips {
	static let key = "General_bControlTips"	// the old setting's name, kept
	static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
	/// from the View menu or a Key Map key
	@MainActor static func set(_ on: Bool) {
		UserDefaults.standard.set(on, forKey: key)
		if !on { InfoPopover.shared.close() }	// a title's ⓘ it came from may be gone
		NotificationCenter.default.post(name: changed, object: nil)
	}
	/// an AppKit view's tooltip: nil while tips are off
	static func gate(_ s: String?) -> String? { on ? s : nil }
	/// posted when the setting changes, for AppKit views to set their tips again
	static let changed = Notification.Name("WhorldHoverTipsChanged")
}

private struct ControlTip: ViewModifier {
	let text: String
	@AppStorage(HoverTips.key) private var on = true

	func body(content: Content) -> some View {
		// "" shows nothing; the view stays the same view. VoiceOver reads the
		// tip as the control's hint whether tips show or not (the
		// accessibility pass, 2026-11-27: off, it heard nothing)
		content.help(on ? text : "").accessibilityHint(text)
	}
}

/// A control's tip that begins with its Key Map key, the key to hold over
/// the picture while swiping (the user's request, 2026-11-20): "(S): " for
/// Speed. It follows the Key Map; a control with no key has no prefix.
private struct KeyedControlTip: ViewModifier {
	let text: String
	let target: String	// mapping target tag, as KeyBinding stores it
	let prop: Int
	@ObservedObject private var map = KeyMap.shared

	func body(content: Content) -> some View {
		let key = map.bindings.first { $0.target == target && $0.prop == prop && !$0.key.isEmpty }
		content.modifier(ControlTip(text: key.map { "(\($0.keyLabel)): " + text } ?? text))
	}
}

/// A control's Key Map key, as a small keycap before its name, while
/// View > Show Key Map in Panels is on (Settings > General's until 2026-11-25; the user's
/// request, 2026-11-21: to learn the keys). It follows the Key Map; a control
/// with no key keeps the room, so the names stay in line.
struct KeyBadge: View {
	static let defaultsKey = "General_bKeyBadges"
	static let width: CGFloat = 18
	/// the room it takes in a row with this spacing; none while it's off
	static func room(_ spacing: CGFloat) -> CGFloat {
		UserDefaults.standard.bool(forKey: defaultsKey) ? width + spacing : 0
	}

	let target: String	// mapping target tag, as KeyBinding stores it; "" for a blank
	var prop = 0
	@AppStorage(KeyBadge.defaultsKey) private var on = false
	@AppStorage(Preferences.keysAnywhereKey) private var anywhere = false	// its tip
	@ObservedObject private var map = KeyMap.shared
	@State private var session = KeyCaptureSession()
	@State private var anchor = ViewAnchor()
	@State private var capturingRow: KeyBinding.ID?	// this badge's capture, and the row it's into
	@State private var madeRow = false	// the row was made for it (dropped again if no key comes)

	var body: some View {
		if on {
			if target.isEmpty {
				Color.clear.frame(width: Self.width, height: 1)
			} else {
				badge
			}
		}
	}

	/// the key, or an empty box: click, then press a key to assign it (the
	/// user's request, 2026-11-24); a key another control had leaves it
	@ViewBuilder private var badge: some View {
		let b = map.bindings.first { $0.target == target && $0.prop == prop && !$0.key.isEmpty }
		let capturing = capturingRow != nil && map.capturing == capturingRow
		Button {
			if capturing { finish(nil) } else { begin() }
		} label: {
			Text(capturing ? "·" : b?.keyLabel ?? "")
				.font(.caption.monospaced().weight(.semibold))
				.foregroundStyle(capturing ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
				.frame(width: Self.width, height: 15)
				.background(RoundedRectangle(cornerRadius: 3)
					.strokeBorder(capturing ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(b == nil ? 0.3 : 0.6)),
						lineWidth: capturing ? 1.5 : 1))
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.focusable(false)
		.background(ViewAnchor.Probe(anchor: anchor))
		.hoverTip(capturing ? "Press a key for \(name) (a plain key), Delete for none, or Esc to cancel"
			: b.map { "Hold \($0.keyLabel)\(anywhere ? "" : " over the picture") and swipe to change \($0.displayName). Click to give it another key (Delete for none), or right-click to remove it." }
				?? "Click, then press a key: hold it\(anywhere ? "" : " over the picture") and swipe to change \(name)")
		.contextMenu {
			if let b {
				Button("Remove Key \(b.keyLabel)") { map.clearKey(b.id) }
			}
		}
		.onChange(of: map.capturing) { _, now in	// another capture began, or this one ended elsewhere
			if let row = capturingRow, now != row { end(row) }
		}
		.onDisappear { if capturing { finish(nil) } }
	}

	private var name: String { KeyMap.name(target: target, prop: prop) }

	private func begin() {
		let (row, made) = map.row(target: target, prop: prop)
		capturingRow = row
		madeRow = made
		map.capturing = row
		session.start(anchor: anchor) { key in finish(key) }
	}

	private func finish(_ key: String?) {
		guard let row = capturingRow else { return }
		if let key {
			if key.isEmpty { map.clearKey(row) } else { map.assign(key, to: row) }	// a key elsewhere is blanked there
		}
		map.capturing = nil
		end(row)
	}

	private func end(_ row: KeyBinding.ID) {
		session.stop()
		capturingRow = nil
		if madeRow { map.dropIfEmpty(row) }	// cancelled: no keyless row left behind
		madeRow = false
	}
}

extension View {
	func controlTip(_ text: String) -> some View { modifier(ControlTip(text: text)) }
	/// a tooltip, shown while View > Show Tips on Hover is on (HoverTips)
	func hoverTip(_ text: String) -> some View { modifier(ControlTip(text: text)) }
	/// the tip, after the Key Map key that moves `target` (`prop`: a
	/// parameter's column; 0 for any other control)
	func controlTip(_ text: String, target: String, prop: Int = 0) -> some View {
		modifier(KeyedControlTip(text: text, target: target, prop: prop))
	}
}

// MARK: Fitting a form to its width

/// How a control panel's columns fit its width (Mac addition, the user's
/// request, 2026-11-22). A sideways swipe moves a slider, so a panel that
/// scrolls sideways takes some swipes meant for its controls: a panel keeps
/// to its pane's width for as long as it can. As the pane narrows, the
/// sliders first come down to an ideal width, then the number boxes (and
/// Parameters' Waveform menu) shrink, then the sliders shrink to their
/// narrowest, and then the columns hide one at a time from the right. Only
/// when a name and the narrowest slider no longer fit does the panel scroll.
/// A wider pane gives its extra room to the sliders.
struct FormFit: Equatable {
	struct Column {
		let max: CGFloat
		let min: CGFloat
	}

	/// the shown columns' widths, in order; the columns after them are hidden
	var widths: [CGFloat]

	static let sliderIdeal: CGFloat = 180
	static let sliderMin: CGFloat = 90
	/// a number box's narrowest: six characters ("-1.000", "100.00", "0.0097")
	static let boxMin = NumberField.width(characters: 6)

	/// `fixed`: everything in a row but the slider and the columns (padding,
	/// name, key badge, the gaps around the slider, an end mark); each
	/// column also takes a gap of `spacing`
	init(width w: CGFloat, fixed: CGFloat, spacing: CGFloat, columns: [Column]) {
		widths = []
		for n in stride(from: columns.count, through: 1, by: -1) {
			let shown = columns.prefix(n)
			let room = w - fixed - CGFloat(n) * spacing	// for the slider and the columns
			let most = shown.reduce(0) { $0 + $1.max }, least = shown.reduce(0) { $0 + $1.min }
			if room >= Self.sliderIdeal + most {
				widths = shown.map(\.max)
			} else if room >= Self.sliderIdeal + least {
				let t = (room - Self.sliderIdeal - least) / max(most - least, 1)
				widths = shown.map { ($0.min + t * ($0.max - $0.min)).rounded(.down) }
			} else if room >= Self.sliderMin + least {
				widths = shown.map(\.min)
			} else {
				continue
			}
			return
		}
	}

	func width(_ i: Int) -> CGFloat? { i < widths.count ? widths[i] : nil }

	/// the narrowest a panel gets before it scrolls: a name and the narrowest slider
	static func minWidth(fixed: CGFloat) -> CGFloat { fixed + sliderMin }
}

private struct FormWidthKey: EnvironmentKey {
	static let defaultValue: CGFloat = 10_000	// outside a FormScroller: room for everything
}

extension EnvironmentValues {
	/// the width a form panel has (FormScroller), for FormFit
	var formWidth: CGFloat {
		get { self[FormWidthKey.self] }
		set { self[FormWidthKey.self] = newValue }
	}
	/// the height its pane has (FormScroller): the Properties panel lays its
	/// groups across in fewer lines in a short pane (the user's request,
	/// 2026-11-25)
	var formHeight: CGFloat {
		get { self[FormHeightKey.self] }
		set { self[FormHeightKey.self] = newValue }
	}
}

struct FormHeightKey: EnvironmentKey {
	static let defaultValue: CGFloat = 10_000	// outside a FormScroller: room for everything
}

// MARK: Parameters

/// The order the Parameters panel, the Key Map and the MIDI target menus list
/// the parameters in: the engine's, except that the four curve and shear
/// parameters follow Pinwheel, as they do in Globals. Display only; the
/// parameter indices (patch files, MIDI, OSC) are unchanged. A parameter's
/// index is also its mapping target index.
extension WHControls {
	static let paramDisplayOrder: [Int] = {
		let all = Array(0..<WHControls.paramCount)
		func name(_ i: Int) -> String { WHControls.paramName(i).replacingOccurrences(of: " ", with: "") }
		let curves = all.filter { ["EvenCurve", "OddCurve", "EvenShear", "OddShear"].contains(name($0)) }
		guard curves.count == 4, let pin = all.firstIndex(where: { name($0) == "Pinwheel" }) else { return all }
		var order = all.filter { !curves.contains($0) }
		order.insert(contentsOf: curves, at: pin + 1)
		return order
	}()
}

// MARK: Showing a control in its panel

/// A row of Parameters, Master or Globals to show: a click on the Perform
/// Bar's readout shows the control it names (the user's request, 2026-12-17)
enum RevealRow: Hashable {
	case param(Int), global(Int), master(Int), hue	// a parameter, a Global (its parameter), Master's

	var panel: PanelID {
		switch self {
		case .param: .params
		case .global: .globals
		case .master, .hue: .master
		}
	}

	/// the panel and row of a readout's control; no row for Outline (the
	/// Properties panel shows it whole)
	static func of(_ c: ReadoutControl) -> (PanelID, RevealRow?) {
		switch c {
		case let .param(i, prop): prop == .global ? (.globals, .global(i)) : (.params, .param(i))
		case let .master(i): (.master, .master(i))
		case .hue: (.master, .hue)
		case let .osc(owner, i, _):
			switch owner {
			case .master: (.master, .master(i))
			case .global: (.globals, .global(i))
			case .hue: (.master, .hue)
			default: (.params, .param(i))
			}
		case .drawMode: (.properties, nil)
		}
	}
}

/// Shows a control: its panel brought forward (or shown, where it was
/// last), scrolled to its row, and the row lit for a moment
@MainActor final class ControlReveal: ObservableObject {
	static let shared = ControlReveal()
	@Published private(set) var lit: RevealRow?
	/// a row to scroll to: the panel's FormScroller takes its own
	let scroll = PassthroughSubject<RevealRow, Never>()
	private var unlight: DispatchWorkItem?

	func reveal(_ c: ReadoutControl) {
		let (panel, row) = RevealRow.of(c)
		let layout = AppModel.shared.layout
		let appearing = !layout.isShown(panel)
		layout.reveal(panel)
		guard let row else { return }
		// once a panel just shown is there to scroll
		DispatchQueue.main.asyncAfter(deadline: .now() + (appearing ? 0.35 : 0.05)) {
			self.scroll.send(row)
			self.lit = row
			self.unlight?.cancel()
			let w = DispatchWorkItem { [weak self] in self?.lit = nil }
			self.unlight = w
			DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
		}
	}
}

/// a row ControlReveal can scroll to, lit while it's shown
private struct RevealRowMark: ViewModifier {
	let row: RevealRow
	@ObservedObject private var reveal = ControlReveal.shared

	func body(content: Content) -> some View {
		content
			.id(row)
			.background(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.fill(.tint.opacity(reveal.lit == row ? 0.28 : 0))
					.padding(.horizontal, -4)
					.padding(.vertical, -1)
					.animation(.easeOut(duration: reveal.lit == row ? 0.15 : 0.6), value: reveal.lit == row)
			)
	}
}

extension View {
	func revealRow(_ row: RevealRow) -> some View { modifier(RevealRowMark(row: row)) }
}

struct ParamsPanel: View {
	@EnvironmentObject private var model: AppModel
	@Environment(\.formWidth) private var formWidth
	@AppStorage(KeyBadge.defaultsKey) private var badges = false

	var body: some View {
		let _ = badges
		let fit = ParamColumn.fit(formWidth)
		// The workspace (or a floating window) scrolls it, both ways.
		Group {
			// Rows of fixed-width columns, not a Grid: a Grid measures every
			// cell again whenever one changes, about 10 ms per update here.
			VStack(alignment: .leading, spacing: 4) {
				HStack(spacing: ParamColumn.spacing) {
					KeyBadge(target: "")
					Text("Name").frame(width: ParamColumn.name, alignment: .leading)
					Text("Value").frame(minWidth: FormFit.sliderMin, maxWidth: .infinity, alignment: .leading)	// over the slider, which stretches
					ForEach(Array(fit.widths.enumerated()), id: \.offset) { c, w in
						Group {
							if c == 0 {
								Color.clear.frame(height: 1)	// Value's box, under Value
							} else {
								Text(c == ParamColumn.wave && w < ParamColumn.waveText ? "Wave" : ParamColumn.titles[c])
									.lineLimit(1)
							}
						}
						.frame(width: w, alignment: .leading)
					}
					Color.clear.frame(width: ParamColumn.mark, height: 1)	// over the oscillator marks
				}
				.font(.caption)
				.foregroundStyle(.secondary)
				ForEach(WHControls.paramDisplayOrder, id: \.self) { i in
					ParamRow(iParam: i, fit: fit)
						.revealRow(.param(i))
				}
			}
			.padding(ParamColumn.padding)
		}
	}
}

/// The Parameters panel's columns: the name, the slider (which stretches),
/// then Value's number box, Waveform, Amplitude, Frequency and Pulse Width,
/// fitted to the pane (FormFit), and an oscillator's mark at each row's end.
enum ParamColumn {
	static let spacing: CGFloat = 8
	static let padding: CGFloat = 10
	static let name: CGFloat = 96
	static let mark: CGFloat = 20	// WaveGlyph's width
	static let titles = ["Value", "Waveform", "Amplitude", "Frequency", "Pulse Width"]
	static let wave = 1	// Waveform's column
	/// Waveform's menu shows its name down to this width, then its shape
	static let waveText: CGFloat = 96
	// sized to the values the sample patches show (2026-11-18): Value,
	// Amplitude and Pulse Width fit nine characters in 99.5% (Pulse Width
	// was 70 points, which clipped one in twenty); Frequency often needs
	// ten (0.00972658)
	static let columns: [FormFit.Column] = [
		.init(max: NumberField.standardWidth, min: FormFit.boxMin),	// Value
		.init(max: 104, min: 48),	// Waveform
		.init(max: NumberField.standardWidth, min: FormFit.boxMin),	// Amplitude
		.init(max: NumberField.width(characters: 10), min: FormFit.boxMin),	// Frequency
		.init(max: NumberField.standardWidth, min: FormFit.boxMin),	// Pulse Width
	]
	/// the row but the slider and the columns: padding, badge, name, the
	/// gaps either side of the slider, the mark
	static var fixed: CGFloat { 2 * padding + KeyBadge.room(spacing) + name + spacing + spacing + mark }
	static func fit(_ width: CGFloat) -> FormFit {
		FormFit(width: width, fixed: fixed, spacing: spacing, columns: columns)
	}
	static var panelMin: CGFloat { FormFit.minWidth(fixed: fixed) }
}

/// The Frequency box of an oscillator (a parameter's, a Master control's,
/// Hue's or a global's): its frequency, or locked to the beat, its length
/// (OscBeats). A double-click goes between them (AppModel.toggleOscBeat);
/// right-click: as the patch was loaded or last saved.
struct FrequencyBox: View {
	@EnvironmentObject private var model: AppModel
	let owner: WHOscOwner
	let index: Int
	let width: CGFloat
	var dimmed = false

	var body: some View {
		// redraw for its row's changes: its own inputs don't change with them
		let _ = owner == .param || owner == .global ? model.changes.params[index].n
			: owner == .master ? model.changes.master[index].n : model.changes.main.n
		let ci = WHControls.paramControl(0, column: 2)	// every oscillator's is the same
		let beats = model.engine.oscBeats(owner, index: index), locked = beats > 0
		NumberField(
			value: locked ? beats : model.oscSetting(owner, index, .freq),
			format: { locked ? OscBeats.text($0) : paramText($0, ci) },
			parse: { WHControls.parse($0, control: ci) },
			commit: { v in
				if locked {
					model.setOscBeats(owner, index, v)
				} else if owner == .param {
					model.setParam(index, .freq, v)
				} else {
					model.setOsc(owner, index, .freq, v)
				}
			},
			step: locked ? { v, d, _ in OscBeats.step(v, d) } : spinStep(ci),
			lo: locked ? OscBeats.lengths.first : ci.editClamp.boolValue ? ci.editMin : nil,	// no hi: Frequency's is INT_MAX
			hi: locked ? OscBeats.lengths.last : nil,
			width: width,
			dimmed: dimmed,
			onDoubleClick: { [model, owner, index] in model.toggleOscBeat(owner, index) },
			onReset: { [model, owner, index] in model.resetOscTiming(owner, index) },
			words: locked ? { OscBeats.parse($0) } : nil,
			tip: locked ? "Locked to the beat: one cycle every \(OscBeats.text(beats)), its peak on the one. Double-click for a plain frequency."
				: "Double-click to lock this oscillator to the beat.")
	}
}

struct ParamRow: View {
	@EnvironmentObject private var model: AppModel
	let iParam: Int
	let fit: FormFit

	private func control(_ col: Int) -> WHControlInfo {
		WHControls.paramControl(iParam, column: col)
	}

	/// a column's name for VoiceOver: "Ring Growth amplitude"
	private func spoken(_ prop: WHParamProperty) -> String {
		let name = WHControls.paramName(iParam)
		switch prop {
		case .val: return name
		case .wave: return name + " waveform"
		case .amp: return name + " amplitude"
		case .freq: return name + " frequency"
		case .PW: return name + " pulse width"
		default: return name
		}
	}

	private func field(_ prop: WHParamProperty, column: Int, width: CGFloat, dimmed: Bool = false) -> some View {
		let ci = control(column)
		let bounded = ci.editClamp.boolValue
		return NumberField(
			value: model.engine.paramValue(iParam, property: prop),
			format: { paramText($0, ci) },
			parse: { WHControls.parse($0, control: ci) },
			commit: { model.setParam(iParam, prop, $0) },
			// Value: as its slider moves; the oscillator columns, by their increment
			step: column == 0 ? sliderStep(WHControls.paramControl(iParam, column: 0),
					norm: { [iParam] in WHControls.paramPosition(iParam, value: $0) },
					denorm: { [iParam] in WHControls.paramValue(iParam, position: $0) })
				: spinStep(ci),
			lo: bounded ? ci.editMin : nil,
			hi: bounded && ci.editMax < Double(Int32.max) ? ci.editMax : nil,	// not Frequency's INT_MAX
			defaultValue: model.engine.loadedParamValue(iParam, property: prop),	// the patch as loaded or last saved
			width: width,
			dimmed: dimmed,
			onDoubleClick: prop == .amp ? { [model, iParam] in model.startOscMedium(.param, iParam) } : nil)
			.accessibilityLabel(spoken(prop))
			.midiLearnable(WHMappingInfo.targetTag(iParam), prop: prop.rawValue)	// MIDI Learn mode
	}

	var body: some View {
		let _ = model.changes.params[iParam].n	// redraw for this row's changes only
		let e = model.engine
		// does nothing now (another control holds it back): dimmed, still
		// editable, the reason in its name's tip (the user's request, 2026-12-09)
		let deps = ControlDependencies(model: model)
		let why = deps.param(iParam)
		let osc = deps.oscillator(.param, iParam)
		HStack(spacing: ParamColumn.spacing) {
			KeyBadge(target: WHMappingInfo.targetTag(iParam), prop: WHParamProperty.val.rawValue)
			Text(WHControls.paramName(iParam))
				.lineLimit(1)
				.foregroundStyle(why == nil ? .primary : .tertiary)
				.controlTip(ControlTips.params[iParam].withReason(why), target: WHMappingInfo.targetTag(iParam), prop: WHParamProperty.val.rawValue)
				.frame(width: ParamColumn.name, alignment: .leading)
			PositionSlider(
				value: e.paramValue(iParam, property: .val),
				control: control(0),
				norm: { WHControls.paramPosition(iParam, value: $0) },
				denorm: { WHControls.paramValue(iParam, position: $0) },
				commit: { model.setParam(iParam, .val, $0) },
				defaultValue: model.engine.loadedParamValue(iParam, property: .val),
				width: FormFit.sliderMin,
				marker: .param(iParam))
				.opacity(why == nil ? 1 : ControlDependencies.dimmedOpacity)
				// for VoiceOver: its name, and its value as the box shows it (not the position)
				.accessibilityLabel(spoken(.val))
				.accessibilityValue(paramText(e.paramValue(iParam, property: .val), control(0)))
				.midiLearnable(WHMappingInfo.targetTag(iParam), prop: WHParamProperty.val.rawValue)	// MIDI Learn mode
			if let w = fit.width(0) {
				field(.val, column: 0, width: w, dimmed: why != nil)
			}
			if let w = fit.width(1) {
				WaveformMenu(iParam: iParam, width: w)
					.opacity(why != nil || osc.rest ? ControlDependencies.dimmedOpacity : 1)
					.accessibilityLabel(spoken(.wave))
					.midiLearnable(WHMappingInfo.targetTag(iParam), prop: WHParamProperty.wave.rawValue)
			}
			if let w = fit.width(2) {
				field(.amp, column: 1, width: w, dimmed: why != nil || osc.amp)
			}
			if let w = fit.width(3) {
				FrequencyBox(owner: .param, index: iParam, width: w, dimmed: why != nil || osc.rest)
					.accessibilityLabel(spoken(.freq))
					.midiLearnable(WHMappingInfo.targetTag(iParam), prop: WHParamProperty.freq.rawValue)	// MIDI Learn mode
			}
			if let w = fit.width(4) {
				// only the Pulse wave uses it (WhorldDef.h PW), so it's greyed
				// for the others, still editable (the user's request, 2026-11-23)
				let pulse = Int(e.paramValue(iParam, property: .wave)) == WaveGlyph.pulse
				field(.PW, column: 3, width: w, dimmed: !pulse || why != nil || osc.rest)
			}
			OscillatorMark(iParam: iParam)
		}
	}
}

/// A parameter's oscillator waveform: a menu of the names, or where the
/// column has narrowed, of the shapes (FormFit)
struct WaveformMenu: View {
	@EnvironmentObject private var model: AppModel
	let iParam: Int
	let width: CGFloat

	var body: some View {
		let _ = model.changes.params[iParam].n	// redraw for this row's changes
		let e = model.engine
		WaveMenu(
			selection: Binding(
				get: { Int(e.paramValue(iParam, property: .wave)) },
				set: { model.setParam(iParam, .wave, Double($0)) }),
			// a two-finger tap: the patch's waveform as loaded or last saved, as
			// the row's boxes and slider do (the user's request, 2026-11-23)
			reset: {
				let d = e.loadedParamValue(iParam, property: .wave)
				if e.paramValue(iParam, property: .wave) != d { model.setParam(iParam, .wave, d) }
			},
			width: width)
	}
}

/// An oscillator's waveform menu, Parameters' and the extra oscillators'
/// alike: the names, or where the column has narrowed, the shapes
struct WaveMenu: View {
	let selection: Binding<Int>
	let reset: () -> Void
	let width: CGFloat

	var body: some View {
		if width >= ParamColumn.waveText {
			Picker("", selection: selection) {
				ForEach(0..<WHControls.waveformCount, id: \.self) { w in
					Text(WHControls.waveformName(w)).tag(w)
				}
			}
			.labelsHidden()
			.frame(width: width)
			.overlay(SecondaryClickReset { reset() })
		} else {
			Menu {
				Picker("", selection: selection) {
					ForEach(0..<WHControls.waveformCount, id: \.self) { w in
						Label { Text(WHControls.waveformName(w)) } icon: { Image(nsImage: WaveGlyph.image(w)) }.tag(w)
					}
				}
				.pickerStyle(.inline)
				.labelsHidden()
			} label: {
				Image(nsImage: WaveGlyph.image(selection.wrappedValue))
			}
			.menuStyle(.borderlessButton)	// a small grey chevron, not the accent box (the design audit, 2026-11-24)
			.hoverTip("Waveform: \(WHControls.waveformName(selection.wrappedValue))")
			.frame(width: width)
			.overlay(SecondaryClickReset { reset() })
		}
	}
}

/// Over a SwiftUI control: a secondary click (a two-finger tap, a right
/// click or a Control-click) calls `reset`, as on the number boxes and
/// sliders; every other click goes through to the control beneath.
struct SecondaryClickReset: NSViewRepresentable {
	let reset: () -> Void

	final class Catcher: NSView {
		var reset: (() -> Void)?

		private static func isSecondary(_ e: NSEvent?) -> Bool {
			guard let e else { return false }
			return e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
		}
		override func hitTest(_ point: NSPoint) -> NSView? {
			Self.isSecondary(NSApp.currentEvent) ? super.hitTest(point) : nil
		}
		override func rightMouseDown(with event: NSEvent) { reset?() }
		override func mouseDown(with event: NSEvent) {
			if event.modifierFlags.contains(.control) { reset?() } else { super.mouseDown(with: event) }
		}
		override func menu(for event: NSEvent) -> NSMenu? { nil }
	}

	func makeNSView(context: Context) -> Catcher {
		let v = Catcher()
		v.reset = reset
		return v
	}

	func updateNSView(_ v: Catcher, context: Context) { v.reset = reset }
}

/// The oscillator waveforms' shapes, small, for WaveformMenu (in the
/// engine's order: Triangle, Sine, Ramp Up, Ramp Down, Square, Pulse,
/// Random, Random Ramp)
enum WaveGlyph {
	static let pulse = 5
	private static var cache: [Int: NSImage] = [:]

	static func image(_ w: Int) -> NSImage {
		if let i = cache[w] { return i }
		let size = NSSize(width: 20, height: 12)
		let image = NSImage(size: size, flipped: false) { r in
			let lo = r.minY + 2, hi = r.maxY - 2, mid = r.midY
			let x0 = r.minX + 1, x1 = r.maxX - 1, span = x1 - x0
			func x(_ f: CGFloat) -> CGFloat { x0 + f * span }
			func y(_ f: CGFloat) -> CGFloat { lo + f * (hi - lo) }
			let p = NSBezierPath()
			switch w {
			case 0:	// Triangle
				p.move(to: NSPoint(x: x(0), y: mid))
				p.line(to: NSPoint(x: x(0.25), y: hi))
				p.line(to: NSPoint(x: x(0.75), y: lo))
				p.line(to: NSPoint(x: x(1), y: mid))
			case 1:	// Sine
				p.move(to: NSPoint(x: x(0), y: mid))
				for i in 1...40 {
					let f = CGFloat(i) / 40
					p.line(to: NSPoint(x: x(f), y: mid + sin(f * 2 * .pi) * (hi - mid)))
				}
			case 2:	// Ramp Up
				p.move(to: NSPoint(x: x(0), y: lo))
				p.line(to: NSPoint(x: x(0.5), y: hi))
				p.line(to: NSPoint(x: x(0.5), y: lo))
				p.line(to: NSPoint(x: x(1), y: hi))
			case 3:	// Ramp Down
				p.move(to: NSPoint(x: x(0), y: hi))
				p.line(to: NSPoint(x: x(0.5), y: lo))
				p.line(to: NSPoint(x: x(0.5), y: hi))
				p.line(to: NSPoint(x: x(1), y: lo))
			case 4:	// Square
				p.move(to: NSPoint(x: x(0), y: hi))
				p.line(to: NSPoint(x: x(0.5), y: hi))
				p.line(to: NSPoint(x: x(0.5), y: lo))
				p.line(to: NSPoint(x: x(1), y: lo))
			case 5:	// Pulse
				p.move(to: NSPoint(x: x(0), y: lo))
				p.line(to: NSPoint(x: x(0.3), y: lo))
				p.line(to: NSPoint(x: x(0.3), y: hi))
				p.line(to: NSPoint(x: x(0.45), y: hi))
				p.line(to: NSPoint(x: x(0.45), y: lo))
				p.line(to: NSPoint(x: x(1), y: lo))
			case 6:	// Random: steps
				let v: [CGFloat] = [0.7, 0.15, 0.95, 0.4, 0.8]
				p.move(to: NSPoint(x: x(0), y: y(v[0])))
				for (i, f) in v.enumerated() {
					p.line(to: NSPoint(x: x(CGFloat(i) / 5), y: y(f)))
					p.line(to: NSPoint(x: x(CGFloat(i + 1) / 5), y: y(f)))
				}
			default:	// Random Ramp: straight lines between random values
				let v: [CGFloat] = [0.7, 0.15, 0.95, 0.4, 0.8, 0.3]
				p.move(to: NSPoint(x: x(0), y: y(v[0])))
				for (i, f) in v.enumerated().dropFirst() {
					p.line(to: NSPoint(x: x(CGFloat(i) / 5), y: y(f)))
				}
			}
			p.lineWidth = 1.4
			p.lineJoinStyle = .round
			p.lineCapStyle = .round
			NSColor.black.setStroke()
			p.stroke()
			return true
		}
		image.isTemplate = true
		image.accessibilityDescription = WHControls.waveformName(w)
		cache[w] = image
		return image
	}
}

/// A wave at the end of the row of a parameter its oscillator is moving
/// (amplitude and frequency both nonzero), with what it's doing in its tip:
/// in view however narrow the panel, when the oscillator columns are hidden
/// (the user's request, 2026-11-22). The symbol is drawn as text: as an
/// Image it stayed blank for a patch opened at launch (its tip was there;
/// found 2026-11-22).
struct OscillatorMark: View {
	let iParam: Int

	var body: some View {
		OscSwitch(owner: .param, index: iParam, panel: OscSwitch.parameters)
	}
}

/// The wave at a row's end (OscillatorMark, ExtraOscMark): shown while the
/// oscillator's settings move it (Amplitude and Frequency not 0), in the
/// teal of its band; a click switches the oscillator off (greyed: it keeps
/// running, moving nothing, its settings kept) and on again (the user's
/// request, 2026-12-08). Saved with the patch, with Undo. Right-click: the
/// panel's oscillators all off or all on.
struct OscSwitch: View {
	@EnvironmentObject private var model: AppModel
	let owner: WHOscOwner
	let index: Int
	let panel: () -> [(owner: WHOscOwner, index: Int)]

	static func parameters() -> [(owner: WHOscOwner, index: Int)] {
		WHControls.paramDisplayOrder.filter { $0 < WHMappingInfo.paramTargetCount }.map { (WHOscOwner.param, $0) }
	}
	static func master() -> [(owner: WHOscOwner, index: Int)] {
		(0..<WHControls.masterCount).map { (WHOscOwner.master, $0) } + [(WHOscOwner.hue, 0)]
	}
	static func globals() -> [(owner: WHOscOwner, index: Int)] {
		(0..<WHControls.globalCount).map { (WHOscOwner.global, WHControls.param(forGlobal: $0)) }
	}

	var body: some View {
		let _ = owner == .param || owner == .global ? model.changes.params[index].n
			: owner == .master ? model.changes.master[index].n : model.changes.main.n
		let e = model.engine
		ZStack {
			if model.oscHasSwing(owner, index) {
				let off = e.oscOff(owner, index: index)
				let wave = Int(model.oscSetting(owner, index, .wave))
				let amp = model.oscSetting(owner, index, .amp), freq = model.oscSetting(owner, index, .freq)
				let ampText = owner == .param ? paramText(amp, WHControls.paramControl(index, column: 1)) : paramText(amp, oscControl(owner, index, .amp))
				let freqText = owner == .param ? paramText(freq, WHControls.paramControl(index, column: 2)) : paramText(freq, oscControl(owner, index, .freq))
				let beats = e.oscBeats(owner, index: index)
				let settings = "\(WHControls.waveformName(wave)), amplitude \(ampText), "
					+ (beats > 0 ? "a cycle every \(OscBeats.text(beats)), on the beat" : "frequency \(freqText)")
				Button {
					model.setOscOff(owner, index, !off)
				} label: {
					// drawn as text: as an Image it stayed blank for a patch
					// opened at launch (found 2026-11-22)
					Text(Image(nsImage: WaveGlyph.image(wave)))
						.foregroundStyle(off ? Color.secondary : Color(nsColor: KeySlider.Slider.oscillatorColor))	// off: grey, as the dimmed Pulse Width
						.frame(width: ParamColumn.mark)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.hoverTip(off
					? "Its oscillator is off: \(settings), kept. Click to switch it on."
					: "Its oscillator moves it: \(settings). Click to switch it off (its settings are kept). Widen the panel to see the oscillator columns.")
				.accessibilityLabel(off ? "Oscillator off" : "Oscillator on")
				.accessibilityHint("Switches the oscillator " + (off ? "on" : "off"))
				.contextMenu {
					Button("Switch All Oscillators Off") { model.setOscsOff(panel(), true) }
					Button("Switch All Oscillators On") { model.setOscsOff(panel(), false) }
				}
				// MIDI Learn mode: a click maps its on/off (a switch target)
				.midiLearnable(WHMappingInfo.targetTag(WHMappingInfo.oscSwitchTarget(owner, index: index)))
			}
		}
		.frame(width: ParamColumn.mark)
	}
}

// MARK: Master

/// Master's and Globals' rows: a name, a slider that stretches, then
/// Value's number box and, as Parameters has (the user's request,
/// 2026-12-08), the oscillator's Waveform, Amplitude, Frequency and Pulse
/// Width, fitted to the pane as Parameters' are (FormFit, ParamColumn's
/// columns), and the oscillator's mark at the row's end
enum SliderRowFit {
	static let spacing: CGFloat = 8
	static let padding: CGFloat = 12
	static func fixed(name: CGFloat) -> CGFloat {
		2 * padding + KeyBadge.room(spacing) + name + spacing + spacing + ParamColumn.mark
	}
	static func fit(_ width: CGFloat, name: CGFloat) -> FormFit {
		FormFit(width: width, fixed: fixed(name: name), spacing: spacing, columns: ParamColumn.columns)
	}
}

/// The column titles over Master's and Globals' rows, while their
/// oscillator columns show, as over Parameters'
struct OscColumnHeader: View {
	let fit: FormFit
	let name: CGFloat

	var body: some View {
		HStack(spacing: SliderRowFit.spacing) {
			KeyBadge(target: "")
			Text("Name").frame(width: name, alignment: .leading)
			Text("Value").frame(minWidth: FormFit.sliderMin, maxWidth: .infinity, alignment: .leading)	// over the slider
			ForEach(Array(fit.widths.enumerated()), id: \.offset) { c, w in
				Group {
					if c == 0 {
						Color.clear.frame(height: 1)	// Value's box, under Value
					} else {
						Text(c == ParamColumn.wave && w < ParamColumn.waveText ? "Wave" : ParamColumn.titles[c])
							.lineLimit(1)
					}
				}
				.frame(width: w, alignment: .leading)
			}
			Color.clear.frame(width: ParamColumn.mark, height: 1)	// over the oscillator marks
		}
		.font(.caption)
		.foregroundStyle(.secondary)
	}
}

/// A master property's, global's or Hue's oscillator (the user's request,
/// 2026-12-08), after the row's Value box: Waveform, Amplitude, Frequency
/// and Pulse Width as far as they fit, and the mark, as a parameter's row
struct OscColumns: View {
	@EnvironmentObject private var model: AppModel
	let owner: WHOscOwner
	let index: Int
	let fit: FormFit
	/// the row does nothing now (ControlDependencies): all dimmed
	var inert = false

	private func field(_ prop: WHParamProperty, width: CGFloat, dimmed: Bool = false) -> some View {
		let ci = oscControl(owner, index, prop)
		let bounded = ci.editClamp.boolValue
		// Master's and Hue's boxes drop trailing zeros (the design audit,
		// 2026-11-24), so their amplitudes do too; a global's keep three, as Globals' values
		let trim = prop == .amp && owner != .global
		return NumberField(
			value: model.engine.oscValue(owner, index: index, property: prop),
			format: { trim ? trimmedZeros(paramText($0, ci)) : paramText($0, ci) },
			parse: { WHControls.parse($0, control: ci) },
			commit: { model.setOsc(owner, index, prop, $0) },
			step: spinStep(ci),
			lo: bounded ? ci.editMin : nil,
			hi: bounded && ci.editMax < Double(Int32.max) ? ci.editMax : nil,	// not Frequency's INT_MAX
			defaultValue: model.engine.loadedOscValue(owner, index: index, property: prop),
			width: width,
			dimmed: dimmed,
			onDoubleClick: prop == .amp ? { [model, owner, index] in model.startOscMedium(owner, index) } : nil)
			.accessibilityLabel(AppModel.oscTitle(owner, index, prop))
			.midiLearnable(learnTag, prop: prop.rawValue)	// MIDI Learn mode
	}

	/// the oscillator's mapping target, for MIDI Learn
	private var learnTag: String? {
		let t = WHMappingInfo.oscTarget(owner, index: index)
		return t >= 0 ? WHMappingInfo.targetTag(t) : nil
	}

	var body: some View {
		// redraw for the row's changes (MIDI, OSC, Undo), not only its own edits
		let _ = owner == .master ? model.changes.master[index].n : owner == .global ? model.changes.params[index].n : model.changes.main.n
		let e = model.engine
		let osc = ControlDependencies(model: model).oscillator(owner, index)
		Group {
			if let w = fit.width(1) {
				WaveMenu(
					selection: Binding(
						get: { Int(e.oscValue(owner, index: index, property: .wave)) },
						set: { model.setOsc(owner, index, .wave, Double($0)) }),
					reset: {
						let d = e.loadedOscValue(owner, index: index, property: .wave)
						if e.oscValue(owner, index: index, property: .wave) != d { model.setOsc(owner, index, .wave, d) }
					},
					width: w)
					.opacity(inert || osc.rest ? ControlDependencies.dimmedOpacity : 1)
					.accessibilityLabel(AppModel.oscTitle(owner, index, .wave))
					.midiLearnable(learnTag, prop: WHParamProperty.wave.rawValue)
			}
			if let w = fit.width(2) {
				field(.amp, width: w, dimmed: inert || osc.amp)
			}
			if let w = fit.width(3) {
				FrequencyBox(owner: owner, index: index, width: w, dimmed: inert || osc.rest)
					.accessibilityLabel(AppModel.oscTitle(owner, index, .freq))
					.midiLearnable(learnTag, prop: WHParamProperty.freq.rawValue)	// MIDI Learn mode
			}
			if let w = fit.width(4) {
				// only the Pulse wave uses it, so it's greyed for the others, as a parameter's
				let pulse = Int(e.oscValue(owner, index: index, property: .wave)) == WaveGlyph.pulse
				field(.PW, width: w, dimmed: !pulse || inert || osc.rest)
			}
			ExtraOscMark(owner: owner, index: index)
		}
	}
}

/// An extra oscillator's mark at its row's end, as OscillatorMark: its
/// wave's shape while it moves (Amplitude and Frequency not 0)
struct ExtraOscMark: View {
	let owner: WHOscOwner
	let index: Int

	var body: some View {
		OscSwitch(owner: owner, index: index, panel: owner == .global ? OscSwitch.globals : OscSwitch.master)
	}
}

struct MasterPanel: View {
	static let name: CGFloat = 72
	/// the narrowest the panel gets before it scrolls (FormFit)
	static var minWidth: CGFloat { FormFit.minWidth(fixed: SliderRowFit.fixed(name: name)) }
	@Environment(\.formWidth) private var formWidth
	@AppStorage(KeyBadge.defaultsKey) private var badges = false

	var body: some View {
		let _ = badges
		let fit = SliderRowFit.fit(formWidth, name: Self.name)
		// spacing 4, as Parameters and Globals: their rows line up side by
		// side (the design audit, 2026-11-24: Master's were 2 points taller)
		VStack(alignment: .leading, spacing: 4) {	// rows of fixed columns around a stretching slider
			if fit.widths.count > 1 {	// the oscillator columns show: their titles
				OscColumnHeader(fit: fit, name: Self.name)
			}
			ForEach(0..<WHControls.masterCount, id: \.self) { i in
				// the patch's Tempo's place: no row (Origin Rate, there from
				// 2026-12-17, is in the Properties' Origin group, 2026-12-18)
				if i == MasterProp.tempo.rawValue {
					EmptyView()
				} else {
					MasterRow(i: i, fit: fit)
						.revealRow(.master(i))
				}
				if i == MasterProp.hueSpan.rawValue {
					HueRow(fit: fit)	// after Hue Span: the two shape the colors
						.revealRow(.hue)
				}
			}
		}
		.padding(SliderRowFit.padding)
	}
}

struct MasterRow: View {
	@EnvironmentObject private var model: AppModel
	let i: Int
	let fit: FormFit	// the number box's and oscillator columns' widths

	var body: some View {
		let _ = model.changes.master[i].n	// redraw for this row's changes only
		let ci = WHControls.masterControl(i)
		let value = model.engine.masterValue(i)
		let why = ControlDependencies(model: model).master(i)	// does nothing now: dimmed
		HStack(spacing: SliderRowFit.spacing) {
			KeyBadge(target: WHMappingInfo.targetTag(WHMappingInfo.paramTargetCount + i))
			Text(WHControls.masterName(i))
				.lineLimit(1)
				.foregroundStyle(why == nil ? .primary : .tertiary)
				.controlTip(ControlTips.master[i].withReason(why), target: WHMappingInfo.targetTag(WHMappingInfo.paramTargetCount + i))
				.frame(width: MasterPanel.name, alignment: .leading)
			PositionSlider(
				value: value,
				control: ci,
				norm: { WHControls.masterPosition(i, value: $0) },
				denorm: { WHControls.masterValue(i, position: $0) },
				commit: { model.setMaster(i, $0) },
				defaultValue: model.engine.loadedMasterValue(i),
				step: { masterStep(i, ci, $0, $1, $2) },
				width: FormFit.sliderMin,
				marker: .master(i))
				.opacity(why == nil ? 1 : ControlDependencies.dimmedOpacity)
				.accessibilityLabel(WHControls.masterName(i))	// VoiceOver: as the box shows it
				.accessibilityValue(masterText(i, value))
				.midiLearnable(WHMappingInfo.targetTag(WHMappingInfo.paramTargetCount + i))	// MIDI Learn mode
			if let box = fit.width(0) {
				NumberField(
					value: value,
					format: { masterText(i, $0) },
					parse: { WHControls.parseMaster(i, text: $0) },
					commit: { model.setMaster(i, $0) },
					step: { masterStep(i, ci, $0, $1, $2) },	// no stepper: as the slider
					lo: WHControls.masterValue(i, position: Double(ci.rangeMin)),
					hi: WHControls.masterValue(i, position: Double(ci.rangeMax)),
					defaultValue: model.engine.loadedMasterValue(i),
					width: box,
					dimmed: why != nil)
					.accessibilityLabel(WHControls.masterName(i))
					.midiLearnable(WHMappingInfo.targetTag(WHMappingInfo.paramTargetCount + i))
			}
			OscColumns(owner: .master, index: i, fit: fit, inert: why != nil)
		}
	}
}

/// Master's Hue row (Mac addition, V1's Hue): the patch's Hue main
/// property, 0 to 360 degrees, offsetting the hue of new rings. Image >
/// Rotate Hue adds 90 to it.
struct HueRow: View {
	@EnvironmentObject private var model: AppModel
	let fit: FormFit

	var body: some View {
		let _ = model.changes.main.n
		let value = model.engine.hue
		let step: (Double, Int, KeyStep) -> Double = { v, d, k in	// 1% of 360 degrees, as the slider, to a tenth
			(min(max(k.apply(v, size: 3.6, direction: d), 0), 360) * 10).rounded() / 10
		}
		let why = ControlDependencies(model: model).hue	// does nothing now: dimmed
		HStack(spacing: SliderRowFit.spacing) {
			KeyBadge(target: "Hue")
			Text("Hue")
				.lineLimit(1)
				.foregroundStyle(why == nil ? .primary : .tertiary)
				.controlTip(ControlTips.hue.withReason(why), target: "Hue")
				.frame(width: MasterPanel.name, alignment: .leading)
			KeySlider(position: min(max(value, 0), 360), range: 0...360,
				set: { model.setHue($0) },
				reset: { model.setHue(model.engine.loadedHue) },
				step: { d, k in model.setHue(step(value, d, k)) },
				marker: .hue)
				.frame(minWidth: FormFit.sliderMin, maxWidth: .infinity, minHeight: 18, maxHeight: 18)
				.opacity(why == nil ? 1 : ControlDependencies.dimmedOpacity)
				.accessibilityLabel("Hue")
				.accessibilityValue(hueText(value))
				.midiLearnable("Hue")	// MIDI Learn mode
			if let box = fit.width(0) {
				NumberField(
					value: value,
					format: { hueText($0) },
					parse: { min(max(Double($0.trimmingCharacters(in: .whitespaces)) ?? value, 0), 360) },
					commit: { model.setHue($0) },
					step: step,
					lo: 0,
					hi: 360,
					defaultValue: model.engine.loadedHue,
					width: box,
					dimmed: why != nil)
					.accessibilityLabel("Hue")
					.midiLearnable("Hue")
			}
			OscColumns(owner: .hue, index: 0, fit: fit, inert: why != nil)
		}
	}
}

// MARK: Globals

struct GlobalsPanel: View {
	static let name: CGFloat = 96
	/// the narrowest the panel gets before it scrolls (FormFit)
	static var minWidth: CGFloat { FormFit.minWidth(fixed: SliderRowFit.fixed(name: name)) }
	@Environment(\.formWidth) private var formWidth
	@AppStorage(KeyBadge.defaultsKey) private var badges = false

	var body: some View {
		let _ = badges
		let fit = SliderRowFit.fit(formWidth, name: Self.name)
		VStack(alignment: .leading, spacing: 4) {	// rows of fixed columns around a stretching slider
			if fit.widths.count > 1 {	// the oscillator columns show: their titles
				OscColumnHeader(fit: fit, name: Self.name)
			}
			ForEach(0..<WHControls.globalCount, id: \.self) { g in
				GlobalRow(i: WHControls.param(forGlobal: g), fit: fit)
					.revealRow(.global(WHControls.param(forGlobal: g)))
			}
		}
		.padding(SliderRowFit.padding)
	}
}

struct GlobalRow: View {
	@EnvironmentObject private var model: AppModel
	let i: Int	// parameter index
	let fit: FormFit

	var body: some View {
		let _ = model.changes.params[i].n	// redraw for this row's changes only
		let ci = WHControls.globalControl(i)
		let value = model.engine.paramValue(i, property: .global)
		let why = ControlDependencies(model: model).global(i)	// does nothing now: dimmed
		HStack(spacing: SliderRowFit.spacing) {
			KeyBadge(target: WHMappingInfo.targetTag(i), prop: WHParamProperty.global.rawValue)
			Text(WHControls.paramName(i))
				.lineLimit(1)
				.foregroundStyle(why == nil ? .primary : .tertiary)
				.controlTip(ControlTips.global(i).withReason(why), target: WHMappingInfo.targetTag(i), prop: WHParamProperty.global.rawValue)
				.frame(width: GlobalsPanel.name, alignment: .leading)
			PositionSlider(
				value: value,
				control: ci,
				norm: { WHControls.globalPosition(i, value: $0) },
				denorm: { WHControls.globalValue(i, position: $0) },
				commit: { model.setParam(i, .global, $0) },
				defaultValue: model.engine.loadedParamValue(i, property: .global),
				width: FormFit.sliderMin,
				marker: .global(i))
				.opacity(why == nil ? 1 : ControlDependencies.dimmedOpacity)
				.accessibilityLabel(WHControls.paramName(i) + " global")	// VoiceOver: as the box shows it
				.accessibilityValue(paramText(value, ci))
				.midiLearnable(WHMappingInfo.targetTag(i), prop: WHParamProperty.global.rawValue)	// MIDI Learn mode
			if let box = fit.width(0) {
				NumberField(
					value: value,
					format: { paramText($0, ci) },
					parse: { WHControls.parse($0, control: ci) },
					commit: { model.setParam(i, .global, $0) },
					step: sliderStep(ci, norm: { WHControls.globalPosition(i, value: $0) },
						denorm: { WHControls.globalValue(i, position: $0) }),	// as its slider moves
					lo: ci.editMin,
					hi: ci.editMax,
					defaultValue: model.engine.loadedParamValue(i, property: .global),
					width: box,
					dimmed: why != nil)
					.accessibilityLabel(WHControls.paramName(i) + " global")
					.midiLearnable(WHMappingInfo.targetTag(i), prop: WHParamProperty.global.rawValue)
			}
			OscColumns(owner: .global, index: i, fit: fit, inert: why != nil)
		}
	}
}

// MARK: Properties (main properties): PropertyChips.swift

// MARK: Showing

extension NSView {
	/// In a window that's at least partly on screen: not behind the full-
	/// screen picture, minimized, or on another Space. The panels' timers
	/// skip their work otherwise (2026-11-25: they ran on in full screen,
	/// where smoothness matters most).
	var isShowing: Bool {
		guard let w = window, w.isVisible, w.occlusionState.contains(.visible) else { return false }
		return !isHiddenOrHasHiddenAncestor
	}
}

@MainActor
enum PanelsShowing {
	/// the Whorld window or a floating panel's window is at least partly on screen
	static var any: Bool {
		let showing = { (w: NSWindow?) -> Bool in w.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false }
		return showing(AppModel.shared.mainWindow) || AppModel.shared.layout.floatingWindows.values.contains { showing($0.window) }
	}
}

// MARK: Info icons

/// An explanation behind an ⓘ (panel titles, while tips on hover are on;
/// Settings; the user's request, 2026-11-19), or a panel's ⋯ > About: a
/// click on the icon shows it, and it stays until the pointer is away from
/// it and the icon; hovering shows nothing. Where the pointer is is checked
/// a few times a second (a quick move away can miss a hover change).
@MainActor
final class InfoPopover: NSObject, NSPopoverDelegate {
	static let shared = InfoPopover()

	private var popover: NSPopover?
	private weak var anchor: NSView?
	private var anchorRect = NSRect.zero	// in the anchor's coordinates
	private var timer: Timer?

	/// Shows the text by a rect of a view, or closes it if it's showing there.
	/// `followPointer` false (opened from a menu, the pointer elsewhere; the
	/// user's report, 2026-11-25: About… closed at once): it stays until a
	/// click elsewhere or Esc.
	func toggle(_ text: String, from view: NSView, rect: NSRect, followPointer: Bool = true) {
		let same = popover != nil && anchor === view && anchorRect == rect
		close()
		guard !same else { return }
		let p = NSPopover()
		p.behavior = .transient	// a click elsewhere closes it too
		p.delegate = self
		let host = NSHostingController(rootView: Text(text)
			.font(.callout)
			.fixedSize(horizontal: false, vertical: true)
			.frame(width: 300, alignment: .leading)
			.padding(12))
		p.contentViewController = host
		// its size before it's placed: guessed too tall otherwise, then shrunk
		// from the bottom, so one opened above its icon was left far over it
		// (the user's report, 2026-12-22)
		p.contentSize = host.sizeThatFits(in: NSSize(width: 324, height: CGFloat.greatestFiniteMagnitude))
		p.show(relativeTo: rect, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)	// below
		popover = p
		anchor = view
		anchorRect = rect
		guard followPointer else { return }
		var away = 0
		timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
			MainActor.assumeIsolated {
				let near = InfoPopover.shared.pointerIsNear()
				away = near ? 0 : away + 1
				if away >= 3 { InfoPopover.shared.close() }	// away a moment: time to cross from the icon to the popover
			}
		}
	}

	private func pointerIsNear() -> Bool {
		let p = NSEvent.mouseLocation
		if let w = popover?.contentViewController?.view.window, w.frame.contains(p) { return true }
		guard let v = anchor, let w = v.window else { return false }
		return w.convertToScreen(v.convert(anchorRect, to: nil)).insetBy(dx: -4, dy: -4).contains(p)
	}

	func close() {
		timer?.invalidate()
		timer = nil
		popover?.close()
		popover = nil
		anchor = nil
	}

	nonisolated func popoverDidClose(_ notification: Notification) {
		MainActor.assumeIsolated {
			if let p = notification.object as? NSPopover, p === popover {
				timer?.invalidate()
				timer = nil
				popover = nil
				anchor = nil
			}
		}
	}
}

/// An ⓘ that shows an explanation when clicked (InfoPopover)
struct InfoButton: View {
	let text: String
	var small = false	// a panel title's (caption size)
	/// shown only while View > Show Tips on Hover is on (a panel title's:
	/// the ⓘs show whether tips are on; the user's idea, 2026-11-25)
	var withTips = false
	@State private var anchor = ViewAnchor()
	@AppStorage(HoverTips.key) private var tipsOn = true

	var body: some View {
		if !withTips || tipsOn { button }
	}

	private var button: some View {
		Button {
			if let v = anchor.view { InfoPopover.shared.toggle(text, from: v, rect: v.bounds) }
		} label: {
			Image(systemName: "info.circle")
				.font(small ? .caption : nil)
				.foregroundStyle(.secondary)
		}
		.buttonStyle(.borderless)
		.background(ViewAnchor.Probe(anchor: anchor))
		.accessibilityLabel("More about this")
	}
}
