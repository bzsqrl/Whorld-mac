// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Beat tracking (new in the Mac port); see BeatTracker.h and AUDIO_PLAN.md.

#include "whorld/BeatTracker.h"

#include <algorithm>
#include <iterator>
#include <cmath>

namespace whorld {

namespace {

const double kWindowSeconds = 8;	// onsets kept, for tempo and phase
const double kMinBpm = 70;
const double kMaxBpm = 180;
const double kTempoEvery = 0.33;	// seconds between tempo estimates
const double kPriorBpm = 120;		// the gentle preference: centered here...
const double kPriorOctaves = 0.9;	// ...this wide (a standard deviation, in octaves)
const double kTempoTolerance = 0.04;	// within this, a new estimate refines the tempo
const int	kTempoConfirm = 3;		// a different tempo must be seen this many times in a row
const int	kCombBeats = 8;			// beats the phase comb looks back
const double kCombDecay = 0.85;		// each older beat counts this much less
const double kPhaseGain = 0.08;		// share of the phase error corrected each hop
const double kConfidenceSmoothing = 0.05;	// per hop
const double kLockConfidence = 0.3;	// locks above this...
const double kUnsureConfidence = 0.15;	// ...and is unsure below it
const int	kFlywheelBeats = 8;		// beats kept going after the beat is lost
// The onset signal peaks about this many hops after a sound starts (the
// sound must reach the window's heavier middle); beats are shifted earlier
// by it, so they land on the sound. Measured with synthetic kicks.
const double kOnsetDelayHops = 1.5;
// A phase error up to this (beats) is corrected smoothly. A bigger one, as
// when a breakdown leaves only the off-beat sounds, must persist this many
// beats, and the sub-bass (the kick: on a house track 3 to 6 times stronger
// on the beat than off it) must back the new phase over the current one by
// this much, before the clock jumps to it (two songs crossfaded out of
// phase); so the beat rides through breakdowns. Tuned on a 124 BPM house
// track: with 8 beats or a smaller margin, its kickless breakdown (with an
// off-beat sub bassline) pulled the beat half a beat over.
const double kSmallPhaseError = 0.15;
const double kJumpConfirmBeats = 16;
const double kSubBassMargin = 3.0;
// A Reset to 1.1 while unlocked is remembered this long (seconds); counting
// back further over the tempo found would risk a wrong beat
const double kMarkMemorySeconds = 16;

} // namespace

const int BeatTracker::kSpanBeats[BeatTracker::SPANS] = {4, 16, 32, 64, 128};

void BeatTracker::Reset(double fHopRate)
{
	m_fHopRate = fHopRate > 0 ? fHopRate : 93.75;
	m_aOnset.assign(static_cast<size_t>(std::ceil(kWindowSeconds * m_fHopRate)), 0.0);
	m_aPhaseOnset.assign(m_aOnset.size(), 0.0);
	m_iWrite = 0;
	m_nFilled = 0;
	m_nHops = 0;
	m_aAcf.clear();
	m_fPeriod = 0;
	m_fCandidate = 0;
	m_nCandidate = 0;
	m_fClock = 0;
	m_fConfidence = 0;
	m_bLocked = false;
	m_nUnsure = 0;
	m_nBeats = 0;
	m_iBeat = -1;
	m_nMarkHop = -1;
	m_fUserShift = 0;
	m_bHoldOctave = false;
	m_nMoves = 0;
	std::fill(std::begin(m_aSpanCount), std::end(m_aSpanCount), 0u);
	m_fJumpHops = 0;
	m_bBeatSilent = true;
	m_bMayLock = true;
	m_nSinceLost = 0;
	m_aAcf.reserve(static_cast<size_t>(2 * m_fHopRate * 60 / kMinBpm) + 4);
}

double BeatTracker::GetTempo() const
{
	return m_fPeriod > 0 ? 60 * m_fHopRate / m_fPeriod : 0;
}

double BeatTracker::GetPhase() const
{
	if (m_fPeriod <= 0)
		return 0;
	double	f = m_fClock + kOnsetDelayHops / m_fPeriod - m_fUserShift;
	return f - std::floor(f);
}

void BeatTracker::NudgeBeats(int nBeats)
{
	if (!m_bLocked || m_iBeat < 0)
		return;
	// kept 0 or more (-1 is none yet): back past the one, a whole number of
	// 32-bar phrases on, which every span of up to 32 bars divides
	const int64_t	kPhrases = 128 * 15;	// and 3, 5, 6 ... beats too
	m_iBeat += nBeats;
	if (m_iBeat < 0)
		m_iBeat += kPhrases * ((-m_iBeat + kPhrases - 1) / kPhrases);
	m_nMoves++;
}

void BeatTracker::AlignBeats(int64_t nBeats)
{
	if (!m_bLocked || nBeats == 0)
		return;
	// -1 (locked, no beat counted yet) moves too: the first beat counted is
	// then nBeats, not 0. Kept 0 or more past the first, as NudgeBeats
	const int64_t	kPhrases = 128 * 15;
	bool	bNone = m_iBeat < 0;
	m_iBeat += nBeats;
	if (m_iBeat < (bNone ? -1 : 0))
		m_iBeat += kPhrases * ((-m_iBeat + kPhrases - 1) / kPhrases);
	m_nMoves++;
}

void BeatTracker::ShiftHalfBeat()
{
	// a toggle: half a beat later (back), or back again (forward)
	ShiftHalfBeats(m_fUserShift == 0 ? -1 : 1);
}

void BeatTracker::ShiftHalfBeats(int nHalves)
{
	if (!m_bLocked || m_iBeat < 0 || nHalves == 0)
		return;
	for (int i = 0; i < std::abs(nHalves); i++) {
		double	fPhase = GetPhase();
		if (nHalves < 0) {
			// back (the beat half a beat later): the beat just counted, if
			// less than half a beat ago, isn't yet
			m_fUserShift += 0.5;
			if (fPhase < 0.5)
				NudgeBeats(-1);
		} else {
			// forward: past the next beat, if that was less than half a beat away
			m_fUserShift -= 0.5;
			if (fPhase >= 0.5)
				NudgeBeats(1);
		}
		// a whole beat of shift is none: the beats come at the same times
		m_fUserShift -= std::floor(m_fUserShift);
	}
	m_nMoves++;
}

bool BeatTracker::CanScaleTempo(double fTempo, int nOctave)
{
	const double	kSlop = 1.03;	// a tempo at the range's end, found a little over
	double	f = nOctave > 0 ? fTempo * 2 : fTempo / 2;
	return nOctave != 0 && f >= kMinBpm / kSlop && f <= kMaxBpm * kSlop;
}

bool BeatTracker::ScaleTempo(int nOctave)
{
	if (m_fPeriod <= 0 || !CanScaleTempo(GetTempo(), nOctave))
		return false;
	double	r = nOctave > 0 ? 2 : 0.5;	// beats now to a beat before
	double	fPhase = GetPhase();
	m_fPeriod /= r;
	m_fUserShift *= r;
	m_fUserShift -= std::floor(m_fUserShift);
	if (m_iBeat >= 0) {	// the same place since the one, in the new beats
		double	fPos = (static_cast<double>(m_iBeat) + fPhase) * r;
		m_iBeat = static_cast<int64_t>(std::floor(fPos));
		// the clock to match (16: kept above 0, whatever the shifts)
		m_fClock = fPos - std::floor(fPos) - kOnsetDelayHops / m_fPeriod + m_fUserShift + 16;
	} else {
		m_fClock *= r;
	}
	m_bHoldOctave = true;
	m_nCandidate = 0;
	m_fJumpHops = 0;
	m_nMoves++;
	return true;
}

void BeatTracker::MarkDownbeat()
{
	if (!m_bLocked) {	// remembered: the beats are numbered from it once locked
		m_nMarkHop = static_cast<int64_t>(m_nHops);
		return;
	}
	m_nMarkHop = -1;
	double	fSince = GetPhase() * m_fPeriod / m_fHopRate;	// seconds since the last beat
	if (fSince < kMarkGraceSeconds) {	// the last beat was the one (pressed a little late):
		m_iBeat = 0;		// it begins every span, so they fire now
		for (uint32_t& n : m_aSpanCount)
			n++;
	} else {				// the next is
		m_iBeat = -1;
	}
}

void BeatTracker::MarkFromHop()
{
	double	fAgo = static_cast<double>(m_nHops - static_cast<uint64_t>(m_nMarkHop));	// hops
	m_nMarkHop = -1;
	if (fAgo > kMarkMemorySeconds * m_fHopRate) {	// too long ago: the next beat is the one
		m_iBeat = -1;
		return;
	}
	double	fNow = m_fClock + kOnsetDelayHops / m_fPeriod - m_fUserShift;	// beats, as counted
	double	fMark = fNow - fAgo / m_fPeriod;
	// the beat after the press, or the one before it if less than the grace before
	double	fOne = std::ceil(fMark - kMarkGraceSeconds * m_fHopRate / m_fPeriod);
	// the beat last counted is floor(fNow); -1 if the one is still to come
	m_iBeat = std::max<int64_t>(-1, static_cast<int64_t>(std::floor(fNow) - fOne));
}

void BeatTracker::ResetBars()
{
	if (!m_bLocked || m_iBeat < 0) {
		MarkDownbeat();
		return;
	}
	int64_t	iInBar = m_iBeat % 4;
	double	fInBar = static_cast<double>(iInBar) + GetPhase();	// beats into the bar
	if (fInBar < 0.5) {		// the bar began a moment ago: bar 1, beginning every span
		for (int i = 0; i < SPANS; i++) {
			if (m_iBeat % kSpanBeats[i] != 0)	// those that didn't begin with it
				m_aSpanCount[i]++;
		}
		m_iBeat = 0;
	} else if (fInBar < 2) {	// this bar is bar 1
		m_iBeat = iInBar;
	} else {				// the next is: this is the phrase's last bar
		m_iBeat = kSpanBeats[SPANS - 1] - 4 + iInBar;
	}
}

int BeatTracker::GetBeatInBar() const
{
	return m_iBeat < 0 ? -1 : static_cast<int>(m_iBeat % 4);
}

int BeatTracker::GetBarInPhrase() const
{
	return m_iBeat < 0 ? -1 : static_cast<int>((m_iBeat / 4) % 32);
}

double BeatTracker::Onset(const std::vector<double>& aOnset, double fAgo) const
{
	const size_t	n = aOnset.size();
	if (fAgo < 0 || fAgo > static_cast<double>(m_nFilled) - 2)
		return 0;
	size_t	i0 = static_cast<size_t>(fAgo);
	double	fFrac = fAgo - static_cast<double>(i0);
	double	a = aOnset[(m_iWrite + n - 1 - i0) % n];
	double	b = aOnset[(m_iWrite + n - 2 - i0) % n];
	return a + (b - a) * fFrac;
}

void BeatTracker::Process(double fOnset, double fPhaseOnset, bool bSilent)
{
	if (m_aOnset.empty())
		Reset(m_fHopRate);
	m_aOnset[m_iWrite] = std::max(fOnset, 0.0);
	m_aPhaseOnset[m_iWrite] = std::max(fPhaseOnset, 0.0);
	m_iWrite = (m_iWrite + 1) % m_aOnset.size();
	m_nFilled = std::min(m_nFilled + 1, m_aOnset.size());
	m_nHops++;
	size_t	nEvery = std::max<size_t>(1, static_cast<size_t>(std::lround(kTempoEvery * m_fHopRate)));
	if (m_nHops % nEvery == 0 && m_nFilled >= m_aOnset.size() / 2)
		EstimateTempo();
	if (m_fPeriod <= 0)
		return;
	if (!m_bMayLock)
		m_nSinceLost++;
	double	fShift = kOnsetDelayHops / m_fPeriod - m_fUserShift;
	double	fBefore = m_fClock + fShift;
	m_fClock += 1 / m_fPeriod;
	TrackPhase();
	m_bBeatSilent = m_bBeatSilent && bSilent;
	double	fAfter = m_fClock + fShift;
	if (std::floor(fAfter) > std::floor(fBefore)) {	// a beat
		// unsure when the comb is unclear, or this whole beat was silent
		// (the comb still remembers the music for a few beats)
		if (m_fConfidence < kUnsureConfidence || m_bBeatSilent)
			m_nUnsure++;
		else
			m_nUnsure = 0;
		m_bBeatSilent = true;
		if (m_bLocked && m_nUnsure > kFlywheelBeats) {
			m_bLocked = false;	// the beat's gone: stop until it's found again
			m_bMayLock = false;	// (after the comb has forgotten it)
			m_nSinceLost = 0;
			m_iBeat = -1;		// and count bars afresh from the next lock
		}
		if (m_bLocked) {
			m_nBeats++;
			m_iBeat++;	// the first after locking is 0, the one
			for (int i = 0; i < SPANS; i++) {
				if (m_iBeat % kSpanBeats[i] == 0)
					m_aSpanCount[i]++;
			}
		}
	}
	if (m_bLocked && m_nMarkHop >= 0)	// locked since a Reset to 1.1
		MarkFromHop();
}

// Autocorrelation of the onsets over the tempo range; an echo at twice the
// period adds to a lag's score, and the prior settles half or double tempo.
void BeatTracker::EstimateTempo()
{
	const size_t	n = m_nFilled;
	const size_t	nMinLag = static_cast<size_t>(std::floor(m_fHopRate * 60 / kMaxBpm));
	const size_t	nMaxLag = static_cast<size_t>(std::ceil(m_fHopRate * 60 / kMinBpm));
	if (n <= 2 * nMaxLag + 2)
		return;
	double	fMean = 0;
	for (size_t i = 0; i < n; i++)
		fMean += Onset(m_aOnset, static_cast<double>(i));
	fMean /= static_cast<double>(n);
	auto	x = [&](size_t i) { return Onset(m_aOnset, static_cast<double>(i)) - fMean; };
	double	fEnergy = 0;
	for (size_t i = 0; i < n; i++)
		fEnergy += x(i) * x(i);
	if (fEnergy <= 1e-9)
		return;	// silence: keep what we have
	m_aAcf.assign(2 * nMaxLag + 2, 0.0);
	for (size_t lag = nMinLag; lag < m_aAcf.size(); lag++) {
		double	s = 0;
		for (size_t i = 0; i + lag < n; i++)
			s += x(i) * x(i + lag);
		m_aAcf[lag] = s / static_cast<double>(n - lag);
	}
	auto	score = [&](size_t lag) {
		double	fBpm = 60 * m_fHopRate / static_cast<double>(lag);
		double	fOct = std::log2(fBpm / kPriorBpm) / kPriorOctaves;
		return (m_aAcf[lag] + 0.5 * m_aAcf[2 * lag]) * std::exp(-0.5 * fOct * fOct);
	};
	size_t	iBest = nMinLag;
	double	fBest = -1e300;
	for (size_t lag = nMinLag; lag <= nMaxLag; lag++) {
		double	s = score(lag);
		if (s > fBest) {
			fBest = s;
			iBest = lag;
		}
	}
	if (fBest <= 0)
		return;	// nothing periodic
	double	fLag = static_cast<double>(iBest);
	if (iBest > nMinLag && iBest < nMaxLag) {	// parabolic refinement
		double	a = score(iBest - 1), b = fBest, c = score(iBest + 1);
		double	fDen = a - 2 * b + c;
		if (fDen < 0)
			fLag += std::clamp(0.5 * (a - c) / fDen, -0.5, 0.5);
	}
	if (m_bHoldOctave && m_fPeriod > 0) {	// ScaleTempo's: an octave off is the tempo chosen
		for (double r : {0.5, 2.0}) {
			if (std::fabs(fLag * r / m_fPeriod - 1) < kTempoTolerance) {
				fLag *= r;
				break;
			}
		}
	}
	if (m_fPeriod <= 0) {
		m_fPeriod = fLag;
		m_fClock = 0;
	} else if (std::fabs(fLag / m_fPeriod - 1) < kTempoTolerance) {
		m_fPeriod += 0.25 * (fLag - m_fPeriod);	// refine
		m_nCandidate = 0;
	} else {	// a different tempo: take it once it's been seen a few times
		if (m_nCandidate && std::fabs(fLag / m_fCandidate - 1) < kTempoTolerance) {
			m_fCandidate += 0.5 * (fLag - m_fCandidate);
			m_nCandidate++;
		} else {
			m_fCandidate = fLag;
			m_nCandidate = 1;
		}
		if (m_nCandidate >= kTempoConfirm) {
			m_fPeriod = m_fCandidate;
			m_bHoldOctave = false;	// other music: found afresh
			m_nCandidate = 0;
		}
	}
}

double BeatTracker::SubBassComb(double fAgo) const
{
	double	s = 0, w = 1;
	for (int k = 0; k < kCombBeats; k++) {
		s += w * Onset(m_aPhaseOnset, fAgo + k * m_fPeriod);
		w *= kCombDecay;
	}
	return s;
}

// The comb: for each place the latest beat might have been, the onsets at
// that place and the beats before it; the best one, and how clearly it beats
// the rest, steer the clock.
void BeatTracker::TrackPhase()
{
	const double	P = m_fPeriod;
	if (static_cast<double>(m_nFilled) < (kCombBeats + 1) * P)
		return;
	double	fBest = -1, fSum = 0, fBestAgo = 0;
	int		nCandidates = 0;
	for (double d = 0; d < P; d += 0.5) {
		double	s = 0, w = 1;
		for (int k = 0; k < kCombBeats; k++) {
			s += w * Onset(m_aOnset, d + k * P);
			w *= kCombDecay;
		}
		fSum += s;
		nCandidates++;
		if (s > fBest) {
			fBest = s;
			fBestAgo = d;
		}
	}
	double	fMean = fSum / nCandidates;
	double	c = fBest > 1e-12 ? (fBest - fMean) / fBest : 0;
	m_fConfidence += (c - m_fConfidence) * kConfidenceSmoothing;
	double	fFrac = m_fClock - std::floor(m_fClock);	// beats since the last beat
	double	fError = fBestAgo / P - fFrac;			// the comb says the last beat was this much longer ago
	fError -= std::round(fError);					// -0.5 to 0.5
	if (!m_bLocked) {
		// may lock again once the comb has forgotten the lost beat: its
		// confidence fell, or every beat it looks back over came after the
		// loss. (Waiting for the fall alone could wait for good: music back
		// before the comb's memory of it faded kept the confidence up, the
		// user's report, 2026-11-18; BeatComesBackAfterAShortGap.)
		if (m_fConfidence < kUnsureConfidence || static_cast<double>(m_nSinceLost) > (kCombBeats + 1) * P)
			m_bMayLock = true;
		if (m_bMayLock && m_fConfidence > kLockConfidence) {	// lock: straight onto the comb's beat
			m_fClock = std::floor(m_fClock) + fBestAgo / P;
			m_bLocked = true;
			m_nUnsure = 0;
		}
		return;
	}
	if (std::fabs(fError) <= kSmallPhaseError) {
		double	fWeight = std::min(1.0, m_fConfidence / kLockConfidence);	// an unclear comb steers less
		m_fClock += kPhaseGain * fWeight * fError;
		m_fJumpHops = 0;
	} else if (m_fConfidence > kLockConfidence
	&& SubBassComb(fBestAgo) > kSubBassMargin * SubBassComb(fFrac * P)) {	// a clear beat elsewhere, with the kick: is it staying?
		m_fJumpHops += 1;
		if (m_fJumpHops >= kJumpConfirmBeats * P) {
			m_fClock = std::floor(m_fClock) + fBestAgo / P;
			m_fJumpHops = 0;
		}
	} else {
		m_fJumpHops = std::max(0.0, m_fJumpHops - 1);
	}
}

} // namespace whorld
