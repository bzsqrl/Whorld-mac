// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.
//
// Record Movie (Phase 10.2, a Mac addition): a recording's length, when it
// starts (now, on the next beat or bar, after a countdown) and what happens
// when it ends (nothing, the offer to export it, or an export by itself:
// record and export in one go). Movies stay Windows' .whm files.

import AppKit
import SwiftUI

/// Record Movie's options, kept between recordings
struct RecordOptions {
	enum Length: Int { case untilStopped, seconds, frames, bars }
	enum Start: Int { case now, beat, bar, countdown }
	enum WhenDone: Int { case nothing, ask, export }

	var length = Length.untilStopped
	var seconds = 10.0
	var frames = 600
	var bars = 8
	var start = Start.now
	var whenDone = WhenDone.ask
	var keepMovie = true
	var sound = false	// Phase 10.3: Window > Modulation's input, into a WAV beside the movie
	/// Seamless loop (2026-11-29): bars only, with sound: so many beats
	/// before the downbeat (a lead-in), which a video export fades its end
	/// into (the user's choice, 2026-11-29: the fade at the end); the sound is
	/// exactly the bars, so its length says where the loop ends
	var loop = false
	var loopLead = 1.0	// beats
	static let loopLeads: [(beats: Double, name: String)] = [(0.25, "¼ beat"), (0.5, "½ beat"), (1, "1 beat"), (2, "2 beats"), (4, "1 bar")]
	/// a seamless loop is recorded: bars, sound, and loop on
	var recordsLoop: Bool { loop && sound && length == .bars }
	/// the video's size and format, for Export a Video (Video export's own,
	/// shared with File > Export > Movie as Video)
	var video: MovieExportOptions

	static let whenDoneKey = "Record_iWhenDone"
	static let countdown = 3.0	// seconds

	static func load(viewSize: CGSize) -> RecordOptions {
		Preferences.register()
		let d = Preferences.defaults
		var ms = WHMovieState()
		ms.frameSize = viewSize	// a movie is recorded at the view's size
		ms.frameRate = Float(NSApp.mainWindow?.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 60)	// and the display's rate
		var v = MovieExportOptions.video(ms)
		v.showsRange = false
		var o = RecordOptions(video: v)
		o.length = Length(rawValue: d.integer(forKey: "Record_iLength")) ?? .untilStopped
		if d.double(forKey: "Record_fSeconds") > 0 { o.seconds = d.double(forKey: "Record_fSeconds") }
		if d.integer(forKey: "Record_nFrames") > 0 { o.frames = d.integer(forKey: "Record_nFrames") }
		if d.integer(forKey: "Record_nBars") > 0 { o.bars = d.integer(forKey: "Record_nBars") }
		o.start = Start(rawValue: d.integer(forKey: "Record_iStart")) ?? .now
		o.whenDone = WhenDone(rawValue: d.integer(forKey: whenDoneKey)) ?? .ask
		o.keepMovie = d.bool(forKey: "Record_bKeepMovie")
		o.sound = d.bool(forKey: "Record_bSound")
		o.loop = d.bool(forKey: "Record_bLoop")
		if d.double(forKey: "Record_fLoopFade") > 0 { o.loopLead = d.double(forKey: "Record_fLoopFade") }
		return o
	}

	func save() {
		let d = Preferences.defaults
		d.set(length.rawValue, forKey: "Record_iLength")
		d.set(seconds, forKey: "Record_fSeconds")
		d.set(frames, forKey: "Record_nFrames")
		d.set(bars, forKey: "Record_nBars")
		d.set(start.rawValue, forKey: "Record_iStart")
		d.set(whenDone.rawValue, forKey: Self.whenDoneKey)
		d.set(keepMovie, forKey: "Record_bKeepMovie")
		d.set(sound, forKey: "Record_bSound")
		d.set(loop, forKey: "Record_bLoop")
		d.set(loopLead, forKey: "Record_fLoopFade")
		video.saveVideo()
	}
}

