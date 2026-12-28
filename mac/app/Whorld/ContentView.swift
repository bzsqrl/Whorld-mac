// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

import SwiftUI
import UniformTypeIdentifiers

/// The main window: the workspace (Workspace.swift).
struct ContentView: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		WorkspaceView(layout: model.layout)
			.background(MainWindowObserver { model.workspaceWindowAppeared($0) })
			.modifier(DocumentTitle())
	}
}

/// The window title, in a modifier of its own: a change to it (the first
/// edit after a save) redraws just this, not the workspace.
private struct DocumentTitle: ViewModifier {
	@EnvironmentObject private var model: AppModel

	func body(content: Content) -> some View {
		let _ = model.changes.document.n	// the name is @Published; the others come from the engine
		content.navigationTitle(model.title)
			.background(PatchTitleBar(name: model.title, author: model.engine.patchAuthor, edited: model.engine.modified))
	}
}

/// The output: the stats strip (View > Show Stats) above the render view,
/// with the movie bar overlay; or, in the workspace while the output is
/// detached, the swipe pad in the picture's place, with the strip,
/// taking dropped files. In the workspace's middle, or in the detached
/// output window.
struct OutputView: View {
	@EnvironmentObject private var model: AppModel
	/// in the workspace, panels dropped near its edges (one drop target for
	/// both: an inner one would take every drag over it, panels' too)
	var panelDrop: EdgeDropDelegate? = nil
	/// the workspace's output place while the output is detached
	var pad = false

	var body: some View {
		VStack(spacing: 0) {
			Group {
				if pad {
					SwipePad()
						.frame(minWidth: 120, minHeight: 120)
				} else {
					RenderView(engine: model.engine, renderScale: model.renderScale, smoothUpscaling: model.smoothUpscaling)
						.ignoresSafeArea()
						.frame(minWidth: 320, minHeight: 240)
				}
			}
			.overlay(alignment: .bottom) {
				MovieBar()
			}
			// the Perform Bar, along the bottom edge (the user's request,
			// 2026-11-21; at the top before). Detached, it's on the pad,
			// where you are (the picture may be full screen on another
			// display), not with the picture.
			// The Properties row, the patch's, next to the picture, and the
			// bar's main row, Whorld's, below it at the bottom edge, where it
			// stays whether the row shows or not (the user's request,
			// 2026-12-16; the row was under the bar before)
			if model.showStats && (pad || !model.layout.layout.detached) {
				VStack(spacing: 0) {
					if model.showPropsBar {	// View > Show Properties in Perform Bar
						Divider()
						PropertiesStrip()
					}
					Divider()
					StatsStrip()
				}
				.background(PerformBarArea())	// its keys and swipes are the picture's (2026-12-16)
			}
		}
			.onDrop(of: panelDrop == nil ? [.fileURL] : [.fileURL, .whorldPanel],
				delegate: OutputDropDelegate(model: model, panels: panelDrop))
	}
}

/// The swipe pad (Mac addition; the user's request, 2026-11-19): while the
/// output is detached (on a second display, full screen, say), its place in
/// the workspace stays, blank, and takes what the picture takes, so the
/// pointer needn't cross to the other display: scrolling zooms (Damping
/// with Shift), or moves a held key's control (the Key Map); a two-finger
/// tap with the key held puts it back; the keys over the picture work
/// over it too (OutputKeys); and while the button is down the origin follows the pointer,
/// the pad standing for the whole picture (WHRenderView's handlers).
struct SwipePad: NSViewRepresentable {
	func makeNSView(context: Context) -> SwipePadView { SwipePadView() }
	func updateNSView(_ view: SwipePadView, context: Context) {}
	func sizeThatFits(_ proposal: ProposedViewSize, nsView: SwipePadView, context: Context) -> CGSize? {
		proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 240))
	}
}

final class SwipePadView: NSView {
	private var tracking: NSTrackingArea?

	// no first click: a click into the inactive window only brings it
	// forward, as on the windowed picture (the user's request, 2026-12-09)

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let tracking { removeTrackingArea(tracking) }
		let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .inVisibleRect, .activeInKeyWindow], owner: self, userInfo: nil)
		addTrackingArea(t)
		tracking = t
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		needsDisplay = true
	}

	override func draw(_ dirtyRect: NSRect) {
		Theme.ns("window").setFill()
		bounds.fill()
		let style = NSMutableParagraphStyle()
		style.alignment = .center
		let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
			.foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]
		let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
			.foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: style]
		let text = NSMutableAttributedString(string: "The picture is detached\n", attributes: title)
		text.append(NSAttributedString(string: "Swipe here to zoom, or hold a Key Map key to change its control. Press and drag to move the origin. Double-click to put the picture back.", attributes: body))
		let w = min(bounds.width - 24, 320)
		guard w > 40 else { return }
		let size = text.boundingRect(with: NSSize(width: w, height: 1000), options: [.usesLineFragmentOrigin]).size
		text.draw(with: NSRect(x: (bounds.width - w) / 2, y: (bounds.height - size.height) / 2, width: w, height: ceil(size.height)),
			options: [.usesLineFragmentOrigin])
	}

	// as WHRenderView's (WHEngine.mm): a wheel reports lines, a trackpad
	// points, 10 to a notch; Shift turns a wheel's scrolling horizontal
	override func scrollWheel(with event: NSEvent) {
		let shift = event.modifierFlags.contains(.shift)
		let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : (shift ? event.scrollingDeltaX : 0)
		let notches = event.hasPreciseScrollingDeltas ? delta / 10 : delta
		guard notches != 0 else { return }
		AppModel.shared.wheel(notches: Double(notches), shift: shift, momentum: event.momentumPhase != [],
			inverted: event.isDirectionInvertedFromDevice, trackpad: event.hasPreciseScrollingDeltas)
	}

	/// the pointer, as a place in the picture (the engine's y points down)
	private func report(_ event: NSEvent) {
		let p = convert(event.locationInWindow, from: nil)
		guard bounds.width > 0, bounds.height > 0 else { return }
		AppModel.shared.engine.setCursorPosition(CGPoint(x: min(max(p.x / bounds.width, 0), 1),
			y: 1 - min(max(p.y / bounds.height, 0), 1)))
	}

	override func mouseMoved(with event: NSEvent) { report(event) }
	override func mouseDragged(with event: NSEvent) { report(event) }

	override func mouseDown(with event: NSEvent) {
		if event.clickCount == 2 {	// the output back in its place (AppModel.outputDoubleClick)
			AppModel.shared.outputDoubleClick(pad: true)
			return
		}
		report(event)
		AppModel.shared.outputMouse(down: true)
	}

	override func mouseUp(with event: NSEvent) {
		if event.clickCount == 2 { return }
		report(event)
		AppModel.shared.outputMouse(down: false)
	}

	override func rightMouseDown(with event: NSEvent) {
		if AppModel.shared.resetHeldKeyControl() { return }
		super.rightMouseDown(with: event)
	}
}

/// A view that's only there to watch (a window, a table, focus) and never
/// takes a click or a scroll: behind a panel, an ordinary view would take
/// the swipes meant for the table over it (2026-12-16: the Modulation
/// table couldn't be scrolled, its swipes going to such a view)
class PassThroughView: NSView {
	override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The Perform Bar's area (the user's request, 2026-12-16): the keys and
/// swipes that work over the picture work over the bar too, so a hand
/// near the controls needn't move to the picture. OutputKeys counts the
/// pointer over it as over the picture; scrolling over it zooms or moves a
/// held key's control, as over the swipe pad (not over a number box, which
/// takes its own swipes), and a right-click or two-finger tap with a key
/// held puts that key's control back (without one, the buttons have theirs).
/// A view behind the bar that takes no clicks: only its frame counts.
struct PerformBarArea: NSViewRepresentable {
	func makeNSView(context: Context) -> PerformBarAreaView { PerformBarAreaView() }
	func updateNSView(_ view: PerformBarAreaView, context: Context) {}
}

final class PerformBarAreaView: NSView {
	private static var views = NSHashTable<PerformBarAreaView>.weakObjects()
	private static var monitor: Any?

	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		Self.views.add(self)
		Self.install()
	}

	/// the bar under the screen point, in that window
	static func under(_ screenPoint: NSPoint, in window: NSWindow) -> PerformBarAreaView? {
		let p = window.convertPoint(fromScreen: screenPoint)
		return views.allObjects.first { $0.window === window && !$0.isHiddenOrHasHiddenAncestor
			&& $0.convert($0.bounds, to: nil).contains(p) }
	}

	/// the picture, or the swipe pad standing for it, in the bar's window
	/// (the cheat sheet goes over it)
	var output: NSView? {
		func find(_ v: NSView) -> NSView? {
			if v is WHRenderView || v is SwipePadView { return v }
			for s in v.subviews { if let f = find(s) { return f } }
			return nil
		}
		return window?.contentView.flatMap(find)
	}

	private static func install() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .rightMouseDown]) { e in
			guard let w = e.window, NSApp.modalWindow == nil, under(NSEvent.mouseLocation, in: w) != nil,
				let content = w.contentView else { return e }
			if e.type == .rightMouseDown {	// with a key held, its control back; else the button's own
				return MainActor.assumeIsolated { AppModel.shared.outputKeys.heldTarget != nil && AppModel.shared.resetHeldKeyControl() } ? nil : e
			}
			var v = content.hitTest(content.convert(e.locationInWindow, from: nil))
			while let view = v {	// a number box's own swipes
				if view is NSTextField || view is NSScrollView { return e }
				v = view.superview
			}
			// as SwipePadView's
			let shift = e.modifierFlags.contains(.shift)
			let delta = e.scrollingDeltaY != 0 ? e.scrollingDeltaY : (shift ? e.scrollingDeltaX : 0)
			let notches = e.hasPreciseScrollingDeltas ? delta / 10 : delta
			if notches != 0 {
				MainActor.assumeIsolated {
					AppModel.shared.wheel(notches: Double(notches), shift: shift, momentum: e.momentumPhase != [],
						inverted: e.isDirectionInvertedFromDevice, trackpad: e.hasPreciseScrollingDeltas)
				}
			}
			return nil
		}
	}
}

/// Files dropped on the output open; panels go to the workspace's
/// EdgeDropDelegate.
struct OutputDropDelegate: DropDelegate {
	let model: AppModel
	let panels: EdgeDropDelegate?

	private func panelDelegate(_ info: DropInfo) -> EdgeDropDelegate? {
		info.hasItemsConforming(to: [.whorldPanel]) ? panels : nil
	}

	func validateDrop(info: DropInfo) -> Bool {
		panelDelegate(info) != nil || info.hasItemsConforming(to: [.fileURL])
	}

	func dropUpdated(info: DropInfo) -> DropProposal? {
		if let p = panelDelegate(info) { return p.dropUpdated(info: info) }
		return info.hasItemsConforming(to: [.whorldPanel]) ? DropProposal(operation: .forbidden) : nil
	}

	func dropExited(info: DropInfo) { panels?.dropExited(info: info) }

	func performDrop(info: DropInfo) -> Bool {
		if let p = panelDelegate(info) { return p.performDrop(info: info) }
		guard let provider = info.itemProviders(for: [.fileURL]).first else { return false }
		let model = model
		_ = provider.loadObject(ofClass: URL.self) { url, _ in
			guard let url else { return }
			Task { @MainActor in
				switch url.pathExtension.lowercased() {
				case "whp": model.open(url)
				case "whl": if model.confirmDiscardPlaylist() { model.openPlaylist(url) }
				case "whs": model.loadSnapshots([url])
				case "whm": model.playMovie(url)
				default: break
				}
			}
		}
		return true
	}
}

/// View > Show Stats (Mac addition; the user's request, 2026-11-19): a thin
/// strip along the bottom of the output (the top until 2026-11-21), never over the picture, packed in
/// one cluster: the frame statistics, the last control changed by hand,
/// MIDI or OSC (AppModel.showParam and the like), and the quick performance
/// levers, Render quality and Automatic quality, with what Automatic
/// quality has lowered. It replaced the frame-rate overlay and the key
/// readout over the picture.
struct StatsStrip: View {
	static let height: CGFloat = 24

	/// in a hosting view of its own that takes the first click: with the
	/// detached picture's window (or a panel's) in front, a click on the
	/// bar acts at once, not only bringing the Whorld window forward
	var body: some View {
		FirstClickHost(content: AnyView(StatsStripContent().environmentObject(AppModel.shared)))
			.frame(height: Self.height)
	}
}

/// a SwiftUI bar in a hosting view of its own that takes the first click
/// (the Perform Bar, its Properties row)
struct FirstClickHost: NSViewRepresentable {
	let content: AnyView

	final class Host: NSHostingView<AnyView> {
		override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
	}

	func makeNSView(context: Context) -> Host {
		let v = Host(rootView: AnyView(content.themed()))	// the theme doesn't cross into a host
		v.sizingOptions = []	// the bar's size is the frame's
		return v
	}

	func updateNSView(_ v: Host, context: Context) {}
}

/// A Perform Bar row that, as it narrows, hides its items in order rather
/// than cropping them (the user's request, 2026-11-24): an item's `barRank`
/// says when it hides (1 first; none never), the readout shrinks to
/// its least before any hides (`barShrinks`), dividers (`barSeparator`) go when they'd be
/// doubled or at an end, and what's left goes to the item that grows
/// (`barGrows`: the readout), or while it's hidden to a `barFiller`. A hidden item
/// stays alive, placed out of sight (the bar clips), so its live text and
/// state carry on.
struct PriorityBar: SwiftUI.Layout {
	var spacing: CGFloat = 8

