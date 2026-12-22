// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Playlist auto-advance (new in the Mac port); see AutoAdvance.h.

#include "whorld/AutoQuality.h"

#include <algorithm>

namespace whorld {

namespace {
const double	kWindow = 0.5;		// seconds between judgements
const double	kShortWindow = 0.25;	// when more than a quarter of refreshes are missed
const double	kSettle = 0.35;		// after a change, for new surfaces and timings
const double	kSteady = 4;		// seconds over which a few misses add up
const int		kUpHold = 4, kMaxUpHold = 64;	// calm windows before a step up
const double	kUpFailed = 5;		// a step up undone within this many seconds waits longer next time
const double	kUpHeld = 10;		// and one that lasts this long, less
const double	kDownTo = 0.9;		// of the refresh: what a step down aims for
const double	kUpFits = 0.85;		// what the next step up may cost
const double	kTryAll = 0.6;		// a new patch's frames cost less than this: try everything as set
const double	kUpFitsFar = 0.6;	// and each one after it, further to predict
const int		kUpHoldAa = 8;		// calm windows before antialiasing comes back: it changes the look
const double	kAaWait = 60, kMaxAaWait = 480;	// seconds before trying it though it cost too much
}

AutoQuality::AutoQuality() : m_nUpHold(kUpHold), m_fAaWait(kAaWait), m_fProbeWait(kAaWait) {}

bool AutoQuality::OnRefresh(bool bMissed, double fNow)
{
	if (m_fWindowStart < 0)
		m_fWindowStart = fNow;
	m_nRefreshes++;
	if (bMissed)
		m_nMissed++;
	if (m_fSettleUntil >= 0)
		return fNow >= m_fSettleUntil;
	double	fTime = fNow - m_fWindowStart;
	return fTime >= kWindow || (fTime >= kShortWindow && m_nMissed * 4 > m_nRefreshes);
}

void AutoQuality::Reset(double fNow)
{
	m_iLevel = 0;
	m_fCap = HUGE_VAL;	// the rings fill back out
	m_fTol = 0;
	m_fScale = 1;
	m_bAaOff = false;
	m_fWindowStart = fNow;
	m_nRefreshes = m_nMissed = 0;
	m_nSteadyRefreshes = m_nSteadyMissed = 0;
	m_fSettleUntil = -1;
	m_nCalm = 0;
	OnPatchChange();
	m_bTryAll = false;	// everything is as set
}

void AutoQuality::OnPatchChange()
{
	m_bTryAll = true;
	m_nUpHold = kUpHold;
	m_fLastUp = -1e9;
	m_bUpHeld = true;
	m_fAaCost = 0;
	m_fAaWait = kAaWait;
	m_bProbed = false;
	m_fProbeWait = kAaWait;
	m_fProbeAt = 0;
}

// The steps down from the settings: curves at 0.3 px, then 1 px (Curve
// quality's Low), then render scale 75%, then 50%, leaving out any the
// settings already reach; then antialiasing off (the user's decision,
// 2026-12-22: only when those aren't enough), at the scale set first, then
// 75% and 50% again. That can cost more than 50% antialiased (it did on 4 of
// 11 heavy patches), so it may take two steps. What each costs (relative, measured on an M1 Max,
// on the careful side); and where ring trimming comes among them.
void AutoQuality::Prepare(const Settings& set, const Load& load)
{
	m_aStep.assign(1, Step{0.0f, 1.0, false});
	for (float t : {0.3f, 1.0f}) {
		if (t > set.fCurveTol * 1.01f)
			m_aStep.push_back(Step{t, 1.0, false});
	}
	for (double s : {0.75, 0.5}) {
		if (set.fRenderScale > 0 && s < set.fRenderScale * 0.99)
			m_aStep.push_back(Step{std::max(set.fCurveTol, 1.0f), s / set.fRenderScale, false});
	}
	m_iLastAa = int(m_aStep.size()) - 1;
	const int	nWasAaOff = m_nAaOff;
	m_nAaOff = 0;
	if (set.bAntialias) {
		for (int i = 0; i <= m_iLastAa; i++) {
			const Step	st = m_aStep[size_t(i)];
			if (st.fScale < 1 || i + 1 > m_iLastAa || m_aStep[size_t(i) + 1].fScale < 1) {	// each scale's coarsest curves
				m_aStep.push_back(Step{st.fTol, st.fScale, true});
				m_nAaOff++;
			}
		}
	} else if (m_iLevel > m_iLastAa && nWasAaOff > 0) {	// it's off as set now: the same scale
		m_iLevel = std::max(m_iLevel - nWasAaOff, 0);
	}
	m_nMax = int(m_aStep.size()) - 1;
	m_aCpuCost.clear();
	m_aGpuCost.clear();
	int		iFirstScale = m_nMax + 1, iLastScale = -1;
	for (int i = 0; i <= m_nMax; i++) {
		const Step&	st = m_aStep[size_t(i)];
		// finer curves cost the CPU up to 40% more; the GPU much less, and
		// nothing where the lines are straight
		m_aCpuCost.push_back((st.fTol >= 1 ? 0.7 : st.fTol > 0 ? 0.85 : 1) * (1 - 0.5 * (1 - st.fScale))
			* (st.bAaOff ? 0.85 : 1));
		// a larger scale grows the GPU's work, less than its area as
		// geometry stays (50% to 75%: 1.4 to 1.8 times); antialiasing off, 0.13
		// to 0.55 of it
		m_aGpuCost.push_back((st.fTol >= 1 ? 0.85 : st.fTol > 0 ? 0.92 : 1) * std::pow(st.fScale, 1.5)
			* (st.bAaOff ? 0.3 : 1));
		if (st.fScale < 1 && !st.bAaOff) {
			iFirstScale = std::min(iFirstScale, i);
			iLastScale = i;
		}
	}
	// Ring trimming starts at level m_iTrim. Until the steps after it are
	// taken it stops at half the rings, then goes on without a floor; it's
	// undone in the reverse order.
	m_iTrim = m_nMax;
	if (set.nTrimOrder == 0 && iFirstScale <= m_nMax)
		m_iTrim = iFirstScale - 1;
	else if (set.nTrimOrder == 1 && iLastScale > iFirstScale)
		m_iTrim = iLastScale - 1;
	else if (set.nTrimOrder == 1 && iFirstScale <= m_nMax)	// one scale step: before it
		m_iTrim = iFirstScale - 1;
	m_bTrim = set.bTrim;
	m_fFull = load.nRingLimit != INT_MAX ? double(load.nRingLimit) : std::max(load.nRings, 1);
	m_fHalf = m_iTrim < m_nMax ? 0.5 * m_fFull : 0;
	m_iLevel = std::min(m_iLevel, m_nMax);	// the settings changed
	if (!m_bTrim)
		m_fCap = HUGE_VAL;
}

void AutoQuality::SetLevel(Plan& p, int iLevel) const
{
	p.fCpu *= m_aCpuCost[size_t(iLevel)] / m_aCpuCost[size_t(p.iLevel)];
	p.fGpu *= m_aGpuCost[size_t(iLevel)] / m_aGpuCost[size_t(p.iLevel)];
	p.iLevel = iLevel;
}

// The next step down: a level, or as few rings as reach the target. False:
// nothing is left to lower.
bool AutoQuality::Down(Plan& p, double fTarget) const
{
	double	fFloor = p.iLevel < m_nMax ? m_fHalf : 1;
	if (p.iLevel < m_iTrim || (p.iLevel < m_nMax && (!m_bTrim || p.fKeep <= fFloor + 0.5))) {
		SetLevel(p, p.iLevel + 1);
		return true;
	}
	if (!m_bTrim || p.fKeep <= fFloor + 0.5)
		return false;
	double	fKeep = std::max(fFloor, p.fKeep * std::clamp(fTarget / std::max(p.Cost(), 0.01), 0.2, 0.95));
	p.fCpu *= fKeep / p.fKeep;
	p.fGpu *= fKeep / p.fKeep;
	p.fKeep = fKeep;
	return true;
}

// Antialiasing is off: what it would cost follows what frames cost now,
// compared at one step, as the GPU's clock makes other steps hard to compare
void AutoQuality::FollowAaCost(const Plan& at)
{
	if (at.iLevel <= m_iLastAa) {
		m_fAaCost = 0;
		return;
	}
	const double	fSeen = at.fGpu / at.fKeep;
	if (m_iAaSeen == at.iLevel && m_fAaSeen > 0 && fSeen > 0)
		m_fAaCost *= fSeen / m_fAaSeen;
	m_iAaSeen = at.iLevel;
	m_fAaSeen = fSeen;
}

void AutoQuality::Changed(double fNow, double fRingsMoved)
{
	m_fTol = m_aStep[size_t(m_iLevel)].fTol;
	m_fScale = m_aStep[size_t(m_iLevel)].fScale;
	m_bAaOff = m_aStep[size_t(m_iLevel)].bAaOff;
	m_fSettleUntil = fNow + kSettle + fRingsMoved / m_fCapRate;	// trimmed rings ease out
	m_nCalm = 0;
	m_nSteadyRefreshes = m_nSteadyMissed = 0;
}

void AutoQuality::StepDown(double fNow, const Plan& from, Plan to, bool bFast)
{
	if (fNow - m_fLastUp <= kUpFailed) {	// stepped up too soon
		m_nUpHold = std::min(m_nUpHold * 2, kMaxUpHold);
		m_bUpHeld = true;	// counted once
		m_fLastUp = -1e9;
		if (m_bProbed) {
			m_fProbeAt = fNow + m_fProbeWait;
			m_fProbeWait = std::min(m_fProbeWait * 2, kMaxAaWait);
		}
	}
	m_bProbed = false;
	if (from.iLevel <= m_iLastAa && to.iLevel > m_iLastAa) {	// antialiasing goes off
		Plan	aa = from;
		SetLevel(aa, m_iLastAa);
		m_fAaCost = aa.fGpu / aa.fKeep;
		m_iAaSeen = -1;
		m_fAaTryAt = fNow + m_fAaWait;
		m_fAaWait = std::min(m_fAaWait * 2, kMaxAaWait);
	}
	m_iLevel = to.iLevel;
	if (to.fKeep < from.fKeep) {
		m_fCap = to.fKeep;
		m_fCapRate = bFast ? std::max(120.0, 3 * from.fKeep) : std::max(30.0, 0.5 * from.fKeep);
	}
	Changed(fNow, from.fKeep - to.fKeep);
}

// Back up, the last step taken first: trimming past its first stop, then
// the levels after it, then the rest of the trimming, then the levels before
// it. As many at once as are predicted to fit with room to spare.
void AutoQuality::StepUp(double fNow, const Load& load, const Plan& at, double fBudget)
{
	Plan	p = at;
	double	fCap = m_fCap;
	// rings that don't reach the cap: it keeps none away
	const bool	bFree = load.nRings + 16 < fCap;
	bool	bAny = false, bProbe = false;
	// A GPU with little to do slows its clock, so its times overstate what
	// more would cost (it seems about 55% busy however little it has): with
	// times that low, one step up is worth trying
	const bool	bCheap = at.Cost() < kTryAll * fBudget;
	const bool	bMayProbe = bCheap && fNow >= m_fProbeAt;
	const bool	bAaTooMuch = m_iLevel > m_iLastAa && m_fAaCost > 0 && fNow < m_fAaTryAt
		&& m_fAaCost * at.fKeep >= kUpFits * fBudget;
	for (;;) {
		Plan	q = p;
		double	fNewCap = fCap;
		const double	fLimit = (bAny ? kUpFitsFar : kUpFits) * fBudget;
		const double	fStop = p.iLevel == m_nMax && m_iTrim < m_nMax && fCap < m_fHalf - 0.5 ? m_fHalf : m_fFull;
		if (fCap < HUGE_VAL && (p.iLevel == m_iTrim || fStop == m_fHalf)) {
			if (bFree) {
				fNewCap = HUGE_VAL;
			} else {
				// a quarter more, or as many as fit easily
				double	fEasy = q.fKeep * kUpFitsFar * fBudget / std::max(q.Cost(), 0.01);
				fNewCap = std::min(std::max(fCap * 1.25 + 2, fEasy), fStop);
				double	f = fNewCap / std::max(q.fKeep, 1.0);
				q.fCpu *= f;
				q.fGpu *= f;
				q.fKeep = fNewCap;
				if (fNewCap >= m_fFull)
					fNewCap = HUGE_VAL;
			}
		} else if (p.iLevel > m_iLastAa) {	// antialiasing off
			// straight back to it, whatever the steps between would cost, or
			// one of those
			SetLevel(q, m_iLastAa);
			if (m_fAaCost > 0 && fNow < m_fAaTryAt)
				q.fGpu = m_fAaCost * q.fKeep;
			if (q.Cost() >= fLimit) {
				if (p.iLevel == m_iLastAa + 1)
					break;
				q = p;
				SetLevel(q, p.iLevel - 1);
			}
		} else if (p.iLevel > 0) {
			SetLevel(q, p.iLevel - 1);
		} else {
			break;	// as set
		}
		if (q.Cost() >= fLimit) {
			if (bAny || !bMayProbe || q.iLevel == p.iLevel)
				break;
			bProbe = true;
		}
		p = q;
		fCap = fNewCap;
		bAny = true;
		if (bProbe)
			break;
	}
	// So a patch that runs well as set could wait long after a heavy one: a
	// new patch gets one try at everything, unless it has shown it's too heavy
	const bool	bRising = load.nRings > m_nLastRings * 1.02 + 1;
	const bool	bNew = m_bTryAll && bCheap && !bAaTooMuch;
	const bool	bTry = bNew && !bRising;
	// while its rings build up, antialiasing at least, off for the last patch
	const bool	bTryAa = bNew && bRising && p.iLevel > m_iLastAa && m_fAaCost <= 0;
	if (bTryAa) {
		SetLevel(p, m_iLastAa);
		bAny = bProbe = true;
	}
	if (bTry) {
		p.iLevel = 0;
		fCap = HUGE_VAL;
		bAny = true;
	}
	if (!bAny) {
		m_nCalm = 0;
		return;
	}
	// sooner when everything fits easily, the rings aren't still building up,
	// and no step up has failed on this patch; later for antialiasing, once
	// this patch has been without it
	const bool	bAll = p.iLevel == 0 && fCap == HUGE_VAL;
	int		nHold = bTry || bTryAa || (bAll && !bRising && m_nUpHold == kUpHold && p.Cost() < kUpFitsFar * fBudget) ? 2 : m_nUpHold;
	if (!m_bTryAll && m_iLevel > m_iLastAa && p.iLevel <= m_iLastAa)
		nHold = std::max(nHold, kUpHoldAa);
	if (++m_nCalm < nHold)
		return;
	if (bTry)
		m_bTryAll = false;
	m_iLevel = p.iLevel;
	if (fCap != m_fCap) {
		m_fCap = fCap;
		m_fCapRate = std::max(30.0, 0.5 * at.fKeep);
	}
	m_fLastUp = fNow;
	m_bProbed = bProbe && !bTry;
	m_bUpHeld = false;
	Changed(fNow, 0);
}

void AutoQuality::Judge(double fNow, const Settings& set, const Load& load)
{
	const int	nRefreshes = m_nRefreshes, nMissed = m_nMissed;
	const double	fTime = fNow - m_fWindowStart;
	m_nRefreshes = m_nMissed = 0;
	m_fWindowStart = fNow;
	Prepare(set, load);
	m_fTol = m_aStep[size_t(m_iLevel)].fTol;
	m_fScale = m_aStep[size_t(m_iLevel)].fScale;
	m_bAaOff = m_aStep[size_t(m_iLevel)].bAaOff;
	if (m_fSettleUntil >= 0) {	// the change's own window: not judged
		m_fSettleUntil = -1;
		m_nLastRings = load.nRings;
		return;
	}
	if (nRefreshes <= 0 || fTime <= 0)
		return;
	if (!(load.fCpuMs > 0 || load.fGpuMs > 0)) {	// no frame finished: the window goes on until one does
		m_nRefreshes = nRefreshes;
		m_nMissed = nMissed;
		m_fWindowStart = fNow - fTime;
		return;
	}
	if (!m_bUpHeld && fNow - m_fLastUp >= kUpHeld) {	// it held: wait less next time
		m_bUpHeld = true;
		m_nUpHold = std::max(kUpHold, m_nUpHold / 2);
	}
	const double	fBudget = 1000.0 / std::max(load.nRate, 1);
	const double	fFps = (nRefreshes - nMissed) / fTime;
	const double	fMissRate = double(nMissed) / nRefreshes;
	Plan	at = {m_iLevel, std::max(std::min<double>(m_fCap, load.nRings), 1.0), load.fCpuMs, load.fGpuMs};
	// frames overlap on the GPU when it's behind, each then taking longer
	// than its share: the time between frames is what one really costs
	if (nMissed > 0 && fFps > 0)
		at.fGpu = std::min(at.fGpu, std::max(1000 / fFps, fBudget));
	FollowAaCost(at);
	const double	fCost = at.Cost();
	// Misses while frames are cheap come from elsewhere (a stall, another
	// app): lowering quality wouldn't help
	const bool	bOurs = fCost > 0.6 * fBudget;
	m_nSteadyRefreshes += nRefreshes;
	m_nSteadyMissed += nMissed;
	const bool	bSteadyOver = m_nSteadyRefreshes >= kSteady * load.nRate;
	const bool	bSteady = bSteadyOver && m_nSteadyMissed > 0.02 * m_nSteadyRefreshes;
	if (bSteadyOver)
		m_nSteadyRefreshes = m_nSteadyMissed = 0;
	// Below the minimum frame rate (the user's setting, 2026-12-08): every
	// step at once that should be needed (antialiasing goes off only if the
	// rest shouldn't be enough), and as many fewer rings as get back above it with room
	// to spare (never above 90% of the rate drawn: a frame rate limit below
	// it isn't a shortfall)
	const double	fMinFps = std::min(set.fMinFrameRate, 0.9 * load.nRate);
	const double	fTarget = kDownTo * fBudget;
	if (bOurs && fMinFps > 0 && fFps < fMinFps) {
		Plan	to = at;
		SetLevel(to, std::max(m_iLastAa, std::min(m_iLevel + 1, m_nMax)));
		while (to.iLevel < m_nMax && to.Cost() > fTarget)
			SetLevel(to, to.iLevel + 1);
		const double	fGoal = 0.8 * 1000 / fMinFps;
		if (to.Cost() > fGoal || m_iLevel == m_nMax)
			Down(to, fGoal);
		if (to.iLevel != at.iLevel || to.fKeep < at.fKeep)
			StepDown(fNow, at, to, true);
	} else if (bOurs && (fMissRate > 0.08 || bSteady)) {
		// down to the first step predicted to fit, one at least
		Plan	to = at;
		bool	bAny = false;
		while (Down(to, fTarget)) {
			bAny = true;
			if (to.Cost() <= fTarget || (fMissRate <= 0.08 && to.Cost() < fCost))
				break;
			if (to.iLevel == m_nMax && to.fKeep < at.fKeep)	// rings, as many as may go at once
				break;
		}
		if (bAny)
			StepDown(fNow, at, to, fCost > 1.5 * fBudget);
		m_nCalm = 0;
	} else if ((!nMissed || (nMissed == 1 && fCost < 0.5 * fBudget)) && (m_iLevel > 0 || m_fCap < HUGE_VAL)) {
		StepUp(fNow, load, at, fBudget);
	} else {
		m_nCalm = 0;
	}
	m_nLastRings = load.nRings;
}

} // namespace whorld