/// The Record Movie dialog's options, below the save panel's name
struct RecordOptionsView: View {
	@Binding var options: RecordOptions
	let viewSize: CGSize
	let hasBeat: Bool
	let canRecordSound: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Form {
				LabeledContent("Length") {
					HStack(spacing: 8) {
						Picker("Length", selection: $options.length) {
							Text("Until I stop").tag(RecordOptions.Length.untilStopped)
							Text("Seconds").tag(RecordOptions.Length.seconds)
							Text("Frames").tag(RecordOptions.Length.frames)
							Text("Bars").tag(RecordOptions.Length.bars)
						}
						.labelsHidden()
						.frame(width: FrameSizePicker.menuWidth)
						switch options.length {
						case .untilStopped: EmptyView()
						case .seconds: count(TextField("Seconds", value: $options.seconds, format: .number.precision(.fractionLength(0...2))))
						case .frames: count(TextField("Frames", value: $options.frames, format: .number.grouping(.never)))
						case .bars: count(TextField("Bars", value: $options.bars, format: .number.grouping(.never)))
						}
					}
				}
				Picker("Start", selection: $options.start) {
					Text("Now").tag(RecordOptions.Start.now)
					Text("On the next beat").tag(RecordOptions.Start.beat)
					Text("On the next bar").tag(RecordOptions.Start.bar)
					Text("After a 3-second countdown").tag(RecordOptions.Start.countdown)
				}
				if !hasBeat && (options.start == .beat || options.start == .bar || options.length == .bars) {
					Text("There's no beat now (Link or Window > Modulation's input): without one, recording starts at once and bars are timed at the last tempo.")
						.font(.caption).foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Toggle("Record sound from Window › Modulation's input", isOn: Binding(
					get: { options.sound && canRecordSound }, set: { options.sound = $0 }))
					.disabled(!canRecordSound)
				if !canRecordSound {
					Text("To record sound, choose an input in Window › Modulation.")
						.font(.caption).foregroundStyle(.secondary)
				}
				if options.length == .bars {	// Seamless loop (2026-11-29)
					LabeledContent("Seamless loop") {
						HStack(spacing: 8) {
							Toggle("Seamless loop", isOn: $options.loop)
								.labelsHidden()
								.disabled(!(options.sound && canRecordSound))
							Picker("Crossfade", selection: $options.loopLead) {
								ForEach(RecordOptions.loopLeads, id: \.beats) { Text("crossfade " + $0.name).tag($0.beats) }
							}
							.labelsHidden()
							.fixedSize()
							.disabled(!options.loop || !(options.sound && canRecordSound))
						}
					}
					.help("Starts recording this much before the bars' downbeat; a video export starts on the downbeat and fades its end into what came before it, so the picture loops without a jump. The sound is exactly the bars long, from the downbeat")
					if options.loop && !(options.sound && canRecordSound) {
						Text("A seamless loop needs Record sound: the sound file keeps the loop's exact length.")
							.font(.caption).foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				Picker("When it ends", selection: $options.whenDone) {
					Text("Do nothing").tag(RecordOptions.WhenDone.nothing)
					Text("Ask to export a video").tag(RecordOptions.WhenDone.ask)
					Text("Export a video").tag(RecordOptions.WhenDone.export)
				}
				Group {	// the video's, for Export a Video
					MovieExportRows(options: Binding(	// the movie's sound, when it's recorded
						get: { var v = options.video; v.hasSound = options.sound && canRecordSound; return v },
						set: { options.video = $0 }), viewSize: viewSize)
					Toggle("Keep the movie after exporting it", isOn: $options.keepMovie)
				}
				.disabled(options.whenDone != .export)
			}
			.padding(4)
		}
	}

	private func count(_ field: some View) -> some View {
		field.labelsHidden().frame(width: 60).multilineTextAlignment(.trailing)
	}
}

/// A recording from Record until it ends: its file and options
struct RecordPlan {
	let url: URL
	let options: RecordOptions
}

/// what a recording waits for before it starts
enum RecordWait {
	case countdown(Date)
	case beat(from: Int, period: Int)
}

/// Ticks while a recording waits to start, or runs for a number of bars
/// (as LaunchClock does for Go)
final class RecordClock {
	static let shared = RecordClock()
	private var timer: Timer?

	func start() {
		guard timer == nil else { return }
		let t = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
			MainActor.assumeIsolated { AppModel.shared.recordTick() }
		}
		RunLoop.main.add(t, forMode: .common)
		timer = t
	}

	func stop() {
		timer?.invalidate()
		timer = nil
	}
}

extension AppModel {
	// MARK: Record Movie (Phase 10.2)