	enum Role { case item, separator, filler }
	struct RankKey: LayoutValueKey { static let defaultValue: Int? = nil }
	struct RoleKey: LayoutValueKey { static let defaultValue = Role.item }
	struct ShrinkKey: LayoutValueKey { static let defaultValue: CGFloat? = nil }
	struct GrowKey: LayoutValueKey { static let defaultValue = false }

	private struct Plan {
		var shown: [Bool]
		var widths: [CGFloat]
		var used: CGFloat
	}

	private func plan(_ subviews: LayoutSubviews, width: CGFloat) -> Plan {
		let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
		let roles = subviews.map { $0[RoleKey.self] }
		let ranks = subviews.map { $0[RankKey.self] }
		let steps = [0] + Array(Set(ranks.compactMap { $0 })).sorted()
		var last = Plan(shown: [], widths: [], used: 0)
		for step in steps {
			var shown = ranks.map { r in r.map { $0 > step } ?? true }
			// dividers: only between two shown items
			var prevItem = false
			for i in subviews.indices where roles[i] != .filler {
				if roles[i] == .separator {
					let nextItem = subviews.indices.contains { j in j > i && shown[j] && roles[j] == .item }
					shown[i] = prevItem && nextItem
					if shown[i] { prevItem = false }
				} else if shown[i] {
					prevItem = true
				}
			}
			var widths = subviews.indices.map { roles[$0] == .filler ? 0 : ideal[$0].width }
			func used() -> CGFloat {
				let n = shown.filter { $0 }.count
				return subviews.indices.filter { shown[$0] }.reduce(0) { $0 + widths[$1] } + spacing * CGFloat(max(n - 1, 0))
			}
			var u = used()
			if u > width {	// the readout gives way first, down to its least
				for i in subviews.indices where shown[i] {
					if let least = subviews[i][ShrinkKey.self] {
						widths[i] = max(least, widths[i] - (u - width))
						u = used()
					}
				}
			}
			last = Plan(shown: shown, widths: widths, used: u)
			if u <= width { break }
		}
		return last
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
		let h = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
		let w = proposal.width ?? plan(subviews, width: .infinity).used
		return CGSize(width: w, height: proposal.height ?? h)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
		let p = plan(subviews, width: bounds.width)
		let spare = max(bounds.width - p.used, 0)
		let grower = subviews.indices.first { p.shown[$0] && subviews[$0][GrowKey.self] }
		var x = bounds.minX
		for i in subviews.indices {
			let s = subviews[i]
			guard p.shown[i] else {	// out of sight, alive
				s.place(at: CGPoint(x: bounds.minX - 100_000, y: bounds.midY), anchor: .leading, proposal: .unspecified)
				continue
			}
			let takes = grower.map { $0 == i } ?? (s[RoleKey.self] == .filler)
			let w = p.widths[i] + (takes ? spare : 0)
			s.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: w, height: nil))
			x += w + spacing
		}
	}
}

/// A Perform Bar divider: a vertical rule, drawn explicitly (a Divider takes
/// its direction from a stack, which PriorityBar isn't)
struct BarRule: View {
	var body: some View {
		Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1, height: 14).barSeparator()
	}
}

extension View {
	/// hidden when the Perform Bar is narrow, rank 1 first (PriorityBar)
	func barRank(_ rank: Int) -> some View { layoutValue(key: PriorityBar.RankKey.self, value: rank) }
	func barSeparator() -> some View { layoutValue(key: PriorityBar.RoleKey.self, value: .separator) }
	func barFiller() -> some View { layoutValue(key: PriorityBar.RoleKey.self, value: .filler) }
	/// takes the width the others leave (the user's request, 2026-12-27)
	func barGrows() -> some View { layoutValue(key: PriorityBar.GrowKey.self, value: true) }
	/// shrinks to `least` before anything hides
	func barShrinks(to least: CGFloat) -> some View { layoutValue(key: PriorityBar.ShrinkKey.self, value: least) }
}

private struct StatsStripContent: View {
	@Environment(\.palette) private var palette
	@EnvironmentObject private var model: AppModel
	/// 8 until 2026-12-28: the room goes to the readout (the user's choice)
	static let spacing: CGFloat = 6

