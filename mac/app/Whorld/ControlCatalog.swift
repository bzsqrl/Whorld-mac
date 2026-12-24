// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Every control as the panels arrange them (the user's principle,
// 2026-12-08: lists of controls follow the panels, so what's learned in one
// place holds in the others). Groups in the View menu's order (Parameters,
// Master, Globals, Properties), then what the other menus hold (Playlist,
// Audio, output), each in its panel's or menu's order. MIDI Mapping's
// Target, the Key Map's Control and Modulation's Target all show it
// (CatalogMenuItems). A control's columns (Value, Waveform, Amplitude,
// Frequency, Pulse Width) are its Property in MIDI Mapping, as a Parameters
// row's are, and a submenu of it in the other two.
//
// Underneath, a control and column is a mapping target and property
// (whorld::MappingBase): a Master control's oscillator is its own target
// (SpeedOsc), a global's value is its parameter's Global property. Files
// keep those; only the menus are arranged here.

import SwiftUI

/// A control, as the panels show it
enum PanelControl: Hashable {
	case param(Int)		// a Parameters row, by parameter
	case master(Int)	// a Master row, by master property
	case hue			// the Master panel's Hue row
	case global(Int)	// a Globals row, by its parameter
	case other(Int)		// a target without columns (a property, an action...), by target

	/// the columns it has, in the panels' order (none: the target alone),
	/// then its oscillator's on/off (the wave at the row's end, 2026-12-08)
	var columns: [WHParamProperty] {
		if case .other = self { return [] }
		return [.val, .wave, .amp, .freq, .PW, .oscOn]
	}

	/// whose oscillator it has (WHOscOwnerParam: a parameter's own)
	var oscillator: (owner: WHOscOwner, index: Int)? {
		switch self {
		case .param(let i): (.param, i)
		case .master(let i): (.master, i)
		case .hue: (.hue, 0)
		case .global(let i): (.global, i)
		case .other: nil
		}
	}

	/// as a menu item in its group: "Speed", "Line Width", "Fill"
	var name: String {
		switch self {
		case .param(let i): WHControls.paramName(i)
		case .master(let i): WHControls.masterName(i)
		case .hue: "Hue"
		case .global(let i): WHControls.paramName(i)
		case .other(let t): WHMappingInfo.targetName(t)
		}
	}

	/// on its own, where the group doesn't show: a global says so
	var fullName: String {
		if case .global(let i) = self { return WHControls.paramName(i) + " Global" }
		return name
	}

	/// the mapping target and property for one of its columns
	func target(_ column: WHParamProperty) -> (target: Int, prop: Int) {
		let col = columns.contains(column) ? column : .val
		let nParams = WHMappingInfo.paramTargetCount
		if col == .oscOn, let o = oscillator {	// a switch target, without a property
			return (WHMappingInfo.oscSwitchTarget(o.owner, index: o.index), 0)
		}
		switch self {
		case .param(let i):
			return (i, col.rawValue)
		case .master(let i):
			return col == .val ? (nParams + i, 0) : (WHMappingInfo.oscTarget(.master, index: i), col.rawValue)
		case .hue:
			return col == .val ? (WHMappingInfo.target(forTag: "Hue"), 0) : (WHMappingInfo.oscTarget(.hue, index: 0), col.rawValue)
		case .global(let i):
			return col == .val ? (i, WHParamProperty.global.rawValue) : (WHMappingInfo.oscTarget(.global, index: i), col.rawValue)
		case .other(let t):
			return (t, 0)
		}
	}

