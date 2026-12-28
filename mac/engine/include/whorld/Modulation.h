// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#pragma once

// Modulation (new in the Mac port; design in AUDIO_PLAN.md): sources such
// as the music's level or a hit, routed by rows to controls (as render-only
// offsets the engine adds beside each control's oscillator) or to actions.
// The Modulator is pure: the same sources and time steps give the same
// output, so it works live, offline and in tests. It doesn't touch the
// engine; the host passes its output to WhorldEngine::SetModulation.

#include "whorld/Mapping.h"

#include <cstdint>
#include <string>
#include <vector>

namespace whorld {

// What the sources are this frame. The analyzer (and later Ableton Link)
// fills it; continuous sources are 0 to 1, and trigger sources count their
// hits, so a hit between two frames isn't missed.
struct ModSources {
	enum {
		#define MODSOURCEDEF(name, trigger, text) SRC_##name,
		#include "whorld/ModulationDef.h"
		SOURCES
	};
	float		aValue[SOURCES] = {};	// continuous sources, 0 to 1
	uint32_t	aCount[SOURCES] = {};	// trigger sources: hits so far
	// The beat, when known (the beat tracker, later Ableton Link): beats
	// since the one, continuous (just below 0 before the first), and the
	// tempo. Beat-based rows fire from this, so they can fire early or late
	// (ModRow::fOffset); the counts above are for meters.
	bool		bBeat = false;
	double		fBeatPos = 0;
	double		fTempo = 0;	// BPM
	// moves of the count or the beat by hand (nudges, the half-beat shift;
	// Mac addition, 2026-11-18): a jump in the position when this changes
	// is a correction, so beat-based rows don't fire on it
	uint32_t	nBeatMoves = 0;

	static bool			IsValid(int iSource) { return iSource >= 0 && iSource < SOURCES; }
	static bool			IsTrigger(int iSource);
	// Tempo sources (Beat, Bar ... 32-Bar, the Beat LFO, Beats), which
	// follow the beat; the rest (Sound, Hits) are audio sources (the
	// user's request, 2026-12-17: Audio and Tempo Modulation)
	static bool			IsTempoSource(int iSource) { return iSource >= SRC_Beat && iSource < SOURCES; }
	static const char*	GetTag(int iSource);	// stable name, for settings files
	static const char*	GetName(int iSource);	// shown in the UI
	static int			FindTag(const std::string& sTag);	// -1 if unknown
	// beats in the span a beat-based source marks (Beat 1, Bar 4, 4-Bar 16
	// ... 32-Bar 128), or 0 for the rest (Beats, whose span is the row's:
	// ModRow::SpanBeats)
	static int			SpanBeats(int iSource);
};

// One-shot actions a row can fire (a trigger, or a continuous source
// crossing the row's threshold upward). The host carries them out.
struct ModActions {
	enum {
		#define MODACTIONDEF(name, text) ACT_##name,
		#include "whorld/ModulationDef.h"
		ACTIONS
	};
	static bool			IsValid(int iAction) { return iAction >= 0 && iAction < ACTIONS; }
	static const char*	GetTag(int iAction);
	static const char*	GetName(int iAction);
	static int			FindTag(const std::string& sTag);
};

struct ModSync;

// A routing row. Amount is a fraction of the target's slider travel
// (-1 to 1): for Hue, of the hue wheel; for Origin X and Y, of the view.
struct ModRow {
	enum {	// response curve, applied after smoothing
		CURVE_Linear,	// as is
		CURVE_Soft,		// square root: quiet passages count for more
		CURVE_Hard,		// square: only loud passages count
		CURVE_Gate,		// 1 at or above the threshold, else 0
		CURVES
	};
	enum {	// the Beat LFO's shape: Whorld's waveforms (Oscillator::GetVal), 0 to 1
		LFO_Sine,		// starts halfway, rising
		LFO_Triangle,	// starts halfway, rising
		LFO_RampUp,		// 0 on the one, rising
		LFO_RampDown,	// 1 on the one, falling
		LFO_Square,		// 1 for the first half
		LFO_SHAPES
	};
	bool	bOn = true;
	int		iSource = ModSources::SRC_Level;
	int		iAction = -1;	// if a valid action, the row fires it instead of moving a control
	int		iTarget = MappingBase::TARGET_RingGrowth;	// a mapping target (a control)
	int		iProp = MappingBase::PARAM_PROP_Val;	// parameters: Val, Global or Amp
	double	fAmount = 0;	// -1 to 1, of the target's travel
	int		nCurve = CURVE_Linear;
	bool	bCentered = false;	// -amount/2 to +amount/2, instead of 0 to amount
	double	fAttack = 0.01;		// seconds to rise (time constant)
	double	fRelease = 0.2;		// seconds to fall; a trigger's pulse decays over it
	double	fThreshold = 0.5;	// for the gate curve and for actions
	double	fOffset = 0;		// seconds (-0.3 to 0.3): beat-based sources (and the Beat LFO) fire this much early (negative) or late; hits only late
	// the Beat LFO and Beats sources (and a Frequency target's lock): one
	// cycle every so many beats, from the one, plus the phase
	double	fLfoBeats = 4;		// beats per cycle, any (the app: 1/16 beat to 128 bars)
	int		nLfoShape = LFO_Sine;
	double	fLfoPhase = 0;		// 0 to 1: where in the cycle the one falls (a wave), or how far into each cycle Beats pulses

