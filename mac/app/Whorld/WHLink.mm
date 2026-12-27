// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Ableton Link; see WHLink.h. The only file that includes the Link library
// (and its asio), so their headers stay out of everything else.

#import "WHLink.h"

#define LINK_PLATFORM_MACOSX 1
#include <ableton/Link.hpp>
#include "whorld/BeatTracker.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <memory>
#include <mutex>

namespace {

const double kQuantum = 4;	// beats to a bar: bar lines (and phrases) line up with the session's
// When the last peer goes (a network drop), Link's own timeline carries on
// at the last tempo and phase: the beat keeps going on it this long, while
// Link's networking is restarted every so often (as toggling Enable does;
// a peer that dropped off Wi-Fi was seen not to come back by itself)
const double kHoldSeconds = 30;
const double kRetrySeconds = 10;
const double kGiveUpSeconds = 300;	// then stop retrying (the other app was likely switched off)

double Now()
{
	return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

} // namespace

@implementation WHLink {
	std::unique_ptr<ableton::Link>	_link;
	std::mutex	_offsetMutex;
	double	_oneOffset;		// session beat that is "the one" (Mark Downbeat, or where the session started playing), mod 128
	std::atomic<uint32_t>	_moves;	// nudges so far (ModSources::nBeatMoves)
	int64_t	_startMicros;	// when the session last started playing, as last seen (Start/Stop sync)
	std::atomic<bool>	_enabled;
	std::atomic<bool>	_startStopSync;
	std::atomic<bool>	_followed;
	double	_startSeen;		// when it was seen (Now())
	std::atomic<double>	_lostAt;	// when the last peer went (Now()), 0 if not lost
	NSTimer	*_retryTimer;			// main thread
}

+ (WHLink *)shared
{
	static WHLink	*s;
	static dispatch_once_t	once;
	dispatch_once(&once, ^{ s = [[WHLink alloc] init]; });
	return s;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_oneOffset = 0;
		_moves = 0;
		_startMicros = 0;
		_enabled = false;
		_startStopSync = false;
		_followed = false;
		_startSeen = -1e9;
		_lostAt = 0;
		_link = std::make_unique<ableton::Link>(120.0);	// not joined until enabled
		__weak WHLink	*weakSelf = self;
		auto	notify = [weakSelf] {
			dispatch_async(dispatch_get_main_queue(), ^{
				WHLink	*strong = weakSelf;
				if (strong.changeHandler)
					strong.changeHandler();
			});
		};
		_link->setNumPeersCallback([weakSelf, notify](std::size_t n) {
			dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf peersChanged:n]; });
			notify();
		});
		_link->setTempoCallback([notify](double) { notify(); });
		_link->setStartStopCallback([notify](bool) { notify(); });
	}
	return self;
}

// Main thread: a peer arriving ends a loss; the last one leaving starts one,
// with retries
- (void)peersChanged:(std::size_t)n
{
	if (n > 0) {
		_lostAt = 0;
		[_retryTimer invalidate];
		_retryTimer = nil;
	} else if (_enabled && _lostAt == 0) {
		_lostAt = Now();
		[_retryTimer invalidate];
		__weak WHLink	*weakSelf = self;
		_retryTimer = [NSTimer scheduledTimerWithTimeInterval:kRetrySeconds repeats:YES block:^(NSTimer *t) {
			[weakSelf retry:t];
		}];
	}
}

- (void)retry:(NSTimer *)t
{
	if (!_enabled || _link->numPeers() > 0 || _lostAt == 0 || Now() - _lostAt > kGiveUpSeconds) {
		if (Now() - _lostAt > kGiveUpSeconds) {
			_lostAt = 0;	// given up: "no other Link apps", plainly
			if (_changeHandler)
				_changeHandler();
		}
		[t invalidate];
		if (_retryTimer == t)
			_retryTimer = nil;
		return;
	}
	_link->enable(false);	// restart discovery, as toggling Enable does
	_link->enable(true);
}

/// Lost peers, still keeping the beat on Link's own timeline
- (BOOL)reconnecting
{
	double	fLost = _lostAt.load();
	return _enabled && _link->numPeers() == 0 && fLost > 0;
}

- (BOOL)enabled { return _enabled.load(); }

- (void)setEnabled:(BOOL)enabled
{
	_enabled = enabled;
	_lostAt = 0;	// a fresh start: nothing lost
	[_retryTimer invalidate];
	_retryTimer = nil;
	_link->enable(enabled);
	if (_changeHandler)
		_changeHandler();
}

- (BOOL)followed { return _followed.load(); }
- (void)setFollowed:(BOOL)followed { _followed = followed; }

- (BOOL)startStopSync { return _startStopSync.load(); }

- (void)setStartStopSync:(BOOL)sync
{
	_startStopSync = sync;
	_link->enableStartStopSync(sync);
	if (_changeHandler)
		_changeHandler();
}

