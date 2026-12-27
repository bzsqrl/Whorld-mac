// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#import "WHBeatClock.h"
#import "WHLink.h"
#import "WHAudioInput.h"
#include "whorld/BeatTracker.h"
#include <QuartzCore/QuartzCore.h>
#include <atomic>
#include <cmath>
#include <mutex>
#include <vector>

static NSString *const kTempoKey = @"Beat_fTapTempo";
static NSString *const kSourceKey = @"Beat_sSource", *const kLastSourceKey = @"Beat_sLastSource";
static NSString *const kOldFollowKey = @"Beat_bFollowMusic", *const kOldLinkKey = @"Link_bEnabled";	// before 2026-12-23
static NSString *const kSourceNames[] = {@"manual", @"sync", @"link"};	// WHBeatSource
static NSString *const kOffsetKey = @"Beat_fOffsetMs";
static const double kMaxOffsetMs = 300;
static const double kDefaultTempo = 120, kMinTempo = 20, kMaxTempo = 300;
static const double kTapGap = 2.0;	// seconds: a longer pause starts a new run of taps
static const size_t kTapsKept = 8;
static const double kMaxLive = 0.5;	// Live Offset's reach, beats either way

// who drives the beat
enum { kOwn, kHeard, kLink, kLinkStopped };

@implementation WHBeatClock {
	std::mutex	_mutex;
	double	_tempo;			// BPM
	double	_bend;			// Pitch Bend: the beat runs at _tempo * _bend
	double	_baseBeat;		// the running beat at _baseTime
	double	_baseTime;		// CACurrentMediaTime
	double	_one;			// where the one is in the running beat
	std::vector<double>	_taps;	// the last run's times
	std::atomic<uint32_t>	_moves;
	std::atomic<bool>	_driving;
	std::atomic<bool>	_following;
	std::atomic<int>	_source;		// WHBeatSource
	std::atomic<int>	_lastSource;
	int		_driver;		// who drove the beat on the last frame (render thread): kOwn...
	std::atomic<double>	_offsetMs;	// Beat Offset
	// the beat found again after the Tempo carried on (2026-12-18): the
	// tracker's count is moved on by _align beats to go on from the Tempo's;
	// until it has (its moves count past _alignMoves), the beat read here is
	// moved on by as much (render thread)
	int64_t		_align;
	uint32_t	_alignMoves;
	// Live Offset (2026-12-18), beats, later positive: _liveBase at
	// _liveSince, moving at _liveRate beats a second while bent (mutex);
	// _liveJumps counts its jumps (a step, Tap to Align, back to 0)
	double	_liveBase, _liveRate, _liveSince;
	std::atomic<uint32_t>	_liveJumps;
	std::vector<double>	_alignTaps;	// Tap to Align's run: each tap's place, beats from the nearest beat
	double	_alignLast;	// its last tap's time
}

+ (WHBeatClock *)shared
{
	static WHBeatClock	*clock;
	static dispatch_once_t	once;
	dispatch_once(&once, ^{ clock = [[WHBeatClock alloc] init]; });
	return clock;
}

+ (double)minTempo { return kMinTempo; }
+ (double)maxTempo { return kMaxTempo; }

- (instancetype)init
{
	if ((self = [super init])) {
		double	t = [NSUserDefaults.standardUserDefaults doubleForKey:kTempoKey];
		_tempo = t >= kMinTempo && t <= kMaxTempo ? t : kDefaultTempo;
		_baseTime = CACurrentMediaTime();
		_baseBeat = 0;
		_bend = 1;
		_one = 0;	// 1.1 at launch
		_moves = 0;
		_driving = false;
		_following = false;
		_driver = kOwn;
		NSUserDefaults	*d = NSUserDefaults.standardUserDefaults;
		int	nSource = [WHBeatClock sourceNamed:[d stringForKey:kSourceKey]];
		if (nSource < 0) {	// the two switches before, Link first, as it was
			id	f = [d objectForKey:kOldFollowKey];
			nSource = [d boolForKey:kOldLinkKey] ? WHBeatSourceLink
				: !f || [f boolValue] ? WHBeatSourceSync : WHBeatSourceManual;
		}
		_source = nSource;
		int	nLast = [WHBeatClock sourceNamed:[d stringForKey:kLastSourceKey]];
		_lastSource = nSource != WHBeatSourceManual ? nSource : nLast > 0 ? nLast : WHBeatSourceSync;
		[WHLink shared].followed = nSource == WHBeatSourceLink;
		double	o = [NSUserDefaults.standardUserDefaults doubleForKey:kOffsetKey];
		_offsetMs = std::isfinite(o) ? std::min(std::max(o, -kMaxOffsetMs), kMaxOffsetMs) : 0;
		_align = 0;
		_alignMoves = 0;
		_liveBase = _liveRate = 0;
		_liveSince = _baseTime;
		_liveJumps = 0;
		_alignLast = -1e9;
	}
	return self;
}