	var body: some View {
		// narrowing, items hide in this order (the user's choice, 2026-11-24):
		// fps, Automatic quality, the tempo, the readout (it shrinks a
		// little before any; last of these four since 2026-12-28, first
		// before), Geometry, Record and Syphon, Detach, Modulation, full
		// screen; never Blackout, the patch's place or Play
		PriorityBar(spacing: Self.spacing) {
			// Image > Blackout: on the Properties row, right of Clear (the
			// user's request, 2026-12-17); here at the far left only while
			// that row is hidden, so it's never out of reach; and Geometry
			// Only, left of it in both (the user's request, 2026-12-27)
			if !model.showPropsBar {
				GeometryToggle()
					.barRank(5)
				BlackoutButton()
					.layoutPriority(2)
					.midiLearnable("Blackout")	// MIDI Learn mode
				BarRule()
			}
			// Automatic quality, a gauge (the user's request, 2026-12-16: the
			// Render quality menu left the bar for Settings > Performance);
			// a right-click for the statistics (2026-12-28)
			AutoQualityToggle(feed: StripFeed.shared.autoTag)
				.barRank(2)
			BarRule()
			// File > Movie > Record Movie (the user's request, 2026-12-15; a
			// first one, 2026-11-22, gave way to ⌘R), red while recording;
			// then Play (2026-12-17)
			RecordButton()
				.barRank(6)
			PlaylistTransport()	// Play / Stop (the user's request, 2026-11-20)
				.padding(.leading, 2 - Self.spacing)
				.layoutPriority(2)
			BarRule()
			// the live text is AppKit, redrawn by StripFeed: a SwiftUI layout
			// pass every second (or every swipe) would drop the panes' tooltips;
			// each at a fixed width, so nothing moves as the numbers change
			// the patch playing, or the last control changed: narrower, and
			// the first to give way (the user's request, 2026-11-20); after
			// Play (2026-12-17); in a wide bar it takes all the spare width
			// (the user's request, 2026-12-27)
			StripText(part: .readout)
				// 18 high, as the others: with no height its tip had nowhere to show
				.frame(minWidth: 0, idealWidth: StripText.width(.readout), maxWidth: .infinity, minHeight: 18, maxHeight: 18)
				.stripTip(.readout)
				.barShrinks(to: 100)	// a shortened name and its value
				.barGrows()
				.barRank(4)
			// the frame rate, only while display refreshes are missed (the
			// user's choice, 2026-12-28), after the readout, whose width it
			// takes, so no button moves as it comes and goes
			StripFrameRate(shown: StripFeed.shared.fpsShown)
				.barRank(1)
			BarRule()
			// the patch's place in the playlist (12 / 86), its name in the
			// tooltip (shown elsewhere: the user's request, 2026-11-21); a
			// click on the left number plays the previous, on the right the
			// next (2026-11-20, both ways 2026-11-23)
			StripPlace(digits: StripFeed.shared.placeDigits)
				.layoutPriority(2)
			BarRule()
			// Audio > Audio Modulation (the user's request, 2026-11-21): a
			// music note, lit while on, as the bar's first row's other
			// switches (the user's request, 2026-12-16)
			Button { ModMap.shared.switchAudio(!ModMap.shared.audioOn) } label: {
				// a note: waveform's bars were too dense at this size (the
				// user's request, 2026-12-16), larger than the bar's small icons
				Image(systemName: "music.note")
					.font(.system(size: 14, weight: .medium))
					.foregroundStyle(ModMap.shared.audioOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
					.accessibilityLabel("Audio Modulation")
					.padding(.horizontal, 3)
			}
			.buttonStyle(StripToggleStyle())
			.fixedSize()
			.layoutPriority(2)
			// a right-click (or a two-finger tap) opens the Modulation panel,
			// docked where it was last, else floating (the user's request,
			// 2026-11-24)
			.overlay(SecondaryClickReset { model.layout.reveal(.modulation) })
			.hoverTip("Audio Modulation on or off, lit while on: the rows on Sound and Hits (Audio > Audio Modulation, ⇧⌘;). Right-click for the Modulation panel.")
			.midiLearnable("ModOn")	// MIDI Learn mode
			.barRank(8)
			// Audio > Tempo Modulation (the user's request, 2026-12-17): a
			// metronome, lit while on, with the beat's dot (it was the note's)
			Button { ModMap.shared.switchTempo(!ModMap.shared.tempoOn) } label: {
				HStack(spacing: 5) {
					Image(systemName: "metronome")
						.font(.system(size: 13, weight: .medium))
						.foregroundStyle(ModMap.shared.tempoOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
						.accessibilityLabel("Tempo Modulation")
					StripText(part: .beat)	// flashing on each beat of the Tempo
						.frame(width: 8, height: 8)
				}
				.padding(.horizontal, 3)
			}
			.buttonStyle(StripToggleStyle())
			.fixedSize()
			.layoutPriority(2)
			.overlay(SecondaryClickReset { model.layout.reveal(.modulation) })
			.hoverTip("Tempo Modulation on or off, lit while on: the rows on Beat, Bars and the Beat LFO, and the oscillators locked to the beat (Audio > Tempo Modulation, ⌘;). The Tempo runs either way. The dot flashes on each beat; faint while off. Right-click for the Modulation panel.")
			.midiLearnable("TempoModOn")	// MIDI Learn mode
			.barRank(8)
			// the bar and beat and the locked tempo, BPM ("3.2 · 120"): a
			// button of its own while it shows, for Reset to 1.1 (the user's
			// requests, 2026-11-20 and 2026-11-29); AppKit, as it
			// comes and goes without a SwiftUI layout
			StripTempo(shown: StripFeed.shared.tempoShown)	// no room held while there's none
				.barRank(3)
			// the Tempo (the user's request, 2026-12-17): a click a tap, a
			// right-click to type it; before it, the beat's source
			TapTempoButton()
				.barRank(3)
			Spacer(minLength: 0).barFiller()
			BarRule()
			// Syphon (the user's request, 2026-11-21), at the right end with
			// Detach and Full Screen, the picture's outputs together
			// (2026-11-24); Syphon's logo, as GLim's (2026-12-15), lit while
			// on, as Detach (2026-12-16; whether an app receives is in its tip)
			SyphonButton()
				.layoutPriority(2)
				.barRank(6)
			// View > Detach (the user's request, 2026-11-20): the picture in a
			// window of its own, for a projector; lit while detached, when
			// the bar is on the swipe pad, and a click docks it again
			DetachButton()
				.barRank(7)
			// View > Enter Full Screen (the user's request, 2026-11-20); the
			// strip isn't shown in full screen, so it only enters. With
			// Option, Enter Full Screen on Other Display (2026-11-21).
			Button {
				if NSEvent.modifierFlags.contains(.option) {
					model.fullScreenNextDisplay()
				} else {
					model.toggleFullScreen()
				}
			} label: {
				Image(systemName: "arrow.up.left.and.arrow.down.right")
					.font(.system(size: 13, weight: .medium))	// as the bar's other icons (2026-12-16)
					.padding(.horizontal, 3)	// an easier target
			}
			.buttonStyle(StripToggleStyle())
			.fixedSize()
			.layoutPriority(2)
			.overlay(SecondaryClickReset { BarMenus.fullScreen(model) })
			.hoverTip("Full screen (View > Enter Full Screen, ⌘F; Esc returns). Option-click: full screen on another display (⇧⌘F). Right-click to choose the display.")
			.barRank(9)
			// no ⓘ: each item has its own tooltip, and Help describes the
			// bar (the user's request, 2026-11-21)
		}
		.controlSize(.small)
		.font(.caption)
		.padding(.horizontal, 8)
		.frame(height: StatsStrip.height)
		.frame(maxWidth: .infinity)
		.clipped()	// hidden items sit out of sight (PriorityBar)
		.background(palette.color("window"))
	}
}

/// What the stats strip shows, set by AppModel; its text views redraw only
/// when their part changes.
@MainActor
final class StripFeed {
	static let shared = StripFeed()

	private(set) var fps = ""		// "60 fps"
	private(set) var fpsWarn = false	// display refreshes missed: drawn orange
	private(set) var statsDetail = ""	// the rest, in the gauge's pop-up
	private var statsPopover: NSPopover?
	private var statsLabel: NSTextField?
	private(set) var readout = ""
	/// the same with its two spaces before the value: the bar's text where it fits
	private(set) var readoutLong = ""
	private(set) var readoutFull = ""	// the readout with the control's whole name (the info overlay's)
	/// the Key Map key that made the readout, or nil: set with it, so the
	/// info overlay shows it however briefly the key was held (it sampled
	/// the held key four times a second and missed quick presses)
	private(set) var readoutKey: String?
	/// the control the readout shows, if it's one: the info overlay greys
	/// it while it does nothing (ControlDependencies.readout)
	private(set) var readoutControl: ReadoutControl?
	private(set) var readoutFresh = false	// just changed; dimmed after a few seconds
	/// what Automatic quality has lowered, if anything: SwiftUI text at its
	/// own width, so nothing is held for it; it changes only when Automatic
	/// quality steps (seldom), not every second
	let autoTag = AutoTagFeed()
	private(set) var syphon = 0	// 0 off, 1 publishing with no app receiving, 2 an app receiving
	private(set) var patch = (place: "", name: "", count: 0)	// "12/86", the patch's name, the playlist's length
	/// whether a tempo shows: published, so the bar makes room for it only
	/// then (a layout when the beat locks or is lost, not every second)
	let tempoShown = TempoShownFeed()
	/// whether the frame rate shows: from a missed refresh until 5 seconds
	/// pass without one
	let fpsShown = TempoShownFeed()
	private var lastMissed = Date.distantPast
	/// the digits of the playlist's length, for its place's width
	let placeDigits = PlaceDigitsFeed()
	/// the gauge, which the statistics' pop-up points at, and what opens
	/// Settings > Performance (StatsAnchor)
	weak var statsAnchor: NSView?
	var openPerformance: (() -> Void)?
	private var statsClosed = Date.distantPast
	private var views: [WeakView] = []
	private var dimWork: DispatchWorkItem?

	private final class WeakView {
		weak var view: StripText.View?
		init(_ v: StripText.View) { view = v }
	}

	func add(_ v: StripText.View) {
		views.removeAll { $0.view == nil || $0.view === v }
		views.append(WeakView(v))
		if v.part == .beat { startBeat() }
	}

	func remove(_ v: StripText.View) {
		views.removeAll { $0.view == nil || $0.view === v }
		if !views.contains(where: { $0.view?.part == .beat }) {
			beatTimer?.invalidate()
			beatTimer = nil
		}
	}

	// The beat (Mod's dot and the tempo): 0 off, 1 finding the beat,
	// 2 locked; checked 30 times a second while the strip is shown, as the
	// Modulation panel's meter is, to flash on each beat (from the tracker,
	// or Ableton Link's while it drives the beat)
	// place: the bar and beat while the beat is locked ("3.2"; bar 1 to
	// 32, as Bar ... 32-Bar count), shown with the tempo (the user's
	// request, 2026-11-29)
	private(set) var beat = (state: 0, flash: false, tempo: "", place: "")
	private var beatTimer: Timer?
	private var lastBeat: Int?
	private var flashUntil = Date.distantPast

	private func startBeat() {
		guard beatTimer == nil else { return }
		let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
			MainActor.assumeIsolated { StripFeed.shared.tickBeat() }
		}
		RunLoop.main.add(t, forMode: .common)
		beatTimer = t
		tickBeat()
	}

	private func tickBeat() {
		guard views.contains(where: { $0.view?.part == .beat && $0.view?.isShowing == true }) else { return }	// behind full screen, say
		let now = Date()
		var state = 0, tempo = "", place = "", count: Int?
		do {	// the Tempo always runs (2026-12-17; only with modulation on before)
			// the beat as the picture has it, moved by Beat Offset (2026-12-18)
			if let shown = ShownBeat.now() {
				if let b = shown.beat {
					state = 2
					count = b
					tempo = String(format: "%.0f", shown.tempo)
					// as the Modulation panel's meter counts the beat; the shift
					// rounds down below 0 too, where Link's count can be
					place = "\(((b >> 2) & 31) + 1).\((b & 3) + 1)"
				} else if shown.source == .heard {	// locked, no beat counted yet
					state = 2
					tempo = String(format: "%.0f", shown.tempo)
				} else {
					state = 1	// Link drives the beat, stopped
					tempo = String(format: "%.0f", shown.tempo)	// the place kept, empty: the bar stays put
					place = "–.–"
				}
			} else {	// the tracker, finding the beat
				let r = WHAudioInput.shared.reading()
				state = 1
				count = Int(r.beats)
			}
		}
		if !ModMap.shared.tempoOn {	// the dot faint, not flashing, while Tempo Modulation is off
			state = 0
		}
		if let count, count != lastBeat {
			if lastBeat != nil { flashUntil = now.addingTimeInterval(0.12) }
			lastBeat = count
		}
		let new = (state: state, flash: state == 2 && now < flashUntil, tempo: tempo, place: place)
		if new.state != beat.state || new.flash != beat.flash {
			for w in views where w.view?.part == .beat { w.view?.toolTip = StripText.beatTip(new.state) }
			// the dot's alone: the tempo and place below (taking all of `new`
			// here hid a tempo that appeared with the lock, until it changed)
			beat.state = new.state
			beat.flash = new.flash
			redraw(.beat)
		}
		if new.tempo != beat.tempo {
			if new.tempo.isEmpty != beat.tempo.isEmpty {	// a button only while it shows
				for w in views where w.view?.part == .tempo {
					w.view?.toolTip = new.tempo.isEmpty ? nil : StripText.View.tempoTip
				}
			}
			beat.tempo = new.tempo
			beat.place = new.place
			redraw(.tempo)
			if tempoShown.shown == new.tempo.isEmpty { tempoShown.shown = !new.tempo.isEmpty }
		} else if new.place != beat.place {
			beat.place = new.place
			redraw(.tempo)
		}
	}

	private func redraw(_ part: StripText.Part) {
		for w in views where w.view?.part == part { w.view?.needsDisplay = true }
	}

	func setStats(fps f: String, warn: Bool, detail: String) {
		if f != fps || warn != fpsWarn {
			fps = f
			fpsWarn = warn
			redraw(.fps)
		}
		if warn { lastMissed = Date() }
		let show = Date().timeIntervalSince(lastMissed) < 5
		if fpsShown.shown != show { fpsShown.shown = show }
		if detail != statsDetail {
			statsDetail = detail
			statsLabel?.stringValue = detail	// live while the pop-up is open
		}
	}

	/// The statistics' pop-up, above the gauge (a right-click on it, or a
	/// click on the frame rate while that shows), updated each second while
	/// it's open; a click elsewhere, or the same again, closes it
	func toggleStatsPopover() {
		if let p = statsPopover, p.isShown {
			p.performClose(nil)
			return
		}
		// the click that closed it, as one elsewhere does, doesn't open it again
		guard Date().timeIntervalSince(statsClosed) > 0.3, let view = statsAnchor else { return }
		let label = NSTextField(wrappingLabelWithString: statsDetail)
		label.font = StripText.font
		label.textColor = .labelColor
		label.isSelectable = false
		label.translatesAutoresizingMaskIntoConstraints = false
		let vc = NSViewController()
		let box = SolidView()	// not see-through: the picture behind would make it hard to read
		box.addSubview(label)
		// where the gauge's right-click went before (2026-12-28)
		let settings = NSButton(title: "Performance Settings…", target: self, action: #selector(showPerformance))
		settings.controlSize = .small
		settings.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
		settings.translatesAutoresizingMaskIntoConstraints = false
		box.addSubview(settings)
		NSLayoutConstraint.activate([
			label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
			label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
			label.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
			settings.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 8),
			settings.leadingAnchor.constraint(equalTo: label.leadingAnchor),
			settings.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
			label.widthAnchor.constraint(equalToConstant: 440),	// the longest Auto Quality line, on one line
		])
		vc.view = box
		let p = NSPopover()
		p.contentViewController = vc
		p.behavior = .transient
		p.animates = false
		NotificationCenter.default.addObserver(self, selector: #selector(statsPopoverClosed), name: NSPopover.willCloseNotification, object: p)
		statsLabel = label
		statsPopover = p
		// above the bar, which is along the picture's bottom edge (the view is flipped)
		p.show(relativeTo: view.bounds, of: view, preferredEdge: view.isFlipped ? .minY : .maxY)
	}

	@objc private func statsPopoverClosed(_ n: Notification) {
		statsClosed = Date()
		NotificationCenter.default.removeObserver(self, name: NSPopover.willCloseNotification, object: n.object)
	}

	@objc private func showPerformance() {
		statsPopover?.performClose(nil)
		openPerformance?()
	}

	private(set) var patchCanStep = false	// a playlist to step through: the name is a button

	/// whether the patch open is the playlist's playing one (the readout's click)
	private(set) var patchListed = false

	func setPatch(place: String, name: String, count: Int, listed: Bool) {
		let canStep = count > 0
		guard place != patch.place || name != patch.name || count != patch.count || listed != patchListed else { return }
		patchListed = listed
		patch = (place, name, count)
		patchCanStep = canStep
		let digits = String(max(count, 1)).count
		if placeDigits.digits != digits { placeDigits.digits = digits }
		var tip = place.isEmpty ? name : "\(name): patch \(place.replacingOccurrences(of: " / ", with: " of ")) in the playlist"
		if canStep { tip += ". Click the left number for the previous patch (Playlist > Previous Patch, ⌘↑), the right for the next (Playlist > Next Patch, ⌘↓); or, with the pointer here, press ← or →." }
		for w in views where w.view?.part == .patch { w.view?.toolTip = tip }
		redraw(.patch)
		if !readoutFresh {	// it shows the patch's name
			readoutTip = idleTip
			for w in views where w.view?.part == .readout { w.view?.toolTip = idleTip }
			redraw(.readout)
		}
	}

	func setSyphon(_ state: Int) {
		guard state != syphon else { return }
		syphon = state
		for w in views where w.view?.part == .syphon { w.view?.toolTip = StripText.syphonTip(state) }
		redraw(.syphon)
	}

	func setAuto(_ detail: String, percent: Int) {
		if detail != autoTag.detail { autoTag.detail = detail }
		if percent != autoTag.percent { autoTag.percent = percent }
	}

	/// the readout's tooltip: what it is, and the control's whole name
	private(set) var readoutTip = StripFeed.idleTip(name: "", place: "")
	/// the readout's tooltip while it shows the patch's name (the patch by
	/// name, the user's request, 2026-12-17)
	static func idleTip(name: String, place: String) -> String {
		let what = name.isEmpty ? "The patch playing." : place.isEmpty ? "Playing: \(name)."
			: "Playing: \(name), patch \(place.replacingOccurrences(of: " / ", with: " of ")) in the playlist. Click to show it in the Playlist."
		return what + " A control you change, in a panel or menu, by MIDI or OSC, or by swiping over the picture, shows here with its value for 5 seconds; modulation doesn't show."
	}

	/// a click on the readout does something: shows its control, or the
	/// patch playing in the Playlist
	var readoutCanReveal: Bool {
		readoutFresh ? readoutControl != nil : patchListed
	}

	/// a click on the readout (the user's request, 2026-12-17): the control
	/// it names in its panel, lit; or, naming the patch, the patch in the
	/// Playlist
	func revealReadout() {
		if readoutFresh {
			if let readoutControl { ControlReveal.shared.reveal(readoutControl) }
		} else {
			AppModel.shared.revealPlayingPatch()
		}
	}
	/// a right-click on it: the control it names back to its saved value
	func resetReadout() {
		if readoutFresh, let readoutControl { AppModel.shared.resetReadoutControl(readoutControl) }
	}
	private var idleTip: String { Self.idleTip(name: patch.name, place: patchListed ? patch.place : "") }

	/// `full`: the control's whole name, for the tooltip, where the readout
	/// shortens it (Ring Growth Amp for Ring Growth Amplitude)
	func setReadout(_ s: String, full: String? = nil, key: String? = nil, control: ReadoutControl? = nil) {
		readoutKey = key
		readoutControl = control
		// the control's name, without its value (after two spaces), so the
		// tip changes only with the control, not at every step of a swipe
		// (StripTips makes the view again when it changes)
		let name = (full ?? s).components(separatedBy: "  ").first ?? s
		let tip = "Last control changed: \(name), with its value. In a panel or menu, by MIDI or OSC, or by swiping over the picture; modulation doesn't show."
			+ (control == nil ? "" : " Click to show it in its panel." + (control == .drawMode ? "" : " Right-click to put it back to its value in the patch as opened or last saved."))
		readoutTip = tip
		for w in views where w.view?.part == .readout && w.view?.toolTip != tip { w.view?.toolTip = tip }
		readoutFull = (full ?? s).replacingOccurrences(of: "  ", with: " ")
		if s != readout || (full ?? s) != readoutLong || !readoutFresh {
			readout = s
			readoutLong = full ?? s
			readoutFresh = true
			redraw(.readout)
		}
		dimWork?.cancel()
		// after 5 seconds, back to the patch's name, dimmed (the user's
		// choice, 2026-11-24; the change dimmed and stayed before)
		let work = DispatchWorkItem { [weak self] in
			MainActor.assumeIsolated {
				guard let self else { return }
				self.readoutFresh = false
				self.readoutTip = self.idleTip
				for w in self.views where w.view?.part == .readout { w.view?.toolTip = self.idleTip }
				self.redraw(.readout)
			}
		}
		dimWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
	}
}

/// The window's background color, filled (the statistics' pop-up)
private final class SolidView: NSView {
	override func draw(_ dirtyRect: NSRect) {
		NSColor.windowBackgroundColor.setFill()
		dirtyRect.fill()
	}
}

/// What Automatic quality has lowered ("curves 1.0 px, 75%"; empty: nothing)
/// and the quality drawn, in percent. Published on their own, changing only
/// when Automatic quality steps (seldom), so the strip lays out only then.
final class TempoShownFeed: ObservableObject {
	@Published var shown = false
}

/// The locked tempo beside Mod's dot, room for it only while it shows
private struct StripTempo: View {
	@ObservedObject var shown: TempoShownFeed

	var body: some View {
		StripText(part: .tempo)
			.frame(width: shown.shown ? StripText.width(.tempo) + 8 : 0, height: 18)
			.stripTip(.tempo)
			.padding(.leading, shown.shown ? 2 - StatsStripContent.spacing : -StatsStripContent.spacing)	// close to its dot
	}
}

/// The frame rate, there only while refreshes are missed (StripFeed.fpsShown)
private struct StripFrameRate: View {
	@ObservedObject var shown: TempoShownFeed

	var body: some View {
		if shown.shown {
			StripText(part: .fps)
				.frame(width: StripText.width(.fps) + 8, height: 18)
				.stripTip(.fps)
		}
	}
}

/// The digits of the playlist's length: published on its own, so the bar
/// lays out only when they change
final class PlaceDigitsFeed: ObservableObject {
	@Published var digits = 1
}

/// The playlist place, as wide as the playlist's length needs (the user's
/// choice, 2026-12-28; room for 000 / 000 before)
private struct StripPlace: View {
	@ObservedObject var digits: PlaceDigitsFeed

	var body: some View {
		StripText(part: .patch)
			.frame(width: StripText.placeWidth(digits.digits) + 8, height: 18)
			.stripTip(.patch)
	}
}

/// The tips of the bar's live text (the frame rate, the readout, the
/// playlist place, the count), shown through SwiftUI: an AppKit tooltip on
/// a view inside the bar never shows (found 2026-12-17, when the readout's
/// tip was asked for). StripText.View hands its tip here; `stripTip`
/// shows it. Only the tip's view redraws when it changes.
@MainActor final class StripTips: ObservableObject {
	static let shared = StripTips()
	static let parts: Set<StripText.Part> = [.fps, .readout, .patch, .tempo]
	@Published private(set) var tips: [StripText.Part: String] = [:]

	func set(_ part: StripText.Part, _ tip: String?) {
		// later: it's set while SwiftUI makes or updates the view
		DispatchQueue.main.async {
			if self.tips[part] != tip { self.tips[part] = tip }
		}
	}
}

private struct StripTip: ViewModifier {
	let part: StripText.Part
	@ObservedObject private var tips = StripTips.shared

	func body(content: Content) -> some View {
		// made again when the tip changes: SwiftUI's tip keeps its first
		// text (the readout's and the place's change with the patch). A
		// layer behind shows none. The AppKit view is made again too; it
		// draws from StripFeed, so nothing is lost.
		let tip = tips.tips[part] ?? ""
		content.hoverTip(tip).id(tip)
	}
}

extension View {
	/// a StripText's tip (StripTips)
	func stripTip(_ part: StripText.Part) -> some View { modifier(StripTip(part: part)) }
}

/// Image > Blackout in the Perform Bar: an eye, struck through and red
/// while the picture is out. As a chip on the Properties row (the user's
/// request, 2026-12-17), sized as its chips; else on the bar's main row.
struct BlackoutButton: View {
	@EnvironmentObject private var model: AppModel
	@AppStorage(Preferences.blackoutFadeKey) private var fade = 1.0	// its tip
	var chip = false

	var body: some View {
		let _ = model.changes.main.n
		let on = model.engine.blackout
		let time = Preferences.blackoutFadeText(fade).lowercased()
		Group {
			if chip {
				Button { model.setBlackout(!on) } label: {
					Image(systemName: on ? "eye.slash.fill" : "eye")
						.font(.system(size: 12, weight: .medium))	// as the row's icons
				}
				.buttonStyle(BlackoutChipStyle(on: on))
			} else {
				Button { model.setBlackout(!on) } label: {
					Image(systemName: on ? "eye.slash.fill" : "eye")
						.font(.system(size: 14, weight: .medium))	// as the bar's other icons (2026-12-16)
						.foregroundStyle(on ? Color.white : Color.primary)
						.frame(width: 22)
						.background(RoundedRectangle(cornerRadius: 3).fill(on ? Color.red : Color.clear).padding(-2))
				}
				.buttonStyle(StripToggleStyle())
			}
		}
		.fixedSize()
		.overlay(SecondaryClickReset { BarMenus.blackout() })	// how long it fades
		.accessibilityLabel("Blackout")
		.hoverTip((on ? "Blackout: the picture is faded out. Click to bring it back (Image > Blackout, ⌘B)."
			: "Blackout: click for the picture to go black, \(time) (Image > Blackout, ⌘B).")
			+ " Black on screen and in Syphon, not in exports; Whorld keeps running underneath, so the picture returns where it would have been. Right-click to choose how long the fade takes.")
	}
}

/// Blackout as a Properties-row chip: 22 high, as the row's; red while out
private struct BlackoutChipStyle: ButtonStyle {
	let on: Bool

	func makeBody(configuration: Configuration) -> some View {
		let pressed = configuration.isPressed
		configuration.label
			.foregroundStyle(on ? Color.white : Color.primary)
			.frame(width: 28, height: 22)
			.background {
				let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
				shape.fill(on ? AnyShapeStyle(Color.red.opacity(pressed ? 0.8 : 1)) : AnyShapeStyle(Color.primary.opacity(pressed ? 0.2 : 0.09)))
			}
			.contentShape(Rectangle())
	}
}

/// A set square, the drafting triangle with a small one cut out: Geometry
/// mode's icon (the user's choice, 2026-12-28; an icosahedron before, its
/// lines crowded at this size)
struct SetSquareIcon: Shape {
	func path(in r: CGRect) -> Path {
		let k = min(r.width, r.height) / 16
		func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.midX + x * k, y: r.midY + y * k) }
		var p = Path()
		p.addLines([pt(-7, 6.5), pt(7, 6.5), pt(-7, -7.5)]); p.closeSubpath()
		p.addLines([pt(-3.8, 3.3), pt(0.2, 3.3), pt(-3.8, -0.7)]); p.closeSubpath()
		return p
	}
}