	/// the control and column a mapping target and property are
	static func from(target t: Int, prop: Int) -> (control: PanelControl, column: WHParamProperty) {
		let nParams = WHMappingInfo.paramTargetCount, nMaster = WHMappingInfo.masterTargetCount
		let p = WHParamProperty(rawValue: prop) ?? .val
		if t >= 0 && t < nParams {
			return p == .global ? (.global(t), .val) : (.param(t), p)
		}
		if t >= nParams && t < nParams + nMaster {
			return (.master(t - nParams), .val)
		}
		if t == WHMappingInfo.target(forTag: "Hue") {
			return (.hue, .val)
		}
		var index = 0
		let s = WHMappingInfo.oscSwitchOwner(ofTarget: t, index: &index)
		if s >= 0, let owner = WHOscOwner(rawValue: s) {	// an oscillator's on/off
			switch owner {
			case .param: return (.param(index), .oscOn)
			case .master: return (.master(index), .oscOn)
			case .global: return (.global(index), .oscOn)
			default: return (.hue, .oscOn)
			}
		}
		let n = WHMappingInfo.oscOwner(ofTarget: t, index: &index)
		if n >= 0, let owner = WHOscOwner(rawValue: n) {
			let col = p == .val || p == .global ? WHParamProperty.amp : p
			switch owner {
			case .master: return (.master(index), col)
			case .global: return (.global(index), col)
			default: return (.hue, col)
			}
		}
		return (.other(t), .val)
	}
}

enum ControlCatalog {
	/// a run of controls in a group: unnamed, or a named part (a submenu
	/// where `submenu`, else set off by a divider)
	struct Part {
		var title: String? = nil
		var items: [PanelControl]
		var submenu = false
	}

	struct Group {
		let title: String
		let parts: [Part]
	}

	static let groups: [Group] = {
		func others(_ tags: [String]) -> [PanelControl] {
			tags.map { WHMappingInfo.target(forTag: $0) }.filter { $0 >= 0 }.map { .other($0) }
		}
		let nParams = WHMappingInfo.paramTargetCount, nMaster = WHMappingInfo.masterTargetCount
		var master: [PanelControl] = []
		for i in 0..<nMaster {	// as the Master panel: Hue after Hue Span
			master.append(.master(i))
			if WHMappingInfo.targetTag(nParams + i) == "HueSpan" { master.append(.hue) }
		}
		let pads = (1...16).map { "Pad\($0)" }
		return [
			Group(title: "Parameters", parts: [Part(items: WHControls.paramDisplayOrder.filter { $0 < nParams }.map { .param($0) })]),
			Group(title: "Master", parts: [Part(items: master)]),
			Group(title: "Globals", parts: [Part(items: (0..<WHControls.globalCount).map { .global(WHControls.param(forGlobal: $0)) })]),
			// the Properties panel's sections, in its order (and the Image menu's)
			Group(title: "Properties", parts: [
				Part(title: "Drawing", items: others(["Fill", "Outline", "XRay"])),
				Part(title: "Shape", items: others(["Mirror", "Convex", "Reverse"])),
				Part(title: "Color", items: others(["InvertColor", "RotateHue", "LoopHue"])),
				Part(title: "Origin", items: others(["OriginX", "OriginY", "OriginDrag", "OriginRandom", "RandomOrigin"])),
				Part(title: "Quality", items: others(["ZoomCenter", "Antialiasing"])),
				Part(title: "Actions", items: others(["RandomPhase", "Pause", "Clear"])),	// last, as the panel (2026-12-15)
			]),
			Group(title: "Playlist", parts: [
				Part(items: others(["Patch", "AutoAdvance", "GeometryMode"])),
				Part(title: "Cue, Then Go", items: others(["Go", "GoNow", "CueNext", "CuePrevious", "BankUp", "BankDown"] + pads), submenu: true),
			]),
			// as the Audio menu
			Group(title: "Audio", parts: [Part(items: others(["ModOn", "ModDepth", "TempoModOn", "TempoModDepth",
				"TapTempo", "BeatSource", "FollowMusic", "MarkDownbeat", "ResetBars",
				"BeatBack", "BeatForward", "BarBack", "BarForward", "HalfBeat"]))]),
			Group(title: "Output", parts: [Part(items: others(["Blackout", "RecordMovie"]))]),
		]
	}()

	/// every mapping target is somewhere in the groups, once (checked in a
	/// debug build: a target added to the engine needs a place here)
	static func check() {
		#if DEBUG
		var seen: [Int: Int] = [:]
		for g in groups {
			for p in g.parts {
				for c in p.items {
					for col in (c.columns.isEmpty ? [WHParamProperty.val] : c.columns) {
						let t = c.target(col).target
						seen[t, default: 0] += 1
					}
				}
			}
		}
		for t in 0..<WHMappingInfo.targetCount where seen[t] == nil {
			assertionFailure("ControlCatalog: no place for target \(WHMappingInfo.targetTag(t))")
		}
		#endif
	}