// the running beat at time t (mutex held)
- (double)beatAt:(double)t { return _baseBeat + (t - _baseTime) * _tempo * _bend / 60; }

- (double)offsetMs { return _offsetMs; }

- (void)setOffsetMs:(double)ms
{
	double	v = std::isfinite(ms) ? std::min(std::max(std::round(ms), -kMaxOffsetMs), kMaxOffsetMs) : 0;
	if (v == _offsetMs)
		return;
	_offsetMs = v;
	[NSUserDefaults.standardUserDefaults setDouble:v forKey:kOffsetKey];
	[self changed];
}

- (double)shifted:(double)position tempo:(double)tempo
{
	return position - _offsetMs / 1000 * tempo / 60 - self.liveOffset;
}

// Live Offset at time t (mutex held): where it was, moved on while bent, within its reach
- (double)liveAt:(double)t
{
	return std::min(std::max(_liveBase + _liveRate * (t - _liveSince), -kMaxLive), kMaxLive);
}

- (double)liveOffset
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return [self liveAt:CACurrentMediaTime()];
}

- (uint32_t)liveJumps { return _liveJumps; }

- (void)bendLive:(double)beatsPerSecond
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		double	now = CACurrentMediaTime();
		_liveBase = [self liveAt:now];
		_liveSince = now;
		_liveRate = std::isfinite(beatsPerSecond) ? beatsPerSecond : 0;
	}
	[self changed];
}

// a jump (mutex held)
- (void)jumpLiveTo:(double)beats
{
	double	now = CACurrentMediaTime();
	_liveBase = std::min(std::max(std::isfinite(beats) ? beats : 0, -kMaxLive), kMaxLive);
	_liveSince = now;
	_liveRate = 0;
	_liveJumps++;
}

- (void)setLiveOffset:(double)beats
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		[self jumpLiveTo:beats];
		_alignTaps.clear();
	}
	[self changed];
}

- (double)moveLiveBy:(double)beats
{
	double	v;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		[self jumpLiveTo:[self liveAt:CACurrentMediaTime()] + beats];
		v = _liveBase;
	}
	[self changed];
	return v;
}

- (NSInteger)alignTap:(double)position
{
	NSInteger	n;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		double	now = CACurrentMediaTime();
		if (now - _alignLast > kTapGap)
			_alignTaps.clear();
		_alignLast = now;
		_alignTaps.push_back(position - std::round(position));	// beats from the nearest beat
		if (_alignTaps.size() > kTapsKept)
			_alignTaps.erase(_alignTaps.begin());
		// the taps' average place, as angles (a tap just before a beat and
		// one just after average to the beat, not to half a beat)
		double	fSin = 0, fCos = 0;
		for (double f : _alignTaps) {
			fSin += std::sin(2 * M_PI * f);
			fCos += std::cos(2 * M_PI * f);
		}
		double	fMean = std::atan2(fSin, fCos) / (2 * M_PI);	// -0.5 to 0.5
		[self jumpLiveTo:fMean];
		n = static_cast<NSInteger>(_alignTaps.size());
	}
	[self changed];
	return n;
}

- (double)bend
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _bend;
}

- (void)setBend:(double)bend
{
	std::lock_guard<std::mutex>	lock(_mutex);
	double	now = CACurrentMediaTime();
	_baseBeat = [self beatAt:now];	// the beat goes on from where it is, at the new rate
	_baseTime = now;
	_bend = std::min(std::max(bend, 0.5), 2.0);
}

- (double)tempo
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _tempo;
}

- (void)setTempoLocked:(double)tempo at:(double)now
{
	_baseBeat = [self beatAt:now];	// the beat goes on from where it is
	_baseTime = now;
	_tempo = std::min(std::max(tempo, kMinTempo), kMaxTempo);
}