/// File > Movie > Record Movie in the Perform Bar: a record circle, red
/// while recording and lit while a recording waits for its start (the
/// countdown, the beat or bar). A click records at once with the last
/// options; a right-click opens Record Movie's dialog (the user's request,
/// 2026-12-16); while recording or waiting, a click stops it or calls it
/// off. The movie bar over the picture shows the time.
private struct RecordButton: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		let _ = model.changes.media.n	// movieStateChanged and the record commands call changed()
		let ms = model.movieState
		let recording = ms.io == .writing
		let waiting = model.recordWait != nil
		let idle = !recording && !waiting
		Button { if idle { model.recordNow() } else { model.toggleRecordMovie() } } label: {
			// a plain dot (the user's choice, 2026-12-16), a little smaller
			// than the outlined icons, as a filled shape looks larger
			Image(systemName: "circle.fill")
				.font(.system(size: 11, weight: .medium))
				.frame(width: 16, height: 16)
				.foregroundStyle(recording ? AnyShapeStyle(Color.red) : waiting ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
				.padding(.horizontal, 3)
		}
		.buttonStyle(StripToggleStyle())
		.fixedSize()
		// a right-click (or a two-finger tap): the dialog, with the name and
		// options; nothing while recording or waiting (they can't change then)
		.overlay(SecondaryClickReset { if idle && ms.io == .closed { model.toggleRecordMovie(dialog: true) } })
		.disabled(ms.io == .reading)	// a movie is playing
		.accessibilityLabel(recording ? "Stop Recording" : waiting ? "Cancel Recording" : "Record Movie")
		.hoverTip(recording ? "Recording a movie. Click to stop (File > Movie > Stop Recording, ⌘R)."
			: waiting ? "A recording is waiting to start. Click to call it off (File > Movie > Cancel Recording, ⌘R)."
			: "Record a movie, Whorld's own recording (.whm), into Movies: a click \(RecordOptions.load(viewSize: model.engine.viewSize).summary), with the last options and no dialog. Right-click for the name and options (File > Movie > Record Movie, ⌘R).")
		.midiLearnable("RecordMovie")	// MIDI Learn mode
	}
}

/// The Tempo as the Perform Bar shows it (WHBeatClock): its BPM, whether
/// the music or Link sets it now, and the beat's source; checked four times
/// a second, and at once on a change by hand
@MainActor final class TapTempoFeed: ObservableObject {
	static let shared = TapTempoFeed()
	@Published private(set) var tempo = WHBeatClock.shared.tempo
	@Published private(set) var following = false	// the music or Link sets it now
	@Published private(set) var source = WHBeatClock.shared.source
	@Published private(set) var state = BeatState.manual
	/// for the tips: Link's state, or what's wrong with the input Beat Sync needs
	@Published private(set) var sourceNote = ""

	/// how the beat's source is doing (the Perform Bar's icon): Link or the
	/// music sets the beat; there's no beat from it yet, so Whorld keeps the
	/// Tempo; Link's transport is stopped (Start/Stop sync), and the beat with it
	enum BeatState { case following, waiting, stopped, manual }
	@Published private(set) var flash = false	// lit a moment on a tap
	@Published private(set) var liveMs = 0.0	// Live Offset, ms at the Tempo (the Tempo row)

	private init() {
		let t = Timer(timeInterval: 0.25, repeats: true) { _ in
			MainActor.assumeIsolated { TapTempoFeed.shared.poll() }
		}
		RunLoop.main.add(t, forMode: .common)
		WHBeatClock.shared.changeHandler = { TapTempoFeed.shared.poll() }
	}

	func poll() {
		let c = WHBeatClock.shared
		let t = (c.tempo * 10).rounded() / 10
		if t != tempo { tempo = t }
		if c.following != following { following = c.following }
		let ms = Self.liveMs((ShownBeat.now()?.tempo).flatMap { $0 > 0 ? $0 : nil } ?? c.tempo).rounded()
		if ms != liveMs { liveMs = ms }
		if c.source != source {
			source = c.source
			AppModel.shared.changes.main.bump()	// the Audio menu's check marks
		}
		let s: BeatState = switch c.source {
		case .manual: .manual
		// (reconnecting, the beat runs on Link's timeline, held)
		case .link: !WHLink.shared.drivesBeat || WHLink.shared.peers == 0 ? .waiting : ShownBeat.now()?.position != nil ? .following : .stopped
		default: c.following ? .following : .waiting
		}
		if s != state { state = s }
		let input = WHAudioInput.shared
		let note = c.source == .link ? AudioSettings.linkStatus : c.source == .sync && input.state != .running ? (input.state == .off ? "none chosen" : input.statusText) : ""
		if note != sourceNote { sourceNote = note }
	}

	/// the Tempo set by hand: Manual, or held until the source has a beat
	private func show() {
		let c = WHBeatClock.shared
		StripFeed.shared.setReadout(String(format: "Tempo  %.1f", c.tempo)
			+ (c.source == .sync ? "  (until the music's beat is heard)" : c.source == .link ? "  (until Link has a beat)" : "  Manual"))
	}

