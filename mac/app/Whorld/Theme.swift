// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// sqrl themes (the user's request, 2026-12-14): one look for the suite's
// apps, Whorld and GLim. A theme names a colour for each role (window,
// panel, text, accent, warning…); both apps read the same choice and the
// same theme files from Application Support/sqrl, so choosing a theme in
// one chooses it in the other. The format, the roles and the built-in
// themes' colours are GLim's SQRL_THEMES.md (CC0); this is Whorld's reading
// of it, and it must resolve a choice to the same colours as GLim's
// glim/themes.py (the same arithmetic, rounding included).
//
// Whorld follows a theme's light or dark mode (the whole app, menus and
// dialogs too), its accent (everywhere Whorld draws its own: panels,
// sliders, chips, the beat lights, Learn), its window and panel greys, and
// its warning and modulation colours. macOS's own controls keep macOS's
// drawing, in the theme's light or dark. A change applies at once, also one
// made in GLim (the folder is checked every second).

import AppKit
import SwiftUI

enum SqrlTheme {
	static let format = "sqrl-theme"
	static let version = 1
	static let system = "System"
	static let defaultName = "Night"
	// Built-in themes' earlier names, as a choice saved before may still say
	static let renamed = ["GLim Night": "Night", "GLim Day": "Day"]

	static let roles = [
		"window", "inset", "panel", "row", "control", "control_hover",
		"line", "border", "border_strong",
		"text", "text_dim", "text_muted", "text_tag", "text_log",
		"accent", "accent_hover", "accent_active", "on_accent", "selection",
		"good", "warning", "error", "error_hover",
		"good_text", "warning_text", "error_text",
		"focus", "modulation",
	]
	static let required = ["window", "inset", "panel", "row", "control", "line", "border",
						   "text", "text_dim", "text_muted", "accent", "good", "warning", "error"]
	static let surfaces = ["window", "inset", "panel", "row", "control", "control_hover",
						   "line", "border", "border_strong"]
	static let greyText = ["text", "text_dim", "text_muted", "text_tag", "text_log"]

	typealias Colors = [String: String]	// role: "#rrggbb"
	struct Theme { var mode: String; var colors: Colors }