- (void)setTempo:(double)tempo
{
	double	t;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		[self setTempoLocked:tempo at:CACurrentMediaTime()];
		t = _tempo;
	}
	[NSUserDefaults.standardUserDefaults setDouble:t forKey:kTempoKey];
	[self changed];	// the source as it is (2026-12-18)
}

+ (int)sourceNamed:(NSString *)name
{
	for (int i = 0; i < 3; i++) {
		if ([name isEqualToString:kSourceNames[i]])
			return i;
	}
	return -1;
}

- (WHBeatSource)source { return static_cast<WHBeatSource>(_source.load()); }
- (WHBeatSource)lastSource { return static_cast<WHBeatSource>(_lastSource.load()); }
- (BOOL)following { return _following; }

- (void)setSource:(WHBeatSource)source
{
	if (source < WHBeatSourceManual || source > WHBeatSourceLink)
		return;
	_source = static_cast<int>(source);
	[WHLink shared].followed = source == WHBeatSourceLink;
	[NSUserDefaults.standardUserDefaults setObject:kSourceNames[source] forKey:kSourceKey];
	if (source != WHBeatSourceManual)
		self.lastSource = source;
	[self changed];
}

- (void)setLastSource:(WHBeatSource)source
{
	if (source != WHBeatSourceSync && source != WHBeatSourceLink)
		return;
	_lastSource = static_cast<int>(source);
	[NSUserDefaults.standardUserDefaults setObject:kSourceNames[source] forKey:kLastSourceKey];
	[self changed];
}

- (void)scaleTempo:(NSInteger)octave
{
	double	t;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		double	r = octave > 0 ? 2 : 0.5;
		if (octave == 0 || _tempo * r < kMinTempo || _tempo * r > kMaxTempo)
			return;
		double	now = CACurrentMediaTime();
		double	fPos = ([self beatAt:now] - _one) * r;	// the same place since the one
		[self setTempoLocked:_tempo * r at:now];
		_baseBeat = fPos;
		_one = 0;
		_taps.clear();
		t = _tempo;
	}
	_moves++;
	[NSUserDefaults.standardUserDefaults setDouble:t forKey:kTempoKey];
	[self changed];
}

// a tap: the source as it is (only choosing another changes it, 2026-12-18)
- (void)tap
{
	double	now = CACurrentMediaTime(), t;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		if (_taps.empty() || now - _taps.back() > kTapGap)
			_taps.clear();
		_taps.push_back(now);
		if (_taps.size() > kTapsKept)
			_taps.erase(_taps.begin());
		if (_taps.size() >= 2) {	// the average spacing, to a tenth of a BPM
			double	fGap = (_taps.back() - _taps.front()) / (_taps.size() - 1);
			[self setTempoLocked:std::round(600 / fGap) / 10 at:now];
		}
		// the beat on the tap: the nearest beat moves to it (a move)
		double	fPos = [self beatAt:now] - _one;
		_one += fPos - std::round(fPos);
		t = _tempo;
	}
	_moves++;
	[NSUserDefaults.standardUserDefaults setDouble:t forKey:kTempoKey];
	[self changed];
}

- (double)beatPosition
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return [self beatAt:CACurrentMediaTime()] - _one;
}

- (BOOL)drivesBeat { return _driving; }

- (void)markDownbeat
{
	std::lock_guard<std::mutex>	lock(_mutex);
	double	fBeat = [self beatAt:CACurrentMediaTime()];
	double	fSince = (fBeat - std::floor(fBeat)) * 60 / (_tempo * _bend);	// seconds since the last beat
	// as Link's and the tracker's: the next beat, or the last within 100 ms
	_one = fSince < whorld::BeatTracker::kMarkGraceSeconds ? std::floor(fBeat) : std::ceil(fBeat);
}

- (void)takeCount:(double)position tempo:(double)tempo
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		[self setTempoLocked:tempo at:CACurrentMediaTime()];
		_baseBeat = position;
		_one = 0;
		_taps.clear();
	}
	_moves++;
}

- (void)resetBars
{
	std::lock_guard<std::mutex>	lock(_mutex);
	double	fPos = [self beatAt:CACurrentMediaTime()] - _one;
	_one += std::round(fPos / 4) * 4;	// the nearest bar is bar 1; the beat within it stays
}