	private func flashTap() {
		flash = true
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.flash = false }
	}

	/// The Tempo, BPM, by hand (typed, the step keys, MIDI, OSC). The beat's
	/// source stays as it is (the user's request, 2026-12-18): with no beat
	/// from it, the Tempo holds until there is one; while the music or Link
	/// sets it, nothing changes, and the readout says so.
	func set(_ bpm: Double) {
		guard ownsBeat else {
			StripFeed.shared.setReadout(WHLink.shared.drivesBeat
				? "Following Link: change the Tempo in the Link app"
				: "Beat Sync: choose Manual to set the Tempo")
			return
		}
		WHBeatClock.shared.tempo = min(max(bpm, WHBeatClock.minTempo), WHBeatClock.maxTempo)
		poll()
		show()
	}

	// The beat's source (the user's design, 2026-12-23): Ableton Link, Beat
	// Sync or Manual, one at a time. It doesn't touch Tempo or Audio
	// Modulation, nor do they it, but for Follow the Beat When Turned On.

	static func name(_ s: WHBeatSource) -> String {
		switch s {
		case .link: "Link"
		case .sync: "Sync"
		default: "Manual"
		}
	}

	/// The source chosen. Link joins its network the first time, and stays
	/// connected in Manual and Beat Sync, so it's back at once (Settings >
	/// Connections disconnects it)
	func setSource(_ s: WHBeatSource) {
		if s == .link, !WHLink.shared.enabled { connectLink(true) }
		WHBeatClock.shared.source = s
		poll()
		StripFeed.shared.setReadout("Beat: " + Self.name(s))
	}

	/// The key (' at first), the Perform Bar's icon, Audio > Follow or Manual:
	/// Manual, or back to the source last used
	func toggleSource() {
		let c = WHBeatClock.shared
		setSource(c.source == .manual ? c.lastSource : .manual)
	}

	/// Audio > Follow the Beat When Turned On: from Manual, back to the source
	/// last used, if it has a beat now (the tracker listens in Manual too, and
	/// Link stays connected); false, and nothing changed, if not. With `reset`,
	/// the source's next beat is 1.1, or its last if less than 100 ms ago: set
	/// in Whorld's own count before the source, since the source's count goes
	/// on from it once it's followed (a mark on the source would be moved).
	func followLast(reset: Bool) -> Bool {
		let c = WHBeatClock.shared
		guard c.source == .manual else { return false }
		if c.lastSource == .link {
			let link = WHLink.shared
			guard link.hasBeat else { return false }
			if reset { c.takeCount(link.markOne(), tempo: link.tempo) }
		} else {
			let r = WHAudioInput.shared.reading()
			guard r.beatLocked.boolValue, r.beatInBar >= 0, r.tempo > 0 else { return false }
			if reset {
				let since = r.beatPos - r.beatPos.rounded(.down)	// beats since its last
				c.takeCount(since * 60 / Double(r.tempo) < 0.1 ? since : since - 1, tempo: Double(r.tempo))
			}
		}
		setSource(c.lastSource)
		return true
	}

	/// With Shift: Link and Beat Sync swapped. In Manual, only which of them
	/// comes next, so nothing is followed by surprise
	func swapSource() {
		let c = WHBeatClock.shared
		if c.source == .manual {
			c.lastSource = c.lastSource == .link ? .sync : .link
			StripFeed.shared.setReadout("Next: " + Self.name(c.lastSource))
		} else {
			setSource(c.source == .link ? .sync : .link)
		}
	}

	/// Settings > Connections > Ableton Link: connected, it's followed; off,
	/// if it was followed, Manual: Whorld keeps the beat, at its tempo
	func switchLink(_ on: Bool) {
		if on {
			setSource(.link)
		} else {
			let c = WHBeatClock.shared
			if c.source == .link { setSource(.manual) }
			c.lastSource = .sync
			connectLink(false)
		}
	}

	private func connectLink(_ on: Bool) {
		UserDefaults.standard.set(on, forKey: AudioSettings.linkKey)
		WHLink.shared.enabled = on
	}

	// Twice or half the Tempo (the user's request, 2026-12-23): for a beat
	// heard at half or double the music's, or Whorld's own. Link's is the
	// session's.
	func canScale(_ octave: Int) -> Bool {
		let c = WHBeatClock.shared
		if ownsBeat {
			let t = c.tempo * (octave > 0 ? 2 : 0.5)
			return t >= WHBeatClock.minTempo && t <= WHBeatClock.maxTempo
		}
		return !WHLink.shared.drivesBeat && WHAudioInput.canScaleTempo(c.tempo, octave: octave)
	}

	func scale(_ octave: Int) {
		guard canScale(octave) else { return }
		let t = WHBeatClock.shared.tempo * (octave > 0 ? 2 : 0.5)
		if ownsBeat {
			WHBeatClock.shared.scaleTempo(octave)
		} else {
			WHAudioInput.shared.scaleTempo(octave)
		}
		poll()
		StripFeed.shared.setReadout(String(format: "Tempo  %.1f  (%@)", t, octave > 0 ? "×2" : "÷2"))
	}

	/// scale, from a key or the menu bar, where nothing's dimmed to say it
	/// can't be: the readout does
	func scaleOrSay(_ octave: Int) {
		if canScale(octave) { return scale(octave) }
		StripFeed.shared.setReadout(WHLink.shared.drivesBeat ? "Link sets the Tempo"
			: String(format: "Tempo  %.1f  (%@)", WHBeatClock.shared.tempo, octave > 0 ? "×2 is too fast" : "÷2 is too slow"))
	}

	// Tempo Up and Down, and Pitch Bend (Key Map actions; the user's design,
	// 2026-12-17): their amounts are settings, chosen in the Modulation
	// window's Tempo row
	static let stepKey = "Beat_fTempoStep", bendKey = "Beat_fPitchBend"
	static let steps: [Double] = [0.1, 0.5, 1, 2, 5]
	static let bends: [Double] = [2, 4, 8]
	/// BPM a press of Tempo Up or Down moves the Tempo
	static var step: Double {
		let v = UserDefaults.standard.double(forKey: stepKey)
		return v > 0 ? v : 1
	}
	/// percent faster or slower while a Pitch Bend key is held
	static var bendPercent: Double {
		let v = UserDefaults.standard.double(forKey: bendKey)
		return v > 0 ? v : 4
	}

	/// Tempo Up (1) or Down (-1) by the step, as typing it is. While the music or Link sets the beat (the beat keys,
	/// the user's design, 2026-12-18): Live Offset, 10 ms earlier (Up) or
	/// later (Down) instead.
	func step(_ dir: Int) {
		if !ownsBeat {
			let bpm = Self.beatTempo
			let v = WHBeatClock.shared.moveLive(by: -Double(dir) * Self.liveStepMs / 1000 * bpm / 60)
			poll()
			showLive(v, bpm)
			return
		}
		set(((WHBeatClock.shared.tempo + Double(dir) * Self.step) * 100).rounded() / 100)
	}

	// MARK: The beat keys (the user's design, 2026-12-18)

	/// Whorld's own clock keeps the beat (Manual, or no beat from the
	/// source): the beat keys bend and step the Tempo, and tap it.
	/// Otherwise the music or Ableton Link sets it, and they move Live
	/// Offset instead: bent, stepped, Tap to Align.
	var ownsBeat: Bool { !WHLink.shared.drivesBeat && WHBeatClock.shared.drivesBeat }

	/// ms a press of the step keys moves Live Offset
	static let liveStepMs = 10.0

	/// the beat's tempo now (Link's, the tracker's or the clock's)
	nonisolated static var beatTempo: Double {
		if let t = ShownBeat.now()?.tempo, t > 0 { return t }
		return WHBeatClock.shared.tempo
	}

	/// Live Offset in ms at a tempo
	nonisolated static func liveMs(_ bpm: Double, _ beats: Double = WHBeatClock.shared.liveOffset) -> Double {
		bpm > 0 ? beats * 60000 / bpm : 0
	}

	/// "−40 ms" (later positive), as the readout and the Beat line say it
	nonisolated static func liveText(_ ms: Double) -> String {
		let r = ms.rounded()
		return r == 0 ? "0 ms" : String(format: "%@%.0f ms", r < 0 ? "−" : "+", abs(r))
	}

	private func showLive(_ beats: Double, _ bpm: Double, _ note: String = "") {
		let atEnd = abs(beats) >= 0.4999 ? "  (as far as it goes, half a beat)" : ""
		StripFeed.shared.setReadout("Offset  " + Self.liveText(Self.liveMs(bpm, beats)) + note + atEnd)
	}

	/// A tap (the / key, the Perform Bar's Tempo, the Tap button, Audio > Tap
	/// Tempo, MIDI, OSC): Tap Tempo while Whorld keeps the beat; else Tap to
	/// Align: tapped where the beat should be (two taps or more average),
	/// Live Offset moves the beat there
	///
	/// A tap never changes the source (the user's requests, 2026-12-18):
	/// with no beat from it (the music not yet started, or the beat not yet
	/// found), the Tempo is tapped for now, and once there is one it sets
	/// the Tempo and taps move Live Offset.
	func tap() {
		guard !ownsBeat else {
			WHBeatClock.shared.tap()
			poll()
			show()
			flashTap()
			return
		}
		guard let shown = ShownBeat.now(), let pos = shown.position else {
			StripFeed.shared.setReadout(WHLink.shared.drivesBeat ? "Link is stopped" : "Tap to Align  waiting for the beat")
			return
		}
		let clock = WHBeatClock.shared
		let n = clock.alignTap(pos + clock.liveOffset)	// the beat as heard, Beat Offset only
		poll()
		showLive(clock.liveOffset, shown.tempo, n > 1 ? "  (Tap to Align, \(n) taps)" : "  (Tap to Align)")
		flashTap()
	}

	/// both bend keys at once: Live Offset back to 0
	func zeroLive() {
		endBend()
		WHBeatClock.shared.liveOffset = 0
		poll()
		StripFeed.shared.setReadout("Offset  0 ms")
	}

	/// the Pitch Bend key held: -1, 1, or 0
	private(set) var bending = 0
	private var bendingLive = false
	private var bendTimer: Timer?	// the readout's value while Live Offset bends

	/// A Pitch Bend key pressed: the beat runs faster (1) or slower (-1)
	/// until it's let go, the Tempo unchanged. Only while Whorld's own
	/// clock drives the beat: following the music, the beat tracker sets
	/// where the beat is (Beat Back and Forward and Half Beat correct it),
	/// and with Link a bend would move the other apps too.
	///
	/// While the music or Link sets the beat (2026-12-18), Live Offset
	/// moves instead, as far and as fast as a bend would move Whorld's own
	/// beat (Pitch Bend's percent of a beat, each beat): Up earlier, Down
	/// later; where it's let go it stays.
	func startBend(_ dir: Int) {
		let c = WHBeatClock.shared
		guard ownsBeat else {
			let bpm = Self.beatTempo
			bending = dir
			bendingLive = true
			c.bendLive(-Double(dir) * Self.bendPercent / 100 * bpm / 60)
			showLive(c.liveOffset, bpm)
			// the value as it moves, while the key is held (the user's request, 2026-12-19)
			bendTimer?.invalidate()
			let t = Timer(timeInterval: 1.0 / 20, repeats: true) { _ in
				MainActor.assumeIsolated {
					let f = TapTempoFeed.shared
					guard f.bendingLive else { return }
					f.showLive(WHBeatClock.shared.liveOffset, Self.beatTempo)
				}
			}
			RunLoop.main.add(t, forMode: .common)
			bendTimer = t
			return
		}
		bending = dir
		c.bend = 1 + Double(dir) * Self.bendPercent / 100
		StripFeed.shared.setReadout(String(format: "Pitch Bend  %@%g%%", dir > 0 ? "+" : "−", Self.bendPercent))
	}

	/// the Pitch Bend key let go (or the app left while it was held)
	func endBend() {
		guard bending != 0 else { return }
		bending = 0
		if bendingLive {
			bendingLive = false
			bendTimer?.invalidate()
			bendTimer = nil
			WHBeatClock.shared.bendLive(0)
			poll()
			showLive(WHBeatClock.shared.liveOffset, Self.beatTempo)
			return
		}
		WHBeatClock.shared.bend = 1
		show()
	}
}

/// A menu item that runs a closure
final class BarMenuItem: NSMenuItem {
	private let run: () -> Void
	init(_ title: String, on: Bool = false, _ run: @escaping () -> Void) {
		self.run = run
		super.init(title: title, action: #selector(fire), keyEquivalent: "")
		target = self
		state = on ? .on : .off
	}
	required init(coder: NSCoder) { fatalError() }
	@objc private func fire() { run() }
}

/// The Perform Bar's right-click menus (the user's request, 2026-12-28):
/// a button's options, where a click is the button's switch or action
@MainActor
enum BarMenus {
	private static func show(_ title: String, _ items: [NSMenuItem]) {
		let menu = make(title, items)
		menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
	}

	private static func make(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
		let menu = NSMenu()
		menu.autoenablesItems = false
		let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
		head.isEnabled = false
		menu.addItem(head)
		items.forEach(menu.addItem)
		return menu
	}

	/// the size Syphon sends, as View > Syphon's
	static func syphonItems(_ m: AppModel) -> [NSMenuItem] {
		let now = m.syphonSize
		var items: [NSMenuItem] = [BarMenuItem("Match the Output", on: now == nil) { m.setSyphonSize(nil) }]
		var custom = now != nil
		for p in AppModel.syphonPresets {
			let on = now.map { $0 == p } ?? false
			if on { custom = false }
			items.append(BarMenuItem("\(p.width) × \(p.height)", on: on) { m.setSyphonSize(p) })
		}
		let title = custom ? now.map { "Custom Size (\($0.width) × \($0.height))…" } : nil
		items.append(BarMenuItem(title ?? "Custom Size…", on: custom) { m.askSyphonSize() })
		return items
	}
	static func syphon(_ m: AppModel) { show("Syphon's Size", syphonItems(m)) }

	/// the displays, for the picture's own window; the one it's on ticked
	static func detachItems(_ m: AppModel) -> [NSMenuItem] {
		let screens = AppModel.displaysInOrder, names = AppModel.displayNames(screens), detached = m.isDetached
		var items: [NSMenuItem] = zip(screens, names).map { s, n in
			BarMenuItem(n, on: detached && s == m.outputScreen) { m.detach(to: s) }
		}
		items += [.separator(), BarMenuItem("Attached, in the Whorld Window", on: !detached) { if m.isDetached { m.toggleDetach() } }]
		if m.isFullScreen { items.forEach { $0.isEnabled = false } }	// it stays as it is, as in the View menu
		return items
	}
	static func detach(_ m: AppModel) { show("Detach the Picture to", detachItems(m)) }

	/// the displays to fill; the one full screen covers ticked
	static func fullScreenItems(_ m: AppModel) -> [NSMenuItem] {
		let screens = AppModel.displaysInOrder, names = AppModel.displayNames(screens), full = m.isFullScreen
		var items: [NSMenuItem] = zip(screens, names).map { s, n in
			BarMenuItem(n, on: full && s == FullScreenController.coveredScreen) { m.fullScreen(on: s) }
		}
		if full { items += [.separator(), BarMenuItem("Exit Full Screen") { m.exitFullScreen() }] }
		return items
	}
	static func fullScreen(_ m: AppModel) { show("Full Screen on", fullScreenItems(m)) }

