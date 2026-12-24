// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#pragma once

// Beat tracking (new in the Mac port; AUDIO_PLAN.md, Phase 9.5): finds the
// tempo and the beat from an onset strength signal (one value per analysis
// hop), and keeps a steady beat going through hits the onset detectors miss
// (a kick masked by the bassline) or that aren't there (a short break).
// Deterministic: the same onsets give the same beats.
//
//   Tempo: autocorrelation of the last 8 seconds of onsets, every third of
//     a second, over 70 to 180 BPM; echoes at twice the period count too,
//     and a gentle preference for the middle of the range settles half and
//     double tempo. A new tempo must be seen several times before it's taken.
//   Phase: a comb over the last 8 beats finds when the latest beat fell; a
//     running beat clock is nudged toward it, so one missed or extra hit
//     hardly moves it. A big error (half a beat, when a breakdown leaves only
//     the off-beat sounds) must persist 16 beats, and the sub-bass onsets (the
//     kick) must back it 3 to 1, before the clock jumps.
//   Beats: when the clock (shifted by the onset signal's own delay, so beats
//     land on the sound) crosses a whole beat, while locked; after the music
//     loses its beat (or goes quiet), for 8 beats more, then none until it
//     locks again.

#include <cstddef>
#include <cstdint>
#include <vector>