- (void)nudgeBeats:(NSInteger)beats
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_one -= static_cast<double>(beats);	// a beat on: the one a beat earlier
	}
	_moves++;
}

- (void)shiftHalfBeats:(NSInteger)halves
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_one -= 0.5 * static_cast<double>(halves);
	}
	_moves++;
}

- (void)changed
{
	dispatch_async(dispatch_get_main_queue(), ^{
		if (self.changeHandler)
			self.changeHandler();
	});
}

// render thread
- (bool)read:(whorld::ModSources&)sources
{
	// Link's, if WHLinkRead set them this time (asking Link again could give
	// another answer, as the source changes)
	bool	bLink = sources.nBeatMoves >= 0x80000000u;
	bool	bHeard = sources.bBeat && sources.fTempo > 0;	// Link's, or the tracker's
	int		nDriver = bLink ? (bHeard ? kLink : kLinkStopped)
		: _source == WHBeatSourceSync && bHeard ? kHeard : kOwn;
	bool	bFollow = nDriver != kOwn;
	_driving = !bFollow;
	_following = nDriver == kLink || nDriver == kHeard;
	std::lock_guard<std::mutex>	lock(_mutex);
	int		nWas = _driver;
	bool	bChanged = nWas != nDriver;
	_driver = nDriver;
	double	now = CACurrentMediaTime();
	if (!bHeard)
		_align = 0;
	if (bFollow) {
		if (!bHeard) {	// Link, stopped (Start/Stop sync): no beat
			if (bChanged)
				[self changed];
			return false;
		}
		// The beat heard again after the Tempo kept the beat alone (carried
		// on through a break, or Manual before Beat Sync; the user's
		// request, 2026-12-18): the tracker counts afresh as it finds the
		// beat, so its beats are numbered to go on from the Tempo's count,
		// to the nearest beat: the beat moves to the music's, the bars
		// stay where they were (an earlier Reset to 1.1 holds). Link's beat
		// within the bar is the session's, so its count goes on from ours by
		// whole bars, the nearest (the user's choice, 2026-12-23).
		if (bChanged && bLink && nWas != kLinkStopped)
			sources.fBeatPos = [[WHLink shared] alignCount:[self beatAt:now] - _one position:sources.fBeatPos];
		if (bChanged && !bLink) {
			double	fCount = [self beatAt:now] - _one;
			int64_t	k = std::llround(fCount - sources.fBeatPos);
			_align = 0;
			if (k != 0) {
				_align = k;
				_alignMoves = sources.nBeatMoves;
				[[WHAudioInput shared] alignBeats:k];
			}
		}
		if (bLink)
			_align = 0;
		else if (_align != 0) {
			if (sources.nBeatMoves != _alignMoves)
				_align = 0;	// the tracker's count has moved
			else
				sources.fBeatPos += static_cast<double>(_align);	// until it has
		}
		// the music or Link sets the Tempo; when they stop, it carries on
		// at that tempo, in step, and keeps it (one number: the next taps
		// or typing start from it)
		_tempo = std::min(std::max(sources.fTempo, kMinTempo), kMaxTempo);
		_baseTime = now;
		_baseBeat = sources.fBeatPos;
		_one = 0;
		if (bChanged)
			[self changed];
		return false;
	}
	if (bChanged) {	// carrying on from what it followed: keep that tempo
		double	t = _tempo;
		dispatch_async(dispatch_get_main_queue(), ^{
			[NSUserDefaults.standardUserDefaults setDouble:t forKey:kTempoKey];
		});
		[self changed];
	}
	sources.bBeat = true;
	sources.fBeatPos = [self beatAt:now] - _one;
	sources.fTempo = _tempo * _bend;	// as the beat runs, bent or not
	sources.nBeatMoves = _moves + 0x40000000u;	// apart from the tracker's and Link's: a change of driver is a move too
	return true;
}

@end

bool WHBeatClockRead(whorld::ModSources& sources)
{
	return [[WHBeatClock shared] read:sources];
}

double WHBeatClockOffset()
{
	return [WHBeatClock shared].offsetMs / 1000;
}

double WHBeatClockLiveOffset(uint32_t& nJumps)
{
	WHBeatClock	*c = [WHBeatClock shared];
	nJumps = c.liveJumps;
	return c.liveOffset;
}
