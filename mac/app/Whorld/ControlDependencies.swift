// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

import Foundation

/// Controls that do nothing while another holds them back (the user's
/// request, 2026-12-09): Spread while Copies is 1, Shear while its Curve is
/// 0, and so on. A panel dims such a control, still editable, and its
/// name's tip says why. A control counts as held back only while the one it
/// depends on can't move: its value, its oscillator (on, with an
/// Amplitude or modulated Amplitude), its Global and any audio modulation
/// routed to it all leave it there. Reading a control here makes the
/// calling view redraw when it changes (its change counter, Observation).
/// The rules follow WhorldEngine.cpp (AddRing, UpdateHue, OnCopiesChange,
/// Draw, UpdateOrigin).
@MainActor
struct ControlDependencies {
	let model: AppModel
	private var e: WHEngine { model.engine }
	/// a dimmed slider or menu (a number box greys its text instead)
	static let dimmedOpacity = 0.45

	/// a parameter's index by its tag ("EvenCurve"), as WhorldDef.h names it
	private static let paramIndex: [String: Int] = {
		var d = [String: Int]()
		for i in 0..<WHMappingInfo.paramTargetCount { d[WHMappingInfo.targetTag(i)] = i }
		return d
	}()
	private static func p(_ tag: String) -> Int { paramIndex[tag] ?? -1 }

	// MARK: What can move a control

	/// an audio modulation row that moves `target` (`prop`: a parameter's
	/// column; nil for any)
	private func routed(_ target: String, _ prop: WHParamProperty?) -> Bool {
		ModMap.shared.rows.contains {
			$0.on && $0.action.isEmpty && $0.amount != 0 && $0.target == target
				&& (prop == nil || $0.prop == prop!.rawValue)
		}
	}

	/// an oscillator's Amplitude moved by audio modulation
	private func ampRouted(_ owner: WHOscOwner, _ index: Int) -> Bool {
		if owner == .param { return routed(WHMappingInfo.targetTag(index), .amp) }
		let t = WHMappingInfo.oscTarget(owner, index: index)
		return t >= 0 && routed(WHMappingInfo.targetTag(t), .amp)
	}

	/// what an oscillator adds while it's still (OscillatorRest), or nil
	/// while it moves or audio modulation scales it
	private func oscRest(_ owner: WHOscOwner, _ index: Int) -> Double? {
		if ampRouted(owner, index) && !e.oscOff(owner, index: index) { return nil }
		return OscillatorRest.shared.offset(owner, index)
	}

	/// a parameter's value with its still oscillator, if nothing moves it; nil if it can move
	private func heldParam(_ i: Int) -> Double? {
		guard i >= 0 else { return nil }
		_ = model.changes.params[i].n
		guard !routed(WHMappingInfo.targetTag(i), .val), let osc = oscRest(.param, i) else { return nil }
		return e.paramValue(i, property: .val) + osc
	}

	/// a parameter's Global, likewise
	private func heldGlobal(_ i: Int) -> Double? {
		guard i >= 0 else { return nil }
		_ = model.changes.params[i].n
		guard !routed(WHMappingInfo.targetTag(i), .global), let osc = oscRest(.global, i) else { return nil }
		return e.paramValue(i, property: .global) + osc
	}

	/// a master property's value, likewise
	private func heldMaster(_ m: MasterProp) -> Double? {
		let i = m.rawValue
		_ = model.changes.master[i].n
		guard !routed(WHMappingInfo.targetTag(WHMappingInfo.paramTargetCount + i), nil),
			let osc = oscRest(.master, i) else { return nil }
		return e.masterValue(i) + osc
	}

	private static func isZero(_ v: Double?) -> Bool { v.map { abs($0) < 1e-9 } ?? false }
	private func held(_ tag: String, at v: Double) -> Bool { heldParam(Self.p(tag)).map { abs($0 - v) < 1e-9 } ?? false }
	private func heldAtEnds(_ tag: String) -> Bool {
		guard let v = heldParam(Self.p(tag)) else { return false }
		return v <= 0 || v >= 1
	}
	/// a curve, with its Global (added to every ring's), held at 0
	private func curveFlat(_ tag: String) -> Bool { held(tag, at: 0) && Self.isZero(heldGlobal(Self.p(tag))) }

	// MARK: The reasons

	private var stopped: String? {
		Self.isZero(heldMaster(.speed)) ? "No effect while Master > Speed is 0: nothing moves." : nil
	}

	/// the rings' color can't be seen: no hue or saturation shows
	private var ringColorHidden: String? {
		if held("Alpha", at: 0) { return "No effect while Alpha is 0: the rings are invisible." }
		if heldAtEnds("Lightness") { return "No effect while Lightness is 0 or 1: the rings are black or white." }
		if held("Saturation", at: 0) { return "No effect while Saturation is 0: the rings are gray." }
		return nil
	}

	/// Fill without Outline: each filled ring's edge is 1 pixel in its color
	private var lineWidthUnused: String? {
		_ = model.changes.main.n
		return e.fill && !e.outline
			? "No effect with Fill on and Outline off: filled rings get a 1-pixel edge in their own color. Turn on Outline to use Line Width."
			: nil
	}

