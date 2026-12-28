// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// The Whorld window's title: the patch's name, its author, and whether it's
// edited (the user's choice, 2026-12-22: macOS gave "name — Edited · Layout:
// Edit – by author", all in bold, which read as the layout's author).

import AppKit
import SwiftUI

/// Draws the title in place of the window's own, whose text has one style.
/// The window's own title stays the patch's name, for Mission Control and
/// VoiceOver.
struct PatchTitleBar: NSViewRepresentable {
	let name: String
	let author: String
	let edited: Bool

	func makeNSView(context: Context) -> Installer { Installer() }
	func updateNSView(_ v: Installer, context: Context) { v.title.show(name: name, author: author, edited: edited) }

	/// in the workspace, to find its window
	final class Installer: PassThroughView {
		let title = PatchTitleView()

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let window { title.install(in: window) }
		}
	}
}

/// The title's three texts. The name and author are centered, and "Edited"
/// follows them, so the name stays put when it appears. In a narrow window
/// the author gives way first, then the name.
final class PatchTitleView: PassThroughView {
	private let name = PatchTitleView.text(.titleBarFont(ofSize: NSFont.systemFontSize))
	private let author = PatchTitleView.text(.systemFont(ofSize: NSFont.smallSystemFontSize))
	private let edited = PatchTitleView.text(.systemFont(ofSize: NSFont.smallSystemFontSize))
	private let named = NSStackView()
	private var shown: NSKeyValueObservation?

	private static func text(_ font: NSFont) -> NSTextField {
		let t = NSTextField(labelWithString: "")
		t.font = font
		t.lineBreakMode = .byTruncatingTail
		return t
	}

	init() {
		super.init(frame: .zero)
		name.setContentCompressionResistancePriority(.init(740), for: .horizontal)
		author.setContentCompressionResistancePriority(.init(730), for: .horizontal)
		edited.setContentCompressionResistancePriority(.required, for: .horizontal)
		edited.stringValue = "— Edited"
		named.orientation = .horizontal
		named.alignment = .firstBaseline
		named.spacing = 5
		named.setViews([name, author], in: .leading)
		for v in [named, edited] {
			v.translatesAutoresizingMaskIntoConstraints = false
			addSubview(v)
		}
		let center = named.centerXAnchor.constraint(equalTo: centerXAnchor)
		center.priority = .init(700)	// off center before anything is cut short
		NSLayoutConstraint.activate([
			center,
			named.centerYAnchor.constraint(equalTo: centerYAnchor),
			named.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
			edited.leadingAnchor.constraint(equalTo: named.trailingAnchor, constant: 5),
			edited.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
			edited.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
		])
		setColors()
	}
	required init?(coder: NSCoder) { nil }

	func show(name n: String, author a: String, edited e: Bool) {
		name.stringValue = n
		author.stringValue = a.isEmpty ? "" : "by " + a
		author.isHidden = a.isEmpty
		edited.isHidden = !e
	}

	func install(in window: NSWindow) {
		guard superview == nil, let close = window.standardWindowButton(.closeButton), let bar = close.superview else { return }
		window.titleVisibility = .hidden
		// SwiftUI shows it again as it updates the title (at launch, and as
		// the patch changes), and it was drawn over this one: hidden at once
		shown = window.observe(\.titleVisibility) { window, _ in
			MainActor.assumeIsolated {
				if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
			}
		}
		translatesAutoresizingMaskIntoConstraints = false
		bar.addSubview(self)
		let side: CGFloat = 78	// the window's buttons, and as much on the right
		NSLayoutConstraint.activate([
			leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: side),
			trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -side),
			topAnchor.constraint(equalTo: bar.topAnchor),
			bottomAnchor.constraint(equalTo: bar.bottomAnchor),
		])
		for n in [NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
			NotificationCenter.default.addObserver(self, selector: #selector(setColors), name: n, object: window)
		}
		setColors()
	}

	/// dimmed in the background, as macOS dims a title
	@objc private func setColors() {
		let main = window?.isMainWindow ?? true
		name.textColor = main ? .labelColor : .tertiaryLabelColor
		author.textColor = main ? .secondaryLabelColor : .tertiaryLabelColor
		edited.textColor = author.textColor
	}
}
