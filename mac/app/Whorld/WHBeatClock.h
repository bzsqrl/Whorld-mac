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
// bars, recordings in bars, Go on the beat. Ableton Link sets it while it
// drives the beat; with Follow the Music, so does the beat Whorld hears;
// otherwise (Manual, or no beat heard) it keeps its own, tapped or typed.
// Counted as Link's is: a running beat, and where the one is in it.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WHBeatClock : NSObject
@property (class, readonly) WHBeatClock *shared;
/// BPM, kept in the settings (Beat_fTapTempo); a change keeps the beat's
/// place. Setting it leaves Follow the Music as it is (the user's
/// request, 2026-12-18: only choosing Manual turns it off): with it on and
/// no beat heard, the Tempo holds until the music's beat is heard.
@property (nonatomic) double tempo;
/// Follow the Music (Beat_bFollowMusic, on by default): the beat Whorld hears
/// sets the Tempo; off (Manual), it's ignored. Link sets it either way.
@property (nonatomic) BOOL followsMusic;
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
/// The clock drove the beat on the last frame: neither Link nor (with
/// Follow the Music) the beat heard
@property (readonly) BOOL drivesBeat;
/// A tap: the beat lines up with it, and two or more taps in a row (each
/// within 2 seconds of the last) set the tempo from their spacing. Follow
/// the Music stays as it is (the user's request, 2026-12-18): with it on
/// and no beat heard, the Tempo is tapped, and the music sets it again once
/// its beat is heard
- (void)tap;
/// beats since the one (main thread, for the meter and the bar)
- (double)beatPosition;
/// The next beat is "the one", 1.1, or the last if it was less than 100 ms ago.
- (void)markDownbeat;
/// The nearest bar becomes bar 1, keeping the beat within the bar
- (void)resetBars;
/// The count moved by whole beats, or half beats (moves, which rows don't fire on)
- (void)nudgeBeats:(NSInteger)beats;
- (void)shiftHalfBeats:(NSInteger)halves;
/// Called on the main thread when the tempo is set by hand, Follow changes,
/// or whether it drives the beat or follows
@property (nonatomic, copy, nullable) void (^changeHandler)(void);
@end

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
#include "whorld/Modulation.h"
// After WHAudioInputRead and WHLinkRead: with Link driving the beat, or the
// tracker's beat and Follow the Music, follows that beat and returns false
// (no beat while Link is stopped); otherwise sets the sources' beat to the
// clock's (as of now), the tracker's ignored, and returns true. Any thread.
// Notes which, for drivesBeat. Any thread.
bool WHBeatClockRead(whorld::ModSources& sources);
// Beat Offset in seconds (any thread)
double WHBeatClockOffset();
// Live Offset in beats, and its jumps' count (any thread)
double WHBeatClockLiveOffset(uint32_t& nJumps);
#endif