	// The built-in themes, as SQRL_THEMES.md and GLim's BUILT_IN
	static let builtInNames = ["Night", "Day", "Graphite", "Graphite Light", "Midnight Blue", "Ember", "Neon", "High Contrast"]
	static let builtIn: [String: Theme] = [
		"Night": Theme(mode: "dark", colors: [
			"window": "#0f1217", "inset": "#12161c", "panel": "#171b22", "row": "#1c2129",
			"control": "#262d38", "control_hover": "#313a47",
			"line": "#232a35", "border": "#2c3440", "border_strong": "#3a4453",
			"text": "#e6e9ef", "text_dim": "#8b95a5", "text_muted": "#6b7585",
			"text_tag": "#7f8a9b", "text_log": "#b6c0cc",
			"accent": "#5b5bd6", "accent_hover": "#4b4bc0", "accent_active": "#7070e0",
			"on_accent": "#ffffff", "selection": "#24274a",
			"good": "#22c55e", "warning": "#f59e0b", "error": "#ef4444", "error_hover": "#dc2626",
			"good_text": "#34d399", "warning_text": "#fbbf24", "error_text": "#f87171",
			"focus": "#f59e0b", "modulation": "#2dd4bf"]),
		"Day": Theme(mode: "light", colors: [
			"window": "#e4e7ee", "inset": "#f8f9fb", "panel": "#eef0f5", "row": "#ffffff",
			"control": "#dde1e9", "control_hover": "#d0d5df",
			"line": "#d3d8e1", "border": "#c3c9d4", "border_strong": "#aab2c0",
			"text": "#1a1e26", "text_dim": "#586172", "text_muted": "#8b93a1",
			"text_tag": "#6c7584", "text_log": "#363d4a",
			"accent": "#5b5bd6", "accent_hover": "#4b4bc0", "accent_active": "#4040b0",
			"on_accent": "#ffffff", "selection": "#d9daf6",
			"good": "#16a34a", "warning": "#d97706", "error": "#dc2626", "error_hover": "#b91c1c",
			"good_text": "#15803d", "warning_text": "#b45309", "error_text": "#b91c1c",
			"focus": "#d97706", "modulation": "#0d9488"]),
		"Graphite": Theme(mode: "dark", colors: [
			"window": "#161618", "inset": "#1b1b1d", "panel": "#212123", "row": "#29292b",
			"control": "#343437", "control_hover": "#3f3f43",
			"line": "#2d2d30", "border": "#3a3a3d", "border_strong": "#4a4a4e",
			"text": "#ececee", "text_dim": "#9b9ba1", "text_muted": "#6e6e74",
			"text_tag": "#85858b", "text_log": "#c2c2c7",
			"accent": "#0a84ff", "accent_hover": "#0071e3", "accent_active": "#409cff",
			"on_accent": "#ffffff", "selection": "#1d3550",
			"good": "#30d158", "warning": "#ff9f0a", "error": "#ff453a", "error_hover": "#e0352b",
			"good_text": "#30d158", "warning_text": "#ffb340", "error_text": "#ff6961",
			"focus": "#ff9f0a", "modulation": "#40c8e0"]),
		"Graphite Light": Theme(mode: "light", colors: [
			"window": "#e3e3e6", "inset": "#f8f8f9", "panel": "#ededef", "row": "#ffffff",
			"control": "#dcdce0", "control_hover": "#cfcfd4",
			"line": "#d1d1d6", "border": "#c2c2c8", "border_strong": "#aaaab0",
			"text": "#1d1d1f", "text_dim": "#5e5e64", "text_muted": "#8e8e93",
			"text_tag": "#727278", "text_log": "#3a3a3e",
			"accent": "#007aff", "accent_hover": "#0062cc", "accent_active": "#0056b3",
			"on_accent": "#ffffff", "selection": "#cfe3fb",
			"good": "#28a745", "warning": "#e68600", "error": "#ff3b30", "error_hover": "#d70015",
			"good_text": "#248a3d", "warning_text": "#c93400", "error_text": "#d70015",
			"focus": "#e68600", "modulation": "#30b0c7"]),
		"Midnight Blue": Theme(mode: "dark", colors: [
			"window": "#0a1020", "inset": "#0c1326", "panel": "#111a30", "row": "#16213a",
			"control": "#1e2b48", "control_hover": "#283858",
			"line": "#1a2540", "border": "#24324f", "border_strong": "#33446a",
			"text": "#e4ecf8", "text_dim": "#8a9bb8", "text_muted": "#637490",
			"text_tag": "#7686a3", "text_log": "#b3c2d9",
			"accent": "#22b8e6", "accent_hover": "#1aa3cf", "accent_active": "#5ccdf0",
			"on_accent": "#04121c", "selection": "#123352",
			"good": "#2fd07a", "warning": "#f5b031", "error": "#f25c66", "error_hover": "#d9434e",
			"good_text": "#5ee39a", "warning_text": "#fcc85a", "error_text": "#ff8a92",
			"focus": "#f5b031", "modulation": "#8b7cf6"]),
		"Ember": Theme(mode: "dark", colors: [
			"window": "#141110", "inset": "#181413", "panel": "#1e1917", "row": "#251f1c",
			"control": "#322a26", "control_hover": "#3d3430",
			"line": "#2a2320", "border": "#382f2b", "border_strong": "#4a3f3a",
			"text": "#f0e8e2", "text_dim": "#a8988e", "text_muted": "#7a6c63",
			"text_tag": "#918177", "text_log": "#cbbdb3",
			"accent": "#e35420", "accent_hover": "#c94517", "accent_active": "#f27a4a",
			"on_accent": "#ffffff", "selection": "#3a2219",
			"good": "#4cc46a", "warning": "#f5c542", "error": "#ef4a4a", "error_hover": "#d63636",
			"good_text": "#6fd88a", "warning_text": "#f8d36e", "error_text": "#ff7a72",
			"focus": "#f5c542", "modulation": "#3cc8b4"]),
		"Neon": Theme(mode: "dark", colors: [
			"window": "#0d0814", "inset": "#110a1a", "panel": "#160e22", "row": "#1d1430",
			"control": "#291c42", "control_hover": "#352552",
			"line": "#221833", "border": "#2f2147", "border_strong": "#44306a",
			"text": "#f3eaff", "text_dim": "#a592c4", "text_muted": "#74639a",
			"text_tag": "#8d7bb0", "text_log": "#cbbde6",
			"accent": "#e81c8a", "accent_hover": "#c81676", "accent_active": "#ff4fae",
			"on_accent": "#ffffff", "selection": "#3a1440",
			"good": "#39f0a0", "warning": "#ffd23f", "error": "#ff4d6d", "error_hover": "#e03556",
			"good_text": "#6ff7bd", "warning_text": "#ffe07a", "error_text": "#ff8099",
			"focus": "#ffd23f", "modulation": "#22e5ff"]),
		"High Contrast": Theme(mode: "dark", colors: [
			"window": "#000000", "inset": "#000000", "panel": "#0a0a0a", "row": "#121212",
			"control": "#1f1f1f", "control_hover": "#2e2e2e",
			"line": "#5a5a5a", "border": "#8a8a8a", "border_strong": "#5e5e5e",
			"text": "#ffffff", "text_dim": "#d6d6d6", "text_muted": "#a0a0a0",
			"text_tag": "#c4c4c4", "text_log": "#ebebeb",
			"accent": "#ffd60a", "accent_hover": "#e6c000", "accent_active": "#ffe55c",
			"on_accent": "#000000", "selection": "#3d3300",
			"good": "#3dff7a", "warning": "#ffa500", "error": "#ff4040", "error_hover": "#e62e2e",
			"good_text": "#5cff8f", "warning_text": "#ffb733", "error_text": "#ff6b6b",
			"focus": "#00e5ff", "modulation": "#b388ff"]),
	]
	static let systemBases = ["dark": "Graphite", "light": "Graphite Light"]

