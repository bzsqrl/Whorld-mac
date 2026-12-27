// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Ableton Link (new in the Mac port; AUDIO_PLAN.md, Phase 9.6): the session's
// tempo, beat and bars, from Ableton Live or any Link app on the network.
// While the session has peers, Link drives the beat-based modulation sources
// (Beat, Bar ... 32-Bar) in place of the beat tracker. Uses Ableton's Link
// library (GPLv2 or later; mac/third_party/link).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WHLink : NSObject
@property (class, readonly) WHLink *shared;
@property (nonatomic) BOOL enabled;			// joins the session on the network
@property (nonatomic) BOOL startStopSync;	// beats only while the session plays
@property (readonly) NSInteger peers;		// other Link apps in the session
@property (readonly) double tempo;			// the session's, BPM
@property (readonly) BOOL playing;			// the session's transport (with Start/Stop sync)
/// Link is the beat source chosen (WHBeatClock.source, 2026-12-23). In
/// Manual or Beat Sync it can stay connected, its beat left alone
@property (nonatomic) BOOL followed;
/// Link drives the beat now (followed, with peers, or lately: see reconnecting)
@property (readonly) BOOL drivesBeat;
/// The last peer went (a network drop): the beat keeps going on Link's own
/// timeline for up to 30 s, and Link's networking restarts every 10 s,
/// until a peer is back
@property (readonly) BOOL reconnecting;
/// beats since the one, and whether there's a beat now (main thread, for the meter)
- (BOOL)beatPosition:(double *)position;
/// The next beat is "the one", 1.1, or the last if it was less than 100 ms ago.
- (void)markDownbeat;
/// markDownbeat without following Link yet: for Reset to 1.1 as it's about to be
/// followed (Audio > Follow the Beat When Turned On). Returns the beat's place in the new count.
- (double)markOne;
/// Other apps are there and there's a beat now, followed or not
@property (readonly) BOOL hasBeat;
// The nearest bar becomes bar 1, keeping the beat within the bar
- (void)resetBars;
/// The count moved by whole bars (Link's beat within the bar is the
/// session's, so not by beats): a move, which rows don't fire on
- (void)nudgeBars:(NSInteger)bars;
/// Link followed again after another beat: its count moved by whole bars to
/// go on from `count` as near as it can (the beat within the bar is the
/// session's), unless the session has just started playing (Start/Stop
/// sync), which is the one. Returns `position` in the count moved.
- (double)alignCount:(double)count position:(double)position;
/// nudges so far (any thread)
- (uint32_t)moves;
/// Called on the main thread when peers, tempo or the transport change.
@property (nonatomic, copy, nullable) void (^changeHandler)(void);
@end

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
#include "whorld/Modulation.h"
// While Link drives the beat, sets the sources' beat position and tempo (as
// of now; no beat while stopped with Start/Stop sync) and returns true;
// otherwise leaves them and returns false. Any thread; not realtime-safe.
bool WHLinkRead(whorld::ModSources& sources);
#endif
