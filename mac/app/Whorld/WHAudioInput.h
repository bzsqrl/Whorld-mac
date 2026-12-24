// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Audio input for modulation (new in the Mac port; AUDIO_PLAN.md, Phases
// 9.3 and 9.8). A Core Audio input device's chosen channels, or (macOS
// 14.2 and later) the sound of an app or of everything the Mac plays, through
// a process tap, mixed to mono, go
// through the AudioAnalyzer on a thread of their own; the render thread
// reads the latest results each frame (WHAudioInputRead), and the
// Modulation window's meter reads them too (reading).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// An audio device with inputs.
@interface WHAudioDevice : NSObject
@property (readonly) NSString *uid;
@property (readonly) NSString *name;
@property (readonly) NSInteger channels;	// input channels
@end

/// An app that uses sound, for a process tap (macOS 14.2 and later).
@interface WHAudioApp : NSObject
@property (readonly) NSString *bundleID;
@property (readonly) NSString *name;
@property (readonly) BOOL playing;	// sending sound now
@end

typedef NS_ENUM(NSInteger, WHAudioState) {
	WHAudioStateOff,			// no device chosen
	WHAudioStateRunning,
	WHAudioStateWaitingForPermission,
	WHAudioStateDenied,			// microphone access is off for Whorld
	WHAudioStateUnavailable,	// the device is gone or wouldn't start
};

/// The analysis as the meter shows it; values 0 to 1 except as noted.
typedef struct {
	float	level, bass, lowMid, highMid, treble, brightness;
	float	levelDb;	// relative to a full-scale sine
	uint32_t	hits, kicks, hats, beats;	// counts so far
	float	tempo;		// the beat tracker's, BPM (0 until found)
	BOOL	beatLocked;	// the tracker has the beat
	int		beatInBar;	// 0 to 3 (-1 before the first beat)
	int		barInPhrase;	// 0 to 31
	double	beatPos;	// the tracker's beats since the one, as of now (while beatLocked)
} WHAudioReading;

@interface WHAudioInput : NSObject
@property (class, readonly) WHAudioInput *shared;
/// Devices with inputs, by name.
@property (class, readonly) NSArray<WHAudioDevice *> *devices;
/// The system's default input device, if any.
@property (class, readonly, nullable) WHAudioDevice *defaultDevice;
/// Whether this Mac can hear apps directly (process taps: macOS 14.2)
@property (class, readonly) BOOL tapsAvailable;
/// Apps using sound now (helpers count as their app), playing ones first
@property (class, readonly) NSArray<WHAudioApp *> *apps;
/// An app's name from its bundle ID, running or not
+ (NSString *)appName:(NSString *)bundleID;

/// Chooses the input: "" for none, "default" for the system's default
/// input (following changes to it), a device's uid, "tap:all" for everything
/// the Mac plays, or "tap:app:" and a bundle ID for an app's sound (taps:
/// all channels, and no microphone permission; System Audio Recording's
/// instead). Channels: count 0
/// mixes all of them; otherwise channels first..first+count-1 (0-based),
/// mixed. Asks for microphone access if needed. Main thread.
- (void)selectDevice:(NSString *)uid channelFirst:(NSInteger)first count:(NSInteger)count;
@property (readonly) NSString *selectedUID;
@property (readonly) WHAudioState state;
/// What's running ("MacBook Pro Microphone · 1 channel · 44.1 kHz") or
/// what's wrong, for the status line.
@property (readonly) NSString *statusText;
/// The running device's input channel count (0 when not running).
@property (readonly) NSInteger runningChannels;

// analysis settings (AudioAnalyzer::Settings)
@property (nonatomic) double gainDb;
@property (nonatomic) double rangeDb;	// level and bands read 0 this far below the top (0 dB, or the recent peak with auto-level)
@property (nonatomic) BOOL autoLevel;
@property (nonatomic) double hitThreshold;	// higher: fewer, stronger hits

/// Called on the main thread when the state, the device list or the
/// running device changes.
@property (nonatomic, copy, nullable) void (^changeHandler)(void);

/// The latest analysis, for the meter. Main thread.
- (WHAudioReading)reading;
/// The next beat is "the one", 1.1, or the last if it was less than 100 ms
/// ago; before the beat is found, counted from now once it is
/// (BeatTracker::MarkDownbeat).
- (void)markDownbeat;
/// The bar nearest now is bar 1, keeping the beat (BeatTracker::ResetBars).
- (void)resetBars;
/// The count moved by whole beats, the beat kept (BeatTracker::NudgeBeats).
- (void)nudgeBeats:(NSInteger)beats;
/// The count moved by whole beats, even just after the beat is found
/// (BeatTracker::AlignBeats): the Tempo's count, carried on through a break,
/// continued (WHBeatClock). Any thread.
- (void)alignBeats:(int64_t)beats;
/// The beat itself half a beat later, or back (BeatTracker::ShiftHalfBeat).
- (void)shiftHalfBeat;
/// Half Beat Back (-1) or Forward (+1), as steps (BeatTracker::ShiftHalfBeats).
- (void)shiftHalfBeats:(NSInteger)halves;
/// The beat heard taken at twice the tempo (1) or half (-1), and held there
/// (BeatTracker::ScaleTempo); and whether it can be, from a tempo
- (void)scaleTempo:(NSInteger)octave;
+ (BOOL)canScaleTempo:(double)tempo octave:(NSInteger)octave;

// A movie's sound (PORT_PLAN Phase 10.3): the input's first two chosen
// channels (one: on both sides), raw, into a 24-bit WAV, from the movie's
// first frame to its end (the times WHAudioInputMovieStarted and Stopped
// give). Main thread.
@property (readonly) BOOL canRecordSound;	// the input is running
// Creates the file and waits for the movie's times: nil, or why it can't.
- (nullable NSString *)startSoundRecordingToPath:(NSString *)path;
// The block runs on the main thread once the file is finished (at once
// if there's none); its error is nil on success.
- (void)whenSoundRecordingEnds:(void (^)(NSString * _Nullable error))block;
- (void)cancelSoundRecording;
// Seamless loops (2026-12-16): the last `seconds` of the input's sound are
// kept while not recording (0: none), so a recording's sound can start
// that much before its first frame (recordMovieToPath's preRoll).
- (void)setSoundAhead:(double)seconds;
@end

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
#include "whorld/Modulation.h"
// The latest analysis as modulation sources, for the render thread (one
// reader; lock-free). Silence (and unchanged hit counts) when no input runs.
void WHAudioInputRead(whorld::ModSources& sources);
// The render thread: the movie's first frame was drawn at this host time
// (mach_absolute_time), and it ends at this one (the first plus its frames)
void WHAudioInputMovieStarted(uint64_t nHostTime);
void WHAudioInputMovieStopped(uint64_t nHostTime);
#endif