- (NSInteger)peers { return _enabled ? static_cast<NSInteger>(_link->numPeers()) : 0; }
- (double)tempo { return _link->captureAppSessionState().tempo(); }
- (BOOL)playing { return _link->captureAppSessionState().isPlaying(); }
- (BOOL)drivesBeat
{
	if (!_enabled || !_followed)
		return NO;
	if (_link->numPeers() > 0)
		return YES;
	double	fLost = _lostAt.load();
	return fLost > 0 && Now() - fLost < kHoldSeconds;	// keeping the beat while reconnecting
}

// The session's beat as of now, shifted so the one (Mark Downbeat) is 0;
// false when there's no beat (not driving, or stopped with Start/Stop sync).
- (bool)readBeat:(double&)position tempo:(double&)tempo
{
	if (!self.drivesBeat)
		return false;
	auto	state = _link->captureAppSessionState();
	tempo = state.tempo();
	if (_startStopSync && !state.isPlaying())
		return false;
	double	fOne;
	{
		std::lock_guard<std::mutex>	lock(_offsetMutex);
		// Link keeps apps together within a bar, but each counts bars on its
		// own timeline; with Start/Stop sync, the beat where the session
		// started playing (Live's Play) is the one, so phrases count from it
		if (_startStopSync && state.isPlaying()) {
			int64_t	nStart = state.timeForIsPlaying().count();
			if (nStart != _startMicros) {
				_startMicros = nStart;
				_startSeen = Now();
				double	fStart = state.beatAtTime(state.timeForIsPlaying(), kQuantum);
				_oneOffset = std::fmod(std::round(fStart / kQuantum) * kQuantum, 128.0);
			}
		}
		fOne = _oneOffset;
	}
	position = state.beatAtTime(_link->clock().micros(), kQuantum) - fOne;
	return true;
}

- (BOOL)beatPosition:(double *)position
{
	double	pos = 0, tempo = 0;
	bool	b = [self readBeat:pos tempo:tempo];
	if (position)
		*position = pos;
	return b;
}

- (BOOL)hasBeat
{
	return self.peers > 0 && (!_startStopSync || self.playing);
}

- (void)markDownbeat
{
	if (self.drivesBeat)
		[self markOne];
}

- (double)markOne
{
	auto	state = _link->captureAppSessionState();
	double	fBeat = state.beatAtTime(_link->clock().micros(), kQuantum);
	double	fSince = (fBeat - std::floor(fBeat)) * 60 / state.tempo();	// seconds since the last beat
	std::lock_guard<std::mutex>	lock(_offsetMutex);
	// the next session beat becomes the one, or the last if it was less
	// than 100 ms ago, as the tracker's (whorld::BeatTracker::
	// kMarkGraceSeconds; the user's request, 2026-12-09: was the nearest);
	// only its place within the 32-bar phrase matters
	double	fOne = fSince < whorld::BeatTracker::kMarkGraceSeconds ? std::floor(fBeat) : std::ceil(fBeat);
	_oneOffset = std::fmod(fOne, 128.0);
	// a start (Start/Stop sync) not read yet, as Link wasn't followed: this one counts instead
	if (_startStopSync && state.isPlaying())
		_startMicros = state.timeForIsPlaying().count();
	return fBeat - fOne;
}

- (void)resetBars
{
	if (!self.drivesBeat)
		return;
	double	fBeat = _link->captureAppSessionState().beatAtTime(_link->clock().micros(), kQuantum);
	std::lock_guard<std::mutex>	lock(_offsetMutex);
	// the nearest bar (as counted from the one) becomes bar 1: the one moves
	// by whole bars, so the beat within the bar stays
	double	fPos = fBeat - _oneOffset;
	double	fBar = std::round(fPos / kQuantum) * kQuantum;
	_oneOffset = std::fmod(std::fmod(_oneOffset + fBar, 128.0) + 128.0, 128.0);
}

- (void)nudgeBars:(NSInteger)bars
{
	if (!self.drivesBeat)
		return;
	std::lock_guard<std::mutex>	lock(_offsetMutex);
	// a bar on: the one a bar earlier (positions count from it)
	_oneOffset = std::fmod(std::fmod(_oneOffset - static_cast<double>(bars) * kQuantum, 128.0) + 128.0, 128.0);
	_moves++;
}

- (double)alignCount:(double)count position:(double)position
{
	std::lock_guard<std::mutex>	lock(_offsetMutex);
	if (_startStopSync && Now() - _startSeen < 1)
		return position;	// counted from where the session has just started playing
	double	fBars = std::round((count - position) / kQuantum);
	double	fOne = std::fmod(std::fmod(_oneOffset - fBars * kQuantum, 128.0) + 128.0, 128.0);
	position += _oneOffset - fOne;
	_oneOffset = fOne;
	return position;
}

- (uint32_t)moves
{
	return _moves;
}

@end

bool WHLinkRead(whorld::ModSources& sources)
{
	WHLink	*link = [WHLink shared];
	if (!link.drivesBeat)
		return false;
	double	pos = 0, tempo = 0;
	sources.bBeat = [link readBeat:pos tempo:tempo];
	sources.fBeatPos = pos;
	sources.fTempo = tempo;
	sources.nBeatMoves = [link moves] + 0x80000000u;	// apart from the tracker's: a change of driver is a move too
	return true;
}
