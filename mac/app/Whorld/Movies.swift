// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Movies, found and heard (new in the Mac port, the user's request,
// 2026-11-29; Windows Whorld has none of it):
// - the Movies panel: the movies in a folder and its subfolders,
//   Documents/Whorld/Movies unless another is chosen, each with a picture,
//   its length, frame rate and whether it has sound; double-click plays;
// - File > Movie > Recent Movies, the movies played or recorded lately;
// - MovieSound: a playing movie's recorded sound (Phase 10.3's WAV beside
//   it), kept with the picture through pauses, steps, jumps and loops.

import AppKit
import AVFoundation
import SwiftUI

// MARK: The Movies panel

/// The movie files the panel lists. Shared, so a docked pane and a floating
/// window show the same.
@MainActor
final class MovieBrowserStore: ObservableObject {
	static let shared = MovieBrowserStore()
	/// the folder chosen with Choose Folder…; none: the Whorld Movies folder
	private static let folderKey = "Movies_sFolder"
	/// more than this many are left out, so a huge folder can't stall the panel
	static let limit = 2000
	/// the thumbnails' size, in points (drawn at twice that)
	static let thumbSize = CGSize(width: 48, height: 27)

	struct Item: Identifiable, Hashable {
		let url: URL
		/// its folder under the listed one ("" for the folder itself)
		let group: String
		let date: Date
		/// from the movie's header (nil until read, or if it can't be)
		var frames: Int64?
		var rate: Double = 0
		var size: CGSize = .zero
		var hasSound = false
		var id: URL { url }
		var name: String { url.deletingPathExtension().lastPathComponent }
		/// seconds, or -1 if not known (for sorting)
		var seconds: Double { frames.map { rate > 0 ? Double($0) / rate : 0 } ?? -1 }
	}

	@Published private(set) var items: [Item] = []
	@Published private(set) var folder: URL
	@Published private(set) var truncated = false
	@Published private(set) var thumbnails: [URL: NSImage] = [:]

	private struct Info {
		let date: Date
		let frames: Int64?
		let rate: Double
		let size: CGSize
	}
	/// headers read, by file and its date, so a reload reads only new ones
	private var infoCache: [URL: Info] = [:]
	private var thumbDates: [URL: Date] = [:]
	private var thumbsPending = Set<URL>()
	private let work = DispatchQueue(label: "Whorld movie thumbnails", qos: .utility)
	private var activeObserver: Any?