	// the Beat LFO's value at a phase (cycles; only the fraction counts), 0 to 1
	static double	LfoValue(int nShape, double fCycle);

	bool	IsAction() const { return ModActions::IsValid(iAction); }
	// whether the row's target is one a modulation can move
	static bool	IsModulatable(int iTarget, int iProp);
	// A row on a parameter's Frequency column (the Routing table's
	// Frequency targets, 2026-11-17) locks that parameter's oscillator to
	// the beat instead of moving a control: one cycle every fLfoBeats beats,
	// fLfoPhase, fOffset and bOn as a ModSync's. It moves nothing in Step.
	static bool	IsOscillatorLock(int iTarget, int iProp);
	bool	IsOscillatorLock() const { return !IsAction() && IsOscillatorLock(iTarget, iProp); }
	// The oscillator locks the rows make, in row order (on several rows for
	// one parameter, the last one on wins, as with ModSyncs)
	static std::vector<ModSync>	SyncsFromRows(const std::vector<ModRow>& aRow);
};

// A parameter's oscillator locked to the beat (AUDIO_PLAN.md, 9.7): one
// cycle every so many beats, starting on the one (Mark Downbeat). Only the
// timing changes; the patch's waveform, amplitude and pulse width stay.
struct ModSync {
	bool	bOn = true;
	int		iParam = 0;		// a parameter (PARAM_*); its Val oscillator
	int		iOscTarget = -1;	// Mac (2026-12-08): instead, an extra oscillator (MappingBase::IsOscTarget)
	double	fBeats = 4;		// beats per cycle (0.25: a sixteenth note ... 128: 32 bars)
	double	fPhase = 0;		// 0 to 1: where in the cycle the one falls
	double	fOffset = 0;	// seconds (-0.3 to 0.3), as ModRow::fOffset: early (-) or late
};

// What the engine adds this frame, in slider travel (see ModRow), and
// which actions fired. All zero when nothing modulates.
struct ModOutput {
	bool	bActive = false;	// some row moves a control (offsets may still be 0)
	double	aParam[MappingBase::PARAM_COUNT] = {};	// Val column
	double	aGlobal[MappingBase::PARAM_COUNT] = {};	// Global column
	double	aAmp[MappingBase::PARAM_COUNT] = {};	// Amplitude column, in Val slider travel
	double	aMaster[MappingBase::MASTER_COUNT] = {};
	double	fHue = 0;		// of the hue wheel
	double	fOriginX = 0;	// of the view
	double	fOriginY = 0;
	// the beat this frame (Mac, 2026-12-17: Origin Random jumps on it,
	// every Patch::GetOriginBeats beats); bBeat false: none (the patch's
	// Tempo times Origin Random)
	bool	bBeat = false;
	double	fBeatPos = 0;	// beats since the one
	double	fTempo = 0;		// BPM, while bBeat
	uint32_t	nActions = 0;	// bit (1 << ModActions::ACT_*) per action fired
	// Oscillators locked to the beat: a frequency (Hz) above 0 means the
	// parameter's oscillator runs at it and is at aOscCycle (cycles, 1 to 2,
	// only the fraction matters) as this frame ends; 0: the patch's own
	double	aOscFreq[MappingBase::PARAM_COUNT] = {};
	double	aOscCycle[MappingBase::PARAM_COUNT] = {};
	// the same for the extra oscillators (Master, Hue, Globals), by
	// target from MappingBase::TARGET_OSC_FIRST
	double	aXOscFreq[MappingBase::OSC_TARGETS] = {};
	double	aXOscCycle[MappingBase::OSC_TARGETS] = {};
	// their Amplitude, in the control's slider travel (Hue's: the hue wheel)
	double	aXOscAmp[MappingBase::OSC_TARGETS] = {};