	/// the column's name, as the panels' headers: "Value", "Waveform", "Amplitude"
	static func columnName(_ col: WHParamProperty) -> String {
		col == .oscOn ? "Oscillator On" : WHControls.paramPropertyName(col.rawValue)
	}

	/// a mapping's target and property as one line: "Speed", "Speed · Amplitude", "Line Width Global"
	static func text(target: Int, prop: Int) -> String {
		let (c, col) = PanelControl.from(target: target, prop: prop)
		return col == .val || c.columns.isEmpty ? c.fullName : c.fullName + " · " + columnName(col)
	}
}

extension ControlCatalog {
	/// the extra oscillator a target moves, if it's one: a Master control's, Hue's or a global's
	static func oscOwner(of target: Int) -> (owner: WHOscOwner, index: Int)? {
		var index = 0
		let n = WHMappingInfo.oscOwner(ofTarget: target, index: &index)
		guard n >= 0, let o = WHOscOwner(rawValue: n) else { return nil }
		return (o, index)
	}

	/// where a tag stands in the groups (the targets without columns), for
	/// lists that follow them: Modulation's actions
	static func position(ofTag tag: String) -> Int? {
		let t = WHMappingInfo.target(forTag: tag)
		guard t >= 0 else { return nil }
		var k = 0
		for g in groups {
			for p in g.parts {
				for c in p.items {
					if c == .other(t) { return k }
					k += 1
				}
			}
		}
		return nil
	}
}

/// The catalog as menu items, shared by MIDI Mapping's Target, the Key
/// Map's Control and Modulation's Target (step 2 of the user's request,
/// 2026-12-08): each group a section; a control with several columns
/// offered, or one that isn't its Value, a submenu of them (Value,
/// Amplitude, Frequency, Pulse Width, as its panel row), else an item;
/// the one chosen checked. Groups and parts with nothing offered are left out.
struct CatalogMenuItems: View {
	/// the columns of a control the menu offers (a control without columns: [.val] or none)
	let columns: (PanelControl) -> [WHParamProperty]
	let isCurrent: (PanelControl, WHParamProperty) -> Bool
	let choose: (PanelControl, WHParamProperty) -> Void

	private struct Entry { let control: PanelControl; let columns: [WHParamProperty] }
	private struct ShownPart { let title: String?; let submenu: Bool; let items: [Entry] }
	private struct Shown { let title: String; let parts: [ShownPart] }

	private var shown: [Shown] {
		var out: [Shown] = []
		for g in ControlCatalog.groups {
			var parts: [ShownPart] = []
			for p in g.parts {
				let items = p.items.map { Entry(control: $0, columns: columns($0)) }.filter { !$0.columns.isEmpty }
				if !items.isEmpty { parts.append(ShownPart(title: p.title, submenu: p.submenu, items: items)) }
			}
			if !parts.isEmpty { out.append(Shown(title: g.title, parts: parts)) }
		}
		return out
	}

	var body: some View {
		ForEach(shown, id: \.title) { g in
			Section(g.title) {
				ForEach(Array(g.parts.enumerated()), id: \.offset) { k, part in
					if part.submenu {
						Menu(part.title ?? "") {
							ForEach(part.items, id: \.control) { x in entry(x.control, x.columns) }
						}
					} else {
						if k > 0 { Divider() }
						ForEach(part.items, id: \.control) { x in entry(x.control, x.columns) }
					}
				}
			}
		}
	}

	@ViewBuilder
	private func entry(_ c: PanelControl, _ cols: [WHParamProperty]) -> some View {
		if cols == [.val] {
			item(c.name, c, .val)
		} else {
			Menu(c.name) {
				ForEach(cols, id: \.self) { col in item(ControlCatalog.columnName(col), c, col) }
			}
		}
	}

	private func item(_ label: String, _ c: PanelControl, _ col: WHParamProperty) -> some View {
		Toggle(label, isOn: Binding(get: { isCurrent(c, col) }, set: { _ in choose(c, col) }))
	}
}