namespace whorld {

class BeatTracker {
public:
	void	Reset(double fHopRate);	// analyses a second
	// one hop's onset strengths (0 or more): all of them, for the tempo and
	// the phase, and the sub-bass's, which must back a jump in phase; and
	// whether the hop was silent
	void	Process(double fOnset, double fPhaseOnset, bool bSilent);
	bool	IsLocked() const { return m_bLocked; }
	double	GetTempo() const;		// BPM, 0 until a tempo is found
	double	GetPhase() const;		// 0 to 1 through the beat (shifted like the beats)
	uint32_t	GetBeatCount() const { return m_nBeats; }
	// Bars and phrases (Mac addition, user's request): beats are numbered
	// from the first after locking, which is "the one" until MarkDownbeat
	// says otherwise. It makes the next beat the one, or the last if it was
	// less than kMarkGraceSeconds ago (pressed a little late: then every
	// span fires at once). Unlocked, it remembers when it came, and once the
	// beat is found the beats are numbered from there (counted back over the
	// tempo found), so the count is right when it appears (the user's
	// request, 2026-12-09; it was the nearest beat, and unlocked the first
	// beat after locking). 4 beats to a bar.
	static constexpr double	kMarkGraceSeconds = 0.1;
	void	MarkDownbeat();
	// Mac addition (user's request, 2026-11-17): the bar nearest now becomes
	// bar 1 of the phrase, keeping the beat within the bar (Mark Downbeat
	// moves that too). In a bar's first half, it's that bar (begun less than
	// half a beat ago: its 4-Bar ... 32-Bar spans fire now, as Mark
	// Downbeat's); in its second half, the next bar. Unlocked: as
	// MarkDownbeat.
	void	ResetBars();
	// Mac additions (user's request, 2026-11-18), to keep the count in line
	// with the music's phrasing. NudgeBeats moves the count by whole beats
	// (+1: the beat now counts as the next one; 4 a bar), the beat itself
	// kept. ShiftHalfBeat moves the beat itself half a beat later, for a
	// beat found on the off-beats; the tracker keeps following the music,
	// the beats shifted from what it finds (until Reset). Neither fires a
	// span: GetMoves counts them, so rows can tell a move from the music.
	// Unlocked, they do nothing.
	void	NudgeBeats(int nBeats);
	void	ShiftHalfBeat();	// a toggle: half a beat later, or back (MIDI, OSC)
	// Half Beat Back (-1) and Forward (+1), as steps (user's request,
	// 2026-11-19): the count moved half a beat each, as NudgeBeats moves it
	// by beats; back is ShiftHalfBeat's half a beat later, two steps a beat
	void	ShiftHalfBeats(int nHalves);
	// The count moved by whole beats, as NudgeBeats, but also just after
	// locking, before the first beat is counted (the user's request,
	// 2026-12-18): when the beat is found again after the app's Tempo
	// carried on without it, the app numbers the beats to go on from its
	// count, so the bars stay in step through a break (WHBeatClock).
	// Unlocked, nothing.
	void	AlignBeats(int64_t nBeats);
	// Half or double tempo corrected (the user's request, 2026-12-23): the
	// beat found is taken at twice the tempo (+1) or half (-1), the place in
	// the count since the one kept, and held there while the music keeps that
	// tempo (an estimate an octave off is read at the tempo chosen), until a
	// different tempo is taken, or Reset. Only to a tempo the tracker can
	// follow (its range, a little over): else, or before a tempo is found,
	// nothing, and false. A move.
	bool	ScaleTempo(int nOctave);
	// whether ScaleTempo could, from a tempo (BPM)
	static bool	CanScaleTempo(double fTempo, int nOctave);
	uint32_t	GetMoves() const { return m_nMoves; }
	int		GetBeatInBar() const;	// 0 to 3, the beat just counted (-1 before any)
	// beats since the one, continuous (as the beats are shifted), while locked
	double	GetBeatPosition() const { return static_cast<double>(m_iBeat) + GetPhase(); }
	int		GetBarInPhrase() const;	// 0 to 31, its bar in 32
	// beats that began a span of nBeats (4: bars, 16: 4 bars, ... 128: 32 bars)
	uint32_t	GetSpanCount(int iSpan) const { return m_aSpanCount[iSpan]; }
	static constexpr int	SPANS = 5;
	static const int	kSpanBeats[SPANS];	// 4, 16, 32, 64, 128
	double	GetConfidence() const { return m_fConfidence; }	// 0 to 1, how clear the beat is

private:
	double	m_fHopRate = 0;
	std::vector<double>	m_aOnset;	// circular
	std::vector<double>	m_aPhaseOnset;	// circular, alongside: the sub-bass's
	size_t	m_iWrite = 0;
	size_t	m_nFilled = 0;
	uint64_t	m_nHops = 0;
	std::vector<double>	m_aAcf;		// scratch for the autocorrelation
	double	m_fPeriod = 0;		// hops per beat; 0 until found
	double	m_fCandidate = 0;	// a different tempo seen lately
	int		m_nCandidate = 0;	// times in a row
	double	m_fClock = 0;		// beats, continuous
	double	m_fConfidence = 0;
	bool	m_bLocked = false;
	int		m_nUnsure = 0;		// beats since the beat was last clear
	double	m_fJumpHops = 0;	// hops a big phase error has persisted
	bool	m_bBeatSilent = true;	// every hop so far this beat was silent
	bool	m_bMayLock = true;	// false from losing the beat until the comb forgets it
	size_t	m_nSinceLost = 0;	// hops since the beat was lost (while m_bMayLock is false)
	uint32_t	m_nBeats = 0;
	int64_t	m_iBeat = -1;		// the last beat counted, numbered from the one (-1: none yet)
	int64_t	m_nMarkHop = -1;	// MarkDownbeat while unlocked: the hop it came in (-1: none)
	double	m_fUserShift = 0;	// ShiftHalfBeat(s): beats (0 or 0.5) the beats come after the tracker's
	bool	m_bHoldOctave = false;	// ScaleTempo's choice, while the music keeps its tempo
	uint32_t	m_nMoves = 0;	// NudgeBeats and ShiftHalfBeat so far
	uint32_t	m_aSpanCount[SPANS] = {};

	double	Onset(const std::vector<double>& a, double fAgo) const;	// fAgo hops ago, interpolated
	void	EstimateTempo();
	void	TrackPhase();
	double	SubBassComb(double fAgo) const;
	void	MarkFromHop();	// once locked: numbers the beats from m_nMarkHop
};

} // namespace whorld