	private init() {
		folder = Self.savedFolder() ?? WhorldFolders.folder(.movies)
		activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
			object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { MovieBrowserStore.shared.reload() }	// files added in the Finder meanwhile
		}
		reload()
	}

	private static func savedFolder() -> URL? {
		guard let p = UserDefaults.standard.string(forKey: folderKey), !p.isEmpty else { return nil }
		var isDir: ObjCBool = false
		guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { return nil }
		return URL(fileURLWithPath: p, isDirectory: true)
	}

	/// whether the folder is the Whorld Movies folder, not one chosen
	var isWhorldFolder: Bool { folder.standardizedFileURL == WhorldFolders.folder(.movies).standardizedFileURL }

	/// Settings > General > Whorld folder changed: the new Movies folder,
	/// unless a folder of its own is listed
	func whorldFolderMoved() {
		if Self.savedFolder() == nil { folder = WhorldFolders.folder(.movies) }
		reload()
	}

	func setFolder(_ url: URL?) {
		if let url {
			UserDefaults.standard.set(url.path, forKey: Self.folderKey)
			folder = url
		} else {
			UserDefaults.standard.removeObject(forKey: Self.folderKey)
			folder = WhorldFolders.folder(.movies)
		}
		reload()
	}

	/// Lists the folder's movies with what their headers say; a movie
	/// being recorded is left out (its header isn't written yet)
	func reload() {
		let fm = FileManager.default
		let base = folder.standardizedFileURL
		var found: [Item] = []
		var cut = false
		if let e = fm.enumerator(at: base, includingPropertiesForKeys: [.contentModificationDateKey],
			options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
			for case let url as URL in e where url.pathExtension.lowercased() == "whm" {
				if found.count >= Self.limit {
					cut = true
					break
				}
				let dir = url.deletingLastPathComponent().standardizedFileURL.path
				var group = dir.hasPrefix(base.path) ? String(dir.dropFirst(base.path.count)) : dir
				if group.hasPrefix("/") { group.removeFirst() }
				let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
				var item = Item(url: url, group: group, date: date)
				let info = infoCache[url].flatMap { $0.date == date ? $0 : nil } ?? readInfo(url, date)
				item.frames = info.frames
				item.rate = info.rate
				item.size = info.size
				item.hasSound = AppModel.soundURL(of: url) != nil
				found.append(item)
			}
		}
		let model = AppModel.shared
		let recording = model.movieState.io == .writing ? model.recordPlan?.url.standardizedFileURL : nil
		found.removeAll { $0.url.standardizedFileURL == recording }
		if found != items { items = found }
		truncated = cut
	}

	private func readInfo(_ url: URL, _ date: Date) -> Info {
		var ms = WHMovieState()
		let ok = WHEngine.movieInfo(atPath: url.path, state: &ms, error: nil) && ms.frameCount > 0
		let info = Info(date: date, frames: ok ? ms.frameCount : nil, rate: Double(ms.frameRate), size: ms.frameSize)
		infoCache[url] = info
		return info
	}

	/// The movie's picture: a frame a third of the way in (its first are
	/// often nearly empty), drawn off the main thread, one at a time
	func requestThumbnail(_ item: Item) {
		guard item.frames != nil, thumbDates[item.url] != item.date, !thumbsPending.contains(item.url) else { return }
		thumbsPending.insert(item.url)
		let url = item.url, date = item.date, frame = (item.frames ?? 0) / 3
		let w = Int32(Self.thumbSize.width * 2), h = Int32(Self.thumbSize.height * 2)
		work.async {
			let image = WHEngine.movieThumbnail(atPath: url.path, frame: frame, width: w, height: h)
			DispatchQueue.main.async {
				MainActor.assumeIsolated {
					let store = MovieBrowserStore.shared
					store.thumbsPending.remove(url)
					store.thumbDates[url] = date
					if let image {
						store.thumbnails[url] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
					}
				}
			}
		}
	}

	/// Move to Trash: each movie and its sound (the Finder's Put Back
	/// brings them back)
	func trash(_ urls: [URL]) {
		var failed: [String] = []
		for url in urls {
			do {
				try FileManager.default.trashItem(at: url, resultingItemURL: nil)
				if let wav = AppModel.soundURL(of: url) {
					try FileManager.default.trashItem(at: wav, resultingItemURL: nil)
				}
				let loop = MovieExportOptions.loopURL(of: url)	// a loop recording's (2026-12-16)
				if FileManager.default.fileExists(atPath: loop.path) {
					try FileManager.default.trashItem(at: loop, resultingItemURL: nil)
				}
			} catch {
				failed.append(url.lastPathComponent)
			}
		}
		reload()
		if !failed.isEmpty {
			AppModel.shared.alert("Can't move \(failed.joined(separator: ", ")) to the Trash.")
		}
	}
}

struct MoviesPanel: View {
	@EnvironmentObject private var model: AppModel
	@ObservedObject private var store = MovieBrowserStore.shared
	@State private var selection = Set<URL>()
	@State private var search = ""
	/// newest first, until a column header is clicked
	@State private var sortOrder = [KeyPathComparator(\MovieBrowserStore.Item.date, order: .reverse)]
	/// which columns show (right-click the header), kept in the settings
	@State private var columns = TableColumnCustomization<MovieBrowserStore.Item>()
	private static let columnsKey = "Movies_columns"

	/// the items the search leaves, in the chosen order
	private var shown: [MovieBrowserStore.Item] {
		let q = search.trimmingCharacters(in: .whitespaces)
		let items = q.isEmpty ? store.items : store.items.filter {
			$0.name.localizedCaseInsensitiveContains(q) || $0.group.localizedCaseInsensitiveContains(q)
		}
		return items.sorted(using: sortOrder)
	}