	/// File > Movie > Record Movie (⌘R): records, stops recording, or calls
	/// off a recording waiting to start. Asks for the name and options
	/// unless export options aren't asked for, when it records at once
	/// with the last options, named as Windows names exports
	/// (CMainFrame::OnMovieRecord).
	func toggleRecordMovie() {
		if recordWait != nil {
			cancelRecordWait()
			return
		}
		if movieState.io != .closed {	// if movie is open
			if movieState.io == .writing { engine.recordMovie(toPath: nil) }	// stop recording
			changed()
			return
		}
		var opts = RecordOptions.load(viewSize: engine.viewSize)
		let url: URL?
		if promptingForExport {
			url = recordPanel(&opts)
			if let url {
				WhorldFolders.used(.movies, url)
				opts.save()
			}
		} else {
			// into Documents/Whorld/Movies, where it's there (the user's
			// request, 2026-11-22), as snapshots
			url = makeUniqueExportPath("whm", in: WhorldFolders.existing(.movies))
		}
		guard let url else { return }
		startRecording(RecordPlan(url: url, options: opts))
	}

	/// MIDI and OSC's Record Movie target (Phase 10.4): 1 records, with the
	/// last options and no dialog (named as Windows names exports), 0 stops
	/// or calls off a wait, 2 the other way. A recording started so doesn't
	/// ask to export when it ends (no dialog in a performance); Export a
	/// Video still exports.
	func remoteRecord(_ value: UInt32) {
		let busy = recordWait != nil || movieState.io == .writing
		let on = value == 2 ? !busy : value != 0
		guard on != busy else { return }
		guard on else { return toggleRecordMovie() }	// stops, or calls off the wait
		guard movieState.io == .closed else { return }	// a movie's playing
		var opts = RecordOptions.load(viewSize: engine.viewSize)
		if opts.whenDone == .ask { opts.whenDone = .nothing }
		guard let url = makeUniqueExportPath("whm", in: WhorldFolders.existing(.movies)) else { return }
		startRecording(RecordPlan(url: url, options: opts))
	}

	/// "Whorld 2026-11-28 17.53.20", local time
	static func recordingName(_ date: Date = Date()) -> String {
		let f = DateFormatter()
		f.locale = Locale(identifier: "en_US_POSIX")
		f.dateFormat = "yyyy-MM-dd HH.mm.ss"
		return "Whorld " + f.string(from: date)
	}

	/// The name and options in one dialog: nil if canceled
	private func recordPanel(_ opts: inout RecordOptions) -> URL? {
		let panel = NSSavePanel()
		panel.title = "Record Movie"
		panel.prompt = "Record"
		panel.allowedContentTypes = [.whorldMovie]
		panel.nameFieldStringValue = Self.recordingName() + ".whm"
		panel.directoryURL = WhorldFolders.start(.movies)
		var o = opts
		let viewSize = engine.viewSize
		let hasBeat = CueBeat.now() != nil
		let canRecordSound = WHAudioInput.shared.canRecordSound
		let host = NSHostingView(rootView: AccessoryState(o, onChange: { o = $0 }) {
			RecordOptionsView(options: $0, viewSize: viewSize, hasBeat: hasBeat, canRecordSound: canRecordSound)
		})
		host.frame = NSRect(x: 0, y: 0, width: 460, height: 380)
		panel.accessoryView = host
		guard panel.runModal() == .OK, let url = panel.url else { return nil }
		opts = o
		return url
	}

	/// now, or once the countdown or the beat says so; with no beat, now
	/// (as Go does)
	func startRecording(_ plan: RecordPlan) {
		recordPlan = plan
		switch plan.options.start {
		case .now:
			beginRecording()
		case .countdown:
			recordWait = .countdown(Date().addingTimeInterval(RecordOptions.countdown))
			RecordClock.shared.start()
		case .beat, .bar:
			// the render thread starts it on the frame nearest the beat
			// (2026-11-29: it was this thread's tick, a few ms out)
			guard let b = CueBeat.now() else { return beginRecording() }
			let period = plan.options.start == .beat ? 1 : 4
			beginRecording(every: period)
			recordWait = .beat(from: b.count, period: period)	// until it's writing (movieStateChanged)
		}
		changed()
	}

	func cancelRecordWait() {
		if case .beat = recordWait, let plan = recordPlan {	// the render thread's waiting, the sound armed
			engine.recordMovie(toPath: nil)
			if plan.options.sound {
				let wav = plan.url.deletingPathExtension().appendingPathExtension("wav")
				WHAudioInput.shared.cancelSoundRecording()
				WHAudioInput.shared.whenSoundRecordingEnds { _ in try? FileManager.default.removeItem(at: wav) }
			}
		}
		recordWait = nil
		recordPlan = nil
		RecordClock.shared.stop()
		changed()
	}

	/// the tempo for bars without a beat: Link's, the beat tracker's last,
	/// or 120
	private var recordTempo: Double {
		let link = WHLink.shared
		if link.drivesBeat, link.tempo > 0 { return link.tempo }
		let t = Double(WHAudioInput.shared.reading().tempo)
		return t > 0 ? t : 120
	}