	/// why a Parameters row does nothing now, or nil
	func param(_ i: Int) -> String? {
		switch WHMappingInfo.targetTag(i) {
		case "RingGrowth":
			return stopped
		case "RotateSpeed":
			if let s = stopped { return s }
			return held("RingGrowth", at: 0) ? "No effect while Ring Growth is 0: rings turn as they grow." : nil
		case "SkewAngle":
			return held("SkewRadius", at: 0) ? "No effect while Skew Radius is 0: it sets the direction rings drift." : nil
		case "EvenShear":
			return curveFlat("EvenCurve") ? "No effect while Even Curve is 0 (its value and its Global): Shear makes the curve lopsided." : nil
		case "OddShear":
			return curveFlat("OddCurve") ? "No effect while Odd Curve is 0 (its value and its Global): Shear makes the curve lopsided." : nil
		case "LineWidth":
			return lineWidthUnused
		case "ColorSpeed":
			if let s = ringColorHidden ?? stopped { return s }
			_ = model.changes.main.n
			if e.loopHue && Self.isZero(heldMaster(.hueSpan)) { return "No effect while Loop Hue is on with Master > Hue Span at 0: the hue stays put." }
			return nil
		case "Lightness":
			return held("Alpha", at: 0) ? "No effect while Alpha is 0: the rings are invisible." : nil
		case "Saturation":
			if held("Alpha", at: 0) { return "No effect while Alpha is 0: the rings are invisible." }
			return heldAtEnds("Lightness") ? "No effect while Lightness is 0 or 1: the rings are black or white." : nil
		case "BkHue":
			if heldAtEnds("BkLightness") { return "No effect while Bk Lightness is 0 or 1: the background is black or white." }
			return held("BkSaturation", at: 0) ? "No effect while Bk Saturation is 0: the background is gray." : nil
		case "BkSaturation":
			return heldAtEnds("BkLightness") ? "No effect while Bk Lightness is 0 or 1: the background is black or white." : nil
		default:
			return nil
		}
	}

	/// why a Globals row does nothing now, or nil
	func global(_ i: Int) -> String? {
		switch WHMappingInfo.targetTag(i) {
		case "SkewAngle":
			return Self.isZero(heldGlobal(Self.p("SkewRadius"))) ? "No effect while Skew Radius's Global is 0: it sets the direction every ring shifts." : nil
		case "EvenShear":
			return curveFlat("EvenCurve") ? "No effect while Even Curve is 0 (its value and its Global): Shear makes the curve lopsided." : nil
		case "OddShear":
			return curveFlat("OddCurve") ? "No effect while Odd Curve is 0 (its value and its Global): Shear makes the curve lopsided." : nil
		case "LineWidth":
			return lineWidthUnused
		default:
			return nil
		}
	}

	/// why a Master row does nothing now, or nil
	func master(_ i: Int) -> String? {
		switch MasterProp(rawValue: i) {
		case .spread:
			guard let c = heldMaster(.copies), c.rounded() <= 1 else { return nil }
			return "No effect while Copies is 1: Spread is how far the copies sit from the origin."
		case .copies:
			return Self.isZero(heldMaster(.spread)) ? "No effect while Spread is 0: the copies all sit on the origin." : nil
		case .hueSpan:
			_ = model.changes.main.n
			return e.loopHue ? nil : "No effect while Loop Hue is off."
		case .tempo:
			_ = model.changes.main.n
			return e.originMotion == .random ? nil : "No effect unless Origin is Random: Origin Rate sets how often the origin jumps."
		default:
			return nil
		}
	}

	/// why Master's Hue row does nothing now, or nil
	var hue: String? { ringColorHidden }

	/// why the Outline switch does nothing now, or nil
	var outline: String? {
		_ = model.changes.main.n
		return e.fill ? nil : "No effect without Fill: Outline edges filled rings."
	}

	/// An oscillator's columns that do nothing now: switched off, all of
	/// them; Amplitude 0 (not modulated), Waveform, Frequency and Pulse Width
	func oscillator(_ owner: WHOscOwner, _ index: Int) -> (amp: Bool, rest: Bool, why: String?) {
		if e.oscOff(owner, index: index) {
			return (true, true, "Its oscillator is switched off: click the wave at the row's end to switch it on.")
		}
		if model.oscSetting(owner, index, .amp) == 0 && !ampRouted(owner, index) {
			return (false, true, "No effect while Amplitude is 0.")
		}
		return (false, false, nil)
	}
}

/// The control a readout shows (the Perform Bar's, the info overlay's), for
/// the overlay to grey it while it does nothing, as the panels grey it
/// (the user's request, 2026-12-16)
enum ReadoutControl: Equatable {
	case param(Int, WHParamProperty)	// a parameter's column, its Global included
	case master(Int)
	case hue
	case osc(WHOscOwner, Int, WHParamProperty)	// an extra oscillator's column (Master's, a Global's, Hue's)
	case drawMode	// Outline does nothing without Fill
}