	var body: some View {
		let shown = shown
		VStack(spacing: 0) {
			header
			Divider()
			if store.items.isEmpty {
				empty
			} else {
				Table(shown, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
					TableColumn("Movie", value: \.name) { item in
						HStack(spacing: 6) {
							thumbnail(item)
							Image(systemName: "play.fill")
								.foregroundStyle(.green)
								.opacity(isPlaying(item) ? 1 : 0)
							Text(item.name).lineLimit(1).truncationMode(.middle)
						}
						.hoverTip(item.url.path)
					}
					.width(min: 140, ideal: 220)
					.customizationID("movie")
					.disabledCustomizationBehavior(.visibility)	// always shown
					TableColumn("Length", value: \.seconds) { item in
						Text(lengthText(item))
							.monospacedDigit()
							.foregroundStyle(.secondary)
							.hoverTip(item.frames.map { "\($0) frames" } ?? "Can't be read")
					}
					.width(min: 44, ideal: 54)
					.customizationID("length")
					TableColumn("Sound") { item in
						Image(systemName: "speaker.wave.2.fill")
							.foregroundStyle(.secondary)
							.opacity(item.hasSound ? 1 : 0)
							.accessibilityLabel(item.hasSound ? "Has sound" : "No sound")
					}
					.width(min: 28, ideal: 40)
					.customizationID("sound")
					TableColumn("Recorded", value: \.date) { item in
						Text(item.date.formatted(date: .abbreviated, time: .shortened))
							.foregroundStyle(.secondary).lineLimit(1)
					}
					.width(min: 70, ideal: 130)
					.customizationID("date")
					TableColumn("Frame Rate", value: \.rate) { item in
						Text(item.rate > 0 ? String(format: "%g fps", item.rate) : "")
							.monospacedDigit().foregroundStyle(.secondary)
					}
					.width(min: 44, ideal: 60)
					.customizationID("rate")
					.defaultVisibility(.hidden)
					TableColumn("Size") { item in
						Text(item.size.width > 0 ? "\(Int(item.size.width)) × \(Int(item.size.height))" : "")
							.monospacedDigit().foregroundStyle(.secondary)
					}
					.width(min: 60, ideal: 80)
					.customizationID("size")
					.defaultVisibility(.hidden)
					TableColumn("Folder", value: \.group) { item in
						Text(item.group.isEmpty ? store.folder.lastPathComponent : item.group)
							.foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
					}
					.width(min: 50, ideal: 90)
					.customizationID("folder")
					.defaultVisibility(.hidden)
				}
				.background(NoTypeSelect(onDelete: nil))	// a letter doesn't jump to a movie
				.background(FitColumns())
				.onAppear { columns = StoredColumns.load(Self.columnsKey) ?? columns }
				.onChange(of: columns) { _, c in StoredColumns.save(c, Self.columnsKey) }
				.contextMenu(forSelectionType: URL.self) { urls in
					menu(for: urls)
				} primaryAction: { urls in
					// double-click or Return plays: a click only selects, so a
					// stray click in a set doesn't take over the picture
					if urls.count == 1, let url = urls.first { model.playMovie(url) }
				}
			}
			if store.truncated {
				Text("Showing the first \(MovieBrowserStore.limit) movies")
					.font(.caption).foregroundStyle(.secondary).padding(4)
			}
		}
	}

	private func isPlaying(_ item: MovieBrowserStore.Item) -> Bool {
		model.movieState.io == .reading && item.url.standardizedFileURL == model.playingMovieURL?.standardizedFileURL
	}

	private func thumbnail(_ item: MovieBrowserStore.Item) -> some View {
		let size = MovieBrowserStore.thumbSize
		return ZStack {
			Rectangle().fill(Color.black)
			if let image = store.thumbnails[item.url] {
				Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
			}
		}
		.frame(width: size.width, height: size.height)
		.clipShape(RoundedRectangle(cornerRadius: 2))
		.onAppear { store.requestThumbnail(item) }
		.accessibilityHidden(true)
	}

	private func lengthText(_ item: MovieBrowserStore.Item) -> String {
		guard item.frames != nil else { return "—" }
		let t = max(item.seconds, 0)
		return t < 60 ? String(format: "%.1f s", t) : String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
	}