	/// what Geometry mode takes from a patch, by group (a dash: part of it),
	/// as Settings > Picture > Geometry mode, which has each control
	static func geometryItems(_ m: AppModel, settings: @escaping () -> Void) -> [NSMenuItem] {
		func item(_ title: String, _ tags: [String]) -> NSMenuItem {
			let n = tags.filter(GeometryChoice.isOn).count
			let i = BarMenuItem(title) { GeometryChoice.set(tags, n < tags.count, m) }
			i.state = n == 0 ? .off : n == tags.count ? .on : .mixed
			return i
		}
		var items = GeometryChoice.groups.map { g in item(g.title, g.items.map(\.tag)) }
		items += [.separator(), item("Global Values", ["Globals"]), item("Oscillators with Their Controls", ["Oscillators"]), .separator()]
		let restore = BarMenuItem("Restore Defaults") { GeometryChoice.restore(m) }
		restore.isEnabled = !GeometryChoice.changed.isEmpty
		return items + [restore, BarMenuItem("Choose in Settings…", settings)]
	}
	static func geometry(_ m: AppModel, settings: @escaping () -> Void) {
		show("Geometry Mode Changes", geometryItems(m, settings: settings))
	}

	static func blackoutItems() -> [NSMenuItem] {
		let now = Preferences.blackoutFade
		return Preferences.blackoutFades.map { v in
			BarMenuItem(Preferences.blackoutFadeText(v), on: v == now) { Preferences.setBlackoutFade(v) }
		}
	}
	static func blackout() { show("Blackout Fades", blackoutItems()) }
}

/// The Tempo in the Perform Bar (the user's requests, 2026-12-17): its
/// BPM, in the accent colour with Link or Beat Sync, plain in Manual (the
/// user's choice, 2026-12-18); a click a tap (on the press, so taps land
/// when they're made), a right-click (or Control-click) a menu: type the
/// Tempo, its source, twice or half, Step and Bend. Before it, the beat's
/// source (the user's design, 2026-12-23): an ear for Beat Sync, a chain
/// for Link, a hand for Manual; in the accent colour while it's followed,
/// faint while there's no beat from it, with a pause mark while Link is
/// stopped. A click is Manual or back, a right-click chooses.
private struct TapTempoButton: View {
	@ObservedObject private var feed = TapTempoFeed.shared
	@State private var hover = false
	@State private var typing = false

	var body: some View {
		HStack(spacing: 0) {	// the number's own padding is the gap
			sourceIcon
			number
		}
		.fixedSize()
	}

	private var sourceIcon: some View {
		Button { feed.toggleSource() } label: {
			Image(systemName: feed.source == .link ? "link" : feed.source == .sync ? "ear" : "hand.tap")
				.font(.system(size: 11, weight: .medium))
				.foregroundStyle(feed.state == .following ? AnyShapeStyle(.tint) : feed.state == .manual ? AnyShapeStyle(.primary)
					: AnyShapeStyle(.tertiary))
				.frame(width: 15, height: 14)	// one width: the bar stays put as it changes
				.overlay(alignment: .bottomTrailing) {
					if feed.state == .stopped {
						Image(systemName: "pause.fill").font(.system(size: 6, weight: .bold)).foregroundStyle(.primary)
							.offset(x: 2, y: 1)
					}
				}
		}
		.buttonStyle(StripToggleStyle())
		.overlay(SecondaryClickReset { Self.showSourceMenu() })
		.accessibilityLabel("Beat source")
		.accessibilityValue(TapTempoFeed.name(feed.source) + (feed.state == .waiting ? ", waiting" : feed.state == .stopped ? ", stopped" : ""))
		.midiLearnable("BeatSource")	// MIDI Learn mode
		.hoverTip(sourceTip + " Click for " + (feed.source == .manual ? "\(TapTempoFeed.name(WHBeatClock.shared.lastSource)), the last used" : "Manual")
			+ " (Audio > Follow or Manual, ⌘'); right-click to choose Link, Sync or Manual.")
	}

	/// where the beat comes from and how it's doing
	private var sourceTip: String {
		switch (feed.source, feed.state) {
		case (.link, .following): "Beat source: Ableton Link sets the Tempo and the beat (\(feed.sourceNote))."
		case (.link, .stopped): "Beat source: Ableton Link, stopped in the other app, and the beat with it (Start/Stop sync). Manual keeps the beat going."
		case (.link, _): "Beat source: Ableton Link, waiting for another Link app (\(feed.sourceNote)). Until then Whorld keeps the beat at this Tempo."
		case (.sync, .following): "Beat source: Beat Sync. The beat Whorld hears sets the Tempo."
		case (.sync, _) where !feed.sourceNote.isEmpty:
			"Beat source: Beat Sync, but there's no audio input (\(feed.sourceNote)). Choose one in the Modulation window. Until then Whorld keeps the beat at this Tempo."
		case (.sync, _): "Beat source: Beat Sync, listening: no beat heard yet. Until then Whorld keeps the beat at this Tempo, as it is or as you tap or type it."
		default: "Beat source: Manual. Whorld keeps the beat at this Tempo, tapped or typed."
		}
	}

	private var number: some View {
		Text(String(format: "%.1f", feed.tempo))
			.font(.system(size: 11).monospacedDigit())
			.frame(width: 34, alignment: .trailing)
			.foregroundStyle(feed.source != .manual ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
			.padding(.horizontal, 4)
			.padding(.vertical, 2)
			.background(RoundedRectangle(cornerRadius: 4).fill(feed.flash ? AnyShapeStyle(.tint.opacity(0.6))
				: AnyShapeStyle(Color.primary.opacity(hover ? 0.09 : 0))))
			.contentShape(Rectangle())
			.onHover { hover = $0 }
			.overlay(TapCatcher(tap: { feed.tap() }, menu: { Self.showMenu(type: { typing = true }) }))
			.popover(isPresented: $typing, arrowEdge: .top) {
				TapTempoEntry(tempo: feed.tempo) { feed.set($0); typing = false }
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("Tempo")
			.accessibilityValue(String(format: "%.1f BPM", feed.tempo) + (feed.source != .manual ? "" : ", Manual"))
			.accessibilityAddTraits(.isButton)
			.accessibilityAction { feed.tap() }
			.midiLearnable("TapTempo")	// MIDI Learn mode
			.hoverTip("The Tempo, BPM, which everything timed in beats follows. In the accent colour with Link or Beat Sync, plain in Manual; the icon before it says which. Click it in time to tap it (Audio > Tap Tempo, ⇧⌘\\): the Tempo while Whorld keeps the beat, else Tap to Align. Right-click to type it, to choose where the beat comes from, to double or halve it, or to choose the Step of Tempo Up and Down and the Bend of Pitch Bend.")
	}

	/// the beat's three sources, the one chosen ticked
	@MainActor private static func addSources(_ menu: NSMenu) {
		let feed = TapTempoFeed.shared
		for (s, title) in [(WHBeatSource.link, "Ableton Link"), (.sync, "Beat Sync"), (.manual, "Manual")] {
			menu.addItem(BarMenuItem(title, on: feed.source == s) { feed.setSource(s) })
		}
	}

	@MainActor private static func showSourceMenu() {
		let menu = NSMenu()
		addSources(menu)
		menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
	}

	@MainActor private static func showMenu(type: @escaping () -> Void) {
		let feed = TapTempoFeed.shared
		let menu = NSMenu()
		menu.addItem(BarMenuItem("Type Tempo…", type))
		menu.addItem(.separator())
		addSources(menu)
		// twice or half (the user's request, 2026-12-23), dimmed where it
		// can't be: Link's, or out of range
		menu.addItem(.separator())
		menu.autoenablesItems = false
		for (octave, sign) in [(1, "×2"), (-1, "÷2")] {
			let can = feed.canScale(octave)
			let t = WHBeatClock.shared.tempo * (octave > 0 ? 2 : 0.5)
			let item = BarMenuItem(sign + (can ? String(format: "  (%.1f BPM)", t) : "")) { feed.scale(octave) }
			item.isEnabled = can
			menu.addItem(item)
		}
		// Tempo Up and Down's step, as the Modulation window's Step row sets
		// it (the user's request, 2026-12-19)
		menu.addItem(.separator())
		let steps = NSMenu()
		let now = TapTempoFeed.step
		for v in TapTempoFeed.steps {
			steps.addItem(BarMenuItem("\(v.formatted()) BPM", on: v == now) {
				UserDefaults.standard.set(v, forKey: TapTempoFeed.stepKey)
			})
		}
		let stepItem = NSMenuItem(title: "Step", action: nil, keyEquivalent: "")
		stepItem.submenu = steps
		menu.addItem(stepItem)
		// Pitch Bend's amount, as the Step row's Bend (the user's request,
		// 2026-12-19)
		let bends = NSMenu()
		let bendNow = TapTempoFeed.bendPercent
		for v in TapTempoFeed.bends {
			bends.addItem(BarMenuItem("\(v.formatted())%", on: v == bendNow) {
				UserDefaults.standard.set(v, forKey: TapTempoFeed.bendKey)
			})
		}
		let bendItem = NSMenuItem(title: "Bend", action: nil, keyEquivalent: "")
		bendItem.submenu = bends
		menu.addItem(bendItem)
		menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
	}

	/// takes a press as a tap, and a right-click (or Control-click) for the menu
	private struct TapCatcher: NSViewRepresentable {
		let tap: () -> Void
		let menu: () -> Void

		final class Catcher: NSView {
			var tap: (() -> Void)?
			var menuAction: (() -> Void)?
			override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
			override func mouseDown(with event: NSEvent) {
				if event.modifierFlags.contains(.control) { menuAction?() } else { tap?() }
			}
			override func rightMouseDown(with event: NSEvent) { menuAction?() }
			override func menu(for event: NSEvent) -> NSMenu? { nil }
		}

		func makeNSView(context: Context) -> Catcher { Catcher() }
		func updateNSView(_ v: Catcher, context: Context) {
			v.tap = tap
			v.menuAction = menu
		}
	}
}

/// The box the Tempo is typed in: Return sets it (not while the music or Link sets it)
private struct TapTempoEntry: View {
	@State var tempo: Double
	let set: (Double) -> Void
	@FocusState private var focused: Bool

	var body: some View {
		HStack(spacing: 6) {
			Text("Tempo")
			TextField("", value: $tempo, format: .number.precision(.fractionLength(0...1)))
				.frame(width: 56)
				.multilineTextAlignment(.trailing)
				.focused($focused)
				.onSubmit { set(min(max(tempo, WHBeatClock.minTempo), WHBeatClock.maxTempo)) }
			Text("BPM").foregroundStyle(.secondary)
		}
		.padding(10)
		.onAppear { focused = true }
		.themed()
	}
}

/// View > Detach in the Perform Bar, lit while detached
private struct DetachButton: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		let _ = model.changes.menus.n
		let on = model.isDetached
		Button {
			// with Option, Detach to Other Display / Move to Next Display
			// (2026-11-22), as Option on the full-screen button
			if NSEvent.modifierFlags.contains(.option) {
				model.detachNextDisplay()
			} else {
				model.toggleDetach()
			}
		} label: {
			Image(systemName: "rectangle.on.rectangle")	// ⧉, as GLim's (the user's choice, 2026-12-16)
				.font(.system(size: 14, weight: .medium))	// as the bar's other icons (2026-12-16)
				.foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
				.padding(.horizontal, 3)
		}
		.buttonStyle(StripToggleStyle())
		.fixedSize()
		.overlay(SecondaryClickReset { BarMenus.detach(model) })
		.accessibilityLabel(on ? "Attach Picture" : "Detach Picture")	// not the symbol's name
		.hoverTip(on ? "The picture is detached, in its own window. Click to put it back in the Whorld window (View > Detach, ⌘D); Option-click to move it to the next display (⇧⌘D), or right-click to choose one."
			: "Detach the picture into a window of its own, to move to a projector or second display (View > Detach, ⌘D); Option-click to detach it onto another display (⇧⌘D), or right-click to choose one.")
	}
}

final class AutoTagFeed: ObservableObject {
	@Published var detail = ""
	@Published var percent = 100
}

/// Automatic quality's icon: an open arc and a needle, nothing finer, to
/// read at the bar's size (the user's choice, 2026-12-27). `needle`:
/// degrees from straight up, to the right positive.
private struct GaugeIcon: Shape {
	var needle: Double
	var animatableData: Double {
		get { needle }
		set { needle = newValue }
	}