	private func beginRecording(every: Int = 0) {
		guard let plan = recordPlan else { return }
		recordWait = nil
		let o = plan.options
		let path = plan.url.path
		if o.sound {	// Phase 10.3: the sound starts at the first frame (the render thread says when)
			let wav = plan.url.deletingPathExtension().appendingPathExtension("wav")
			if let why = WHAudioInput.shared.startSoundRecording(toPath: wav.path) {
				StripFeed.shared.setReadout("Recording without sound: " + why)
			}
		}
		// all on the render thread, to the frame (2026-11-29): bars are so
		// many frames at the tempo, and their sound exactly that long
		var frames: Int64 = 0, seconds = 0.0, beats = 0.0, lead = 0.0
		switch o.length {
		case .untilStopped: break
		case .seconds: seconds = max(o.seconds, 0.01)
		case .frames: frames = Int64(max(o.frames, 1))
		case .bars:
			beats = Double(max(o.bars, 1) * 4)
			if o.recordsLoop { lead = o.loopLead }	// a seamless loop's lead-in
		}
		engine.recordMovie(toPath: path, frames: frames, seconds: seconds, beats: beats, leadBeats: lead,
			startEvery: Int32(every), tempo: recordTempo)
		RecordClock.shared.stop()
		changed()
	}

	/// RecordClock's tick: starts a recording when its countdown ends (a
	/// beat's wait and a length in bars are the render thread's)
	func recordTick() {
		guard case .countdown(let at) = recordWait else { return RecordClock.shared.stop() }
		if Date() >= at { beginRecording() }
	}

	/// The movie bar's line while recording or waiting to
	func recordingStatus(_ ms: WHMovieState) -> String {
		if let wait = recordWait {
			switch wait {
			case .countdown(let at): return "Recording in \(max(Int((at.timeIntervalSinceNow).rounded(.up)), 1))"
			case .beat(_, let period): return period == 1 ? "Recording on the next beat" : "Recording on the next bar"
			}
		}
		let rate = Double(ms.frameRate)
		let elapsed = rate > 0 ? Double(ms.frame) / rate : 0
		var s = "Recording · " + Self.clock(elapsed)
		if let o = recordPlan?.options {
			switch o.length {
			case .untilStopped: break
			case .seconds: s += " of " + Self.clock(o.seconds)
			case .frames: return s + " · \(ms.frame) of \(o.frames) frames"
			case .bars:
				let bars = max(o.bars, 1)
				let loop = engine.recordLoopFrames, lead = engine.recordLeadFrames
				if loop > 0 {
					if ms.frame < lead {
						s += " · the lead-in, before bar 1"
					} else {
						s += " · bar \(min(Int((ms.frame - lead) * Int64(bars) / loop) + 1, bars)) of \(bars)"
					}
				} else {
					s += " · \(bars) bars"
				}
			}
		}
		return s + " · \(ms.frame) frames"
	}

	static func clock(_ t: Double) -> String {
		let n = Int(t.rounded(.down))
		return String(format: "%d:%02d", n / 60, n % 60)
	}

	/// A recording stopped (by hand, by its length, or at an error, when
	/// the plan's already gone): nothing, the offer, or the export
	func recordingEnded(_ plan: RecordPlan) {
		RecordClock.shared.stop()
		// once its sound is written (moments later), if it has one
		WHAudioInput.shared.whenSoundRecordingEnds { [weak self] error in
			guard let self else { return }
			if let error, error != "Canceled." {
				StripFeed.shared.setReadout("The movie's sound: " + error)
			}
			switch plan.options.whenDone {
			case .nothing: break
			case .ask: self.offerVideoExport(plan.url)
			case .export: self.exportRecording(plan)
			}
		}
	}

	/// Record and export in one go: the movie to a video in the export
	/// folder, with the options chosen in Record (and the movie to the
	/// Trash once it's exported, unless kept)
	private func exportRecording(_ plan: RecordPlan) {
		guard let ms = movieInfo(plan.url, quiet: true) else { return }
		let folder = exportFolder
		var isDir: ObjCBool = false
		guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
			alert("The export folder doesn't exist.", folder.path)
			return
		}
		let url = uniqueVideoURL(in: folder, named: plan.url.deletingPathExtension().lastPathComponent)
		var job = VideoExportJob(movie: plan.url, output: url, options: plan.options.video.forMovie(ms))
		job.trashMovie = !plan.options.keepMovie
		enqueueVideo(job)
	}
}