	void	Clear() { *this = ModOutput(); }
	// adds an offset to a target (ModRow::IsModulatable), and says something moves
	void	Add(int iTarget, int iProp, double fOffset);
};

class Modulator {
public:
	void	SetRows(const std::vector<ModRow>& aRow);	// resets each row's state
	const std::vector<ModRow>&	GetRows() const { return m_aRow; }
	// Two kinds, each with its switch and depth (the user's request,
	// 2026-12-17): Audio Modulation, the rows on audio sources (Sound,
	// Hits), and Tempo Modulation, the rows on tempo sources
	// (ModSources::IsTempoSource) and the oscillators locked to the beat.
	// A kind off moves nothing and fires nothing; the beat still reaches
	// ModOutput (bBeat, fBeatPos, fTempo).
	enum { KIND_Audio, KIND_Tempo, KINDS };
	static int	KindOf(const ModRow& row) { return ModSources::IsTempoSource(row.iSource) ? KIND_Tempo : KIND_Audio; }
	void	SetKindOn(int nKind, bool bOn) { m_abOn[nKind] = bOn; }
	bool	GetKindOn(int nKind) const { return m_abOn[nKind]; }
	void	SetKindDepth(int nKind, double fDepth) { m_afDepth[nKind] = fDepth; }	// scales the kind's offsets; 0 to 1
	double	GetKindDepth(int nKind) const { return m_afDepth[nKind]; }
	// both kinds at once
	void	SetDepth(double fDepth) { m_afDepth[KIND_Audio] = m_afDepth[KIND_Tempo] = fDepth; }
	void	SetBypass(bool bBypass) { m_abOn[KIND_Audio] = m_abOn[KIND_Tempo] = !bBypass; }	// no offsets, no actions
	// Oscillators locked to the beat; resets their state
	void	SetSyncs(const std::vector<ModSync>& aSync);
	const std::vector<ModSync>&	GetSyncs() const { return m_aSync; }
	// Beat Offset (Mac, the user's request, 2026-12-18): seconds, -0.3 to
	// 0.3, added to every row's Offset (beat-based rows, the Beat LFO, the
	// oscillators locked to the beat; hits only late), and the beat
	// ModOutput passes on (Origin Random) shifted as much: everything on the
	// beat early (negative) or late, for the picture's delay on its way to
	// the screen. A change is a move (rows don't fire on it). 0: as before.
	void	SetBeatOffset(double fSeconds) { m_fBeatOffset = fSeconds; }
	double	GetBeatOffset() const { return m_fBeatOffset; }
	// Live Offset (2026-12-18): beats, -0.5 to 0.5, added to Beat Offset;
	// moved by hand in performance (the beat keys). It may glide (a bend:
	// the beat runs on, rows fire as it crosses them); a change of nJumps
	// says it jumped (a step, Tap to Align, back to 0): a move, as above.
	void	SetLiveOffset(double fBeats, uint32_t nJumps) { m_fLiveBeats = fBeats; m_nLiveJumps = nJumps; }
	double	GetLiveOffset() const { return m_fLiveBeats; }
	// One frame: dt is the time since the last step, in seconds.
	void	Step(const ModSources& src, double dt, ModOutput& out);
	// A row's value after smoothing and its curve, 0 to 1 (for meters)
	double	GetRowLevel(size_t iRow) const;

private:
	enum { MAX_PENDING = 16 };	// delayed hits waiting, per row
	// A wave locked to the beat (the Beat LFO, a Frequency row) eases to a
	// new place when the beat's position jumps (a reset, a nudge, the half-
	// beat shift; Mac addition, the user's request, 2026-11-18): over a
	// beat, the shorter way round its cycle, instead of jumping.
	struct Glide {
		double	fOffset = 0;	// beats added to the position, going to 0
		double	fRate = 0;		// beats of offset taken off a beat
	};
	static constexpr double	kGlideJump = 0.25;	// beats: a bigger jump in one step glides
	// the position the wave shows: fPos (the new one) plus the glide, after
	// noting a jump from fPrev (the last, moved on by fAdvance beats)
	static double	GlidePosition(Glide& g, double fPrev, double fAdvance, double fPos, double fCycle, bool bWasKnown);
	struct State {
		double		fEnv = 0;		// smoothed source
		double		fLevel = 0;		// after the curve
		uint32_t	nCount = 0;		// trigger count last seen
		bool		bPrimed = false;	// nCount is valid
		bool		bAbove = false;		// above the threshold (actions re-arm below it)
		int64_t		iSpan = 0;		// beat-based: the span the shifted position was in
		bool		bSpanKnown = false;
		double		aPending[MAX_PENDING] = {};	// delayed hits: when they fire (m_fTime)
		int			nPending = 0;
		uint32_t	nMoves = 0;		// ModSources::nBeatMoves last seen
		bool		bLfoKnown = false;	// the Beat LFO: the beat as last known, to carry on without it
		double		fLfoBeatPos = 0;	// shifted by the offset
		double		fLfoTempo = 0;
		Glide		lfoGlide;
	};
	struct SyncState {	// the beat as last known, to carry on without it
		bool	bKnown = false;
		double	fBeatPos = 0;	// shifted by the offset
		double	fTempo = 0;
		Glide	glide;
	};
	double	m_fTime = 0;	// seconds stepped, for delayed hits
	double	m_fBeatOffset = 0;	// SetBeatOffset
	double	m_fBeatOffsetSeen = 0;	// on the last step (a change is a move)
	double	m_fLiveBeats = 0;	// SetLiveOffset
	uint32_t	m_nLiveJumps = 0, m_nLiveJumpsSeen = 0;
	// beats the beat is moved back by both offsets at a tempo
	double	BeatShift(double fTempo) const { return m_fBeatOffset * fTempo / 60 + m_fLiveBeats; }
	// seconds of both offsets, for hits
	double	BeatShiftSeconds(double fTempo) const { return m_fBeatOffset + (fTempo > 0 ? m_fLiveBeats * 60 / fTempo : 0); }
	std::vector<ModSync>	m_aSync;
	std::vector<SyncState>	m_aSyncState;
	std::vector<ModRow>	m_aRow;
	std::vector<State>	m_aState;
	double	m_afDepth[KINDS] = {1, 1};
	bool	m_abOn[KINDS] = {true, true};