	@ViewBuilder private func menu(for urls: Set<URL>) -> some View {
		let ordered = shown.map(\.url).filter { urls.contains($0) }
		if ordered.count == 1, let url = ordered.first {
			Button("Play") { model.playMovie(url) }
		}
		if !ordered.isEmpty {
			Button(ordered.count == 1 ? "Export as Video…" : "Export \(ordered.count) as Videos…") {
				model.exportMovieVideos(ordered)
			}
			Divider()
			Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(ordered) }
			Divider()
			// with their sound; not the one playing (it's open)
			Button(ordered.count == 1 ? "Move to Trash" : "Move \(ordered.count) to Trash") {
				store.trash(ordered)
				selection.subtract(ordered)
			}
			.disabled(ordered.contains { $0.standardizedFileURL == model.playingMovieURL?.standardizedFileURL && model.movieState.io == .reading })
		}
	}

	private var header: some View {
		HStack(spacing: 6) {
			Menu {
				Button("Whorld Movies Folder") { store.setFolder(nil) }
					.disabled(store.isWhorldFolder)
				Button("Choose Folder…") { chooseFolder() }
				Divider()
				Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.folder]) }
				Button("Refresh") { store.reload() }
			} label: {
				Label(store.folder.lastPathComponent, systemImage: "folder")
					.labelStyle(.iconOnly)
			}
			.menuStyle(.borderlessButton)
			.fixedSize()
			.hoverTip("Listing \(store.folder.path) and its subfolders. Choose another folder here.")
			TextField("Search", text: $search)
				.textFieldStyle(.roundedBorder)
				.controlSize(.small)
				.accessibilityLabel("Search movies")
			Text("\(store.items.count)")
				.font(.caption).foregroundStyle(.secondary)
				.monospacedDigit()
				.hoverTip("Movies in this folder and its subfolders")
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 5)
	}

	private var empty: some View {
		VStack(spacing: 8) {
			Spacer()
			Text("No movies in \(store.folder.lastPathComponent)")
				.foregroundStyle(.secondary)
			Text("Record one with File › Movie › Record Movie, or choose another folder.")
				.font(.caption).foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
			Button("Choose Folder…") { chooseFolder() }
			Spacer()
		}
		.frame(maxWidth: .infinity)
		.padding()
	}

	private func chooseFolder() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.canCreateDirectories = true
		panel.directoryURL = store.folder
		panel.prompt = "Show Movies"
		guard panel.runModal() == .OK, let url = panel.url else { return }
		store.setFolder(url)
	}
}

// MARK: Recent movies

extension AppModel {
	private static let recentMoviesKey = "Movie_recent"
	private static let recentMoviesMax = 10

	/// File > Movie > Recent Movies: played or recorded, newest first, the
	/// ones still there
	var recentMovies: [URL] {
		(UserDefaults.standard.stringArray(forKey: Self.recentMoviesKey) ?? [])
			.filter { FileManager.default.fileExists(atPath: $0) }
			.map { URL(fileURLWithPath: $0) }
	}

	func noteRecentMovie(_ url: URL) {
		var paths = UserDefaults.standard.stringArray(forKey: Self.recentMoviesKey) ?? []
		paths.removeAll { $0 == url.path }
		paths.insert(url.path, at: 0)
		UserDefaults.standard.set(Array(paths.prefix(Self.recentMoviesMax)), forKey: Self.recentMoviesKey)
		changes.menus.bump()
	}

	func clearRecentMovies() {
		UserDefaults.standard.removeObject(forKey: Self.recentMoviesKey)
		changes.menus.bump()
	}
}

// MARK: The movie's sound