	// The accents offered in Settings > Appearance, as GLim's
	static let accents: [(name: String, hex: String)] = [
		("Indigo", "#5b5bd6"), ("Blue", "#0a84ff"), ("Purple", "#a35bd6"),
		("Pink", "#e0559a"), ("Red", "#e5484d"), ("Orange", "#f07a1a"),
		("Yellow", "#d9a514"), ("Green", "#2fb35a"), ("Teal", "#14a8a8"),
		("Graphite", "#8e8e93"),
	]

	// MARK: Colour arithmetic (as glim/themes.py, Python's colorsys and rounding)

	typealias RGB = (Double, Double, Double)

	static func validColour(_ s: String?) -> Bool {
		guard let s, s.count == 7, s.first == "#" else { return false }
		return s.dropFirst().allSatisfy { $0.isHexDigit }
	}

	static func rgb(_ c: String) -> RGB {
		let v = Int(c.dropFirst(), radix: 16) ?? 0
		return (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
	}

	static func hex(_ c: RGB) -> String {
		func byte(_ v: Double) -> Int { max(0, min(255, Int((v * 255).rounded(.toNearestOrEven)))) }
		return String(format: "#%02x%02x%02x", byte(c.0), byte(c.1), byte(c.2))
	}

	static func mix(_ a: String, _ b: String, _ t: Double) -> String {
		let x = rgb(a), y = rgb(b)
		return hex((x.0 + (y.0 - x.0) * t, x.1 + (y.1 - x.1) * t, x.2 + (y.2 - x.2) * t))
	}

	static func luminance(_ c: String) -> Double {
		func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
		let (r, g, b) = rgb(c)
		return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
	}

	static func contrast(_ a: String, _ b: String) -> Double {
		let la = luminance(a), lb = luminance(b)
		return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
	}

	static func toHLS(_ c: RGB) -> (h: Double, l: Double, s: Double) {
		let (r, g, b) = c
		let maxc = max(r, g, b), minc = min(r, g, b)
		let sumc = maxc + minc, rangec = maxc - minc
		let l = sumc / 2
		if minc == maxc { return (0, l, 0) }
		let s = l <= 0.5 ? rangec / sumc : rangec / (2 - maxc - minc)
		let rc = (maxc - r) / rangec, gc = (maxc - g) / rangec, bc = (maxc - b) / rangec
		var h: Double
		if r == maxc { h = bc - gc } else if g == maxc { h = 2 + rc - bc } else { h = 4 + gc - rc }
		h = (h / 6).truncatingRemainder(dividingBy: 1)
		if h < 0 { h += 1 }
		return (h, l, s)
	}

	static func fromHLS(_ h: Double, _ l: Double, _ s: Double) -> RGB {
		if s == 0 { return (l, l, l) }
		let m2 = l <= 0.5 ? l * (1 + s) : l + s - l * s
		let m1 = 2 * l - m2
		func v(_ hue0: Double) -> Double {
			var hue = hue0.truncatingRemainder(dividingBy: 1)
			if hue < 0 { hue += 1 }
			if hue < 1.0 / 6 { return m1 + (m2 - m1) * hue * 6 }
			if hue < 0.5 { return m2 }
			if hue < 2.0 / 3 { return m1 + (m2 - m1) * (2.0 / 3 - hue) * 6 }
			return m1
		}
		return (v(h + 1.0 / 3), v(h), v(h - 1.0 / 3))
	}

	static func withHue(_ c: String, _ hue: Double, _ saturation: Double) -> String {
		hex(fromHLS(hue, toHLS(rgb(c)).l, saturation))
	}

	// MARK: Themes

	/// The optional roles a theme left out, from the others (as GLim's derive()).
	static func derive(_ colors: Colors, _ mode: String) -> Colors {
		var c = colors
		let dark = mode != "light"
		let toward = "#000000"
		let lift = dark ? "#ffffff" : "#000000"
		func setDefault(_ k: String, _ v: @autoclosure () -> String) { if c[k] == nil { c[k] = v() } }
		setDefault("control_hover", mix(c["control"]!, c["text"]!, 0.08))
		setDefault("border_strong", mix(c["border"]!, c["text"]!, 0.12))
		setDefault("text_tag", mix(c["text_dim"]!, c["text_muted"]!, 0.5))
		setDefault("text_log", mix(c["text"]!, c["text_dim"]!, 0.45))
		setDefault("accent_hover", mix(c["accent"]!, toward, 0.15))
		setDefault("accent_active", mix(c["accent"]!, lift, 0.15))
		setDefault("on_accent", contrast(c["accent"]!, "#ffffff") >= 3.0 ? "#ffffff" : "#000000")
		setDefault("selection", mix(c["inset"]!, c["accent"]!, dark ? 0.22 : 0.18))
		setDefault("error_hover", mix(c["error"]!, toward, 0.1))
		for state in ["good", "warning", "error"] {
			setDefault("\(state)_text", dark ? mix(c[state]!, lift, 0.2) : mix(c[state]!, "#000000", 0.2))
		}
		setDefault("focus", c["warning"]!)
		setDefault("modulation", dark ? "#2dd4bf" : "#0d9488")
		return c
	}

	/// A theme file's problems, as text (empty when it's fine).
	static func check(_ data: Any?) -> [String] {
		guard let d = data as? [String: Any], d["format"] as? String == format else { return ["not a sqrl theme"] }
		var problems: [String] = []
		if !["dark", "light"].contains(d["mode"] as? String ?? "") { problems.append("mode must be \"dark\" or \"light\"") }
		guard let colors = d["colors"] as? [String: Any] else { return problems + ["no colors"] }
		for role in required where colors[role] == nil { problems.append("missing \(role)") }
		for role in roles {
			if let v = colors[role], !validColour(v as? String) { problems.append("\(role): \(v) isn't a #rrggbb colour") }
		}
		return problems
	}

	/// The folder the sqrl apps share: Application Support/sqrl (SQRL_DIR
	/// points tests elsewhere). Not made here: only saving makes it.
	static var suiteDir: URL {
		if let d = ProcessInfo.processInfo.environment["SQRL_DIR"], !d.isEmpty {
			return URL(fileURLWithPath: d, isDirectory: true)
		}
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
			?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
		return base.appendingPathComponent("sqrl", isDirectory: true)
	}
	static var themesDir: URL { suiteDir.appendingPathComponent("Themes", isDirectory: true) }
	static var appearanceURL: URL { suiteDir.appendingPathComponent("appearance.json") }

	static func fileURL(_ name: String) -> URL {
		var safe = String(name.map { "\\/:*?\"<>|".contains($0) ? "-" : $0 })
			.trimmingCharacters(in: .whitespaces)
		if safe.isEmpty { safe = "Theme" }
		return themesDir.appendingPathComponent(safe + ".json")
	}

	static func readJSON(_ url: URL) -> Any? {
		guard let data = try? Data(contentsOf: url) else { return nil }
		return try? JSONSerialization.jsonObject(with: data)
	}

	/// The valid files in the Themes folder, by name.
	static func userThemes() -> [String: Theme] {
		var found: [String: Theme] = [:]
		let files = (try? FileManager.default.contentsOfDirectory(at: themesDir, includingPropertiesForKeys: nil)) ?? []
		for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension.lowercased() == "json" {
			let data = readJSON(f)
			guard check(data).isEmpty, let d = data as? [String: Any] else { continue }
			let name = (d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? f.deletingPathExtension().lastPathComponent
			if builtIn[name] != nil || name == system { continue }
			let colors = (d["colors"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
				.filter { roles.contains($0.key) }
			found[name] = Theme(mode: d["mode"] as! String, colors: colors)
		}
		return found
	}

	/// Every theme to choose from: System, the built-in ones, then the user's.
	static func names() -> [String] {
		[system] + builtInNames + userThemes().keys.sorted()
	}

	static func theme(_ name: String, systemMode: String = "dark") -> Theme {
		let n = name == system ? systemBases[systemMode == "light" ? "light" : "dark"]! : name
		let t = builtIn[n] ?? userThemes()[n] ?? builtIn[defaultName]!
		return Theme(mode: t.mode, colors: derive(t.colors, t.mode))
	}

	/// The colour of every role: the theme, then the user's accent and tint.
	static func resolve(_ name: String, accent: String?, tint: Double?,
						systemMode: String = "dark", systemAccent: String? = nil) -> Theme {
		var t = theme(name, systemMode: systemMode)
		var accent = accent
		if name == system, accent == nil, validColour(systemAccent) { accent = systemAccent }
		if let accent, validColour(accent) {
			let own = name == system ? [:] : (builtIn[name] ?? userThemes()[name])?.colors ?? [:]
			t.colors["accent"] = accent
			for role in ["accent_hover", "accent_active", "on_accent", "selection"] { t.colors[role] = nil }
			if own["focus"] != nil, own["focus"] == own["accent"] { t.colors["focus"] = nil }
			t.colors = derive(t.colors, t.mode)
		}
		if let tint {
			let v = min(max(tint, 0), 1)
			let hue = toHLS(rgb(t.colors["accent"]!)).h
			for role in surfaces { t.colors[role] = withHue(t.colors[role]!, hue, 0.45 * v) }
			for role in greyText { t.colors[role] = withHue(t.colors[role]!, hue, (role == "text" ? 0.12 : 0.25) * v) }
			t.colors["selection"] = mix(t.colors["inset"]!, t.colors["accent"]!, t.mode == "dark" ? 0.22 : 0.18)
		}
		return t
	}

	// MARK: The choice, shared by the suite's apps

	struct Choice: Equatable {
		var theme = defaultName
		var accent: String? = nil
		var tint: Double? = nil
	}

	static func loadChoice() -> Choice {
		var c = Choice()
		if let d = readJSON(appearanceURL) as? [String: Any] {
			if let t = d["theme"] as? String { c.theme = renamed[t] ?? t }
			if let a = d["accent"] as? String, validColour(a) { c.accent = a }
			if let t = d["tint"] as? NSNumber, !(d["tint"] is Bool) { c.tint = min(max(t.doubleValue, 0), 1) }
		}
		if !names().contains(c.theme) { c.theme = defaultName }
		return c
	}

	/// Write the choice for every app of the suite, whole (a temporary file, then a rename).
	static func saveChoice(_ c: Choice) throws {
		try FileManager.default.createDirectory(at: suiteDir, withIntermediateDirectories: true)
		let d: [String: Any] = ["theme": c.theme, "accent": c.accent ?? NSNull(), "tint": c.tint ?? NSNull()]
		let data = try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
		let tmp = appearanceURL.appendingPathExtension("tmp")
		try data.write(to: tmp)
		_ = try FileManager.default.replaceItemAt(appearanceURL, withItemAt: tmp)
	}

	static func writeTheme(_ url: URL, name: String, _ t: Theme) throws {
		var colors: [String: String] = [:]
		for role in roles { if let v = t.colors[role] { colors[role] = v } }
		let d: [String: Any] = ["format": format, "version": version, "name": name, "mode": t.mode, "colors": colors]
		let data = try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
		try data.write(to: url, options: .atomic)
	}

	static func saveTheme(_ name: String, _ t: Theme) throws {
		try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
		try writeTheme(fileURL(name), name: name, t)
	}

	/// Copy a theme file into the Themes folder: its name, or the file's problems.
	static func importTheme(_ url: URL) -> (name: String?, problems: [String]) {
		guard let data = readJSON(url) else { return (nil, ["can't read the file"]) }
		let problems = check(data)
		if !problems.isEmpty { return (nil, problems) }
		let d = data as! [String: Any]
		var name = (d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent
		while builtIn[name] != nil || name == system { name += " (copy)" }
		let colors = (d["colors"] as! [String: Any]).compactMapValues { $0 as? String }
		do { try saveTheme(name, Theme(mode: d["mode"] as! String, colors: colors)) } catch { return (nil, [error.localizedDescription]) }
		return (name, [])
	}

	static func deleteTheme(_ name: String) -> Bool {
		if builtIn[name] != nil || name == system { return false }
		return (try? FileManager.default.removeItem(at: fileURL(name))) != nil
	}

	/// The Mac's own mode and accent colour (for System).
	static func systemAppearance() -> (mode: String, accent: String?) {
		let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
		let c = NSColor.controlAccentColor.usingColorSpace(.sRGB)
		let accent = c.map { hex((Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent))) }
		return (dark ? "dark" : "light", accent)
	}
}

// MARK: The theme Whorld shows

/// The theme in use, for the whole app: SwiftUI views take it through
/// .themed() (the accent as their tint, and the palette in the
/// environment), AppKit drawing through Theme.ns(_:). Follows the shared
/// choice (checked every second) and, for System, the Mac's appearance.
@MainActor
final class ThemeStore: ObservableObject {
	static let shared = ThemeStore()

	@Published private(set) var choice = SqrlTheme.Choice()
	@Published private(set) var palette = Palette(mode: "dark", colors: [:])
	private var stamp = ""		// the files' dates, to notice a change
	private var timer: Timer?

	struct Palette: Equatable {
		var mode: String
		var colors: SqrlTheme.Colors
		func ns(_ role: String) -> NSColor { Self.nsColor(colors[role] ?? "#808080") }
		func color(_ role: String) -> Color { Color(nsColor: ns(role)) }
		static func nsColor(_ hex: String) -> NSColor {
			let (r, g, b) = SqrlTheme.rgb(hex)
			return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
		}
	}

	private init() {
		reload()
		timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
			MainActor.assumeIsolated { ThemeStore.shared.reloadIfChanged() }
		}
		let dnc = DistributedNotificationCenter.default()
		dnc.addObserver(forName: .init("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { ThemeStore.shared.systemChanged() }
		}
		NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { ThemeStore.shared.systemChanged() }
		}
		// a window opened later (a floating panel, Settings) takes the theme's background
		for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
			NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { n in
				MainActor.assumeIsolated { (n.object as? NSWindow).map { ThemeStore.shared.paint($0) } }
			}
		}
	}

	private func paint(_ w: NSWindow) {
		let c = palette.ns("window")
		if w.backgroundColor != .black, w.backgroundColor != c { w.backgroundColor = c }	// full screen stays black
	}

	/// Start following the theme (at launch, before the windows show).
	func start() { apply() }

	private func filesStamp() -> String {
		let fm = FileManager.default
		func date(_ u: URL) -> String {
			((try? fm.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date).map { "\($0.timeIntervalSince1970)" } ?? "-"
		}
		return date(SqrlTheme.appearanceURL) + "|" + date(SqrlTheme.themesDir)
	}

	private func reloadIfChanged() {
		if filesStamp() != stamp { reload() }
	}

	private func systemChanged() {
		if choice.theme == SqrlTheme.system { reload() }
	}

	func reload() {
		if saveJob.map({ !$0.isCancelled }) == true { return }	// a change of ours is about to be saved
		stamp = filesStamp()
		show(SqrlTheme.loadChoice())
	}

	/// Change the shared choice (Settings > Appearance), for both apps:
	/// shown at once, saved a moment later (a slider or the color panel
	/// sends many changes while it moves).
	func set(_ c: SqrlTheme.Choice) {
		show(c)
		saveJob?.cancel()
		let job = DispatchWorkItem { [weak self] in
			do { try SqrlTheme.saveChoice(c) } catch { NSSound.beep() }
			self?.stamp = self?.filesStamp() ?? ""
			self?.saveJob = nil
		}
		saveJob = job
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: job)
	}
	private var saveJob: DispatchWorkItem?

	private func show(_ c: SqrlTheme.Choice) {
		let sys = c.theme == SqrlTheme.system ? SqrlTheme.systemAppearance() : ("dark", nil)
		let t = SqrlTheme.resolve(c.theme, accent: c.accent, tint: c.tint, systemMode: sys.0, systemAccent: sys.1)
		choice = c
		let p = Palette(mode: t.mode, colors: t.colors)
		if p != palette { palette = p }
		apply()
	}

	/// The whole app light or dark with the theme (System: as the Mac), and
	/// every window's own drawing redone in the new colours.
	private func apply() {
		guard let app = NSApp else { return }
		let mode: NSAppearance.Name? = choice.theme == SqrlTheme.system ? nil
			: palette.mode == "light" ? .aqua : .darkAqua
		app.appearance = mode.flatMap { NSAppearance(named: $0) }
		for w in app.windows {
			paint(w)
			w.contentView.map(Self.redraw)
		}
	}

	private static func redraw(_ v: NSView) {
		v.needsDisplay = true
		v.subviews.forEach(redraw)
	}
}

/// A role's colour for AppKit drawing (in draw(_:), so a theme change redraws it).
@MainActor
enum Theme {
	static func ns(_ role: String) -> NSColor { ThemeStore.shared.palette.ns(role) }
	static var accent: NSColor { ns("accent") }
	static var warning: NSColor { ns("warning") }
	static var modulation: NSColor { ns("modulation") }
}

private struct PaletteKey: EnvironmentKey {
	static let defaultValue = ThemeStore.Palette(mode: "dark", colors: SqrlTheme.theme(SqrlTheme.defaultName).colors)
}

extension EnvironmentValues {
	/// The theme's colours by role, for SwiftUI views (`@Environment(\.palette)`).
	var palette: ThemeStore.Palette {
		get { self[PaletteKey.self] }
		set { self[PaletteKey.self] = newValue }
	}
}

/// The theme for a SwiftUI root: the accent as its tint (`.tint` in
/// shapes and text), the palette in the environment.
private struct Themed: ViewModifier {
	@ObservedObject private var store = ThemeStore.shared
	func body(content: Content) -> some View {
		content
			.tint(store.palette.color("accent"))
			.environment(\.palette, store.palette)
	}
}

extension View {
	/// Every SwiftUI root (a scene's, or an NSHostingView's: the environment
	/// doesn't cross into one) takes the theme through this.
	func themed() -> some View { modifier(Themed()) }
}

/// A grouped Form (Settings' pages) on the theme's window color, not macOS's grey.
private struct ThemedForm: ViewModifier {
	@Environment(\.palette) private var palette
	func body(content: Content) -> some View {
		content
			.scrollContentBackground(.hidden)
			.background(palette.color("window"))
	}
}

extension View {
	func themedForm() -> some View { modifier(ThemedForm()) }
}