	void	StepSyncs(const ModSources& src, double dt, ModOutput& out);
	static double	Smooth(double fEnv, double fTarget, double dt, double fTime);
	static double	Shape(int nCurve, double x, double fThreshold);
};

// Bend (Mac addition, the user's request, 2026-12-27): a control pushed
// away from its value while a key is held, which springs back when it's let
// go: Pitch Bend for the picture. An offset on top of the patch, as a
// modulation row's (slider travel; added to theirs), so the patch never
// changes. Several can be on their way back at once.
class Bender {
public:
	static constexpr double	kFollow = 0.02;	// seconds: a swipe's clicks smoothed (time constant)
	static constexpr double	kKeepGlide = -1;	// for Set's fGlideBeats
	// Where a target's bend goes next: fOffset, 0 for its own value. Over
	// fGlideBeats at the Tempo, eased (an arrow pressed, or let go), or 0: at
	// once but for kFollow. kKeepGlide: a glide under way ends there instead,
	// when it would have (a swipe while an arrow's glides); with none, as 0
	void	Set(int iTarget, int iProp, double fOffset, double fGlideBeats);
	// One frame: dt in seconds, the Tempo in BPM (120 if it isn't known)
	void	Step(double dt, double fTempo, ModOutput& out);
	bool	IsBending() const { return !m_aBend.empty(); }

private:
	struct Bend {
		int		iTarget, iProp;
		double	fPos = 0;		// the offset now
		double	fTo = 0;		// and where it's going
		double	fGlideBeats = 0;	// how long a glide takes; 0: no glide
		double	fFrom = 0;		// a glide's start
		double	fGlide = 0;		// and how far along it is, 0 to 1
	};
	std::vector<Bend>	m_aBend;
};

} // namespace whorld
