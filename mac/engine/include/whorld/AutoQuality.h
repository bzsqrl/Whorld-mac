// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Playlist auto-advance (new in the Mac port); see AutoAdvance.h.

// Automatic quality's decisions (a Mac addition; until 2026-12-21 in the
// app's WHEngine.mm): from missed refreshes and what frames cost, how far
// to lower the curves, the render scale and the rings, and when to raise
// them again. No clocks or threads of its own, so tests can simulate it.

#pragma once

#include <algorithm>
#include <climits>
#include <cmath>
#include <vector>

namespace whorld {

class AutoQuality {
public:
	struct Settings {
		float	fCurveTol = 0.1f;	// the user's curve tolerance, in pixels
		double	fRenderScale = 1;	// and render scale
		bool	bTrim = true;		// ring trimming
		int		nTrimOrder = 2;		// 0: before the render scale steps, 1: between them, 2: after
		double	fMinFrameRate = 30;
		bool	bAntialias = true;	// the patch is drawn antialiased
	};
	struct Load {	// since the last Judge
		double	fCpuMs = 0;		// a frame's CPU work, without waits for the GPU
		double	fGpuMs = 0;		// a frame's GPU time (longer than its share when frames overlap)
		int		nRate = 60;		// the rate drawn for
		int		nRings = 0;
		int		nRingLimit = INT_MAX;	// the patch's Rings limit; INT_MAX: none
	};

	// Each refresh. True: a window is over; call Judge with its load.
	bool	OnRefresh(bool bMissed, double fNow);
	void	Judge(double fNow, const Settings& set, const Load& load);
	void	Reset(double fNow);	// off: everything as set
	void	OnPatchChange();	// what was learned was the last patch's

	int		GetLevel() const { return m_iLevel; }
	float	GetTolerance() const { return m_fTol; }	// 0: the setting's
	double	GetScale() const { return m_fScale; }	// times the setting's
	bool	GetAntialiasOff() const { return m_bAaOff; }	// draw without antialiasing
	double	GetCap() const { return m_fCap; }		// rings; HUGE_VAL: none
	double	GetCapRate() const { return m_fCapRate; }	// rings a second

private:
	struct Step {
		float	fTol;	// 0: the setting's
		double	fScale;	// times the setting's
		bool	bAaOff;
	};
	struct Plan {	// a place on the way down
		int		iLevel;
		double	fKeep;	// rings
		double	fCpu, fGpu;	// predicted there
		double	Cost() const { return std::max(fCpu, fGpu); }
	};

	int		m_iLevel = 0;
	double	m_fCap = HUGE_VAL;
	double	m_fCapRate = 60;
	float	m_fTol = 0;
	double	m_fScale = 1;
	bool	m_bAaOff = false;

	double	m_fWindowStart = -1;
	int		m_nRefreshes = 0, m_nMissed = 0;
	double	m_fSettleUntil = -1;	// >= 0: a change is taking effect
	int		m_nSteadyRefreshes = 0, m_nSteadyMissed = 0;	// over several windows
	int		m_nCalm = 0;	// calm windows in a row
	int		m_nUpHold;		// calm windows needed to step up
	double	m_fLastUp = -1e9;
	bool	m_bUpHeld = true;	// the last step up has held
	int		m_nLastRings = 0;
	bool	m_bTryAll = false;	// a new patch: try everything as set, once

	// What antialiasing costs differs a lot by patch, so while it's off, what
	// the last antialiased step cost is remembered, and follows the patch as
	// it gets lighter or heavier
	double	m_fAaCost = 0;		// GPU ms a ring at that step; 0: not known
	double	m_fAaSeen = 0;		// the cost a ring at m_iAaSeen, when last judged
	int		m_iAaSeen = -1;
	double	m_fAaWait;			// seconds before trying it anyway
	double	m_fAaTryAt = 0;

	// a step up tried though it isn't predicted to fit
	bool	m_bProbed = false;	// the last step up was one
	double	m_fProbeWait;		// seconds before another, once one failed
	double	m_fProbeAt = 0;

	// this Judge's settings, worked out
	std::vector<Step>	m_aStep;
	std::vector<double>	m_aCpuCost, m_aGpuCost;	// each step's, relative
	bool	m_bTrim = true;
	int		m_nMax = 0, m_iTrim = 0;
	int		m_iLastAa = 0;	// the last step before antialiasing goes off
	int		m_nAaOff = 0;	// steps after it
	double	m_fFull = 0, m_fHalf = 0;	// rings: all, and trimming's first stop

	void	Prepare(const Settings& set, const Load& load);
	void	SetLevel(Plan& p, int iLevel) const;
	bool	Down(Plan& p, double fTarget) const;
	void	FollowAaCost(const Plan& at);
	void	Changed(double fNow, double fRingsMoved);
	void	StepDown(double fNow, const Plan& from, Plan to, bool bFast);
	void	StepUp(double fNow, const Load& load, const Plan& at, double fBudget);

public:
	AutoQuality();
};

} // namespace whorld