extension ControlDependencies {
	/// why the readout's control does nothing now, or nil: what its panel
	/// row's dimming says (the row, then the oscillator's column)
	func readout(_ c: ReadoutControl) -> String? {
		switch c {
		case let .param(i, prop):
			if prop == .global { return global(i) }
			let row = param(i)
			return prop == .val ? row : oscColumn(.param, i, prop, row: row)
		case let .master(i):
			return master(i)
		case .hue:
			return hue
		case let .osc(owner, i, prop):
			let row = owner == .master ? master(i) : owner == .global ? global(i) : hue
			return oscColumn(owner, i, prop, row: row)
		case .drawMode:
			_ = model.changes.main.n
			return model.engine.outline ? outline : nil
		}
	}

	/// an oscillator's column: as its row, then switched off or still
	/// (Amplitude 0), and Pulse Width without the Pulse wave
	private func oscColumn(_ owner: WHOscOwner, _ i: Int, _ prop: WHParamProperty, row: String?) -> String? {
		if let row { return row }
		let o = oscillator(owner, i)
		if prop == .amp { return o.amp ? o.why : nil }
		if o.rest { return o.why }
		if prop == .PW {
			let e = model.engine
			let wave = owner == .param ? e.paramValue(i, property: .wave) : e.oscValue(owner, index: i, property: .wave)
			if Int(wave) != WaveGlyph.pulse { return "No effect unless the wave is Pulse." }
		}
		return nil
	}
}

/// The oscillators that stand still (Frequency 0, or Amplitude 0, or
/// switched off) and what each adds to its control: a still oscillator can
/// hold an offset (a ramp, square or pulse wave, or after Random Phase), so
/// ControlDependencies adds it. Read from the engine's last frame four times
/// a second, and published only when it changes, so the panels redraw for a
/// change, not for every reading.
@MainActor
@Observable
final class OscillatorRest {
	static let shared = OscillatorRest()

	struct Offsets: Equatable {
		var param = [Double?]()	// nil: moving
		var global = [Double?]()
		var master = [Double?]()
		var hue: Double? = 0
	}
	private(set) var offsets = Offsets()
	@ObservationIgnored private var timer: Timer?

	/// what the oscillator adds while still, or nil while it moves
	func offset(_ owner: WHOscOwner, _ index: Int) -> Double? {
		start()
		switch owner {
		case .param: return index < offsets.param.count ? offsets.param[index] : nil
		case .global: return index < offsets.global.count ? offsets.global[index] : nil
		case .master: return index < offsets.master.count ? offsets.master[index] : nil
		default: return offsets.hue
		}
	}

	private func start() {
		guard timer == nil else { return }
		let t = Timer(timeInterval: 0.25, repeats: true) { _ in
			MainActor.assumeIsolated { OscillatorRest.shared.read() }
		}
		RunLoop.main.add(t, forMode: .common)
		timer = t
		read()
	}

	private func read() {
		let e = AppModel.shared.engine
		let s = e.sliderState()
		func rest(_ off: Bool, _ amp: Double, _ freq: Double, _ out: Double) -> Double? {
			if off || amp == 0 { return 0 }
			return freq != 0 ? nil : out * amp
		}
		var o = Offsets()
		let nParams = WHMappingInfo.paramTargetCount
		for i in 0..<nParams {
			let amp = e.paramValue(i, property: .amp) + (i < s.ampOffsets.count ? s.ampOffsets[i].doubleValue : 0)
			o.param.append(rest(e.oscOff(.param, index: i), amp,
				i < s.oscFreqs.count ? s.oscFreqs[i].doubleValue : e.paramValue(i, property: .freq),
				i < s.oscOutputs.count ? s.oscOutputs[i].doubleValue : 0))
			o.global.append(rest(e.oscOff(.global, index: i),
				i < s.globalOscAmps.count ? s.globalOscAmps[i].doubleValue : e.oscValue(.global, index: i, property: .amp),
				i < s.globalOscFreqs.count ? s.globalOscFreqs[i].doubleValue : e.oscValue(.global, index: i, property: .freq),
				i < s.globalOscOutputs.count ? s.globalOscOutputs[i].doubleValue : 0))
		}
		for i in 0..<WHControls.masterCount {
			o.master.append(rest(e.oscOff(.master, index: i),
				i < s.masterOscAmps.count ? s.masterOscAmps[i].doubleValue : e.oscValue(.master, index: i, property: .amp),
				i < s.masterOscFreqs.count ? s.masterOscFreqs[i].doubleValue : e.oscValue(.master, index: i, property: .freq),
				i < s.masterOscOutputs.count ? s.masterOscOutputs[i].doubleValue : 0))
		}
		o.hue = rest(e.oscOff(.hue, index: 0), s.hueOscAmp, s.hueOscFreq, s.hueOscOutput)
		if o != offsets { offsets = o }
	}
}

extension String {
	/// a control's tip, with why it does nothing now first
	func withReason(_ why: String?) -> String {
		guard let why else { return self }
		return why + "\n\n" + self
	}
}