	func path(in rect: CGRect) -> Path {
		let r = min(rect.width / 2, rect.height / 1.42) - 0.9	// inside the stroke
		let c = CGPoint(x: rect.midX, y: rect.minY + 0.9 + r)
		var p = Path()
		p.addArc(center: c, radius: r, startAngle: .degrees(155), endAngle: .degrees(385), clockwise: false)
		let a = CGFloat(needle * .pi / 180)
		p.move(to: c)
		p.addLine(to: CGPoint(x: c.x + CoreGraphics.sin(a) * r * 0.62, y: c.y - CoreGraphics.cos(a) * r * 0.62))
		return p
	}
}

/// View > Automatic Quality in the Perform Bar (the user's request,
/// 2026-11-20; it was in one menu with Render quality): Auto, a click on or
/// off, bright while on, and orange, its needle dropped, while it has
/// lowered something
private struct AutoQualityToggle: View {
	@Environment(\.palette) private var palette
	@EnvironmentObject private var model: AppModel
	@ObservedObject var feed: AutoTagFeed

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let on = model.autoQuality
		let lowered = on && !feed.detail.isEmpty
		Button { model.autoQuality.toggle() } label: {
			// a gauge, lit while on as Detach is, and orange with its needle
			// dropped while it has lowered something (the user's request,
			// 2026-12-27; a Q before)
			GaugeIcon(needle: lowered ? -55 : 40)
				.stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
				.frame(width: 17, height: 14)
				.animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: lowered)
				.foregroundStyle(lowered ? AnyShapeStyle(palette.color("warning")) : on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
				.padding(.horizontal, 3)
		}
		.buttonStyle(StripToggleStyle())
		.fixedSize()
		// a right-click (or a two-finger tap): the statistics (the user's
		// choice, 2026-12-28), with a button for Settings > Performance,
		// which it opened before
		.background(StatsAnchor(openPerformance: openPerformanceSettings))
		.overlay(SecondaryClickReset { StripFeed.shared.toggleStatsPopover() })
		.accessibilityLabel("Automatic Quality")
		.accessibilityValue(lowered ? "On, quality lowered" : on ? "On" : "Off")
		.hoverTip(AppModel.autoQualityLine(on: on, feed.detail) + (on ? ". Click to turn it off (View > Automatic Quality)."
			: ". Click to turn it on: when the picture can't keep up, Whorld lowers curve quality, then resolution, then turns antialiasing off, and trims rings (View > Automatic Quality).")
			+ " Right-click for the frame rate and the rest of the statistics, and Performance settings.")
	}

	@Environment(\.openSettings) private var openSettings

	private func openPerformanceSettings() {
		Preferences.defaults.set(2, forKey: "Settings_nTab")	// Performance
		openSettings()
	}
}

/// Behind the gauge: where the statistics' pop-up points
private struct StatsAnchor: NSViewRepresentable {
	let openPerformance: () -> Void

	func makeNSView(context: Context) -> NSView {
		let v = NSView()
		StripFeed.shared.statsAnchor = v
		return v
	}

	func updateNSView(_ v: NSView, context: Context) { StripFeed.shared.openPerformance = openPerformance }
}

/// Syphon in the Perform Bar: Syphon's logo, lit while on, as Detach; its
/// tip says whether an app is receiving, read as the pointer comes over it
private struct SyphonButton: View {
	@EnvironmentObject private var model: AppModel
	@State private var receiving = false

	var body: some View {
		let _ = model.changes.menus.n
		let on = model.syphonEnabled
		Button { model.setSyphonEnabled(!on) } label: {
			SyphonGlyph()
				.frame(width: 15, height: 15)	// as the bar's other icons (2026-12-16)
				.foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
				.padding(.horizontal, 3)
		}
		.buttonStyle(StripToggleStyle())
		.fixedSize()
		.overlay(SecondaryClickReset { BarMenus.syphon(model) })
		.accessibilityLabel("Syphon")
		.onHover { if $0 { receiving = model.engine.syphonHasClients } }
		.hoverTip(!on ? "Syphon output is off. Click to turn it on (View > Syphon > Syphon Output, ⇧⌘Y). Right-click for its size."
			: receiving ? "Syphon output is on, and an app is receiving it. Click to turn it off (View > Syphon > Syphon Output, ⇧⌘Y); right-click for its size."
			: "Syphon output is on; no app is receiving it yet. Click to turn it off (View > Syphon > Syphon Output, ⇧⌘Y); right-click for its size.")
	}
}

/// Playlist > Geometry Only in the Perform Bar, as the playlist panel shows it:
/// a chip on the Properties row, left of Blackout (the user's request,
/// 2026-12-27; on the second row before), or while that row is hidden an
/// icon on the second. A click for the other mode. Its own view, reading the playlist's
/// change counter, so only it redraws when the mode changes (rarely; see
/// StripText on the tooltips)
struct GeometryToggle: View {
	@EnvironmentObject private var model: AppModel
	@Environment(\.openSettings) private var openSettings
	var chip = false

	var body: some View {
		let _ = model.changes.playlist.n
		let geometry = model.engine.geometryMode
		let button = Button { model.setGeometryMode(!geometry) } label: {
			// a shape, lit in Geometry mode, as Detach (the user's request,
			// 2026-12-16; it was the words Full and Geom)
			// a set square (2026-12-28; a triangle, a dome and an icosahedron
			// before; a small filled hexagon read as a circle)
			SetSquareIcon()
				.stroke(chip && geometry ? AnyShapeStyle(Color.white) : geometry ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
				.frame(width: 16, height: 16)
				.frame(height: 18)
				.padding(.horizontal, 3)
				.contentShape(Rectangle())
		}
		Group {
			if chip {
				button.buttonStyle(ChipStyle(on: geometry, action: false, height: 22, label: .icon)).focusable(false)
			} else {
				button.buttonStyle(StripToggleStyle())
			}
		}
		.overlay(SecondaryClickReset {
			BarMenus.geometry(model) {
				Preferences.defaults.set(1, forKey: "Settings_nTab")	// Picture
				openSettings()
			}
		})
		.accessibilityLabel("Geometry Only")
		.accessibilityValue(geometry ? "On" : "Off")
		.fixedSize()
		.hoverTip(geometry
			? "Geometry mode: playing a patch changes only what Settings > Picture > Geometry mode chooses, by default its shape and motion, keeping colors, Hue, Master, Properties and Global values. Click for Full mode, where everything changes. Saved with the playlist (Playlist > Geometry Only, ⌘G). Right-click to choose what it changes."
			: "Full mode: playing a patch changes everything. Click for Geometry mode, where only what Settings > Picture > Geometry mode chooses changes, by default its shape and motion. Saved with the playlist (Playlist > Geometry Only, ⌘G). Right-click to choose what it changes.")
		.midiLearnable("GeometryMode")	// MIDI Learn mode
	}
}

/// Playlist > Clear on Patch Change, a chip on the Perform Bar's Properties
/// row (the user's request, 2026-12-28): the Clear chip's eraser with a play
/// triangle, to tell the two apart
struct ClearOnChangeToggle: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		let on = model.clearOnPatchChange
		Button { model.clearOnPatchChange.toggle() } label: {
			HStack(spacing: 1.5) {
				Image(systemName: "eraser").font(.system(size: 10.5, weight: .medium))
				Image(systemName: "play.fill").font(.system(size: 6.5))
			}
		}
		.buttonStyle(ChipStyle(on: on, action: false, height: 22, label: .icon))
		.focusable(false)
		.fixedSize()
		.accessibilityLabel("Clear on Patch Change")
		.accessibilityValue(on ? "On" : "Off")
		.hoverTip((on ? "Clear on Patch Change, on: every patch starts on an empty screen, as if Clear were pressed as it plays. Click to let the rings already there turn into the new patch."
			: "Clear on Patch Change, off: the rings already there turn into the new patch. Click to start every patch on an empty screen, as if Clear were pressed as it plays.")
			+ " (Playlist > Clear on Patch Change, ⌘K)")
	}
}

/// The playlist in the stats strip (the user's request, 2026-11-20): the
/// previous patch, Play / Stop (auto-advance, the Playlist panel's button,
/// its line filling toward the next patch) and the next patch. Reads the
/// playlist's change counter, so it redraws only when those change.
private struct PlaylistTransport: View {
	@EnvironmentObject private var model: AppModel

	var body: some View {
		let _ = model.changes.playlist.n
		let e = model.engine
		let empty = model.playlistPatches.isEmpty
		let unit = AutoAdvanceUnit(rawValue: e.autoAdvanceUnit) ?? .seconds
		AutoAdvanceButton(strip: true, running: e.autoAdvancing, enabled: !empty,
			unit: unit, length: e.autoAdvanceLength, engine: e,
			setLength: { model.setAutoAdvanceLength($0, unit: $1) }) { model.setAutoAdvance(!e.autoAdvancing) }
			.frame(width: 26, height: 20)
			.midiLearnable("AutoAdvance")	// MIDI Learn mode
			.padding(.leading, -6)	// close to the patch's name
			.disabled(empty && !e.autoAdvancing)
		.fixedSize()
		.onAppear { feedPatch() }
		.onChange(of: patchKey) { feedPatch() }
	}

	/// the patch playing, for the bar's AppKit text (no SwiftUI layout)
	private var patchKey: String {
		"\(model.playingPatch)/\(model.playlistPatches.count)/\(model.title)/\(model.playingFile?.path ?? "")"
	}

	private func feedPatch() {
		let n = model.playlistPatches.count
		let i = model.playingPatch
		StripFeed.shared.setPatch(place: i >= 0 && i < n ? "\(i + 1) / \(n)" : "", name: model.title, count: n,
			listed: model.playingFromPlaylist)
	}
}

/// Mod, Full/Geom and Syphon in the stats strip: a label a click toggles, lit on hover
private struct StripToggleStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View { Lit(configuration: configuration) }

	private struct Lit: View {
		let configuration: Configuration
		@State private var hover = false

		var body: some View {
			configuration.label
				.padding(.horizontal, 4)
				.padding(.vertical, 2)
				.background(RoundedRectangle(cornerRadius: 4)
					.fill(Color.primary.opacity(configuration.isPressed ? 0.18 : hover ? 0.09 : 0)))
				.contentShape(Rectangle())
				.onHover { hover = $0 }
		}
	}
}

/// One of the stats strip's live texts (StripFeed), drawn in AppKit
struct StripText: NSViewRepresentable {
	enum Part { case fps, readout, patch, syphon, beat, tempo }

	static func beatTip(_ state: Int) -> String {
		state == 0 ? "Tempo Modulation is off" : state == 2 ? "On the beat" : "Ableton Link is stopped"
	}

	static func syphonTip(_ state: Int) -> String {
		state == 0 ? "Syphon is off" : state == 2 ? "Publishing as Whorld · an app is receiving"
			: "Publishing as Whorld · no app receiving yet"
	}
	let part: Part