/// Plays the playing movie's WAV in step with its frames, through
/// AVAudioEngine: the sound is scheduled ahead as segments of the file, so
/// a loop's repeats follow each other to the sample (2026-11-29: jumping
/// back at each wrap left a stumble). The movie plays a frame per refresh,
/// so it runs at the display's rate over the movie's (a 60 fps movie on a
/// 120 Hz display plays twice as fast); the sound's rate follows the
/// frames' measured speed (time-stretched, keeping its pitch; exactly 1
/// when it's close), silent outside half to twice. It's put back in place
/// when it drifts more than 80 ms (a pause, step or jump); while looping, a
/// smaller drift is taken up by the picture instead, a frame at the wrap.
/// Polled from the main thread, as the movie bar is.
@MainActor
final class MovieSound {
	private var engine: AVAudioEngine?
	private var node: AVAudioPlayerNode?
	private var pitch: AVAudioUnitTimePitch?
	private var file: AVAudioFile?
	private var sampleRate = 48000.0
	private var fileLength: AVAudioFramePosition = 0
	/// what's scheduled: each segment's place in the player's timeline
	/// and in the file
	private struct Segment {
		let playerStart: AVAudioFramePosition
		let fileStart: AVAudioFramePosition
		let length: AVAudioFramePosition
	}
	private var segments: [Segment] = []
	private var scheduledEnd: AVAudioFramePosition = 0
	private var region: Range<AVAudioFramePosition>?	// the loop's samples, while looping
	private var generation = 0	// a fresh schedule's, so an old one's callbacks do nothing
	private var running = false
	private var timer: Timer?
	private var history: [(t: Double, frame: Int64)] = []
	private var lastFrame: Int64 = -1
	private var speed = 1.0
	private var nudged = false	// the picture's loop moved a frame, until it wraps

