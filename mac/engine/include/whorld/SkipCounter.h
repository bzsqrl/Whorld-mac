// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.


// Counts display refreshes the system skipped (a Mac addition): the display
// link's callbacks come late, by its own timestamps, though the previous one
// was done in time. macOS does so a few times a second when it composites
// the picture with other windows. Not missed frames (a callback with no new
// frame to show). No clock of its own, so tests can simulate it.

#pragma once

#include <algorithm>
#include <cmath>

namespace whorld {

class SkipCounter {
public:
	// Each callback, before its work: fTime is the refresh's timestamp in
	// seconds, pLink identifies the display link (another starts afresh).
	void	OnRefresh(double fTime, const void *pLink) {
		double	fGap = fTime - m_fLast;
		if (pLink != m_pLink || fGap <= 0 || fGap > MAX_GAP) {	// moved, or was paused
			m_pLink = pLink;
			m_nGaps = 0;
		} else {
			double	fPeriod = GetPeriod();
			// a refresh stretched by half is late, not skipped, and one skipped
			// can be made up by half: 1.5 periods are none, 2.5 are one
			if (fPeriod > 0 && m_fDone < m_fLast + fPeriod)	// else our own work was late
				m_nSkipped += std::max(int(std::floor(fGap / fPeriod + 0.25)) - 1, 0);
			m_fGap[m_iGap] = fGap;
			m_iGap = (m_iGap + 1) % GAPS;
			m_nGaps = std::min(m_nGaps + 1, int(GAPS));
		}
		m_fLast = fTime;
		m_fDone = fTime;
	}
	// After the callback's work, on the same clock.
	void	OnDone(double fNow) { m_fDone = fNow; }
	// The skips since the last call.
	int		Take() {
		int	n = m_nSkipped;
		m_nSkipped = 0;
		return n;
	}

private:
	enum { GAPS = 15, MIN_GAPS = 5 };
	static constexpr double	MAX_GAP = 0.25;

	// The usual time between refreshes: the median of the last few, so it
	// follows a change of rate; 0 until there are enough.
	double	GetPeriod() const {
		if (m_nGaps < MIN_GAPS)
			return 0;
		double	a[GAPS];
		int		n = m_nGaps;	// from 0 after a restart: m_iGap wraps anywhere
		for (int i = 0; i < n; i++)
			a[i] = m_fGap[(m_iGap + GAPS - 1 - i) % GAPS];
		std::nth_element(a, a + n / 2, a + n);
		return a[n / 2];
	}

	const void	*m_pLink = nullptr;
	double	m_fLast = 0;
	double	m_fDone = 0;
	double	m_fGap[GAPS] = {};
	int		m_iGap = 0;
	int		m_nGaps = 0;
	int		m_nSkipped = 0;
};

}	// namespace whorld
