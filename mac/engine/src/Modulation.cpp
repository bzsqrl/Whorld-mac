// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Modulation routing (new in the Mac port); see Modulation.h and AUDIO_PLAN.md.

#include "whorld/Modulation.h"

#include <algorithm>
#include <cmath>

namespace whorld {

namespace {

struct SourceInfo {
	const char*	pszTag;
	const char*	pszName;
	bool		bTrigger;
};

const SourceInfo kSource[ModSources::SOURCES] = {
	#define MODSOURCEDEF(name, trigger, text) {#name, text, trigger},
	#include "whorld/ModulationDef.h"
};

struct ActionInfo {
	const char*	pszTag;
	const char*	pszName;
};

const ActionInfo kAction[ModActions::ACTIONS] = {
	#define MODACTIONDEF(name, text) {#name, text},
	#include "whorld/ModulationDef.h"
};

} // namespace

bool ModSources::IsTrigger(int iSource)
{
	return IsValid(iSource) && kSource[iSource].bTrigger;
}

int ModSources::SpanBeats(int iSource)
{
	switch (iSource) {
	case SRC_Beat: return 1;
	case SRC_Bar: return 4;
	case SRC_Bar4: return 16;
	case SRC_Bar8: return 32;
	case SRC_Bar16: return 64;
	case SRC_Bar32: return 128;
	default: return 0;
	}
}

const char* ModSources::GetTag(int iSource)
{
	return IsValid(iSource) ? kSource[iSource].pszTag : "";
}

const char* ModSources::GetName(int iSource)
{
	return IsValid(iSource) ? kSource[iSource].pszName : "";
}

int ModSources::FindTag(const std::string& sTag)
{
	for (int i = 0; i < SOURCES; i++) {
		if (sTag == kSource[i].pszTag)
			return i;
	}
	return -1;
}

const char* ModActions::GetTag(int iAction)
{
	return IsValid(iAction) ? kAction[iAction].pszTag : "";
}

const char* ModActions::GetName(int iAction)
{
	return IsValid(iAction) ? kAction[iAction].pszName : "";
}

int ModActions::FindTag(const std::string& sTag)
{
	for (int i = 0; i < ACTIONS; i++) {
		if (sTag == kAction[i].pszTag)
			return i;
	}
	return -1;
}

bool ModRow::IsModulatable(int iTarget, int iProp)
{
	if (iTarget >= 0 && iTarget < MappingBase::PARAM_COUNT) {	// a parameter
		if (iProp == MappingBase::PARAM_PROP_Val || iProp == MappingBase::PARAM_PROP_Amp)
			return true;	// Amp: the oscillator's swing (2026-11-17)
		return iProp == MappingBase::PARAM_PROP_Global && MappingBase::MapParamToGlobal(iTarget) >= 0;
	}
	if (iTarget >= MappingBase::TARGET_Speed && iTarget < MappingBase::TARGET_Speed + MappingBase::MASTER_COUNT)
		return true;	// a master property
	if (MappingBase::IsOscTarget(iTarget))	// Mac (2026-12-08): an extra oscillator's swing
		return iProp == MappingBase::PARAM_PROP_Amp;
	return iTarget == MappingBase::TARGET_Hue || iTarget == MappingBase::TARGET_OriginX
		|| iTarget == MappingBase::TARGET_OriginY;
}

bool ModRow::IsOscillatorLock(int iTarget, int iProp)
{
	// a parameter's oscillator, or (Mac, 2026-12-08) a Master control's, Hue's or a global's
	return ((iTarget >= 0 && iTarget < MappingBase::PARAM_COUNT) || MappingBase::IsOscTarget(iTarget))
		&& iProp == MappingBase::PARAM_PROP_Freq;
}

std::vector<ModSync> ModRow::SyncsFromRows(const std::vector<ModRow>& aRow)
{
	std::vector<ModSync>	aSync;
	for (const ModRow& row : aRow) {
		if (!row.IsOscillatorLock())
			continue;
		ModSync	sync;
		sync.bOn = row.bOn;
		if (MappingBase::IsOscTarget(row.iTarget))
			sync.iOscTarget = row.iTarget;
		else
			sync.iParam = row.iTarget;
		sync.fBeats = row.fLfoBeats;
		sync.fPhase = row.fLfoPhase;
		sync.fOffset = row.fOffset;
		aSync.push_back(sync);
	}
	return aSync;
}

void Modulator::SetRows(const std::vector<ModRow>& aRow)
{
	m_aRow = aRow;
	m_aState.assign(aRow.size(), State());
	m_fTime = 0;
}

void Modulator::SetSyncs(const std::vector<ModSync>& aSync)
{
	m_aSync = aSync;
	m_aSyncState.assign(aSync.size(), SyncState());
}

// Oscillators locked to the beat. While the beat is known, each follows its
// position; when it goes (the music stops, Link's transport stops), each
// carries on at the last tempo from where it was, so nothing jumps, until
// the beat is back. Never locked yet: the patch's own.
void Modulator::StepSyncs(const ModSources& src, double dt, ModOutput& out)
{
	bool	bBeat = src.bBeat && src.fTempo > 0;
	for (size_t i = 0; i < m_aSync.size(); i++) {
		const ModSync&	sync = m_aSync[i];
		SyncState&	st = m_aSyncState[i];
		bool	bExtra = MappingBase::IsOscTarget(sync.iOscTarget);
		if (!sync.bOn || (!bExtra && (sync.iParam < 0 || sync.iParam >= MappingBase::PARAM_COUNT)) || !(sync.fBeats > 0)) {
			st = SyncState();
			continue;
		}
		double	fShown;
		if (bBeat) {
			double	fPos = src.fBeatPos - sync.fOffset * src.fTempo / 60 - BeatShift(src.fTempo);
			fShown = GlidePosition(st.glide, st.fBeatPos, dt * st.fTempo / 60, fPos, sync.fBeats, st.bKnown);
			st.fTempo = src.fTempo;
			st.fBeatPos = fPos;
			st.bKnown = true;
		} else {
			if (st.bKnown && dt > 0)
				st.fBeatPos += dt * st.fTempo / 60;
			fShown = GlidePosition(st.glide, st.fBeatPos, dt * st.fTempo / 60, st.fBeatPos, sync.fBeats, false);	// (still easing)
		}
		if (!st.bKnown || !m_abOn[KIND_Tempo])	// locked to the beat: Tempo Modulation's
			continue;
		double	fCycle = fShown / sync.fBeats + sync.fPhase;
		double	fFreq = st.fTempo / 60 / sync.fBeats;
		double	fAt = fCycle - std::floor(fCycle) + 1;
		if (bExtra) {
			out.aXOscFreq[sync.iOscTarget - MappingBase::TARGET_OSC_FIRST] = fFreq;
			out.aXOscCycle[sync.iOscTarget - MappingBase::TARGET_OSC_FIRST] = fAt;
		} else {
			out.aOscFreq[sync.iParam] = fFreq;
			out.aOscCycle[sync.iParam] = fAt;
		}
	}
}

// Whorld's waveforms, as Oscillator::GetVal (ported from Oscillator.cpp
// COscillator::GetVal) computes them from the oscillator's position,
// scaled from -1 to 1 to 0 to 1
double ModRow::LfoValue(int nShape, double fCycle)
{
	const double	kPi = 3.14159265358979323846;
	double	fPhase = fCycle - std::floor(fCycle);
	double	r;
	switch (nShape) {
	case LFO_Triangle:
		r = std::fmod(fPhase * 2 + 0.5, 2);
		r = r < 1 ? r * 2 - 1 : 3 - r * 2;
		break;
	case LFO_RampUp:
		r = fPhase * 2 - 1;
		break;
	case LFO_RampDown:
		r = 1 - fPhase * 2;
		break;
	case LFO_Square:
		r = fPhase < 0.5 ? 1 : -1;
		break;
	default:	// LFO_Sine
		r = std::sin(fPhase * kPi * 2);
		break;
	}
	return (r + 1) / 2;
}

double Modulator::GetRowLevel(size_t iRow) const
{
	return iRow < m_aState.size() ? m_aState[iRow].fLevel : 0;
}

// One-pole smoothing toward fTarget with time constant fTime (seconds):
// after fTime, 63% of the way there. Time-based, so it's the same at any
// frame rate.
double Modulator::Smooth(double fEnv, double fTarget, double dt, double fTime)
{
	if (fTime <= 0 || dt <= 0)
		return dt > 0 || fTime <= 0 ? fTarget : fEnv;
	return fEnv + (fTarget - fEnv) * (1 - std::exp(-dt / fTime));
}

double Modulator::GlidePosition(Glide& g, double fPrev, double fAdvance, double fPos, double fCycle, bool bWasKnown)
{
	if (bWasKnown && fCycle > 0) {
		double	d = fPrev + fAdvance - fPos;	// where it would have been, less where it is
		d -= std::round(d / fCycle) * fCycle;	// the shorter way round the cycle
		if (std::fabs(d) > kGlideJump) {
			g.fOffset += d;
			g.fOffset -= std::round(g.fOffset / fCycle) * fCycle;
			g.fRate = std::fabs(g.fOffset);	// all of it in a beat
		}
	}
	if (g.fOffset != 0) {
		double	fStep = g.fRate * fAdvance;
		g.fOffset = std::fabs(g.fOffset) <= fStep ? 0 : g.fOffset - std::copysign(fStep, g.fOffset);
	}
	return fPos + g.fOffset;
}

double Modulator::Shape(int nCurve, double x, double fThreshold)
{
	switch (nCurve) {
	case ModRow::CURVE_Soft:
		return std::sqrt(x);
	case ModRow::CURVE_Hard:
		return x * x;
	case ModRow::CURVE_Gate:
		return x >= fThreshold ? 1 : 0;
	default:
		return x;
	}
}

void Modulator::Step(const ModSources& src, double dt, ModOutput& out)
{
	out.Clear();
	if (dt > 0)
		m_fTime += dt;
	if (src.bBeat && src.fTempo > 0) {	// the beat, whatever's on
		out.bBeat = true;
		out.fBeatPos = src.fBeatPos - BeatShift(src.fTempo);	// shifted by Beat Offset and Live Offset
		out.fTempo = src.fTempo;
	}
	// Beat Offset changed, or Live Offset jumped: a move (a bend glides)
	bool	bOffsetMoved = m_fBeatOffset != m_fBeatOffsetSeen || m_nLiveJumps != m_nLiveJumpsSeen;
	m_fBeatOffsetSeen = m_fBeatOffset;
	m_nLiveJumpsSeen = m_nLiveJumps;
	StepSyncs(src, dt, out);
	for (size_t iRow = 0; iRow < m_aRow.size(); iRow++) {
		const ModRow&	row = m_aRow[iRow];
		State&	st = m_aState[iRow];
		if (!row.bOn || !ModSources::IsValid(row.iSource)) {
			st = State();	// starts afresh when turned back on
			continue;
		}
		bool	bFired = false;	// a trigger source fired
		// Beats: any span, the row's, at its phase (a pulse that far into each
		// span); the others a fixed span from the one
		double	fSpan = row.iSource == ModSources::SRC_Beats ? std::max(row.fLfoBeats, 0.0)
			: ModSources::SpanBeats(row.iSource);
		// a move by hand (a nudge, the half-beat shift): the count's new place
		// is taken without firing
		bool	bMoved = src.nBeatMoves != st.nMoves || bOffsetMoved;
		st.nMoves = src.nBeatMoves;
		if (fSpan > 0) {
			// beat-based: when the beat position, shifted by the offset, enters
			// a new span (a beat, a bar, a phrase). Also when a jump lands near a
			// span's start (Mark Downbeat a little late), not in its middle.
			if (src.bBeat && src.fTempo > 0) {
				double	fPos = src.fBeatPos - row.fOffset * src.fTempo / 60 - BeatShift(src.fTempo);
				if (row.iSource == ModSources::SRC_Beats)
					fPos -= row.fLfoPhase * fSpan;
				int64_t	iSpan = static_cast<int64_t>(std::floor(fPos / fSpan));
				double	fInto = fPos - static_cast<double>(iSpan) * fSpan;	// beats into the span
				bFired = st.bSpanKnown && !bMoved && iSpan != st.iSpan && fInto < std::min(0.5, fSpan / 2);
				st.iSpan = iSpan;
				st.bSpanKnown = true;
			} else {
				st.bSpanKnown = false;	// no beat: nothing until it's back
			}
		} else if (ModSources::IsTrigger(row.iSource)) {
			uint32_t	nCount = src.aCount[row.iSource];
			bool	bHit = st.bPrimed && nCount != st.nCount;	// several hits in a frame fire once
			st.nCount = nCount;
			st.bPrimed = true;
			if (bHit) {
				double	fLate = row.fOffset + BeatShiftSeconds(src.fTempo);	// with Beat and Live Offset
				if (fLate > 0) {	// late: fire after the offset (hits can't come early)
					if (st.nPending < MAX_PENDING)
						st.aPending[st.nPending++] = m_fTime + fLate;
				} else {
					bFired = true;
				}
			}
			for (int i = 0; i < st.nPending; ) {	// delayed hits due
				if (st.aPending[i] <= m_fTime) {
					bFired = true;
					st.aPending[i] = st.aPending[--st.nPending];
				} else {
					i++;
				}
			}
		}
		if (row.iSource == ModSources::SRC_BeatLFO) {
			// a wave locked to the beat, shifted by the offset. Without the beat
			// it carries on at the last tempo from where it was, as the beat-locked
			// oscillators do, so nothing jumps; never locked yet, 0. No attack or
			// release: smoothing would put it behind the beat.
			double	fShown;
			if (src.bBeat && src.fTempo > 0) {
				double	fPos = src.fBeatPos - row.fOffset * src.fTempo / 60 - BeatShift(src.fTempo);
				fShown = GlidePosition(st.lfoGlide, st.fLfoBeatPos, dt * st.fLfoTempo / 60, fPos, row.fLfoBeats, st.bLfoKnown);
				st.fLfoTempo = src.fTempo;
				st.fLfoBeatPos = fPos;
				st.bLfoKnown = true;
			} else {
				if (st.bLfoKnown && dt > 0)
					st.fLfoBeatPos += dt * st.fLfoTempo / 60;
				fShown = GlidePosition(st.lfoGlide, st.fLfoBeatPos, dt * st.fLfoTempo / 60, st.fLfoBeatPos, row.fLfoBeats, false);	// (still easing)
			}
			st.fEnv = st.bLfoKnown && row.fLfoBeats > 0
				? ModRow::LfoValue(row.nLfoShape, fShown / row.fLfoBeats + row.fLfoPhase) : 0;
		} else if (ModSources::IsTrigger(row.iSource)) {
			// a pulse: jumps to 1 on a hit, then decays over the release
			st.fEnv = bFired ? 1 : Smooth(st.fEnv, 0, dt, row.fRelease);
		} else {
			double	x = std::clamp(static_cast<double>(src.aValue[row.iSource]), 0.0, 1.0);
			st.fEnv = Smooth(st.fEnv, x, dt, x > st.fEnv ? row.fAttack : row.fRelease);
		}
		st.fLevel = Shape(row.nCurve, std::clamp(st.fEnv, 0.0, 1.0), row.fThreshold);
		if (row.IsAction()) {
			bool	bFire;
			if (ModSources::IsTrigger(row.iSource)) {
				bFire = bFired;
			} else {	// rising through the threshold; re-arms below it
				bool	bAbove = st.fLevel >= row.fThreshold;
				bFire = bAbove && !st.bAbove;
				st.bAbove = bAbove;
			}
			if (bFire && m_abOn[KindOf(row)])
				out.nActions |= 1u << row.iAction;
			continue;
		}
		int	nKind = KindOf(row);
		if (!ModRow::IsModulatable(row.iTarget, row.iProp) || !m_abOn[nKind])
			continue;
		double	fOffset = (row.bCentered ? st.fLevel - 0.5 : st.fLevel) * row.fAmount * m_afDepth[nKind];
		out.Add(row.iTarget, row.iProp, fOffset);	// rows on one target add up
	}
}

void ModOutput::Add(int iTarget, int iProp, double fOffset)
{
	if (!ModRow::IsModulatable(iTarget, iProp))
		return;
	bActive = true;
	if (iTarget < MappingBase::PARAM_COUNT) {
		if (iProp == MappingBase::PARAM_PROP_Global)
			aGlobal[iTarget] += fOffset;
		else if (iProp == MappingBase::PARAM_PROP_Amp)
			aAmp[iTarget] += fOffset;
		else
			aParam[iTarget] += fOffset;
	} else if (iTarget < MappingBase::TARGET_Speed + MappingBase::MASTER_COUNT) {
		aMaster[iTarget - MappingBase::TARGET_Speed] += fOffset;
	} else if (iTarget == MappingBase::TARGET_Hue) {
		fHue += fOffset;
	} else if (iTarget == MappingBase::TARGET_OriginX) {
		fOriginX += fOffset;
	} else if (iTarget == MappingBase::TARGET_OriginY) {
		fOriginY += fOffset;
	} else if (MappingBase::IsOscTarget(iTarget)) {	// Mac: an extra oscillator's Amplitude
		aXOscAmp[iTarget - MappingBase::TARGET_OSC_FIRST] += fOffset;
	}
}

void Bender::Set(int iTarget, int iProp, double fOffset, double fGlideBeats)
{
	if (!ModRow::IsModulatable(iTarget, iProp))
		return;
	auto	it = std::find_if(m_aBend.begin(), m_aBend.end(),
		[&](const Bend& b) { return b.iTarget == iTarget && b.iProp == iProp; });
	if (it == m_aBend.end()) {
		if (!fOffset)
			return;	// nothing to bring back
		Bend	b;
		b.iTarget = iTarget;
		b.iProp = iProp;
		it = m_aBend.insert(m_aBend.end(), b);
	}
	it->fTo = fOffset;
	if (fGlideBeats == kKeepGlide && it->fGlideBeats > 0 && it->fGlide < 1)
		return;
	it->fGlideBeats = fGlideBeats > 0 ? fGlideBeats : 0;
	it->fFrom = it->fPos;
	it->fGlide = 0;
}

void Bender::Step(double dt, double fTempo, ModOutput& out)
{
	double	fBeats = dt * (fTempo > 0 ? fTempo : 120) / 60;
	for (Bend& b : m_aBend) {
		if (b.fGlideBeats > 0) {
			b.fGlide = std::min(b.fGlide + fBeats / b.fGlideBeats, 1.0);
			double	f = b.fGlide * b.fGlide * (3 - 2 * b.fGlide);	// eased at both ends
			b.fPos = b.fGlide < 1 ? b.fFrom + (b.fTo - b.fFrom) * f : b.fTo;
		} else {
			b.fPos += (b.fTo - b.fPos) * (1 - std::exp(-dt / kFollow));
			if (std::fabs(b.fTo - b.fPos) < 1e-6)
				b.fPos = b.fTo;
		}
	}
	// home again: gone, so with none the picture is drawn exactly as without
	m_aBend.erase(std::remove_if(m_aBend.begin(), m_aBend.end(),
		[](const Bend& b) { return !b.fTo && !b.fPos; }), m_aBend.end());
	for (const Bend& b : m_aBend)
		out.Add(b.iTarget, b.iProp, b.fPos);
}

} // namespace whorld
