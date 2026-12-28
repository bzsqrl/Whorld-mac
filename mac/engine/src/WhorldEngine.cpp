// Copyleft 2025 Chris Korda (original WhorldDraw.cpp, WhorldThread.cpp)
// Port to macOS: Copyright 2026 Jeff Matson. Part of Whorld for macOS.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. The original Whorld source is licensed GPL version 2 or
// any later version. See the LICENSE file at the repository root.

#include "whorld/WhorldEngine.h"
#include "whorld/Controls.h"
#include "whorld/HLS.h"
#include "whorld/MidiManager.h"	// OscCmdUnpack
#include "whorld/Random.h"
#include "whorld/Round.h"

#include <algorithm>
#include <cassert>
#include <climits>
#include <cmath>
#include <cstring>
#include <iterator>

namespace whorld {

#define DTOF(x) static_cast<float>(x)
#define FTOD(x) static_cast<double>(x)
#define M_PI_ kPi

namespace {

// Globals.h CLAMP, with the original's min/max argument order
template <typename T, typename L, typename H>
inline T Clamp(T x, L lo, H hi)
{
	return std::min<T>(std::max<T>(x, static_cast<T>(lo)), static_cast<T>(hi));
}

// CKD2DRectF helpers (D2DHelper.h)
inline float Width(const RectF& r) { return r.right - r.left; }
inline float Height(const RectF& r) { return r.bottom - r.top; }
inline void OffsetRect(RectF& r, float dx, float dy)
{
	r.left += dx;
	r.top += dy;
	r.right += dx;
	r.bottom += dy;
}
inline bool PtInRect(const RectF& r, const PointF& pt)
{
	return pt.x >= r.left && pt.y >= r.top && pt.x < r.right && pt.y < r.bottom;
}

inline ColorF MakeColor(float r, float g, float b, float a = 1)	// D2D1::ColorF
{
	return ColorF{r, g, b, a};
}

} // namespace

const double WhorldEngine::MIN_ASPECT_RATIO = 1e-9;
const double WhorldEngine::MIN_STAR_RATIO = 1e-2;

// ported from WhorldDraw.cpp CWhorldDraw::CWhorldDraw
WhorldEngine::WhorldEngine()
	: m_oscOrigin(DEFAULT_FRAME_RATE, 1)
{
	SetDefaults();
	m_params = m_paramDefault;
	std::memset(&m_globs, 0, sizeof(m_globs));
	m_globRing = m_globalRingDefault;
	SetParamDefaults(m_aPrevParam);
	std::memset(m_aPt, 0, sizeof(m_aPt));
	m_nFrameCount = 0;
	m_posDel = m_aRing.end();
	m_szTarget = SizeF{0, 0};
	m_rCanvas = RectF{0, 0, 0, 0};	// SetRectEmpty
	m_fNewGrowth = 0;
	m_nMaxRings = INT_MAX;
	m_bRingFadeEased = false;
	m_bHueFromPatch = false;
	m_bIsPaused = false;
	m_bRedrawing = false;
	m_bSnapshotMode = false;
	m_bFlushHistory = false;
	m_bCopying = false;
	m_fRingOffset = 0;
	m_fHue = 0;
	m_clrRing = MakeColor(0, 0, 0);	// D2D1::ColorF(0): black, alpha 1
	m_clrBkgnd = MakeColor(0, 0, 0);
	m_fHueLoopPos = 0;
	m_fHueLoopBase = 0;
	m_fCopyTheta = 0;
	m_fCopyDelta = 0;
	m_ptOrigin = DPoint(0, 0);
	m_ptOriginTarget = DPoint(0, 0);
	m_fZoom = 1;
	m_fZoomTarget = 1;
	m_nFrameRate = DEFAULT_FRAME_RATE;
	m_masterEff = m_master;	// Mac addition: modulation (see ComputeModulation)
	std::fill(std::begin(m_abOscLocked), std::end(m_abOscLocked), false);
	std::fill(std::begin(m_aParamMod), std::end(m_aParamMod), 0.0);
	std::fill(std::begin(m_aGlobalMod), std::end(m_aGlobalMod), 0.0);
	std::fill(std::begin(m_aAmpMod), std::end(m_aAmpMod), 0.0);
	m_fHueMod = 0;
	m_ptOriginMod = DPoint(0, 0);
	m_fZoomMod = 1;
	m_bModWasActive = false;
	std::memset(&m_dsSnapshot, 0, sizeof(m_dsSnapshot));
	// CreateUserResources creates both brushes as ColorF(0, 255, 0, 0.5f)
	m_clrBkgndBrush = MakeColor(0, 255, 0, 0.5f);
	m_clrDrawBrush = MakeColor(0, 255, 0, 0.5f);
	m_bAntialiasMode = m_main.bAntialiasing;	// CreateUserResources
	m_bHasCursor = false;
	m_ptCursor = DPoint(0.5, 0.5);
	m_bSnapshotLetterbox = true;	// COptions default for m_Snapshot_bLetterbox
	m_bIsMoviePaused = false;
	m_bMovieSingleStep = false;
}

// ported from WhorldDraw.cpp CWhorldDraw::OnResize
void WhorldEngine::OnResize(SizeF szTarget)
{
	// Mac change (2026-11-12, at the user's request): the origin keeps its
	// share of the picture at any size. It's held in DIPs from the center,
	// so on Windows an off-center origin moves toward the middle when the
	// picture grows (full screen) and away when it shrinks. Scale it, its
	// target and the rings' centers (so the picture doesn't jump) by the
	// change in size; the rings' sizes are unchanged, as on Windows.
	if (m_szTarget.width > 0 && m_szTarget.height > 0 && szTarget.width > 0 && szTarget.height > 0
	&& (szTarget.width != m_szTarget.width || szTarget.height != m_szTarget.height)) {
		DPoint	ptScale(double(szTarget.width) / m_szTarget.width, double(szTarget.height) / m_szTarget.height);
		m_ptOrigin = m_ptOrigin * ptScale;
		m_ptOriginTarget = m_ptOriginTarget * ptScale;
		for (RING& ring : m_aRing) {
			ring.ptOrigin = DPoint(ring.ptOrigin) * ptScale;
		}
	}
	m_szTarget = szTarget;
}

void WhorldEngine::SetCursorPosition(DPoint ptNormalized)
{
	m_ptCursor = ptNormalized;
	m_bHasCursor = true;
}

void WhorldEngine::PostReply(uint32_t nCmd, void* pData, DPoint ptOrigin) const
{
	if (m_fnReply) {
		Reply	reply = {nCmd, pData, ptOrigin, std::string()};
		m_fnReply(reply);
	} else if (nCmd == RC_CAPTURE_SNAPSHOT) {
		delete static_cast<Snapshot*>(pData);	// nobody to take ownership
	}
}

// Drawing

// ported from WhorldDraw.cpp CWhorldDraw::Wrap
inline double WhorldEngine::Wrap(double fVal, double fLimit)
{
	double	r = std::fmod(fVal, fLimit);
	return fVal < 0 ? r + fLimit : r;
}

// ported from WhorldDraw.cpp CWhorldDraw::Reflect
inline double WhorldEngine::Reflect(double fVal, double fLimit)
{
	double	m = fLimit * 2;
	double	r = Wrap(fVal, m);
	return r < fLimit ? r : m - r;
}

// ported from WhorldDraw.cpp CWhorldDraw::UpdateHue
inline void WhorldEngine::UpdateHue(double fDeltaTick)
{
	if (m_main.bLoopHue) {	// if looping hue
		if (m_masterEff.fHueSpan) {	// if non-zero loop length (Mac: modulated)
			m_fHueLoopPos += m_params.fColorSpeed * fDeltaTick;
			m_fHue = m_fHueLoopBase -
				Reflect(m_fHueLoopPos, m_masterEff.fHueSpan);
		} else {	// avoid divide by zero
			m_fHue = m_fHueLoopBase;
		}
	} else {	// not looping hue
		m_fHue += m_params.fColorSpeed * fDeltaTick;
	}
	m_fHue = Wrap(m_fHue, 360);
}

// ported from WhorldDraw.cpp CWhorldDraw::OnHueSpanChange
void WhorldEngine::OnHueSpanChange()
{
	if (m_main.bLoopHue) {	// if looping hue
		m_fHueLoopPos = 0;
		m_fHueLoopBase = m_fHue;
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::SetAntialiasing; the renderer
// receives the mode at the start of each Draw
void WhorldEngine::SetAntialiasing(bool bEnable)
{
	m_bAntialiasMode = bEnable;
}

// ported from WhorldDraw.cpp CWhorldDraw::ResizeCanvas
void WhorldEngine::ResizeCanvas()
{
	double	fScale = m_masterEff.fCanvasScale * m_fZoom;	// Mac: modulated
	RectF	rCanvas = {0, 0, DTOF(m_szTarget.width * fScale), DTOF(m_szTarget.height * fScale)};
	OffsetRect(rCanvas, (m_szTarget.width - Width(rCanvas)) / 2, (m_szTarget.height - Height(rCanvas)) / 2);
	m_rCanvas = rCanvas;
}

// ported from WhorldDraw.cpp CWhorldDraw::OnCopiesChange
void WhorldEngine::OnCopiesChange()
{
	int	nCount = Round(m_masterEff.fCopies);	// Mac: modulated
	if (nCount > 1) {	// if multiple copies desired
		m_fCopyDelta = M_PI_ * 2 / nCount;
		m_fCopyTheta = m_fCopyDelta / 2;
		m_bCopying = m_masterEff.fSpread != 0;
	} else {	// one copy only
		m_bCopying = false;
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::RandDouble
inline double WhorldEngine::RandDouble()
{
	return FTOD(whorld::rand()) / kRandMax;
}

// ported from WhorldDraw.cpp CWhorldDraw::OnTempoChange
void WhorldEngine::OnTempoChange()
{
	if (m_masterEff.fTempo) {	// if non-zero tempo (Mac: modulated)
		m_oscOrigin.SetFreq(m_masterEff.fTempo / 60);
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::OnOriginMotionChange
void WhorldEngine::OnOriginMotionChange()
{
	switch (m_main.nOrgMotion) {
	case OM_RANDOM:
		m_oscOrigin.Reset();
		break;
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::SetOriginTarget
void WhorldEngine::SetOriginTarget(DPoint ptOrigin, bool bDamping)
{
	// origin in render target coordinates (DIPs), NOT normalized
	m_ptOriginTarget = ptOrigin;	// update target
	if (!bDamping || m_bSnapshotMode) {	// if not damping
		m_ptOrigin = ptOrigin;	// go directly to target
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::UpdateOrigin
void WhorldEngine::UpdateOrigin()
{
	switch (m_main.nOrgMotion) {
	case OM_DRAG:
		{
			if (m_bHasCursor) {	// replaces GetCursorPos and ScreenToClient
				DPoint	pt(m_ptCursor);	// normalized cursor position
				pt.x = Clamp(pt.x, 0, 1);	// limit to within client window
				pt.y = Clamp(pt.y, 0, 1);
				m_ptOriginTarget = (pt - 0.5) * DPoint(m_szTarget);	// convert to DIPs
			}
		}
		break;
	case OM_RANDOM:
		// Mac (the user's request, 2026-12-17): with the app's beat, a jump
		// as the beat enters each span of the patch's Origin beats, so the
		// jumps land on the beat; without it (the tools, the tests), the
		// patch's Tempo times them, as in Windows Whorld
		if (m_mod.bBeat) {
			double	fBeats = GetOriginBeats();
			if (fBeats > 0) {
				// A jump only as the beat moves on into a new span (the
				// user's report, 2026-12-18: the count going back, as the
				// tracker found the beat again and counted from 0, jumped
				// off the beat, then again on it). Back by more than half a
				// beat (Beat Back, Reset to 1.1, a new count): the span is
				// taken up again without a jump, so the next span's start
				// jumps on the beat; back less (the tracker's small
				// corrections) is ignored, so the span's start doesn't jump twice.
				int64_t	iSpan = static_cast<int64_t>(std::floor(m_mod.fBeatPos / fBeats));
				bool	bJump = false;
				if (!m_bOriginSpanKnown)
					m_iOriginSpan = iSpan;
				else if (iSpan > m_iOriginSpan) {
					bJump = true;
					m_iOriginSpan = iSpan;
				} else if (iSpan < m_iOriginSpan && m_mod.fBeatPos < static_cast<double>(m_iOriginSpan) * fBeats - 0.5)
					m_iOriginSpan = iSpan;
				m_bOriginSpanKnown = true;
				if (bJump) {
					double	fRandY = RandDouble();	// y first, as below
					double	fRandX = RandDouble();
					DPoint	ptRand(fRandX, fRandY);
					m_ptOriginTarget = (ptRand - 0.5) * DPoint(m_szTarget);
				}
			}
		} else if (m_masterEff.fTempo) {	// if non-zero tempo
			m_bOriginSpanKnown = false;
			if (m_oscOrigin.IsTrigger()) {	// if origin oscillator triggered
				// The original's DPoint ptRand(RandDouble(), RandDouble())
				// evaluates its arguments in an unspecified order. MSVC
				// typically evaluates arguments right to left, so y is drawn
				// first; clang goes left to right. Make the order explicit.
				// (Assumed; see PORT_PLAN.md "Port notes".)
				double	fRandY = RandDouble();
				double	fRandX = RandDouble();
				DPoint	ptRand(fRandX, fRandY);	// generate normalized random point
				m_ptOriginTarget = (ptRand - 0.5) * DPoint(m_szTarget);	// convert to DIPs
			}
		}
		break;
	}
	// increment origin by a fraction of its distance from target origin
	if (m_ptOriginMod.x || m_ptOriginMod.y) {	// Mac: modulated origin
		m_ptOrigin += (m_ptOriginTarget + m_ptOriginMod - m_ptOrigin) * m_masterEff.fDamping;
		return;
	}
	m_ptOrigin += (m_ptOriginTarget - m_ptOrigin) * m_masterEff.fDamping;
}

// ported from WhorldDraw.cpp CWhorldDraw::UpdateZoom
void WhorldEngine::UpdateZoom()
{
	double	fPrevZoom = m_fZoom;	// save previous zoom
	// increment zoom by a fraction of its distance from target zoom
	if (m_fZoomMod != 1)	// Mac: modulated zoom
		m_fZoom += (m_fZoomTarget * m_fZoomMod - m_fZoom) * m_masterEff.fDamping;
	else
		m_fZoom += (m_fZoomTarget - m_fZoom) * m_masterEff.fDamping;
	// apply zoom to ring origins to match V1 trail behavior
	double	fDeltaZoom = m_fZoom / fPrevZoom;	// delta is a scaling factor
	DPoint	ptLeadOrg;
	if (m_main.bZoomCenter) {	// if zooming relative to center of view
		ptLeadOrg = DPoint(0, 0);	// zoom rings in view-centric space
		m_ptOrigin *= fDeltaZoom;
		m_ptOriginTarget *= fDeltaZoom;
	} else {	// zoom relative to center of rings
		ptLeadOrg = m_ptOrigin;	// zoom rings in ring-centric space
	}
	for (RING& rp : m_aRing) {	// for each ring
		// subtract lead origin, scale by delta zoom, add lead origin
		rp.ptOrigin = (DPoint(rp.ptOrigin) - ptLeadOrg) * fDeltaZoom + ptLeadOrg;
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::OnGlobalsChange
void WhorldEngine::OnGlobalsChange()
{
	// set damped global parameter values to their targets
	for (int iGlobal = 0; iGlobal < GLOBAL_COUNT; iGlobal++) {	// for each global parameter
		int	iParam = MapGlobalToParam(iGlobal);	// map from global index to parameter index
		m_globs.a[iParam] = GetParamRow(iParam).fGlobal;	// set damped value from target
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::UpdateGlobals
void WhorldEngine::UpdateGlobals()
{
	// increment damped global parameter values towards their targets
	for (int iGlobal = 0; iGlobal < GLOBAL_COUNT; iGlobal++) {	// for each global parameter
		int	iParam = MapGlobalToParam(iGlobal);	// map from global index to parameter index
		const PARAM_ROW&	row = GetParamRow(iParam);	// dereference
		// increment parameter by a fraction of its distance from target parameter
		m_globs.a[iParam] += (row.fGlobal - m_globs.a[iParam]) * m_masterEff.fDamping;
	}
}

// Mac addition (AUDIO_PLAN.md): turns the modulation offsets (m_mod, in
// slider travel) into the values drawing uses, from the patch's current
// values: the effective master and the parameter, global, hue, origin and
// zoom offsets. An offset can't push a control past its slider's end (nor
// pull it back if the patch's own value is already beyond). With no
// modulation, the effective master is m_master and every offset is zero.
void WhorldEngine::ComputeModulation()
{
	m_masterEff = m_master;
	// Mac: the extra oscillators' Amplitude offsets, a fraction of the
	// control's slider travel (twice MidiManager::OscAmpMax: Hue's 360)
	bool	bXAmpMod = false;
	for (int i = 0; i < MappingBase::OSC_TARGETS; i++) {
		double	fOff = m_mod.bActive ? m_mod.aXOscAmp[i] : 0;
		if (fOff) {
			int	nOwner, iIndex;
			MappingBase::GetOscTarget(MappingBase::TARGET_OSC_FIRST + i, nOwner, iIndex);
			fOff *= MidiManager::OscAmpMax(nOwner, iIndex) * 2;
			bXAmpMod = true;
		}
		m_aXOscAmpMod[i] = fOff;
	}
	if (m_bMasterOscActive || bXAmpMod) {	// Mac addition: the master properties' oscillators, within their ranges
		for (int iProp = 0; iProp < MASTER_COUNT; iProp++) {
			if (double fOut = m_aMasterOscOut[iProp]) {
				ControlInfo	ci = Controls::MasterInfo(iProp);
				double	fBase = m_master.a[iProp], fDelta = fOut * GetExtraOscAmp(OSC_Master, iProp);
				double	f = fBase + fDelta;	// not past the range (nor back, if the patch is past it)
				m_masterEff.a[iProp] = fDelta > 0 ? std::min(f, std::max(ci.fEditMax, fBase))
					: std::max(f, std::min(ci.fEditMin, fBase));
			}
		}
	}
	std::fill(std::begin(m_aParamMod), std::end(m_aParamMod), 0.0);
	std::fill(std::begin(m_aGlobalMod), std::end(m_aGlobalMod), 0.0);
	std::fill(std::begin(m_aAmpMod), std::end(m_aAmpMod), 0.0);
	m_fHueMod = 0;
	m_ptOriginMod = DPoint(0, 0);
	m_fZoomMod = 1;
	if (!m_mod.bActive) {
		if (m_masterEff.fZoom != m_master.fZoom && m_master.fZoom)	// a Zoom oscillator (as below)
			m_fZoomMod = m_masterEff.fZoom / m_master.fZoom;
		return;
	}
	auto	limit = [](double fBase, double fDelta, double fMin, double fMax) {
		double	f = fBase + fDelta;
		return fDelta > 0 ? std::min(f, std::max(fMax, fBase)) : std::max(f, std::min(fMin, fBase));
	};
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		const PARAM_INFO&	info = GetParamInfo(iParam);
		const PARAM_ROW&	row = GetParamRow(iParam);
		if (double fOff = m_mod.aParam[iParam]) {	// the Val slider spans min to max
			m_aParamMod[iParam] = limit(row.fVal, fOff * (info.fMaxVal - info.fMinVal),
				info.fMinVal, info.fMaxVal) - row.fVal;
		}
		// Amplitude has no slider and no range: an offset is in the Val
		// slider's travel (the units the oscillator swings the value in)
		if (double fOff = m_mod.aAmp[iParam])
			m_aAmpMod[iParam] = fOff * (info.fMaxVal - info.fMinVal);
		if (double fOff = m_mod.aGlobal[iParam]) {	// the Global slider spans -max to max
			if (MapParamToGlobal(iParam) >= 0) {
				m_aGlobalMod[iParam] = limit(row.fGlobal, fOff * info.fMaxVal * 2,
					-info.fMaxVal, info.fMaxVal) - row.fGlobal;
			}
		}
	}
	for (int iProp = 0; iProp < MASTER_COUNT; iProp++) {	// along the slider, which may be logarithmic
		if (double fOff = m_mod.aMaster[iProp]) {
			double	fBase = m_masterEff.a[iProp];	// Mac: with its oscillator
			double	fPos = limit(Controls::MasterNorm01(iProp, fBase), fOff, 0, 1);
			m_masterEff.a[iProp] = Controls::MasterDenorm01(iProp, fPos);
		}
	}
	if (m_masterEff.fZoom != m_master.fZoom && m_master.fZoom) {	// zoom is damped toward its target
		m_fZoomMod = m_masterEff.fZoom / m_master.fZoom;
	}
	m_fHueMod = m_mod.fHue * 360;
	if ((m_mod.fOriginX || m_mod.fOriginY) && m_szTarget.width > 0 && m_szTarget.height > 0) {
		DPoint	ptSize(m_szTarget);
		DPoint	ptBase = m_ptOriginTarget / ptSize + 0.5;	// normalized
		DPoint	ptEff(limit(ptBase.x, m_mod.fOriginX, 0, 1), limit(ptBase.y, m_mod.fOriginY, 0, 1));
		m_ptOriginMod = (ptEff - ptBase) * ptSize;
	}
}

// Mac addition: once per frame, before drawing. Master properties that
// take effect through a change handler (Copies, Spread, Tempo) get it when
// their effective value changes, and again when modulation ends.
void WhorldEngine::UpdateModulation()
{
	MASTER_PROPS	prev = m_masterEff;
	ComputeModulation();
	bool	bModActive = m_mod.bActive || m_bMasterOscActive;	// or a master oscillator
	if (bModActive || m_bModWasActive) {
		if (Round(m_masterEff.fCopies) != Round(prev.fCopies)
		|| (m_masterEff.fSpread != 0) != (prev.fSpread != 0))
			OnCopiesChange();
		if (m_masterEff.fTempo != prev.fTempo)
			OnTempoChange();
	}
	m_bModWasActive = bModActive;
}

// Mac addition (AUDIO_PLAN.md, 9.7): before the clocks advance a tick, a
// locked oscillator's frequency and clock are set so that the tick ends at
// the beat's place in the cycle (m_mod.aOscCycle); TimerHook's own
// interpolation then runs as usual. Unlocking returns to the patch's
// frequency from the current phase, so nothing jumps.
void WhorldEngine::LockOscillators()
{
	// the beat, for the oscillators the patch locks (LockToBeat)
	m_bLockFresh = m_bFlushHistory;
	if (m_mod.bBeat && m_mod.fTempo > 0) {
		m_fSyncBeatPos = m_mod.fBeatPos;
		m_fSyncTempo = m_mod.fTempo;
	} else if (m_nFrameRate > 0)	// none: on at the last tempo
		m_fSyncBeatPos += m_fSyncTempo / 60 / m_nFrameRate;
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		Oscillator&	osc = m_aOsc[iParam];
		double	fFreq = m_mod.aOscFreq[iParam];
		double	fCycle = m_mod.aOscCycle[iParam];
		if (fFreq > 0)	// a Modulation row's lock wins
			m_aBeatLock[iParam].bOn = false;
		else
			LockToBeat(m_aBeatLock[iParam], osc, m_afParamOscBeats[iParam], m_aParam.row[iParam].iWave, fFreq, fCycle);
		if (fFreq > 0 && m_nFrameRate > 0) {
			osc.SetTimerFreq(m_nFrameRate);
			osc.SetFreqSync(fFreq);
			double	fPerTick = fFreq / m_nFrameRate;	// cycles a tick
			osc.SetClock(fCycle / fPerTick - 1);
			m_abOscLocked[iParam] = true;
		} else if (m_abOscLocked[iParam]) {
			osc.SetFreq(m_aParam.row[iParam].fFreq);	// keeps the phase
			m_abOscLocked[iParam] = false;
		}
	}
}

// Mac addition (the user's request, 2026-12-28): where an oscillator the
// patch locks to the beat is as this frame ends (fCycle, 1 to 2) and its
// frequency: one cycle every fBeats beats, its waveform's top on the one.
// Just locked, or its length or waveform changed, it goes there from where
// it is over a beat, the shorter way round, as when the beat's position
// jumps (Modulator::GlidePosition); a patch just loaded starts there.
// False (fFreq untouched) if it isn't locked, or no beat has been known.
bool WhorldEngine::LockToBeat(BeatLock& lock, const Oscillator& osc, double fBeats, int iWave, double& fFreq, double& fCycle)
{
	if (!(fBeats > 0 && m_fSyncTempo > 0 && m_nFrameRate > 0)) {
		lock.bOn = false;
		return false;
	}
	const double	kJump = 0.25;	// beats: a bigger jump glides
	double	fAdvance = m_fSyncTempo / 60 / m_nFrameRate;	// beats a frame
	double	fStep = fAdvance / fBeats;	// and cycles
	double	fTop = WaveTop(iWave);
	double	fAt = m_fSyncBeatPos / fBeats + fTop;
	if (m_bLockFresh) {	// a new patch
		lock.fOffset = 0;
	} else {
		bool	bNew = !lock.bOn || lock.fBeats != fBeats || lock.fTop != fTop;
		double	fJump = (bNew ? osc.GetPhase() : lock.fCycle) + fStep - fAt;	// where it would be, less where the beat is
		fJump -= std::round(fJump);
		if (bNew || std::fabs(fJump) * fBeats > kJump) {
			lock.fOffset = bNew ? fJump : lock.fOffset + fJump;
			lock.fOffset -= std::round(lock.fOffset);
			lock.fRate = std::fabs(lock.fOffset);	// all of it in a beat
		}
		double	fEase = std::min(lock.fRate * fAdvance, std::fabs(lock.fOffset));
		lock.fOffset -= std::copysign(fEase, lock.fOffset);
	}
	lock.bOn = true;
	lock.fBeats = fBeats;
	lock.fTop = fTop;
	lock.fCycle = fAt;
	fAt += lock.fOffset;
	fFreq = m_fSyncTempo / 60 / fBeats;
	fCycle = fAt - std::floor(fAt) + 1;
	return true;
}

void WhorldEngine::OnSetOscBeats(int nOwner, int iIndex, double fBeats, double fFreq)
{
	if (!IsValidOscOff(nOwner, iIndex))
		return;
	if (nOwner == OSC_Param)
		OnSetFrequency(iIndex, fFreq);
	else
		OnSetOscProp(nOwner, iIndex, PARAM_PROP_Freq, fFreq);
	SetOscBeats(nOwner, iIndex, fBeats);	// after: setting the frequency unlocks it
}

// ported from WhorldDraw.cpp CWhorldDraw::RemoveAllRings
void WhorldEngine::RemoveAllRings()
{
	m_aRing.clear();
	m_posDel = m_aRing.end();	// avoid bogus delete
}

// ported from WhorldDraw.cpp CWhorldDraw::AddRing
void WhorldEngine::AddRing()
{
	m_params.fRingSpacing = std::max<double>(m_params.fRingSpacing, 1);
	m_params.fPolySides = Clamp(m_params.fPolySides, 3, MAX_SIDES);
	m_params.fLightness = Clamp(m_params.fLightness, 0, 1);
	m_params.fSaturation = Clamp(m_params.fSaturation, 0, 1);
	double	fR, fG, fB;
	// Mac addition (V1's Hue): the main property Hue offsets the hue of new
	// rings, shifting the looped range too; existing rings keep theirs.
	// Unused on Windows V2. Wrap leaves the hue unchanged when Hue is 0.
	double	fMainHue = m_main.fHue;
	if (m_fHueMod)	// Mac: modulated
		fMainHue += m_fHueMod;
	if (m_fHueOscOut)	// Mac addition: Hue's oscillator
		fMainHue += m_fHueOscOut * GetExtraOscAmp(OSC_Hue, 0);
	double	fHue = Wrap(m_fHue + fMainHue, 360);
	HLS::hls2rgb(fHue, m_params.fLightness, m_params.fSaturation, fR, fG, fB);
	m_clrRing = MakeColor(DTOF(fR), DTOF(fG), DTOF(fB), DTOF(m_params.fAlpha));
	RING	ring;
	std::memset(&ring, 0, sizeof(ring));	// every member is set below; zeroed for tidiness
	ring.fFadeShown = -1;	// Mac port: not drawn yet (the memset zeroed it)
	ring.fLeave = 1;	// and not leaving
	bool	bReverse = m_params.fRingGrowth < 0;
	double	fRingOffset = bReverse ? -m_fRingOffset : m_fRingOffset;
	ring.fRotDelta = m_params.fRotateSpeed;
	ring.fRot = ring.fRotDelta * fRingOffset - ring.fRotDelta * m_fNewGrowth;
	if (m_params.fRingGrowth >= 0)
		ring.fRadius = m_fRingOffset - m_fNewGrowth;
	else {	// if inward growth, start at outermost edge of canvas
		ring.fRadius = (std::max(Width(m_rCanvas), Height(m_rCanvas)) / 2
			/ m_fZoom - m_fRingOffset) - m_fNewGrowth;
	}
	// don't let rings get too flat, or they'll never die
	double	fAspect = std::max(std::pow(2, m_params.fAspectRatio), MIN_ASPECT_RATIO);
	ring.ptScale.x = fAspect > 1 ? fAspect : 1;
	ring.ptScale.y = fAspect < 1 ? 1 / fAspect : 1;
	ring.ptShiftDelta.x = std::sin(m_params.fSkewAngle) * m_params.fSkewRadius;
	ring.ptShiftDelta.y = std::cos(m_params.fSkewAngle) * m_params.fSkewRadius;
	ring.ptShift.x = ring.ptShiftDelta.x * fRingOffset - ring.ptShiftDelta.x * m_fNewGrowth;
	ring.ptShift.y = ring.ptShiftDelta.y * fRingOffset - ring.ptShiftDelta.y * m_fNewGrowth;
	if (m_bCopying) {
		ring.ptShift.x += std::sin(m_fCopyTheta) * m_masterEff.fSpread;	// Mac: modulated
		ring.ptShift.y += std::cos(m_fCopyTheta) * m_masterEff.fSpread;
		m_fCopyTheta += m_fCopyDelta;
	}
	ring.clrCur = m_clrRing;
	ring.nSides = static_cast<short>(Round(m_params.fPolySides));
	ring.nDrawMode = static_cast<short>(m_main.nDrawMode);
	ring.bDelete = false;
	ring.nReserved = 0;
	// don't let stars get too thin, or they'll never die
	double	fRad = std::max(std::pow(2, m_params.fStarFactor), MIN_STAR_RATIO);
	// use trig to find distance from origin to middle of a side
	// b is unknown, A is at origin, c is radius, b = cos(A) * c
	ring.fStarRatio = std::cos(M_PI_ / ring.nSides) * fRad;
	ring.fPinwheel = M_PI_ / ring.nSides * m_params.fPinwheel;
	ring.fLineWidth = DTOF(m_params.fLineWidth);
	ring.fHue = fHue;
	ring.fLightness = m_params.fLightness;
	ring.fSaturation = m_params.fSaturation;
	ring.ptOrigin = m_ptOrigin;
	ring.fEvenCurve = m_params.fEvenCurve;
	ring.fOddCurve = m_params.fOddCurve / ring.fStarRatio;
	ring.fEvenShear = m_params.fEvenShear;
	ring.fOddShear = m_params.fOddShear;
	if (!m_aRing.empty()) {	// if ring list has elements
		const RING& ringStart = bReverse ? m_aRing.back() : m_aRing.front();
		double	fRingSpacing = bReverse ? -m_params.fRingSpacing : m_params.fRingSpacing;
		ring.bSkipFill = std::fabs(ring.fRadius + fRingSpacing - ringStart.fRadius) > m_params.fRingSpacing * 2;
	} else {	// ring list is empty
		ring.bSkipFill = bReverse;
	}
	// add ring to list
	if (bReverse)
		m_aRing.push_back(ring);
	else
		m_aRing.push_front(ring);
	m_nRingsAdded++;	// Mac port: for the ring fade's end, in age
	while (m_aRing.size() > RingKeep()) {	// the Rings limit, or the trimming cap (Mac)
		if (bReverse)
			m_aRing.pop_front();
		else
			m_aRing.pop_back();
	}
}

// Ring trimming (Mac addition, 2026-12-08; see SetRingCap)
void WhorldEngine::SetRingCap(double fTarget, double fRatePerSecond)
{
	m_fRingCapTarget = fTarget > 0 ? fTarget : 0;
	m_fRingCapRate = std::max(fRatePerSecond, 1.0);
}

// how many rings are kept: the Rings limit, or the trimming cap's rings
size_t WhorldEngine::RingKeep() const
{
	size_t	nKeep = static_cast<size_t>(m_nMaxRings < kMostRings ? m_nMaxRings : kMostRings);
	// a ring at or past the cap as last drawn was drawn faded out: none past
	// ceil(cap); the cap now, if higher (rising), keeps more
	double	fCap = std::max(m_fRingCap, m_fRingCapDrawn);
	if (fCap < HUGE_VAL)
		nKeep = std::min(nKeep, static_cast<size_t>(std::ceil(fCap)));
	return nKeep;
}

// Each tick: the cap eases toward its target, and the rings past it (faded
// out entirely) go now, not at the next ring's birth, so they cost nothing.
void WhorldEngine::UpdateRingCap()
{
	if (m_fRingCapTarget == HUGE_VAL && m_fRingCap == HUGE_VAL)
		return;	// none
	double	fLimit = m_nMaxRings == INT_MAX ? HUGE_VAL : m_nMaxRings;
	double	fCount = static_cast<double>(m_aRing.size());
	double	fTarget = std::min(m_fRingCapTarget, fLimit);
	if (m_fRingCap == HUGE_VAL) {
		if (fTarget >= std::min(fLimit, fCount))
			return;	// nothing to trim
		m_fRingCap = std::min(fLimit, fCount);	// from the rings there are
	}
	// the rings past the cap as last drawn go first: drawn faded out
	bool	bReverse = m_params.fRingGrowth < 0;	// AddRing: the oldest at the front in reverse
	while (m_aRing.size() > RingKeep()) {
		if (bReverse)
			m_aRing.pop_front();
		else
			m_aRing.pop_back();
	}
	double	fStep = m_fRingCapRate / std::max(m_nFrameRate, uint32_t(1));
	if (m_fRingCap > fTarget)
		m_fRingCap = std::max(fTarget, m_fRingCap - fStep);
	else
		m_fRingCap = std::min(fTarget, m_fRingCap + fStep);
	// past the rings by the fade band, or at the limit: no cap
	double	fFree = std::min(fLimit, fCount + kTrimFadeRings);
	if (m_fRingCap >= fFree && fTarget >= fFree)
		m_fRingCap = HUGE_VAL;
}

// Oldest first (Mac addition; see SetOldestFirst), after drawing: bDelete says
// which rings are off the canvas; it's kept only for those that go now.
void WhorldEngine::RemoveOldestFirst(double fEndAge)
{
	const double	kWaitMost = 0.25, kWaitEnough = 0.2;	// of the rings
	const double	kFadeTime = 0.5;	// seconds a ring takes to fade out
	const double	kClearTime = 2.0;	// and about how long those held up take to start
	const double	fRate = std::max(m_nFrameRate, uint32_t(1));
	const double	fTick = 60.0 / fRate;
	// The oldest go once faded out: by leaving, or by Fade, all but the first
	// ring past its end, which a convex ring is filled against
	int		iAge = static_cast<int>(m_aRing.size());
	int		nKept = 0, nWaiting = 0, nFree = 0;
	bool	bGoing = true, bFree = true;
	for (auto it = m_aRing.rbegin(); it != m_aRing.rend(); ++it) {
		iAge--;
		const bool	bOff = it->bDelete, bFaded = it->fFadeShown <= 0;
		bGoing = bGoing && bFaded && (bOff || it->fLeave <= 0 || iAge >= fEndAge + 1);
		it->bDelete = bGoing;
		if (it->fLeave < 1) {
			it->fLeave = std::max(it->fLeave - DTOF(1 / (kFadeTime * fRate)), 0.0f);
			continue;
		}
		if (bGoing)
			continue;
		nKept++;
		nWaiting += bOff;
		bFree = bFree && bOff;
		nFree += bFree;	// no older ring is on the canvas
	}
	m_bWaitMany = nWaiting > (m_bWaitMany ? kWaitEnough : kWaitMost) * nKept;
	const int	nMay = m_bWaitMany ? std::max(nFree, nWaiting - static_cast<int>(kWaitEnough * nKept)) : nFree;
	// How many start to leave: as many as are born, and more the more there
	// are, so a crowd held up by one ring goes in a stream. The rate rises
	// gently, too.
	const double	fBorn = m_params.fRingSpacing > 0 ? m_params.fRingGrowth / m_params.fRingSpacing : 0;	// a frame
	const double	fWant = nMay ? fBorn + std::max(0.25 * fTick, nMay / (kClearTime * fRate)) : 0;
	m_fLeaveRate = std::min(fWant, std::max(m_fLeaveRate, fBorn) + (fWant - m_fLeaveRate) * 0.05 * fTick);
	m_fLeaveDue = std::min(m_fLeaveDue + m_fLeaveRate, static_cast<double>(nMay));
	for (auto it = m_aRing.rbegin(); it != m_aRing.rend() && m_fLeaveDue >= 1; ++it) {
		if (it->fLeave < 1 || it->bDelete)
			continue;
		it->fLeave = 1 - DTOF(1 / (kFadeTime * fRate));
		m_fLeaveDue--;
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::TimerHook
void WhorldEngine::TimerHook()
{
	int	nRings = std::max(Round(m_masterEff.fRings), 0);	// keep ring count positive (Mac: modulated)
	m_nMaxRings = nRings >= MAX_RINGS ? INT_MAX : nRings;
	UpdateRingCap();	// Mac addition: ring trimming
	UpdateOrigin();
	UpdateZoom();
	UpdateGlobals();
	double	fSpeed = m_main.bReverse ? -m_masterEff.fSpeed : m_masterEff.fSpeed;	// Mac: modulated
	LockOscillators();	// Mac addition: oscillators locked to the beat
	double	afPrevClock[PARAM_COUNT];
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		afPrevClock[iParam] = m_aOsc[iParam].GetClock();
		m_aOsc[iParam].SetTimerFreq(m_nFrameRate);
	}
	if (m_bFlushHistory) {	// if flushing history
		m_aPrevParam = m_aParam;	// suppress oscillator interpolation
		for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {	// for each parameter
			if (m_abOscLocked[iParam])	// Mac: locked to the beat
				continue;
			// set parameter's oscillator frequency without compensating phase
			m_aOsc[iParam].SetFreqSync(m_aParam.row[iParam].fFreq);
		}
		m_bFlushHistory = false;	// reset flushing history flag
	}
	static const int RG = PARAM_RingGrowth;
	const PARAM_ROW&	rowRG = m_aParam.row[RG];
	m_aOsc[RG].SetClock(afPrevClock[RG] + 1);
	m_aOscOut[RG] = m_aOsc[RG].GetVal();	// Mac: kept for the panels
	double	fGrowth = rowRG.fVal + m_aOscOut[RG] * (rowRG.fAmp + m_aAmpMod[RG]) * ParamOscGain(RG);	// Mac: Amp modulated; off
	if (m_aParamMod[RG])	// Mac: modulated
		fGrowth += m_aParamMod[RG];
	m_fNewGrowth = fGrowth * fSpeed;
	double	fAbsGrowth = std::fabs(m_fNewGrowth);
	double	fPrevFracTick = 0;
	while (m_fRingOffset > 0) {
		double	fFracTick = fAbsGrowth ? (1 - m_fRingOffset / fAbsGrowth) : 0;
		for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
			const PARAM_ROW&	prev = m_aPrevParam.row[iParam];
			const PARAM_ROW&	cur = m_aParam.row[iParam];
			m_aOsc[iParam].SetClock(afPrevClock[iParam] + fFracTick);
			double	fAmp = (prev.fAmp + (cur.fAmp - prev.fAmp) * fFracTick + m_aAmpMod[iParam]) * ParamOscGain(iParam);	// Mac: + modulation; off
			m_params.a[iParam] = prev.fVal + (cur.fVal - prev.fVal) * fFracTick
				+ m_aOsc[iParam].GetVal() * fAmp;
			if (m_aParamMod[iParam])	// Mac: modulated
				m_params.a[iParam] += m_aParamMod[iParam];
		}
		m_params.fRingGrowth *= fSpeed;
		m_params.fColorSpeed *= fSpeed;
		UpdateHue(fFracTick - fPrevFracTick);
		AddRing();
		m_fRingOffset -= m_params.fRingSpacing;
		fPrevFracTick = fFracTick;
	}
	m_fRingOffset += fAbsGrowth;
	m_params.fRingGrowth = m_fNewGrowth;
	m_aOsc[RG].SetClock(afPrevClock[RG] + 1);
	for (int iParam = 1; iParam < PARAM_COUNT; iParam++) {	// skip ring growth; assume it's first row
		const PARAM_ROW&	cur = m_aParam.row[iParam];
		m_aOsc[iParam].SetClock(afPrevClock[iParam] + 1);
		if (cur.fFreq != m_aPrevParam.row[iParam].fFreq && !m_abOscLocked[iParam])	// Mac: unless locked
			m_aOsc[iParam].SetFreq(cur.fFreq);
		m_aOscOut[iParam] = m_aOsc[iParam].GetVal();	// Mac: kept for the panels
		m_params.a[iParam] = cur.fVal + m_aOscOut[iParam] * (cur.fAmp + m_aAmpMod[iParam]) * ParamOscGain(iParam);	// Mac: Amp modulated; off
		if (m_aParamMod[iParam])	// Mac: modulated
			m_params.a[iParam] += m_aParamMod[iParam];
	}
	m_aPrevParam = m_aParam;
	AdvanceExtraOscillators();	// Mac addition: the master's, globals' and Hue's
	m_params.fColorSpeed *= fSpeed;
	UpdateHue(1 - fPrevFracTick);
	double	fR, fG, fB;
	m_params.fBkLightness = Clamp(m_params.fBkLightness, 0, 1);
	m_params.fBkSaturation = Clamp(m_params.fBkSaturation, 0, 1);
	HLS::hls2rgb(m_params.fBkHue, m_params.fBkLightness, m_params.fBkSaturation, fR, fG, fB);
	m_clrBkgnd = MakeColor(DTOF(fR), DTOF(fG), DTOF(fB), DTOF(m_params.fBkAlpha));
	// update rings
	RingPos	posNext = m_aRing.begin();
	DPoint	ptPrevOrg(m_ptOrigin);
	double	fTrail = 1 - m_masterEff.fTrail;	// Mac: modulated
	bool	bReverse = m_params.fRingGrowth < 0;
	m_posDel = m_aRing.end();
	while (posNext != m_aRing.end()) {	// ring loop
		RingPos	posCur = posNext;
		// update ring origins
		RING&	ring = *posNext++;
		ring.ptOrigin.x += (ptPrevOrg.x - ring.ptOrigin.x) * fTrail;
		ring.ptOrigin.y += (ptPrevOrg.y - ring.ptOrigin.y) * fTrail;
		ptPrevOrg = ring.ptOrigin;
		// increment cumulative ring properties
		ring.fRadius += m_params.fRingGrowth;
		ring.fRot += ring.fRotDelta * m_params.fRingGrowth;
		ring.ptShift.x += ring.ptShiftDelta.x * m_params.fRingGrowth;
		ring.ptShift.y += ring.ptShiftDelta.y * m_params.fRingGrowth;
		if (bReverse) {	// if reverse
			if (ring.fRadius <= 0) {
				m_aRing.erase(posCur);
			}
		} else {	// forward
			if (ring.bDelete) {
				m_aRing.erase(posCur);
				m_posDel = posNext;	// save position after last deletion for cascade
			}
		}
	}
	// Mac: modulated globals are read from a copy; m_globs stays damped
	PARAM_VALS	globs = m_globs;
	for (int iGlobal = 0; iGlobal < GLOBAL_COUNT; iGlobal++) {
		int	iParam = MapGlobalToParam(iGlobal);
		if (m_aGlobalMod[iParam])
			globs.a[iParam] += m_aGlobalMod[iParam];
		if (m_aGlobalOscOut[iParam])	// Mac addition: the global's oscillator, after damping
			globs.a[iParam] += m_aGlobalOscOut[iParam] * GetExtraOscAmp(OSC_Global, iParam);
	}
	m_globRing.fRot = globs.fRotateSpeed / 5 * 180;
	m_globRing.fStarRatio = std::max(std::pow(2, globs.fStarFactor), MIN_STAR_RATIO);
	m_globRing.fPinwheel = globs.fPinwheel;
	double	r = std::max(std::pow(2, globs.fAspectRatio), MIN_ASPECT_RATIO);
	m_globRing.ptScale.x = r > 1 ? r : 1;
	m_globRing.ptScale.y = r < 1 ? 1 / r : 1;
	m_globRing.ptShift.x = std::sin(globs.fSkewAngle) * globs.fSkewRadius;
	m_globRing.ptShift.y = std::cos(globs.fSkewAngle) * globs.fSkewRadius;
	m_globRing.fEvenCurve = globs.fEvenCurve;
	m_globRing.fOddCurve = globs.fOddCurve / m_globRing.fStarRatio;
	m_globRing.fEvenShear = globs.fEvenShear + 1;
	m_globRing.fOddShear = globs.fOddShear + 1;
	m_globRing.fLineWidth = DTOF(globs.fLineWidth);
	m_globRing.nPolySides = Round(globs.fPolySides);
}

// ported from WhorldDraw.cpp CWhorldDraw::DrawRing
inline void WhorldEngine::DrawRing(IRenderer& renderer, bool bFilled,
	int iFirstPoint, int nPoints, int nVertices, bool bCurved) const
{
	// BeginFigure, then AddBeziers(nVertices) or AddLines(nPoints - 1), EndFigure(closed)
	renderer.AddFigure(&m_aPt[iFirstPoint], bCurved ? nVertices : nPoints - 1, bCurved, bFilled);
}

// A ring's brush: its color with the ring fade (Mac port), inverted in RGB
// while Invert Color is on (Mac addition, V1's WhorldView.cpp
// CWhorldView::InvertColor, which XORs ring colors with 0xffffff: lightness
// flips as well as hue). V1 inverts the stored colors of existing rings;
// inverting as drawn does the same for live rings, and keeps snapshots and
// movie frames (which carry their own ring colors) consistent with the
// switch. The background, and outlines in its color, aren't affected.
inline ColorF WhorldEngine::RingBrush(const ColorF& clr, float fFade) const
{
	ColorF	c = clr;
	if (m_main.bInvertColor) {
		c.r = 1 - c.r;
		c.g = 1 - c.g;
		c.b = 1 - c.b;
	}
	c.a *= fFade;
	return c;
}

// ported from WhorldDraw.cpp CWhorldDraw::DrawOutline
inline void WhorldEngine::DrawOutline(IRenderer& renderer, const RING& ring, float fLineWidth, float fFade) const
{
	ColorF	clrBrush;
	if (ring.nDrawMode & DM_OUTLINE) {	// if ring is outlined
		clrBrush = m_clrBkgndBrush;	// use background color
		clrBrush.a *= fFade;	// ring fade (Mac port): the outline fades with its ring
	} else {	// ring isn't outlined
		// outline anyway to ensure rings overlap completely
		fLineWidth = 1;	// override line width
		clrBrush = m_clrDrawBrush;	// use fill color (already faded)
	}
	renderer.StrokePath(clrBrush, fLineWidth);
}

// Ring fade (new in the Mac port): the alpha factor for a ring the Rings
// limit removes after fRingsLeft more rings are added (fractional, so the
// fade is smooth between ring additions).
float WhorldEngine::RingFadeFactor(double fRingsLeft, int nFadeRings) const
{
	double	f = Clamp(fRingsLeft / nFadeRings, 0, 1);
	if (m_bRingFadeEased)
		f = f * f * (3 - 2 * f);	// smoothstep: slow to start, slow to finish
	return DTOF(f);
}

// Ring fade at the canvas (new in the Mac port): the ring's vertices as Draw
// computes them, measured instead of drawn. Draw deletes a ring with no
// vertex left on the canvas (the canvas rectangle at the ring's origin);
// how far the nearest vertex is outside it. (2026-11-14 to 2026-11-23 the
// view's edge ended the rings too; the user's rule, 2026-11-23: Fade fades
// only the oldest rings, though they're off screen.)
double WhorldEngine::RingCanvasMargin(const RING& ring, double fZoom, double fSnapshotScale, DPoint ptWndCenter) const
{
	DPoint	ptOrg(ring.ptOrigin);
	if (m_bSnapshotMode)
		ptOrg *= fSnapshotScale;
	int		nSides = Clamp(ring.nSides + m_globRing.nPolySides, 1, MAX_SIDES);
	double	fRot = ring.fRot + m_globRing.fRot;
	double	afRot[2] = {fRot, fRot + ring.fPinwheel + M_PI_ / nSides * m_globRing.fPinwheel};
	double	fRad = ring.fRadius * fZoom;
	double	arRad[2] = {fRad, fRad * ring.fStarRatio * m_globRing.fStarRatio};
	DPoint	ptScale(DPoint(ring.ptScale) * m_globRing.ptScale);
	DPoint	aptRad[2] = {ptScale * arRad[0], ptScale * arRad[1]};
	DPoint	ptShift((DPoint(ring.ptShift) * fZoom + DPoint(m_globRing.ptShift) * fRad)
		+ ptOrg + ptWndCenter);
	double	fDelta = M_PI_ / nSides;
	int		nVertices = nSides * 2;
	RectF	rBounds(m_rCanvas);	// Draw's visibility test: a vertex inside the canvas, offset by the origin
	OffsetRect(rBounds, DTOF(ptOrg.x), DTOF(ptOrg.y));
	double	fCanvas = HUGE_VAL;	// the nearest vertex's distance outside it (<= 0: inside)
	for (int iVert = 0; iVert < nVertices; iVert++) {
		int	bOdd = iVert & 1;
		double	fTheta = fDelta * iVert + afRot[bOdd];
		DPoint	pt(std::sin(fTheta) * aptRad[bOdd].x + ptShift.x, std::cos(fTheta) * aptRad[bOdd].y + ptShift.y);
		fCanvas = std::min(fCanvas, std::max(std::max(rBounds.left - pt.x, pt.x - rBounds.right),
			std::max(rBounds.top - pt.y, pt.y - rBounds.bottom)));
	}
	return fCanvas;
}

// ported from WhorldDraw.cpp CWhorldDraw::OnDraw
bool WhorldEngine::Draw(IRenderer& renderer)
{
	renderer.SetAntialiasing(m_bAntialiasMode);	// device state on Windows
	UpdateModulation();	// Mac addition: before anything reads the effective master
	ResizeCanvas();	// order matters: AddRing uses m_rCanvas
	if (!m_bIsPaused) {	// if unpaused
		TimerHook();	// do time-based updates
	} else {	// paused
		if (m_movie.IsReading() && !m_bRedrawing) {	// if playing movie (Mac port: not when redrawing)
			ReadMovieFrame();	// read its next frame
		}
	}
	// after reading movie frame but before any drawing
	if (m_main.bMirror) {	// if mirroring
		renderer.BeginQuadMirror();	// clip drawing to top left quadrant
	}
	renderer.Clear(m_clrBkgnd);	// clear to specified color
	m_clrBkgndBrush = m_clrBkgnd;
	bool	bConvex = m_main.bConvex;
	// Ring iteration replaces POSITION with GetNext (head to tail) or, in
	// convex mode, GetPrev (tail to head). bLast is the original's
	// "posNext == NULL" after fetching the current ring.
	auto	itFwd = m_aRing.begin();
	auto	itRev = m_aRing.rbegin();
	auto	HasNext = [&]() { return bConvex ? itRev != m_aRing.rend() : itFwd != m_aRing.end(); };
	auto	GetNextRing = [&]() -> RING& { return bConvex ? *itRev++ : *itFwd++; };
	ColorF	clrPrev = {0, 0, 0, 0};	// uninitialized in the original if no rings
	bool	bPrevSkipFill = false;
	bool	bXor = false;	// Mac port: XOR mode set in the renderer (V1's X-Ray)
	if (bConvex) {
		if (!m_aRing.empty()) {
			const RING&	ringTail = m_aRing.back();
			clrPrev = ringTail.clrCur;
			bPrevSkipFill = ringTail.bSkipFill;
		}
	}
	DPoint	ptWndCenter(m_szTarget.width / 2, m_szTarget.height / 2);
	int		nPoints = 0;			// number of points in current ring
	int		nPrevPoints = 0;		// number of points in previous ring
	int		nPrevVertices = 0;		// number of vertices in previous ring if it's curved
	bool	bPrevCurved = false;	// true if previous ring is curved, else it's straight
	double	fZoom = m_fZoom;
	double	fSnapshotScale = 0;		// prevents uninitialized variable compiler warning
	if (m_bSnapshotMode) {	// if we're displaying a snapshot
		double	fSnapshotHorzScale = FTOD(m_szTarget.width) / m_dsSnapshot.szTarget.width;
		double	fSnapshotVertScale = FTOD(m_szTarget.height) / m_dsSnapshot.szTarget.height;
		fZoom *= std::min(fSnapshotHorzScale, fSnapshotVertScale);
		fSnapshotScale = fZoom;
		fZoom *= m_dsSnapshot.fZoom;
	}
	// Ring fade (Mac port; the Fade master property): the oldest Fade rings
	// fade from full to nothing, oldest faintest, and younger rings aren't
	// touched (the user's rule, 2026-11-23). Counted back from where the
	// rings end: the Rings limit or the canvas, whichever comes first.
	// Live, a ring is removed when it becomes ring number m_nMaxRings
	// counting from the newest, at the next ring addition, which is fPhase
	// of a ring spacing away. A snapshot or movie frame doesn't record the
	// limit, so its own ring count stands in, and the rings are taken to
	// grow outward (newest first in the list). The view's edge isn't an end:
	// rings that leave it keep their strength until they're among the
	// oldest, though that's off screen (2026-11-14 to 2026-11-23 it was,
	// which could fade every ring on screen: glassFlower at Rings 1000,
	// Canvas 300, Fade 200). Rings growing outward only: in reverse they
	// end at the center.
	const int	nRingCount = static_cast<int>(m_aRing.size());
	int		nFadeLimit = m_bSnapshotMode ? nRingCount : m_nMaxRings == INT_MAX ? kMostRings : m_nMaxRings;
	const int	nFadeRings = Clamp(Round(m_masterEff.fFade), 0, 200);	// Mac: modulated
	bool	bNewestFirst = m_bSnapshotMode || m_params.fRingGrowth >= 0;	// AddRing: push_front unless reverse
	bool	bCanvasFade = nFadeRings > 0 && nRingCount > 0 && bNewestFirst;
	bool	bFade = nFadeRings > 0 && nRingCount > 0;
	double	fPhase = 0;	// progress toward the next ring addition, 0..1
	if (bFade && !m_bSnapshotMode && m_params.fRingSpacing > 0)
		fPhase = Clamp(1 + m_fRingOffset / m_params.fRingSpacing, 0, 1);
	// a change to Fade or the Rings limit shows at once, not slowly (below)
	bool	bFadeChanged = nFadeRings != m_nFadeRingsShown || nFadeLimit != m_nFadeLimitShown;
	m_nFadeRingsShown = nFadeRings;
	m_nFadeLimitShown = nFadeLimit;
	// The canvas's end, in age: where Fade 0 would end the rings, the
	// youngest ring off the canvas (the canvas deletes it and every ring
	// older, as on Windows; they're kept now until faded out, below). So
	// Fade 1 looks like Fade 0 but for the oldest ring fading out (the
	// user's report, 2026-11-23: a prediction of where rings would leave,
	// from the radius, hid many rings at Fade 1, a spiky ring's inner points
	// leaving far more slowly). Live the end moves a little at a time, and
	// the faded rings stay the oldest Fade rings as it moves: inward when a
	// ring goes off, a ring's fade dropping about 0.05 a frame, so it fades
	// out (Fade 1: in a third of a second) and a ring that goes off early
	// (rings of different shapes, as in glassFlower and horn worm) dims its
	// elders smoothly; outward slowly, a quarter of the way a second; with
	// no ring off, it stays where the last one went. A ring added moves it
	// one age, as it does every ring. (2026-11-20 to 2026-11-23 each ring
	// faded by its own distance from the end, which spread the fade over
	// many younger rings where their shapes differ; before that, one end at
	// the first ring past it jumped back and forth, and the outer rings
	// flickered.)
	double	fEndAge = HUGE_VAL;
	if (bFade && bCanvasFade) {
		double	fTarget = HUGE_VAL;	// the youngest ring off the canvas
		int		iAge = 0;	// 0 = newest (the list's front, growing outward)
		for (const RING& ring : m_aRing) {
			if (m_bOldestFirst)
				break;
			if (RingCanvasMargin(ring, fZoom, fSnapshotScale, ptWndCenter) > 0) {
				fTarget = iAge;
				break;
			}
			iAge++;
		}
		if (m_bOldestFirst) {	// the youngest of the oldest rings that are all off
			iAge = nRingCount;
			for (auto it = m_aRing.rbegin(); it != m_aRing.rend()
				&& RingCanvasMargin(*it, fZoom, fSnapshotScale, ptWndCenter) > 0; ++it)
				fTarget = --iAge;
		}
		double	fNone = nRingCount + nFadeRings;	// past the oldest ring by Fade: none faded
		if (m_bSnapshotMode) {
			fEndAge = std::min(fTarget, fNone);
		} else {
			// kept while Fade changes, so moving it is smooth (the user's
			// report, 2026-11-23: found again, every ring showed at once while
			// the slider moved, and faded again when it stopped)
			bool	bKnown = m_fFadeEndAge >= 0;
			double	fPrev = bKnown ? std::min(m_fFadeEndAge + static_cast<double>(m_nRingsAdded - m_nFadeEndRingsAdded), fNone)
				: fNone;	// Fade just turned on: from none faded
			double	fRise = 0.25 * nFadeRings / std::max(m_nFrameRate, uint32_t(1));
			// Inward, as fast as rings are born, or it could never catch up
			// with them (2026-12-22: at a low Fade the rings went on far past
			// the canvas, thousands of them), and beyond that by 0.05 of a
			// ring's fade a frame, or faster when it's far behind
			double	fBorn = !m_bIsPaused && m_params.fRingSpacing > 0
				? std::fabs(m_params.fRingGrowth) / m_params.fRingSpacing : 0;
			if (fTarget < fPrev)
				fEndAge = std::max(fTarget, fPrev - fBorn - std::max(0.05 * nFadeRings, 0.02 * (fPrev - fTarget)));
			else if (fTarget < HUGE_VAL)	// outward, slowly
				fEndAge = std::min(fTarget, fPrev + fRise);
			else	// none off the canvas: where the last one went
				fEndAge = fPrev;
		}
		if (fEndAge >= fNone)
			fEndAge = HUGE_VAL;
	}
	m_fFadeEndAge = bFade && bCanvasFade ? fEndAge : -1;	// HUGE_VAL: no end yet
	m_nFadeEndRingsAdded = m_nRingsAdded;
	int		iRingDrawn = 0;	// rings drawn so far, for the ring's place in the list
	if (m_bFadeTrace)
		m_aFadeTrace.clear();
	// ring trimming (Mac, 2026-12-08): the rings nearest the cap fade out,
	// counted from the newest as AddRing adds them (front, or back in reverse)
	const bool	bTrimFade = !m_bSnapshotMode && m_fRingCap < HUGE_VAL && nRingCount > 0;
	if (!m_bSnapshotMode)
		m_fRingCapDrawn = m_fRingCap;
	const bool	bTrimNewestFirst = m_params.fRingGrowth >= 0;
	// as the Rings limit's fade: the oldest reaches 0 as the next ring is born
	const double	fTrimPhase = bTrimFade && m_params.fRingSpacing > 0
		? Clamp(1 + m_fRingOffset / m_params.fRingSpacing, 0, 1) : 0;
	// oldest first (Mac, 2026-12-22): rings fade out as they leave
	const bool	bOldestFirst = m_bOldestFirst && !m_bSnapshotMode && m_params.fRingGrowth >= 0;
	while (HasNext()) {	// ring loop
		RING&	ring = GetNextRing();
		bool	bLast = !HasNext();
		float	fFade = 1;	// ring fade: this ring's alpha factor
		int		iRingAge = 0;	// and its age, 0 = newest (known while fading)
		if (bTrimFade) {
			int	iFront = bConvex ? nRingCount - 1 - iRingDrawn : iRingDrawn;
			int	iNewest = bTrimNewestFirst ? iFront : nRingCount - 1 - iFront;
			fFade = RingFadeFactor(m_fRingCap - iNewest - fTrimPhase, kTrimFadeRings);
		}
		if (bFade) {
			int	iFront = bConvex ? nRingCount - 1 - iRingDrawn : iRingDrawn;	// place from the list's front
			int	iNewest = bNewestFirst ? iFront : nRingCount - 1 - iFront;	// 0 = newest
			double	fLeft = nFadeLimit - iNewest - fPhase;
			fLeft = std::min(fLeft, fEndAge - iNewest);	// the canvas
			fFade = std::min(fFade, RingFadeFactor(fLeft, nFadeRings));	// and trimming (Mac)
			iRingAge = iNewest;
		}
		if (bOldestFirst)
			fFade = std::min(fFade, ring.fLeave);
		// Live, a ring fades out as fast as it needs to but comes back only
		// slowly, a quarter of the way a second: a ring whose shape turns or
		// changes (a star, a squashed polygon) comes nearer the edge and goes
		// back each turn, and its fade otherwise pulsed (2026-11-20). A lower
		// Fade or a higher Rings limit brings rings back at once (2026-11-23:
		// gradually, it looked as if Fade faded more rings than it said).
		if (!m_bSnapshotMode) {
			if (!bFadeChanged && ring.fFadeShown >= 0 && fFade > ring.fFadeShown)
				fFade = std::min(fFade, ring.fFadeShown + 0.25f / std::max(m_nFrameRate, uint32_t(1)));
			ring.fFadeShown = fFade;
		}
		if (m_bFadeTrace)
			m_aFadeTrace.push_back({&ring, fFade});
		iRingDrawn++;
		// Mac: never thinner than 1 pixel, whatever the oscillator,
		// modulation or an old patch's value (the user's request, 2026-11-24)
		double	fLineWidth = ring.fLineWidth + m_globRing.fLineWidth;
		if (m_bLineWidthFloor)
			fLineWidth = std::max(fLineWidth, 1.0);
		DPoint	ptOrg(ring.ptOrigin);
		if (m_bSnapshotMode) {	// if we're displaying a snapshot
			ptOrg *= fSnapshotScale;	// apply snapshot scaling to ring's origin
			fLineWidth *= fSnapshotScale;	// and line width
			if (m_dsSnapshot.nFlags & Snapshot::SF_V1) {	// if V1 snapshot
				// V1 shifted filled ring colors by one ring in convex mode, so V2's
				// fix for that must be disabled to display a V1 snapshot correctly.
				clrPrev = ring.clrCur;	// emulate legacy convex mode color behavior
			}
		}
		RectF	rBounds(m_rCanvas);
		OffsetRect(rBounds, DTOF(ptOrg.x), DTOF(ptOrg.y));
		int		nSides = ring.nSides + m_globRing.nPolySides;
		nSides = Clamp(nSides, 1, MAX_SIDES);
		double	fRot = ring.fRot + m_globRing.fRot;
		double	afRot[2] = {fRot, fRot + ring.fPinwheel + M_PI_ / nSides * m_globRing.fPinwheel};
		double	fRad = ring.fRadius * fZoom;
		double	arRad[2] = {fRad, fRad * ring.fStarRatio * m_globRing.fStarRatio};
		DPoint	ptScale(DPoint(ring.ptScale) * m_globRing.ptScale);
		DPoint	aptRad[2] = {ptScale * arRad[0], ptScale * arRad[1]};
		DPoint	ptShift((DPoint(ring.ptShift) * fZoom + DPoint(m_globRing.ptShift) * fRad)
			+ ptOrg + ptWndCenter);
		double	fDelta = M_PI_ / nSides;
		int		nVertices = nSides * 2;	// two vertices per side
		bool	bRingVisible = false;
		double	fCurveLenCW[2];
		fCurveLenCW[0] = ring.fEvenCurve + m_globRing.fEvenCurve;
		fCurveLenCW[1] = ring.fOddCurve + m_globRing.fOddCurve;
		bool	bCurved = fCurveLenCW[0] != 0 || fCurveLenCW[1] != 0;
		if (bCurved) {	// if ring is curved
			nPoints = nVertices * 3 + 1;	// three per Bezier plus one for start point
		} else {	// ring is straight
			nPoints = nVertices + 1;	// one extra for end point, same as start point
		}
		if (ring.nDrawMode & DM_FILL) {	// if ring is filled
			// The original uses memcpy, whose source and destination overlap
			// when this ring has fewer points than the previous one. MSVC's
			// memcpy handles overlap like memmove, so use memmove.
			std::memmove(m_aPt + nPoints, m_aPt, nPrevPoints * sizeof(PointF));
		}
		if (bCurved) {	// if ring is curved
			double	fCurveLenCCW[2];
			fCurveLenCCW[0] = fCurveLenCW[0] * (ring.fEvenShear + m_globRing.fEvenShear);
			fCurveLenCCW[1] = fCurveLenCW[1] * (ring.fOddShear + m_globRing.fOddShear);
			// current ring's final control point clobbers previous ring's first point
			PointF	ptPrevRingStart = m_aPt[nPoints];	// so make a backup
			PointF	*pPt = &m_aPt[2];	// first two points are set after loop
			for (int iVert = 0; iVert < nVertices; iVert++) {	// innermost loop
				int	bOdd = iVert & 1;
				double	fTheta = fDelta * iVert + afRot[bOdd];
				DPoint	pt;	// compute curve points from real vertex
				pt.x = std::sin(fTheta) * aptRad[bOdd].x + ptShift.x;
				pt.y = std::cos(fTheta) * aptRad[bOdd].y + ptShift.y;
				PointF	ptStart = {DTOF(pt.x), DTOF(pt.y)};	// single precision
				if (PtInRect(rBounds, ptStart))
					bRingVisible = true;
				DPoint	ptVec(pt - ptShift);	// vector from vertex to origin
				double	rLen = fCurveLenCW[bOdd];	// get clockwise curve vector length
				PointF	ptCtrl2 =
					{DTOF(pt.x - ptVec.y * rLen), DTOF(pt.y + ptVec.x * rLen)};
				*pPt++ = ptCtrl2;	// previous segment's second control point
				*pPt++ = ptStart;	// current segment's start point
				rLen = fCurveLenCCW[bOdd];	// get counter-clockwise curve vector length
				PointF	ptCtrl1 =
					{DTOF(pt.x + ptVec.y * rLen), DTOF(pt.y - ptVec.x * rLen)};
				*pPt++ = ptCtrl1;	// current segment's first control point
			}
			m_aPt[0] = m_aPt[nPoints - 1];	// set start point
			m_aPt[1] = m_aPt[nPoints];	// set first segment's first control point
			m_aPt[nPoints] = ptPrevRingStart;	// restore previous ring's start point
		} else {	// ring is straight
			for (int iVert = 0; iVert < nVertices; iVert++) {	// innermost loop
				int	bOdd = iVert & 1;
				double	fTheta = fDelta * iVert + afRot[bOdd];
				PointF	pt;
				pt.x = DTOF(std::sin(fTheta) * aptRad[bOdd].x + ptShift.x);
				pt.y = DTOF(std::cos(fTheta) * aptRad[bOdd].y + ptShift.y);
				m_aPt[iVert] = pt;
				if (PtInRect(rBounds, pt))
					bRingVisible = true;
			}
			m_aPt[nPoints - 1] = m_aPt[0];	// close figure
		}
		if (!m_bIsPaused) {	// if unpaused
			ring.bDelete = !bRingVisible;	// mark invisible ring for deletion
			// Mac port, ring fade: kept until faded out, so the fade stays by
			// age (the rings after it go too, a ring a frame; they're older,
			// so faded out too). With Fade off, as on Windows.
			if (bOldestFirst)
				;	// RemoveOldestFirst decides, once every ring is known
			else if (ring.bDelete && bCanvasFade && fFade > 0)
				ring.bDelete = false;
			// Every ring past the fade's end goes now (2026-12-22): a ring a
			// frame was too slow where more than one is born, and they piled
			// up unseen, thousands of them. All but the first, which a
			// convex ring is filled against.
			if (!bOldestFirst && bCanvasFade && fFade <= 0 && iRingAge >= fEndAge + 1)
				ring.bDelete = true;
		}
		// Mac port: the ring's X-Ray bit, which V2 keeps in the draw mode but
		// ignores, draws it in XOR mode as V1 did (WhorldView.cpp, SetROP2
		// R2_XORPEN for DM_XRAY; the user's request, 2026-11-23)
		if (((ring.nDrawMode & DM_XRAY) != 0) != bXor) {
			bXor = !bXor;
			renderer.SetXorMode(bXor);
		}
		if (ring.nDrawMode & DM_FILL) {	// if ring is filled
			if (!ring.bSkipFill && !bPrevSkipFill) {	// if not skipping ring
				if (!bConvex || nPrevPoints) {	// if concave or previous ring is valid
					renderer.BeginPath();	// OPEN_GEOMETRY_SINK
					DrawRing(renderer, true, 0, nPoints, nVertices, bCurved);
					if (nPrevPoints) {	// if previous ring is valid
						DrawRing(renderer, true, nPoints, nPrevPoints, nPrevVertices, bPrevCurved);
					}
					renderer.EndPath();	// CLOSE_GEOMETRY_SINK
					m_clrDrawBrush = RingBrush(bConvex ? clrPrev : ring.clrCur, fFade);
					renderer.FillPath(m_clrDrawBrush);
					DrawOutline(renderer, ring, DTOF(fLineWidth), fFade);
				}
				if (bConvex && bLast) {	// if convex and last ring, draw bullseye
					renderer.BeginPath();
					DrawRing(renderer, true, 0, nPoints, nVertices, bCurved);
					renderer.EndPath();
					m_clrDrawBrush = RingBrush(ring.clrCur, fFade);
					renderer.FillPath(m_clrDrawBrush);
					DrawOutline(renderer, ring, DTOF(fLineWidth), fFade);
				}
			}
		} else {	// ring is line
			renderer.BeginPath();
			DrawRing(renderer, false, 0, nPoints, nVertices, bCurved);
			renderer.EndPath();
			m_clrDrawBrush = RingBrush(ring.clrCur, fFade);
			renderer.StrokePath(m_clrDrawBrush, DTOF(fLineWidth));
		}
		nPrevPoints = nPoints;
		nPrevVertices = nVertices;
		clrPrev = ring.clrCur;
		bPrevSkipFill = ring.bSkipFill;
		bPrevCurved = bCurved;
	}
	if (bXor)	// Mac port: the rest blends normally
		renderer.SetXorMode(false);
	if (m_main.bMirror) {	// if mirroring
		renderer.EndQuadMirror();	// copy top left quadrant to the other three
	}
	if (!m_bIsPaused) {	// if unpaused
		if (bOldestFirst) {	// Mac addition
			RemoveOldestFirst(fEndAge);
		} else if (m_posDel != m_aRing.end()) {  // if delete requested
			RING&	ring = *m_posDel;
			ring.bDelete = true;	// cascade delete
		}
		if (m_movie.IsWriting()) {
			if (!m_movie.Write(*GetSnapshot())) {
				OnMovieError(RC_MOVIE_RECORD);
			}
		}
	} else {	// paused
		// if we're displaying a snapshot and it should be letterboxed
		if (m_bSnapshotMode && m_bSnapshotLetterbox) {
			DrawSnapshotLetterbox(renderer);	// sets background brush color
		}
	}
	m_nFrameCount++;
	return true;
}

// ported from WhorldDraw.cpp CWhorldDraw::DrawSnapshotLetterbox
void WhorldEngine::DrawSnapshotLetterbox(IRenderer& renderer)
{
	const float fMinBarEpsilon = 0.5;	// half a device-independent pixel
	m_clrBkgndBrush = MakeColor(0, 0, 0);	// set background color to black
	double	fSnapshotHorzScale = FTOD(m_szTarget.width) / m_dsSnapshot.szTarget.width;
	double	fSnapshotVertScale = FTOD(m_szTarget.height) / m_dsSnapshot.szTarget.height;
	if (fSnapshotHorzScale > fSnapshotVertScale) {	// if target is too wide for snapshot
		// draw vertical bars left and right of snapshot
		float	fBarWidth = DTOF((m_szTarget.width - (m_dsSnapshot.szTarget.width * fSnapshotVertScale)) / 2);
		if (fBarWidth < fMinBarEpsilon)	// if width is less than epsilon
			return;	// don't draw infinitesimal bars
		renderer.FillRect(RectF{0, 0, fBarWidth, m_szTarget.height}, m_clrBkgndBrush);
		renderer.FillRect(
			RectF{m_szTarget.width - fBarWidth, 0, m_szTarget.width, m_szTarget.height}, m_clrBkgndBrush);
	} else {	// if target is too narrow for snapshot
		// draw horizontal bars above and below snapshot
		float	fBarHeight = DTOF((m_szTarget.height - (m_dsSnapshot.szTarget.height * fSnapshotHorzScale)) / 2);
		if (fBarHeight < fMinBarEpsilon)	// if height is less than epsilon
			return;	// don't draw infinitesimal bars
		renderer.FillRect(RectF{0, 0, m_szTarget.width, fBarHeight}, m_clrBkgndBrush);
		renderer.FillRect(
			RectF{0, m_szTarget.height - fBarHeight, m_szTarget.width, m_szTarget.height}, m_clrBkgndBrush);
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::CaptureBitmap (image size)
IntSize WhorldEngine::GetCaptureSize(uint32_t nFlags, IntSize szImage) const
{
	if (nFlags & EF_USE_VIEW_SIZE) {	// if using view size as image size
		szImage.cx = Round(m_szTarget.width);	// override specified image size
		szImage.cy = Round(m_szTarget.height);
	}
	return szImage;
}

// The current frame drawn again as if the view were szTarget DIPs, without
// advancing (Mac port: Syphon's fixed-size output, drawn by a renderer at
// its own scale). Paused for the drawing, as DrawCapture is, so nothing
// ticks or is deleted, and a movie being recorded doesn't get the frame.
bool WhorldEngine::DrawAtSize(IRenderer& renderer, SizeF szTarget)
{
	bool	bSavePaused = m_bIsPaused;
	SizeF	szSaveTarget = m_szTarget;
	m_bIsPaused = true;	// paused: no tick, no ring deletion, no movie recording
	m_bRedrawing = true;	// and no movie frame read
	m_szTarget = szTarget;
	bool	bResult = Draw(renderer);
	m_szTarget = szSaveTarget;
	m_bRedrawing = false;
	m_bIsPaused = bSavePaused;
	return bResult;
}

// ported from WhorldDraw.cpp CWhorldDraw::CaptureBitmap (step 2, drawing)
// and WhorldThread.cpp CWhorldThread::OnCaptureBitmap (antialiasing on)
bool WhorldEngine::DrawCapture(IRenderer& renderer, uint32_t nFlags, IntSize szImage)
{
	szImage = GetCaptureSize(nFlags, szImage);
	bool	bPrevAntialias = m_main.bAntialiasing;	// CSetAntialiasing saves state
	SetAntialiasing(true);	// enable antialiasing
	// CSaveObj: save pause state, zoom and target size; set pause state
	bool	bSavePaused = m_bIsPaused;
	double	fSaveZoom = m_fZoom;
	SizeF	szSaveTarget = m_szTarget;
	m_bIsPaused = true;
	uint32_t	nScaleType = nFlags & EF_SCALE_FIT_BOTH;
	if (nScaleType) {	// if scaling
		double	fHorzScale = FTOD(szImage.cx) / std::max(m_szTarget.width, 1.0f);
		double	fVertScale = FTOD(szImage.cy) / std::max(m_szTarget.height, 1.0f);
		double	fScale;
		switch (nScaleType) {
		case EF_SCALE_FIT_WIDTH:
			fScale = fHorzScale;	// fit width only
			break;
		case EF_SCALE_FIT_HEIGHT:
			fScale = fVertScale;	// fit height only
			break;
		default:	// fit both width and height
			fScale = std::min(fHorzScale, fVertScale);
		}
		m_fZoom *= fScale;	// apply scale to zoom
	}
	m_szTarget = SizeF{DTOF(szImage.cx), DTOF(szImage.cy)};	// set target size to image size
	bool	bResult = Draw(renderer);	// draw as usual; geometry is frozen because we're paused
	// restore state (CSaveObj destructors, then ~CSetAntialiasing)
	m_szTarget = szSaveTarget;
	m_fZoom = fSaveZoom;
	m_bIsPaused = bSavePaused;
	SetAntialiasing(bPrevAntialias);
	return bResult;
}

// ported from WhorldDraw.cpp CWhorldDraw::GetSnapshot
std::unique_ptr<Snapshot> WhorldEngine::GetSnapshot() const
{
	int	nRings = static_cast<int>(m_aRing.size());
	std::unique_ptr<Snapshot>	pSnapshot(Snapshot::Alloc(nRings));
	GetSnapshotDrawState(nRings, pSnapshot->m_drawState);	// save drawing state
	pSnapshot->m_globRing = m_globRing;	// save global ring data
	// save ring list
	std::copy(m_aRing.begin(), m_aRing.end(), pSnapshot->m_aRing.begin());
	return pSnapshot;
}

// ported from WhorldDraw.cpp CWhorldDraw::SetSnapshot
void WhorldEngine::SetSnapshot(const Snapshot& snapshot)
{
	int	nRings = SetSnapshotDrawState(snapshot.m_drawState);	// restore drawing state
	m_globRing = snapshot.m_globRing;	// restore global ring data
	// restore ring list
	RemoveAllRings();	// empty ring list
	m_fFadeEndAge = -1;	// Mac port: the ring fade's end found again
	for (int iRing = 0; iRing < nRings; iRing++) {	// for each snapshot ring
		m_aRing.push_back(snapshot.m_aRing[iRing]);	// add ring to list
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::EnterSnapshotMode
void WhorldEngine::EnterSnapshotMode()
{
	if (m_pPrevSnapshot == nullptr) {	// if not already in snapshot mode
		m_pPrevSnapshot = GetSnapshot();	// take snapshot of current state
		m_fZoom = 1;	// in snapshot mode, zoom is relative to snapshot's zoom
	}
	m_bIsPaused = true;	// pause display; pointless otherwise
	m_bSnapshotMode = true;
}

// ported from WhorldDraw.cpp CWhorldDraw::ExitSnapshotMode
void WhorldEngine::ExitSnapshotMode()
{
	m_bSnapshotMode = false;
	if (m_pPrevSnapshot != nullptr) {	// if previous snapshot exists
		// snapshot is deleted when smart pointer goes out of scope
		std::unique_ptr<const Snapshot>	pSnapshot(std::move(m_pPrevSnapshot));	// take ownership
		SetSnapshot(*pSnapshot);	// restore snapshot
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::GetSnapshotDrawState
inline void WhorldEngine::GetSnapshotDrawState(int nRings, DRAW_STATE& drawState) const
{
	// the original asserts !m_bSnapshotMode: snapshots of snapshots aren't allowed
	drawState.szTarget = m_szTarget;
	drawState.fZoom = m_fZoom;
	drawState.clrBkgnd = m_clrBkgnd;
	drawState.nRings = nRings;
	drawState.bConvex = m_main.bConvex;
	drawState.nFlags = 0;
	drawState.bMirror = m_main.bMirror;
	drawState.nReserved = 0;
}

// ported from WhorldDraw.cpp CWhorldDraw::SetSnapshotDrawState
inline int WhorldEngine::SetSnapshotDrawState(const DRAW_STATE& drawState)
{
	m_dsSnapshot = drawState;	// copy entire draw state
	m_clrBkgnd = drawState.clrBkgnd;	// update background color
	m_main.bConvex = drawState.bConvex;	// update convex flag
	m_main.bMirror = drawState.bMirror;	// update mirror flag
	return drawState.nRings;	// return ring count
}

// ported from WhorldDraw.cpp CWhorldDraw::SetFrameRate
bool WhorldEngine::SetFrameRate(uint32_t nFrameRate)
{
	if (!nFrameRate) {
		assert(0);	// zero frame rate is intolerable
		return false;	// avoid divide by zero when calculating period
	}
	m_nFrameRate = nFrameRate;
	m_oscOrigin.SetTimerFreq(nFrameRate);
	return true;
}

// Property change handlers

// ported from WhorldThread.cpp CWhorldThread::OnMasterPropChange
void WhorldEngine::OnMasterPropChange(int iProp)
{
	ComputeModulation();	// Mac addition: the handlers read the effective master
	switch (iProp) {
	case MASTER_Copies:
	case MASTER_Spread:
		OnCopiesChange();
		break;
	case MASTER_Zoom:
		OnSetZoom(m_master.fZoom, false);
		break;
	case MASTER_Tempo:
		OnTempoChange();
		break;
	case MASTER_HueSpan:
		OnHueSpanChange();
		break;
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnMainPropChange
void WhorldEngine::OnMainPropChange(int iProp)
{
	switch (iProp) {
	case MAIN_Origin:
		OnSetOrigin(m_main.dptOrigin, false);
		break;
	case MAIN_OrgMotion:
		OnOriginMotionChange();
		break;
	case MAIN_LoopHue:
		OnHueSpanChange();
		break;
	case MAIN_Antialiasing:
		SetAntialiasing(m_main.bAntialiasing);
		break;
	}
}

void WhorldEngine::OnMasterPropChange()
{
	for (int iProp = 0; iProp < MASTER_COUNT; iProp++) {	// for each master property
		OnMasterPropChange(iProp);
	}
}

void WhorldEngine::OnMainPropChange()
{
	for (int iProp = 0; iProp < MAIN_COUNT; iProp++) {	// for each main property
		OnMainPropChange(iProp);
	}
}

// Command handlers (WhorldThread.cpp): these run in the render thread's context

// ported from WhorldThread.cpp CWhorldThread::OnSetParam
void WhorldEngine::OnSetParam(int iParam, double fVal)
{
	GetParamRow(iParam).fVal = fVal;
}

// ported from WhorldThread.cpp CWhorldThread::OnSetWaveform
void WhorldEngine::OnSetWaveform(int iParam, int iWave)
{
	GetParamRow(iParam).iWave = iWave;
	m_aOsc[iParam].SetWaveform(iWave);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetAmplitude
void WhorldEngine::OnSetAmplitude(int iParam, double fAmp)
{
	GetParamRow(iParam).fAmp = fAmp;
}

// ported from WhorldThread.cpp CWhorldThread::OnSetFrequency
void WhorldEngine::OnSetFrequency(int iParam, double fFreq)
{
	GetParamRow(iParam).fFreq = fFreq;
	m_afParamOscBeats[iParam] = 0;	// Mac: unlocked from the beat
	m_aOsc[iParam].SetFreq(fFreq);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetPulseWidth
void WhorldEngine::OnSetPulseWidth(int iParam, double fPW)
{
	GetParamRow(iParam).fPW = fPW;
	m_aOsc[iParam].SetPulseWidth(fPW);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetGlobalParam
void WhorldEngine::OnSetGlobalParam(int iParam, double fGlobal)
{
	GetParamRow(iParam).fGlobal = fGlobal;
	m_globs.a[iParam] = fGlobal;
}

// ported from WhorldThread.cpp CWhorldThread::OnSetMasterProp
void WhorldEngine::OnSetMasterProp(int iProp, double fVal)
{
	Patch::SetMasterProp(iProp, fVal);
	OnMasterPropChange(iProp);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetMainProp
void WhorldEngine::OnSetMainProp(int iProp, const VARIANT_PROP& prop)
{
	Patch::SetMainProp(iProp, prop);
	OnMainPropChange(iProp);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetPatch
void WhorldEngine::OnSetPatch(const Patch& patch, bool bKeepHue)
{
	Patch&	self = *this;	// upcast to patch data base class
	self = patch;	// copy patch data to base class
	// Fix (not in the original, 2026-11-07):
	// give each oscillator the patch's waveform and pulse width, as
	// OnSetWaveform and OnSetPulseWidth do when a row is edited. The
	// original copies only the patch data, so a loaded patch animated with
	// the previous patch's waveforms (TRIANGLE at startup) until each row
	// was edited. Frequencies need nothing here: TimerHook reads them from
	// the rows each frame. See PORT_PLAN.md "Upstream notes".
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {	// for each parameter
		const PARAM_ROW&	row = GetParamRow(iParam);
		m_aOsc[iParam].SetWaveform(row.iWave);
		m_aOsc[iParam].SetPulseWidth(row.fPW);
	}
	SyncExtraOscillators();	// Mac addition: the master's, globals' and Hue's
	if (m_bHueFromPatch && !bKeepHue) {	// Mac addition: start from the patch's Hue (V1's SetMainInfo); not in Geometry mode
		m_fHue = 0;	// new rings then get the patch's Hue, which offsets them
		m_fHueLoopPos = 0;
		m_fHueLoopBase = 0;	// and a looped range starts there (OnHueSpanChange below)
	}
	OnMasterPropChange();	// handle master property changes
	OnMainPropChange();	// handle main property changes
	OnGlobalsChange();	// handle global parameter changes
	m_bFlushHistory = true;	// suppress interpolation to avoid glitch
}

// ported from WhorldThread.cpp CWhorldThread::OnGetPatch (reply via return)
void WhorldEngine::OnGetPatch(Patch& patch) const
{
	patch = *this;
}

// ported from WhorldThread.cpp CWhorldThread::OnGetStatus (reply via return)
void WhorldEngine::OnGetStatus(Status& status) const
{
	status.params = m_params;
	status.dptOrigin = GetOrigin();
	status.fZoom = m_fZoom;
	status.nRings = static_cast<intptr_t>(m_aRing.size());
}

// ported from WhorldThread.cpp CWhorldThread::OnSetFrameRate
bool WhorldEngine::OnSetFrameRate(uint32_t nFrameRate)
{
	return SetFrameRate(nFrameRate);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetPause
void WhorldEngine::OnSetPause(bool bIsPaused)
{
	m_bIsPaused = bIsPaused;
	if (!bIsPaused) {	// if unpausing
		ExitSnapshotMode();
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnSingleStep
void WhorldEngine::OnSingleStep()
{
	if (m_bIsPaused) {
		if (m_movie.IsReading()) {
			if (m_bIsMoviePaused) {
				m_bMovieSingleStep = true;
			}
		} else {
			TimerHook();
		}
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnSetEmpty
void WhorldEngine::OnSetEmpty()
{
	RemoveAllRings();
	m_fRingOffset = 0;	// add a ring ASAP
}

// ported from WhorldThread.cpp CWhorldThread::OnRandomPhase
void WhorldEngine::OnRandomPhase()
{
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		m_aOsc[iParam].SetPhase(RandDouble());
	}
	// Mac addition: the extra oscillators in use (only those, so a patch
	// without them draws the same random numbers as before)
	for (int i = 0; i < MASTER_COUNT; i++) {
		if (m_aMasterOsc[i].fAmp)
			m_aMasterOscGen[i].SetPhase(RandDouble());
	}
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		if (MapParamToGlobal(iParam) >= 0 && m_aGlobalOsc[iParam].fAmp)
			m_aGlobalOscGen[iParam].SetPhase(RandDouble());
	}
	if (m_oscHue.fAmp)
		m_hueOscGen.SetPhase(RandDouble());
}

// Mac addition (the user's request, 2026-12-08): oscillators for the
// master properties, the globals and Hue, run as the parameters' are (a
// tick a frame, the frame rate their timer), each one's output added to
// its control's value times its amplitude: a master property's to the
// effective master (ComputeModulation, within the property's range), a
// global's after its damping (so it swings as set), Hue's to new rings'.
Oscillator& WhorldEngine::ExtraOsc(int nOwner, int iIndex)
{
	return nOwner == OSC_Master ? m_aMasterOscGen[iIndex] : nOwner == OSC_Global ? m_aGlobalOscGen[iIndex] : m_hueOscGen;
}

const Oscillator& WhorldEngine::ExtraOsc(int nOwner, int iIndex) const
{
	return nOwner == OSC_Master ? m_aMasterOscGen[iIndex] : nOwner == OSC_Global ? m_aGlobalOscGen[iIndex] : m_hueOscGen;
}

void WhorldEngine::SyncExtraOscillators()
{
	auto	Sync = [this](Oscillator& osc, const OSC_ROW& row) {
		osc.SetTimerFreq(std::max(m_nFrameRate, uint32_t(1)));
		osc.SetWaveform(row.iWave);
		osc.SetPulseWidth(row.fPW);
		osc.SetFreqSync(row.fFreq);
	};
	m_bMasterOscActive = false;
	for (int i = 0; i < MASTER_COUNT; i++) {
		Sync(m_aMasterOscGen[i], m_aMasterOsc[i]);
		m_bMasterOscActive = m_bMasterOscActive || m_aMasterOsc[i].fAmp != 0;
	}
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		if (MapParamToGlobal(iParam) >= 0)
			Sync(m_aGlobalOscGen[iParam], m_aGlobalOsc[iParam]);
	}
	Sync(m_hueOscGen, m_oscHue);
}

// Locked to the beat (a Modulation row's Frequency target, as a
// parameter's: LockOscillators): its frequency and clock set so the tick
// ends at the beat's place in the cycle; unlocked, back to the patch's
// frequency from where it is.
void WhorldEngine::AdvanceExtraOscillators()
{
	auto	Advance = [this](Oscillator& osc, const OSC_ROW& row, int nOwner, int iIndex) {
		int	iLock = MappingBase::FindOscTarget(nOwner, iIndex) - MappingBase::TARGET_OSC_FIRST;
		double	fLockFreq = iLock >= 0 ? m_mod.aXOscFreq[iLock] : 0;
		double	fLockCycle = iLock >= 0 ? m_mod.aXOscCycle[iLock] : 0;
		if (fLockFreq > 0)	// a row's lock wins over the patch's
			m_aXBeatLock[iLock].bOn = false;
		else if (iLock >= 0)
			LockToBeat(m_aXBeatLock[iLock], osc, row.fBeats, row.iWave, fLockFreq, fLockCycle);
		osc.SetTimerFreq(std::max(m_nFrameRate, uint32_t(1)));
		if (fLockFreq > 0 && m_nFrameRate > 0) {
			osc.SetFreqSync(fLockFreq);
			osc.SetClock(fLockCycle / (fLockFreq / m_nFrameRate) - 1);
			m_abXOscLocked[iLock] = true;
		} else {
			if (iLock >= 0 && m_abXOscLocked[iLock]) {
				osc.SetFreq(row.fFreq);	// keeps its phase
				m_abXOscLocked[iLock] = false;
			}
			if (osc.GetFreq() != row.fFreq)
				osc.SetFreq(row.fFreq);	// keeps its phase
		}
		osc.SetClock(osc.GetClock() + 1);
		return GetExtraOscAmp(nOwner, iIndex) ? osc.GetVal() : 0.0;	// with modulation's amplitude
	};
	for (int i = 0; i < MASTER_COUNT; i++)
		m_aMasterOscOut[i] = Advance(m_aMasterOscGen[i], m_aMasterOsc[i], OSC_Master, i);
	for (int iGlobal = 0; iGlobal < GLOBAL_COUNT; iGlobal++) {
		int	iParam = MapGlobalToParam(iGlobal);
		m_aGlobalOscOut[iParam] = Advance(m_aGlobalOscGen[iParam], m_aGlobalOsc[iParam], OSC_Global, iParam);
	}
	m_fHueOscOut = Advance(m_hueOscGen, m_oscHue, OSC_Hue, 0);
}

void WhorldEngine::OnSetOscProp(int nOwner, int iIndex, int iProp, double fVal)
{
	if (!IsValidOsc(nOwner, iIndex))
		return;
	SetOscProp(nOwner, iIndex, iProp, fVal);
	Oscillator&	osc = ExtraOsc(nOwner, iIndex);
	const OSC_ROW&	row = GetOscRow(nOwner, iIndex);
	if (iProp == PARAM_PROP_Wave)
		osc.SetWaveform(row.iWave);
	else if (iProp == PARAM_PROP_PW)
		osc.SetPulseWidth(row.fPW);
	m_bMasterOscActive = false;
	for (int i = 0; i < MASTER_COUNT; i++)
		m_bMasterOscActive = m_bMasterOscActive || m_aMasterOsc[i].fAmp != 0;
}

double WhorldEngine::GetExtraOscOutput(int nOwner, int iIndex) const
{
	if (!IsValidOsc(nOwner, iIndex))
		return 0;
	return nOwner == OSC_Master ? m_aMasterOscOut[iIndex] : nOwner == OSC_Global ? m_aGlobalOscOut[iIndex] : m_fHueOscOut;
}

double WhorldEngine::GetExtraOscAmp(int nOwner, int iIndex) const
{
	if (!IsValidOsc(nOwner, iIndex) || GetOscRow(nOwner, iIndex).bOff)	// off: it moves nothing (it still runs)
		return 0;
	return GetOscRow(nOwner, iIndex).fAmp + m_aXOscAmpMod[MappingBase::FindOscTarget(nOwner, iIndex) - MappingBase::TARGET_OSC_FIRST];
}

double WhorldEngine::GetExtraOscFreq(int nOwner, int iIndex) const
{
	return IsValidOsc(nOwner, iIndex) ? ExtraOsc(nOwner, iIndex).GetFreq() : 0;
}

// ported from WhorldThread.cpp CWhorldThread::OnRandomOrigin
void WhorldEngine::OnRandomOrigin()
{
	// argument order: see UpdateOrigin
	double	fRandY = RandDouble();
	double	fRandX = RandDouble();
	DPoint	ptRand(fRandX, fRandY);	// generate normalized random point
	m_ptOriginTarget = (ptRand - 0.5) * DPoint(m_szTarget);	// convert to DIPs
}

// ported from WhorldThread.cpp CWhorldThread::OnSetZoom
void WhorldEngine::OnSetZoom(double fZoom, bool bDamping)
{
	m_fZoomTarget = fZoom;
	if (!bDamping || m_bSnapshotMode) {	// if not damping
		m_fZoom = fZoom;	// go directly to target
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnSetOrigin
void WhorldEngine::OnSetOrigin(DPoint ptOrigin, bool bDamping)
{
	SetOriginTarget(DPoint((ptOrigin - 0.5) * DPoint(m_szTarget)), bDamping);	// denormalize origin
}

// ported from WhorldThread.cpp CWhorldThread::OnSetOriginX
void WhorldEngine::OnSetOriginX(double fOriginX, bool bDamping)
{
	SetOriginTarget(DPoint((fOriginX - 0.5) * m_szTarget.width,	// denormalize x-coord
		m_ptOriginTarget.y), bDamping);
}

// ported from WhorldThread.cpp CWhorldThread::OnSetOriginY
void WhorldEngine::OnSetOriginY(double fOriginY, bool bDamping)
{
	SetOriginTarget(DPoint(m_ptOriginTarget.x,
		(fOriginY - 0.5) * m_szTarget.height), bDamping);	// denormalize y-coord
}

// ported from WhorldThread.cpp CWhorldThread::GetOrigin
DPoint WhorldEngine::GetOrigin() const
{
	if (!m_szTarget.width || !m_szTarget.height) {
		return DPoint(0, 0);	// avoid divide by zero
	}
	return DPoint(m_ptOrigin) / DPoint(m_szTarget) + 0.5;	// normalize
}

// ported from WhorldThread.cpp CWhorldThread::OnCaptureSnapshot
std::unique_ptr<Snapshot> WhorldEngine::OnCaptureSnapshot() const
{
	return GetSnapshot();
}

// ported from WhorldThread.cpp CWhorldThread::OnDisplaySnapshot
bool WhorldEngine::OnDisplaySnapshot(const Snapshot& snapshot)
{
	EnterSnapshotMode();
	SetSnapshot(snapshot);
	return true;
}

// ported from WhorldThread.cpp CWhorldThread::OnSetDampedGlobal
void WhorldEngine::OnSetDampedGlobal(int iParam, double fGlobal)
{
	GetParamRow(iParam).fGlobal = fGlobal;	// set target only
}

// ported from WhorldThread.cpp CWhorldThread::OnSetDrawMode
void WhorldEngine::OnSetDrawMode(uint32_t nMask, uint32_t nVal)
{
	m_main.nDrawMode &= ~nMask;	// clear specified bits
	m_main.nDrawMode |= (nVal & nMask);	// set specified bits
}

// Mac addition, ported from V1's WhorldView.cpp CWhorldView::RotateHue:
// rotates the hue of existing rings, keeping their lightness, saturation and
// alpha. (V1 also adds the degrees to the hue of new rings; here the main
// thread adds them to the Hue property, which offsets new rings.)
void WhorldEngine::OnRotateHue(double fDegrees)
{
	for (RING& ring : m_aRing) {
		ring.fHue = Wrap(ring.fHue + fDegrees, 360);
		double	fR, fG, fB;
		HLS::hls2rgb(ring.fHue, ring.fLightness, ring.fSaturation, fR, fG, fB);
		ring.clrCur = MakeColor(DTOF(fR), DTOF(fG), DTOF(fB), ring.clrCur.a);
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnSetSnapshotSize
void WhorldEngine::OnSetSnapshotSize(IntSize szSnapshot)
{
	// if we're currently displaying a legacy snapshot
	if (m_dsSnapshot.nFlags & Snapshot::SF_V1) {
		m_dsSnapshot.szTarget = SizeF{DTOF(szSnapshot.cx), DTOF(szSnapshot.cy)};	// update its frame size
	}
}

// ported from WhorldDraw.cpp CWhorldDraw::ReadMovieFrame
bool WhorldEngine::ReadMovieFrame()
{
	if (m_movie.IsEndOfFile()) {	// if end of movie reached
		return true;	// nothing to do
	}
	// if movie is paused and single step flag isn't set
	if (m_bIsMoviePaused && !m_bMovieSingleStep) {
		return true;	// nothing to do
	}
	m_bMovieSingleStep = false;	// reset single step flag
	std::unique_ptr<const Snapshot>	pSnapshot(m_movie.Read());
	if (pSnapshot == nullptr) {	// if read snapshot failed
		OnMovieError(RC_MOVIE_PLAY);
		return false;
	}
	SetSnapshot(*pSnapshot);
	return true;
}

// ported from WhorldDraw.cpp CWhorldDraw::OnMovieError: report and close
void WhorldEngine::OnMovieError(uint32_t nCmd)
{
	std::string	sError = m_movie.GetLastError();
	m_movie.Close();	// close movie to avoid flood of errors
	if (m_fnReply) {	// replaces HandleError's message box
		Reply	reply = {nCmd, nullptr, DPoint(0, 0), sError};
		m_fnReply(reply);
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnMovieRecord
void WhorldEngine::OnMovieRecord(const std::string* psPath)
{
	if (psPath != nullptr) {	// if path specified
		// start recording
		m_movie.SetFrameRate(static_cast<float>(m_nFrameRate));
		m_movie.SetTargetSize(m_szTarget);
		if (!m_movie.Open(*psPath, true)) {
			OnMovieError(RC_MOVIE_RECORD);
		}
	} else {	// no path; stop recording
		if (!m_movie.Close()) {
			OnMovieError(RC_MOVIE_RECORD);
		}
	}
}

// Mac addition (Phase 10.3): see WhorldEngine.h
bool WhorldEngine::RepeatMovieFrame(int nTimes)
{
	if (!m_movie.IsWriting() || nTimes <= 0)
		return true;
	std::unique_ptr<Snapshot>	pSnapshot = GetSnapshot();
	for (int i = 0; i < nTimes; i++) {
		if (!m_movie.Write(*pSnapshot)) {
			OnMovieError(RC_MOVIE_RECORD);
			return false;
		}
	}
	return true;
}

// Mac addition (2026-12-16): see WhorldEngine.h
bool WhorldEngine::WriteMovieSnapshot(const Snapshot& snapshot)
{
	if (!m_movie.IsWriting())
		return true;
	if (!m_movie.Write(snapshot)) {
		OnMovieError(RC_MOVIE_RECORD);
		return false;
	}
	return true;
}

// ported from WhorldThread.cpp CWhorldThread::OnMoviePlay
void WhorldEngine::OnMoviePlay(const std::string* psPath, bool bPaused)
{
	if (psPath != nullptr) {	// if path specified
		// start playback
		if (!m_movie.Open(*psPath, false)) {
			OnMovieError(RC_MOVIE_PLAY);
			return;
		}
		m_bIsMoviePaused = bPaused;
		EnterSnapshotMode();
	} else {	// no path; stop playback
		m_movie.Close();
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnMoviePause
void WhorldEngine::OnMoviePause(bool bEnable)
{
	m_bIsMoviePaused = bEnable;
}

// ported from WhorldThread.cpp CWhorldThread::OnMovieSeek
void WhorldEngine::OnMovieSeek(int64_t iFrame)
{
	if (m_movie.SeekFrame(iFrame)) {	// if seek succeeds
		if (m_bIsMoviePaused) {	// if movie is paused
			m_bMovieSingleStep = true;	// set single step flag
			ReadMovieFrame();	// read exactly one frame
		}
	} else {	// seek failed
		OnMovieError(RC_MOVIE_SEEK);
	}
}

// ported from WhorldThread.cpp CWhorldThread::OnMovieExport (setup)
bool WhorldEngine::MovieExportStart(int64_t iStartFrame)
{
	m_bIsMoviePaused = true;	// pause playback during export
	if (!m_movie.SeekFrame(iStartFrame)) {
		OnMovieError(RC_MOVIE_EXPORT);
		return false;	// fail
	}
	return true;
}

// ported from WhorldThread.cpp CWhorldThread::OnMovieExport (per frame)
bool WhorldEngine::MovieExportStep()
{
	m_bMovieSingleStep = true;
	return ReadMovieFrame();
}

WhorldEngine::MovieState WhorldEngine::GetMovieState() const
{
	MovieState	ms;
	ms.nIOState = m_movie.GetIOState();
	ms.nFrameCount = m_movie.IsReading() ? m_movie.GetFrameCount() : 0;
	ms.iFrame = m_movie.IsReading() ? m_movie.GetReadFrameIdx() : m_movie.GetFramesWritten();
	ms.fFrameRate = m_movie.GetFrameRate();
	ms.szFrame = m_movie.GetTargetSize();
	ms.bPaused = m_bIsMoviePaused;
	return ms;
}

// ported from WhorldThread.cpp CWhorldThread::OnRenderCommand. Commands
// carrying pointers follow the original's ownership rules: SET_PATCH and
// DISPLAY_SNAPSHOT take ownership of a heap object; GET_PATCH and
// GET_STATUS write to the caller's object and reply with its address;
// CAPTURE_SNAPSHOT replies with a new Snapshot the receiver must delete.
void WhorldEngine::OnRenderCommand(const RenderCmd& cmd)
{
	switch (cmd.m_nCmd) {
	case RC_SET_PARAM_Val:
		OnSetParam(cmd.m_nParam, cmd.m_prop.dblVal);
		break;
	case RC_SET_PARAM_Wave:
		OnSetWaveform(cmd.m_nParam, cmd.m_prop.intVal);
		break;
	case RC_SET_PARAM_Amp:
		OnSetAmplitude(cmd.m_nParam, cmd.m_prop.dblVal);
		break;
	case RC_SET_PARAM_Freq:
		OnSetFrequency(cmd.m_nParam, cmd.m_prop.dblVal);
		break;
	case RC_SET_PARAM_PW:
		OnSetPulseWidth(cmd.m_nParam,  cmd.m_prop.dblVal);
		break;
	case RC_SET_PARAM_Global:
		OnSetGlobalParam(cmd.m_nParam, cmd.m_prop.dblVal);
		break;
	case RC_SET_MASTER:
		OnSetMasterProp(cmd.m_nParam, cmd.m_prop.dblVal);
		break;
	case RC_SET_MAIN:
		OnSetMainProp(cmd.m_nParam, cmd.m_prop);
		break;
	case RC_SET_PATCH:
		{
			std::unique_ptr<const Patch>	pPatch(static_cast<const Patch*>(cmd.m_prop.byref));
			OnSetPatch(*pPatch);	// recipient is responsible for deletion
		}
		break;
	case RC_GET_PATCH:
		OnGetPatch(*static_cast<Patch*>(cmd.m_prop.byref));
		PostReply(cmd.m_nCmd, cmd.m_prop.byref);
		break;
	case RC_GET_STATUS:
		OnGetStatus(*static_cast<Status*>(cmd.m_prop.byref));
		PostReply(cmd.m_nCmd, cmd.m_prop.byref);
		break;
	case RC_SET_EMPTY:
		OnSetEmpty();
		break;
	case RC_SET_FRAME_RATE:
		OnSetFrameRate(cmd.m_nParam);
		break;
	case RC_SET_PAUSE:
		OnSetPause(cmd.m_nParam != 0);
		break;
	case RC_SINGLE_STEP:
		OnSingleStep();
		break;
	case RC_RANDOM_PHASE:
		OnRandomPhase();
		break;
	case RC_RANDOM_ORIGIN:
		OnRandomOrigin();
		break;
	case RC_SET_ZOOM:
		OnSetZoom(cmd.m_prop.dblVal, cmd.m_nParam != 0);
		break;
	case RC_SET_ORIGIN:
		OnSetOrigin(cmd.m_prop.fltPt, cmd.m_nParam != 0);
		break;
	case RC_SET_ORIGIN_X:
		OnSetOriginX(cmd.m_prop.dblVal, cmd.m_nParam != 0);
		break;
	case RC_SET_ORIGIN_Y:
		OnSetOriginY(cmd.m_prop.dblVal, cmd.m_nParam != 0);
		break;
	case RC_GET_ORIGIN:
		PostReply(cmd.m_nCmd, nullptr, GetOrigin());
		break;
	case RC_CAPTURE_SNAPSHOT:
		PostReply(cmd.m_nCmd, OnCaptureSnapshot().release());
		break;
	case RC_DISPLAY_SNAPSHOT:
		{
			std::unique_ptr<const Snapshot>	pSnapshot(static_cast<const Snapshot*>(cmd.m_prop.byref));
			if (pSnapshot != nullptr)	// original fails with E_INVALIDARG if null
				OnDisplaySnapshot(*pSnapshot);
		}
		break;
	case RC_SET_DAMPED_GLOBAL:
		OnSetDampedGlobal(cmd.m_nParam, cmd.m_prop.dblVal);
		break;
	case RC_SET_DRAW_MODE:
		OnSetDrawMode(cmd.m_nParam, cmd.m_prop.uintVal);
		break;
	case RC_ROTATE_HUE:	// Mac addition
		OnRotateHue(cmd.m_prop.dblVal);
		break;
	case RC_SET_OSC:	// Mac addition: an extra oscillator's column (MIDI, OSC)
		{
			int	nOwner, iIndex, iProp;
			MidiManager::OscCmdUnpack(cmd.m_nParam, nOwner, iIndex, iProp);
			OnSetOscProp(nOwner, iIndex, iProp, cmd.m_prop.dblVal);
		}
		break;
	case RC_SET_ORIGIN_BEATS:	// Mac addition: Origin Random's beats
		m_fOriginBeats = cmd.m_prop.dblVal;
		m_bOriginSpanKnown = false;	// the next span, not a jump now
		break;
	case RC_SET_OSC_OFF:	// Mac addition: an oscillator off or on (MIDI, OSC)
		{
			int	nOwner, iIndex, iProp;
			MidiManager::OscCmdUnpack(cmd.m_nParam, nOwner, iIndex, iProp);
			OnSetOscOff(nOwner, iIndex, cmd.m_prop.dblVal != 0);
		}
		break;
	case RC_SET_SNAPSHOT_SIZE:
		OnSetSnapshotSize(cmd.m_prop.szVal);
		break;
	case RC_MOVIE_RECORD:	// takes ownership of a heap std::string path, or null
		{
			std::unique_ptr<const std::string>	psPath(static_cast<const std::string*>(cmd.m_prop.byref));
			OnMovieRecord(psPath.get());
		}
		break;
	case RC_MOVIE_PLAY:
		{
			std::unique_ptr<const std::string>	psPath(static_cast<const std::string*>(cmd.m_prop.byref));
			OnMoviePlay(psPath.get(), cmd.m_nParam != 0);
		}
		break;
	case RC_MOVIE_PAUSE:
		OnMoviePause(cmd.m_nParam != 0);
		break;
	case RC_MOVIE_SEEK:
		// The original passes m_prop.intVal, truncating to 32 bits (see
		// PORT_PLAN.md "Upstream notes"); the full 64-bit value is used here.
		OnMovieSeek(cmd.m_prop.llVal);
		break;
	case RC_CAPTURE_BITMAP:	// host-side: GetCaptureSize and DrawCapture
	case RC_MOVIE_EXPORT:	// host-side: MovieExportStart / MovieExportStep
		break;
	default:
		assert(0);	// missing command case
	};
}

} // namespace whorld
