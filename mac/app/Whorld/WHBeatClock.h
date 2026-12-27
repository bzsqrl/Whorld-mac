// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// The Tempo (new in the Mac port, the user's requests, 2026-12-17): one
// beat clock for the app, always running, which everything timed in beats
// follows: Tempo Modulation (Beat, Bar ... 32-Bar, the Beat LFO, the
// oscillators locked to the beat), Origin Random, Auto Advance in beats and
// bars, recordings in bars, Go on the beat. It has one source (the user's
// design, 2026-12-23): Ableton Link, the beat Whorld hears (Beat Sync), or
// none (Manual). While the source gives no beat it keeps its own, tapped or
// typed, and never turns to the other source.
// Counted as Link's is: a running beat, and where the one is in it.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Where the beat comes from (the numbers are OSC's /w/tempo/source)
typedef NS_ENUM(NSInteger, WHBeatSource) {
	WHBeatSourceManual = 0,	// Whorld's own, tapped or typed
	WHBeatSourceSync = 1,	// Beat Sync: the beat Whorld hears
	WHBeatSourceLink = 2,	// Ableton Link
};

@interface WHBeatClock : NSObject
@property (class, readonly) WHBeatClock *shared;
/// BPM, kept in the settings (Beat_fTapTempo); a change keeps the beat's
/// place. Setting it leaves the source as it is (the user's request,
/// 2026-12-18): with no beat from it, the Tempo holds until there is one.
@property (nonatomic) double tempo;
/// The beat's source, kept in the settings (Beat_sSource; Beat Sync at
/// first). Until 2026-12-23 Link and Beat Sync were separate switches
/// (Link_bEnabled, Beat_bFollowMusic), Link first: read so once. Choosing
/// Link doesn't join its network (TapTempoFeed.setSource does)
@property (nonatomic) WHBeatSource source;
/// Link or Beat Sync, the last one chosen: what Manual goes back to
/// (Beat_sLastSource). Set on its own in Manual, to pick the next
@property (nonatomic) WHBeatSource lastSource;
/// The Tempo doubled (1) or halved (-1), the place in the count since the
/// one kept; for Whorld's own beat (WHAudioInput scales the one it hears)
- (void)scaleTempo:(NSInteger)octave;
/// Pitch Bend (the user's design, 2026-12-17): while not 1, the beat runs
/// at the Tempo times this (1.04: 4% faster), leaving the Tempo as it is,
/// so letting go leaves the beat earlier or later. Only while the clock
/// drives the beat (the Key Map's Pitch Bend keys check drivesBeat).
@property (nonatomic) double bend;
/// Beat Offset (the user's request, 2026-12-18): milliseconds, -300 to 300,
/// kept in the settings (Beat_fOffsetMs). Everything on the beat in the
/// picture comes this much early (negative) or late: Tempo Modulation's
/// rows (added to their own Offset), Origin Random, Auto Advance, Go on the
/// beat, and the beat as the Perform Bar and the meter show it. For the
/// picture's delay to the screen (a projector, say). Not recordings, nor
/// taps and Reset to 1.1, which go by the beat as it's heard.
@property (nonatomic) double offsetMs;
/// A beat position (beats since the one) at `tempo` moved by Beat Offset,
/// as the picture has it: ahead for a negative offset (main thread)
- (double)shifted:(double)position tempo:(double)tempo;
/// Live Offset (the user's design, 2026-12-18): beats, -0.5 to 0.5, later
/// positive, added to Beat Offset; moved in performance by the beat keys
/// while the music or Link sets the beat (bent, stepped, Tap to Align),
/// back to 0 with both bend keys at once. Not saved. Setting it is a jump.
@property (nonatomic) double liveOffset;
/// Live Offset moves at this many beats a second (a bend; 0 stops it)
- (void)bendLive:(double)beatsPerSecond;
/// Live Offset's jumps so far (the engine takes a jump as a move)
@property (readonly) uint32_t liveJumps;
/// Live Offset jumps by beats; returns where it is now
- (double)moveLiveBy:(double)beats;
/// Tap to Align: a tap at this beat position (the beat as heard, moved by
/// Beat Offset only); Live Offset jumps so the beat lands on the run of
/// taps' average place. Returns the taps in the run.
- (NSInteger)alignTap:(double)position;
/// The music or Link sets the Tempo now (on the last frame)
@property (readonly) BOOL following;
@property (class, readonly) double minTempo, maxTempo;
/// The clock drove the beat on the last frame: Manual, or no beat from the source
@property (readonly) BOOL drivesBeat;
/// A tap: the beat lines up with it, and two or more taps in a row (each
/// within 2 seconds of the last) set the tempo from their spacing. The
/// source stays as it is (the user's request, 2026-12-18): it sets the
/// Tempo again once it has a beat
- (void)tap;
/// beats since the one (main thread, for the meter and the bar)
- (double)beatPosition;
/// The next beat is "the one", 1.1, or the last if it was less than 100 ms ago.
- (void)markDownbeat;
/// The count and the tempo of a source about to be followed (a move), so that
/// it's followed at this place in the count: just before the source is set
- (void)takeCount:(double)position tempo:(double)tempo;
/// The nearest bar becomes bar 1, keeping the beat within the bar
- (void)resetBars;
/// The count moved by whole beats, or half beats (moves, which rows don't fire on)
- (void)nudgeBeats:(NSInteger)beats;
- (void)shiftHalfBeats:(NSInteger)halves;
/// Called on the main thread when the tempo is set by hand, the source changes,
/// or whether it drives the beat or follows
@property (nonatomic, copy, nullable) void (^changeHandler)(void);
@end

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
#include "whorld/Modulation.h"
// After WHAudioInputRead and WHLinkRead: with a beat from the source chosen
// (Link's, or the tracker's with Beat Sync), follows it and returns false
// (no beat while Link is stopped); otherwise sets the sources' beat to the
// clock's (as of now), the tracker's ignored, and returns true. Any thread.
// Notes which, for drivesBeat. Any thread.
bool WHBeatClockRead(whorld::ModSources& sources);
// Beat Offset in seconds (any thread)
double WHBeatClockOffset();
// Live Offset in beats, and its jumps' count (any thread)
double WHBeatClockLiveOffset(uint32_t& nJumps);
#endif