	static let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)

	/// a part's width: its longest usual text
	static func width(_ part: Part) -> CGFloat {
		let sample = switch part {
		case .fps: "000 fps"
		case .readout: "Ring Growth  -00.000"
		case .patch, .syphon, .beat: ""	// the place's: placeWidth
		case .tempo: "00.0"	// the bar and beat (the Tempo is beside it, 2026-12-17)
		}
		return ceil((sample as NSString).size(withAttributes: [.font: font]).width) + 2
	}

	/// the playlist place's, for a playlist of so many digits
	static func placeWidth(_ digits: Int) -> CGFloat {
		let n = String(repeating: "0", count: digits)
		return ceil(("\(n) / \(n)" as NSString).size(withAttributes: [.font: font]).width) + 2
	}

	final class View: NSView {
		var part: Part = .fps
		/// its tip as set, shown only while Show tips on hover is on (HoverTips)
		private var tipAsSet: String?
		private var tipsObserver: NSObjectProtocol?
		override var toolTip: String? {
			get { super.toolTip }
			set {
				tipAsSet = newValue
				if StripTips.parts.contains(part) {	// shown by SwiftUI (StripTips)
					StripTips.shared.set(part, newValue)
					return
				}
				super.toolTip = HoverTips.gate(newValue)
				if tipsObserver == nil {
					tipsObserver = NotificationCenter.default.addObserver(forName: HoverTips.changed, object: nil, queue: .main) { [weak self] _ in
						MainActor.assumeIsolated { self?.applyTip() }
					}
				}
			}
		}
		private func applyTip() {
			guard !StripTips.parts.contains(part) else { return }
			super.toolTip = HoverTips.gate(tipAsSet)
		}
		deinit {
			if let tipsObserver { NotificationCenter.default.removeObserver(tipsObserver) }
		}
		/// the frame rate and the tempo are buttons (the tempo while it shows)
		private var clickable: Bool {
			part == .fps || (part == .tempo && !StripFeed.shared.beat.tempo.isEmpty)
				|| (part == .patch && StripFeed.shared.patchCanStep)
				|| (part == .readout && StripFeed.shared.readoutCanReveal)
		}
		private var button: Bool { part == .tempo || part == .fps || part == .patch || part == .readout }

		override var isFlipped: Bool { true }
		override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
		// the dots: clicks and tips are their button's. The tempo is a
		// button itself while it shows: Reset to 1.1
		override func hitTest(_ point: NSPoint) -> NSView? {
			if part == .readout { return super.hitTest(point) }	// its tip shows whether or not it's a button
			if button { return clickable ? super.hitTest(point) : nil }
			return part == .beat || part == .syphon ? nil : super.hitTest(point)
		}

		private var hover = false {
			didSet {
				guard hover != oldValue else { return }
				needsDisplay = true
				if part == .patch { arrowKeys(hover) }
			}
		}
		private var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }
		/// the patch place's half under the mouse: -1 left (Previous
		/// Patch), +1 right (Next Patch), split at the slash's middle
		/// (the user's request, 2026-11-23)
		private var side = 1 { didSet { if side != oldValue { needsDisplay = true } } }
		private var splitX: CGFloat?
		private func side(at event: NSEvent) -> Int {
			convert(event.locationInWindow, from: nil).x < (splitX ?? bounds.midX) ? -1 : 1
		}

		override func updateTrackingAreas() {
			super.updateTrackingAreas()
			guard button else { return }
			trackingAreas.forEach(removeTrackingArea)
			var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect]
			if part == .patch { options.insert(.mouseMoved) }
			addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self))
		}

		/// While the mouse is over the patch place, Left Arrow and Right
		/// Arrow play the previous and next patch (the user's request,
		/// 2026-11-23), before the focused control: the mouse says which.
		private var arrowMonitor: Any?
		private func arrowKeys(_ on: Bool) {
			if let arrowMonitor { NSEvent.removeMonitor(arrowMonitor) }
			arrowMonitor = nil
			guard on else { return }
			arrowMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
				let code = e.keyCode, windowNumber = e.windowNumber
				guard code == 123 || code == 124,	// Left Arrow, Right Arrow
					e.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty
				else { return e }
				let taken = MainActor.assumeIsolated {
					guard let self, self.hover, self.window?.windowNumber == windowNumber,
						StripFeed.shared.patchCanStep else { return false }
					AppModel.shared.stepPatch(code == 123 ? -1 : 1)
					return true
				}
				return taken ? nil : e
			}
		}

		override func mouseEntered(with event: NSEvent) {
			if part == .patch { side = side(at: event) }
			hover = clickable
		}
		override func mouseMoved(with event: NSEvent) {
			guard part == .patch else { return super.mouseMoved(with: event) }
			side = side(at: event)
		}
		override func mouseExited(with event: NSEvent) { hover = false }

		override func mouseDown(with event: NSEvent) {
			if part == .readout, event.modifierFlags.contains(.control) {	// as a right-click
				StripFeed.shared.resetReadout()
				return
			}
			guard clickable else { return super.mouseDown(with: event) }
			if part == .patch { side = side(at: event) }
			pressed = true
		}

		override func rightMouseDown(with event: NSEvent) {
			if part == .readout { StripFeed.shared.resetReadout() } else { super.rightMouseDown(with: event) }
		}

		override func mouseDragged(with event: NSEvent) {
			guard button else { return super.mouseDragged(with: event) }
			pressed = bounds.contains(convert(event.locationInWindow, from: nil))
				&& (part != .patch || side(at: event) == side)
		}

		override func mouseUp(with event: NSEvent) {
			guard button else { return super.mouseUp(with: event) }
			let inside = pressed
			pressed = false
			guard inside else { return }
			switch part {
			case .tempo: ModMap.markDownbeat()	// Audio > Reset to 1.1
			case .patch: AppModel.shared.stepPatch(side)	// Playlist > Previous / Next Patch
			case .readout: StripFeed.shared.revealReadout()	// its control, or the patch in the Playlist
			default: StripFeed.shared.toggleStatsPopover()	// the frame rate
			}
		}

		static let fpsTip = "Frames drawn a second, shown while display refreshes are missed (orange when any were in the last second). Click for the rest of the statistics."

		static let tempoTip = "The bar and beat (bar 1 to 32). Click to reset the count to 1.1: the next beat becomes bar 1, beat 1 (Audio > Reset to 1.1, ⌘\\)."

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if window != nil {
				StripFeed.shared.add(self)
				if part == .fps { toolTip = Self.fpsTip }
				if part == .readout { toolTip = StripFeed.shared.readoutTip }
				if part == .syphon { toolTip = StripText.syphonTip(StripFeed.shared.syphon) }
				if part == .beat { toolTip = StripText.beatTip(StripFeed.shared.beat.state) }
				if part == .tempo { toolTip = StripFeed.shared.beat.tempo.isEmpty ? nil : Self.tempoTip }
			} else {
				StripFeed.shared.remove(self)
				hover = false
				pressed = false
			}
		}

		override func viewDidChangeEffectiveAppearance() {
			super.viewDidChangeEffectiveAppearance()
			needsDisplay = true
		}

		/// The readout as the width allows: the control's whole name (the
		/// user's request, 2026-12-27), else its short one, else that cut. Room for a long value too, so it
		/// doesn't switch between them as the value's length changes.
		private func longIfItFits(_ feed: StripFeed) -> String {
			let long = feed.readoutLong, parts = long.components(separatedBy: "  ")
			func width(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: StripText.font]).width) }
			let need = max(width(long), parts.count > 1 ? width(parts[0] + "  -00.000") : 0)
			if need <= bounds.width { return long }
			// neither fits: the name gives way, never the value
			let short = feed.readout, cut = short.components(separatedBy: "  ")
			guard cut.count == 2, width(short) > bounds.width else { return short }
			var name = cut[0]
			while !name.isEmpty, width(name + "…  " + cut[1]) > bounds.width { name.removeLast() }
			return name.isEmpty ? cut[1] : name.trimmingCharacters(in: .whitespaces) + "…  " + cut[1]
		}

		override func draw(_ dirtyRect: NSRect) {
			let feed = StripFeed.shared
			let font = StripText.font
			let style = NSMutableParagraphStyle()
			style.lineBreakMode = .byTruncatingTail
			func attrs(_ color: NSColor) -> [NSAttributedString.Key: Any] {
				[.font: font, .foregroundColor: color, .paragraphStyle: style]
			}
			let text = NSMutableAttributedString()
			switch part {
			case .patch:
				// the place alone (12 / 86; – / 86 with none from the playlist);
				// the name is in the tooltip
				let n = feed.patch.count
				let place = feed.patch.place.isEmpty ? (n > 0 ? "– / \(n)" : "–") : feed.patch.place
				text.append(NSAttributedString(string: place, attributes: attrs(n > 0 ? .labelColor : .secondaryLabelColor)))
				// two buttons, Previous Patch left of the slash's middle and
				// Next Patch right of it: the half under the mouse lit, around
				// the text, at a fixed width so Play after it never moves
				let tw = ceil(text.size().width)
				let slash = (place as NSString).range(of: "/")
				if slash.location != NSNotFound {
					let before = text.attributedSubstring(from: NSRange(location: 0, length: slash.location)).size().width
					let mid = text.attributedSubstring(from: slash).size().width / 2
					splitX = 4 + before + mid
				} else {
					splitX = nil
				}
				if hover || pressed {
					let right = min(tw + 8, bounds.width), split = splitX ?? right / 2
					let lit = side < 0 ? NSRect(x: 0, y: 0, width: split, height: bounds.height)
						: NSRect(x: split, y: 0, width: right - split, height: bounds.height)
					NSColor.labelColor.withAlphaComponent(pressed ? 0.18 : 0.09).setFill()
					NSBezierPath(roundedRect: lit, xRadius: 4, yRadius: 4).fill()
				}
				let h = ceil(font.ascender - font.descender + font.leading)
				text.draw(with: NSRect(x: 4, y: floor((bounds.height - h) / 2), width: bounds.width - 8, height: h),
					options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
				return
			case .readout:	// the change just made, bright; otherwise the patch playing, dimmed
				let s = feed.readoutFresh || feed.patch.name.isEmpty ? longIfItFits(feed) : feed.patch.name
				text.append(NSAttributedString(string: s,
					attributes: attrs(feed.readoutFresh ? .labelColor : .secondaryLabelColor)))
				// a button while there's something to show: lit around the
				// text on hover (2026-12-17); the text stays where it was
				if (hover || pressed) && feed.readoutCanReveal {
					let w = min(ceil(text.size().width) + 8, bounds.width)
					NSColor.labelColor.withAlphaComponent(pressed ? 0.18 : 0.09).setFill()
					NSBezierPath(roundedRect: NSRect(x: -4, y: 0, width: w, height: bounds.height), xRadius: 4, yRadius: 4).fill()
				}
			case .tempo, .fps:	// lit on hover, as StripToggleStyle; the text inset as its label
				let s = part == .fps ? feed.fps
					: feed.beat.place.isEmpty ? "–" : feed.beat.place
				guard !s.isEmpty else { return }
				if hover || pressed {
					NSColor.labelColor.withAlphaComponent(pressed ? 0.18 : 0.09).setFill()
					NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
				}
				let color: NSColor = part == .tempo ? .labelColor : feed.fpsWarn ? Theme.warning : .secondaryLabelColor
				text.append(NSAttributedString(string: s, attributes: attrs(color)))
				let h = ceil(font.ascender - font.descender + font.leading)
				text.draw(with: NSRect(x: 4, y: floor((bounds.height - h) / 2), width: bounds.width - 8, height: h),
					options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
				return
			case .beat:	// a dot: faint off, an outline finding the beat, filled locked, bright on the beat
				let r = bounds.insetBy(dx: 1, dy: 1)
				switch feed.beat.state {
				case 0:
					NSColor.tertiaryLabelColor.setFill()
					NSBezierPath(ovalIn: r).fill()
				case 1:
					let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
					p.lineWidth = 1
					Theme.accent.setStroke()
					p.stroke()
				default:
					(feed.beat.flash ? Theme.warning : Theme.accent).setFill()
					NSBezierPath(ovalIn: r).fill()
				}
				return
			case .syphon:	// a dot: faint off, an outline publishing, filled receiving
				let r = bounds.insetBy(dx: 1, dy: 1)
				switch feed.syphon {
				case 0:
					NSColor.tertiaryLabelColor.setFill()
					NSBezierPath(ovalIn: r).fill()
				case 1:
					let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
					p.lineWidth = 1
					NSColor.systemGreen.setStroke()
					p.stroke()
				default:
					NSColor.systemGreen.setFill()
					NSBezierPath(ovalIn: r).fill()
				}
				return
			}
			let h = ceil(font.ascender - font.descender + font.leading)
			let r = NSRect(x: 0, y: floor((bounds.height - h) / 2), width: bounds.width, height: h)
			text.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
		}
	}

	func makeNSView(context: Context) -> View {
		let v = View()
		v.part = part
		return v
	}

	func updateNSView(_ v: View, context: Context) {
		if v.part != part {
			v.part = part
			v.needsDisplay = true
		}
	}
}

/// Reports the window it's in, once it's in one.
struct MainWindowObserver: NSViewRepresentable {
	let onWindow: (NSWindow) -> Void

	func makeNSView(context: Context) -> NSView { Observer(onWindow) }
	func updateNSView(_ view: NSView, context: Context) {}

	final class Observer: PassThroughView {
		let onWindow: (NSWindow) -> Void
		init(_ onWindow: @escaping (NSWindow) -> Void) {
			self.onWindow = onWindow
			super.init(frame: .zero)
		}
		required init?(coder: NSCoder) { nil }
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let window { onWindow(window) }
		}
	}
}

/// Hosts the AppKit render view, which drives the engine from its display link.
struct RenderView: NSViewRepresentable {
	let engine: WHEngine
	let renderScale: Double
	let smoothUpscaling: Bool

	func makeNSView(context: Context) -> WHRenderView {
		let view = WHRenderView(frame: .zero)
		InfoOverlay.shared.attach(to: view)	// View > Show Info Overlay
		view.secondaryClickHandler = {	// a two-finger tap with a key held: that control's default
			MainActor.assumeIsolated { AppModel.shared.resetHeldKeyControl() }
		}
		// as in full screen, the origin follows the mouse while the button is
		// held (the user's request, 2026-12-09); a click into an inactive
		// window only brings it forward (WHRenderView acceptsFirstMouse)
		view.mouseButtonHandler = { down in
			MainActor.assumeIsolated { AppModel.shared.outputMouse(down: down) }	// in order: no Task
		}
		view.doubleClickHandler = {	// full screen (the user's request, 2026-12-17; docked or detached
			// the output from 2026-11-20); the double-click's first press moved the origin:
			// outputDoubleClick puts it back
			MainActor.assumeIsolated { AppModel.shared.outputDoubleClick() }
		}
		view.engine = engine
		view.renderScale = renderScale
		view.smoothUpscaling = smoothUpscaling
		view.wheelHandler = { notches, shift, momentum, inverted, trackpad in
			Task { @MainActor in
				AppModel.shared.wheel(notches: notches, shift: shift, momentum: momentum, inverted: inverted, trackpad: trackpad)
			}
		}
		return view
	}

	func updateNSView(_ view: WHRenderView, context: Context) {
		if view.renderScale != renderScale {
			view.renderScale = renderScale
		}
		if view.smoothUpscaling != smoothUpscaling {
			view.smoothUpscaling = smoothUpscaling
		}
	}

	/// The render view takes the size it's offered (no fitting-size measuring).
	func sizeThatFits(_ proposal: ProposedViewSize, nsView: WHRenderView, context: Context) -> CGSize? {
		proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 240))
	}
}


/// Syphon's logo simplified for the Perform Bar (the user's request,
/// 2026-12-15), in the foreground style: a rim, a ring broken into four arcs
/// at the diagonals (gaps at the top, bottom and sides), and the lens. GLim's
/// Perform Bar draws the same (editor_panel._send_image): keep the
/// proportions the same in both apps.
struct SyphonGlyph: View {
	var body: some View {
		Canvas { ctx, size in
			let s = min(size.width, size.height)
			let c = CGPoint(x: size.width / 2, y: size.height / 2)
			var rim = Path()
			rim.addArc(center: c, radius: s * 0.445, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
			ctx.stroke(rim, with: .foreground, lineWidth: s * 0.08)
			for mid in [45.0, 135, 225, 315] {
				var arc = Path()
				arc.addArc(center: c, radius: s * 0.29, startAngle: .degrees(mid - 30), endAngle: .degrees(mid + 30), clockwise: false)
				ctx.stroke(arc, with: .foreground, style: StrokeStyle(lineWidth: s * 0.12, lineCap: .butt))
			}
			let r = s * 0.13
			ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .foreground)
		}
	}
}