	/// a movie started: its sound, if it has one
	func start(_ movie: URL) {
		stop()
		guard let wav = AppModel.soundURL(of: movie), let f = try? AVAudioFile(forReading: wav), f.length > 0 else { return }
		let e = AVAudioEngine(), n = AVAudioPlayerNode(), p = AVAudioUnitTimePitch()
		e.attach(n)
		e.attach(p)
		e.connect(n, to: p, format: f.processingFormat)
		e.connect(p, to: e.mainMixerNode, format: f.processingFormat)
		do { try e.start() } catch { return }
		engine = e
		node = n
		pitch = p
		file = f
		sampleRate = f.processingFormat.sampleRate
		fileLength = f.length
		speed = 1
		let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
			MainActor.assumeIsolated { AppModel.shared.movieSound.tick() }
		}
		RunLoop.main.add(t, forMode: .common)	// through menus and drags too
		timer = t
	}

	func stop() {
		timer?.invalidate()
		timer = nil
		node?.stop()
		engine?.stop()
		engine = nil
		node = nil
		pitch = nil
		file = nil
		segments = []
		region = nil
		running = false
		generation += 1
		history = []
		lastFrame = -1
		if nudged {
			nudged = false
			AppModel.shared.syncMovieLoop()
		}
	}

	var hasSound: Bool { file != nil }

	/// the file's sample playing now, or nil if nothing is
	private func position() -> AVAudioFramePosition? {
		guard running, let node, let nodeTime = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nodeTime) else { return nil }
		let s = pt.sampleTime
		guard let seg = segments.last(where: { $0.playerStart <= s }), s < seg.playerStart + seg.length else { return nil }
		return seg.fileStart + (s - seg.playerStart)
	}

	private func addSegment(_ start: AVAudioFramePosition, _ length: AVAudioFramePosition) {
		guard let node, let file, length > 0 else { return }
		let gen = generation
		segments.append(Segment(playerStart: scheduledEnd, fileStart: start, length: length))
		scheduledEnd += length
		node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(length), at: nil,
			completionCallbackType: .dataConsumed) { _ in
			DispatchQueue.main.async {
				MainActor.assumeIsolated { AppModel.shared.movieSound.segmentPlayed(gen) }
			}
		}
	}

	/// a segment's played: a loop's next repeat goes on the end, a second
	/// or more ahead
	private func segmentPlayed(_ gen: Int) {
		guard gen == generation, running, let region else { return }
		let played = segments.first.map { $0.playerStart + $0.length } ?? 0
		if segments.count > 1 { segments.removeFirst() }
		while scheduledEnd - played < AVAudioFramePosition(sampleRate) * 2 {
			addSegment(region.lowerBound, AVAudioFramePosition(region.count))
		}
	}

	/// plays from a sample, on to the end, or round the loop
	private func schedule(from sample: AVAudioFramePosition, loop: Range<AVAudioFramePosition>?) {
		guard let node else { return }
		node.stop()
		generation += 1
		segments = []
		scheduledEnd = 0
		region = loop
		if let loop, loop.count > 0 {
			let from = loop.contains(sample) ? sample : loop.lowerBound
			addSegment(from, loop.upperBound - from)
			while scheduledEnd < AVAudioFramePosition(sampleRate) * 2 { addSegment(loop.lowerBound, AVAudioFramePosition(loop.count)) }
		} else {
			addSegment(sample, fileLength - sample)
		}
		node.play()
		running = true
	}

	private func halt() {
		guard running else { return }
		node?.stop()
		generation += 1
		running = false
	}

	/// the loop's samples (the picture's in and out, the out point's frame
	/// included), or nil when not looping
	private func loopRegion(_ model: AppModel, _ rate: Double) -> Range<AVAudioFramePosition>? {
		guard model.movieLoop else { return nil }
		let lead = Double(model.playingLoop?.lowerBound ?? 0)	// a loop recording's sound starts after its lead-in
		let a = max(AVAudioFramePosition((Double(model.movieIn ?? Int64(lead)) - lead) / rate * sampleRate), 0)
		var b = fileLength	// a loop recording's sound is exactly its loop
		if let out = model.movieOut { b = min(AVAudioFramePosition(((Double(out + 1) - lead) / rate * sampleRate).rounded()), fileLength) }
		return a < b ? a..<b : nil
	}

	private func tick() {
		guard let pitch else { return }
		let model = AppModel.shared
		let ms = model.movieState
		guard ms.io == .reading, ms.frameRate > 0 else {
			stop()
			return
		}
		let rate = Double(ms.frameRate)
		let frame = max(ms.frame - 1, 0)
		let now = CACurrentMediaTime()
		let wrapped = frame < lastFrame
		// a jump (a seek, a step, a loop's wrap) starts the speed afresh
		if wrapped || frame > lastFrame + Int64(rate * 0.5) {
			history = []
		}
		if wrapped && nudged {	// the frame it moved is past: the loop as set
			nudged = false
			model.syncMovieLoop()
		}
		lastFrame = frame
		if ms.paused.boolValue || !model.movieSoundOn {
			halt()
			history = []
			return
		}
		history.append((now, frame))
		history.removeAll { now - $0.t > 1.0 }
		if let first = history.first, now - first.t > 0.4, frame > first.frame {
			let measured = Double(frame - first.frame) / (now - first.t) / rate
			speed += (measured - speed) * 0.3	// smoothed
		} else if history.count == 1 && !running {	// just started: the display's rate as a guess
			let fps = Double(NSApp.mainWindow?.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 60)
			speed = fps / rate
		}
		// beyond these it would only stutter: silent
		guard speed > 0.45, speed < 2.1 else { return halt() }
		let r = abs(speed - 1) < 0.02 ? 1.0 : min(max(speed, 0.5), 2.0)
		if Float(r) != pitch.rate {
			pitch.rate = Float(r)
			pitch.bypass = r == 1
		}
		// the frame shown, half a refresh on, as a sample
		let lead = Double(model.playingLoop?.lowerBound ?? 0)	// a loop recording's sound starts after its lead-in
		var target = AVAudioFramePosition(((Double(frame) - lead + 0.5) / rate * sampleRate).rounded())
		let loop = loopRegion(model, rate)
		if let loop, target < loop.lowerBound {	// a frame before the loop (a nudge shows one): its end, round the loop
			target += AVAudioFramePosition(loop.count)
		}
		if target < 0 { return halt() }	// in the lead-in: no sound yet
		if loop == nil && target >= fileLength { return halt() }	// past the sound's end
		guard running, loop == region, let pos = position() else {
			schedule(from: target, loop: loop)
			return
		}
		var drift = Double(pos - target) / sampleRate	// seconds the sound is ahead
		if let loop {	// round the loop, the nearer way
			let p = Double(loop.count) / sampleRate
			drift = drift - (drift / p).rounded() * p
		}
		if abs(drift) > 0.08 {
			schedule(from: target, loop: loop)
		} else if loop != nil, !nudged, abs(drift) > 0.6 / rate {
			// over half a frame: the picture takes it up at the next wrap,
			// a frame later or sooner, and the sound plays on untouched
			nudged = model.nudgeMovieLoop(drift > 0 ? 1 : -1)
		}
	}
}
