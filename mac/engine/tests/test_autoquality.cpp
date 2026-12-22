// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Playlist auto-advance (new in the Mac port); see AutoAdvance.h.

// Automatic quality against a simulated renderer.

#include "TestHarness.h"
#include "whorld/AutoQuality.h"

#include <algorithm>
#include <functional>

using namespace whorld;

namespace {

// A display and a renderer three frames deep. What quality saves is set
// apart from what AutoQuality predicts, as real patches differ.
struct Sim {
	AutoQuality	aq;
	AutoQuality::Settings	set;
	int		nRate = 120;
	double	fCpu = 1, fGpu = 1;	// ms a frame at full quality with all the rings
	double	fScalePow = 1.8;	// the GPU's cost by render scale
	double	fAaOff = 0.3;		// and without antialiasing
	double	fCurveSave = 0;		// what coarse curves save the GPU
	int		nRings = 100, nLimit = 100;
	double	fNow = 0, fDone = 0, fCap = HUGE_VAL;
	double	fCpuSum = 0, fGpuSum = 0;
	int		nFrames = 0, nShown = 0, nMissedAll = 0, nChanges = 0;
	bool	bSlowClock = false;	// the GPU slows down when it has little to do
	std::function<bool(int)>	fnStall;	// extra misses, by refresh
	int		iRefresh = 0;

	double	Rings() const { return std::min<double>(nRings, fCap); }
	double	Cost(double& cpu, double& gpu) const {
		double	r = Rings() / nRings;
		double	fTol = aq.GetTolerance();
		cpu = fCpu * r * (fTol >= 1 ? 0.7 : fTol > 0 ? 0.85 : 1);
		gpu = fGpu * r * std::pow(aq.GetScale(), fScalePow) * (fTol >= 1 ? 1 - fCurveSave : 1)
			* (set.bAntialias && aq.GetAntialiasOff() ? fAaOff : 1);
		return std::max(cpu, gpu);
	}
	void	Run(double fSeconds) {
		const double	fPeriod = 1.0 / nRate;
		nShown = nMissedAll = 0;
		for (int n = int(std::lround(fSeconds * nRate)); n > 0; n--, iRefresh++) {
			fNow += fPeriod;
			double	cpu, gpu, fCost = Cost(cpu, gpu);
			bool	bStall = fnStall && fnStall(iRefresh);
			bool	bShown = false;
			if (!bStall && fDone <= fNow) {	// shown, and the next one starts
				fDone = std::max(fDone, fNow - fPeriod) + fCost / 1000;
				bShown = true;
				fCpuSum += cpu;
				fGpuSum += fCost > 1000 * fPeriod ? gpu * 2.5	// overlapped
					: bSlowClock ? std::max(gpu, std::min(gpu * 3, 550 * fPeriod)) : gpu;
				nFrames++;
			}
			bShown ? nShown++ : nMissedAll++;
			double	fGoal = aq.GetCap(), fStep = aq.GetCapRate() * fPeriod;
			if (fGoal < HUGE_VAL || fCap < HUGE_VAL) {
				if (fCap == HUGE_VAL) fCap = nRings;
				fCap = fCap > fGoal ? std::max(fGoal, fCap - fStep) : std::min(fGoal, fCap + fStep);
				if (fCap >= nRings && fGoal == HUGE_VAL) fCap = HUGE_VAL;
			}
			if (aq.OnRefresh(!bShown, fNow)) {
				AutoQuality::Load	l;
				l.fCpuMs = nFrames ? fCpuSum / nFrames : 0;
				l.fGpuMs = nFrames ? fGpuSum / nFrames : 0;
				l.nRate = nRate;
				l.nRings = int(std::ceil(Rings()));
				l.nRingLimit = nLimit;
				fCpuSum = fGpuSum = 0;
				nFrames = 0;
				int	iLevel = aq.GetLevel();
				double	cap = aq.GetCap();
				aq.Judge(fNow, set, l);
				nChanges += iLevel != aq.GetLevel() || cap != aq.GetCap();
			}
		}
	}
	bool	AsSet() const { return aq.GetLevel() == 0 && aq.GetCap() == HUGE_VAL && aq.GetScale() == 1 && aq.GetTolerance() == 0 && !aq.GetAntialiasOff(); }
};
}

TEST(LightPatchIsLeftAlone) {
	Sim	s;
	s.Run(20);
	CHECK(s.AsSet());
	CHECK_EQ(s.nChanges, 0);
}

TEST(HeavyGpuPatchSettlesFast) {
	for (double f : {10.0, 14.0, 20.0, 28.0, 60.0, 120.0}) {
		for (double fPow : {1.3, 1.8, 2.2}) {
			Sim	s;
			s.fGpu = f;
			s.fCpu = 2;
			s.fScalePow = fPow;
			s.nRings = s.nLimit = 800;
			s.Run(3);
			s.Run(3);
			if (s.nMissedAll > 18) std::printf("gpu %g pow %g: %d missed, level %d cap %g\n", f, fPow, s.nMissedAll, s.aq.GetLevel(), s.aq.GetCap());
			CHECK(s.nMissedAll <= 360 * 0.05);
		}
	}
}

// frames so slow that a window can pass without one
TEST(SlowerThanAWindow) {
	Sim	s;
	s.fGpu = 700;
	s.nRings = s.nLimit = 800;
	s.Run(8);
	s.Run(3);
	CHECK(s.nMissedAll <= 360 * 0.05);
}

TEST(HeavyCpuPatchSettlesFast) {
	Sim	s;
	s.fCpu = 30;
	s.fGpu = 5;
	s.nRings = s.nLimit = 800;
	s.Run(3);
	s.Run(3);
	CHECK(s.nMissedAll <= 360 * 0.05);
	CHECK(s.aq.GetCap() > 100);	// no more rings gone than needed
}

TEST(ComesBackFast) {
	Sim	s;
	s.fGpu = 60;
	s.nRings = s.nLimit = 800;
	s.Run(8);
	CHECK(s.aq.GetAntialiasOff());
	s.aq.OnPatchChange();
	s.fGpu = 1;
	s.nRings = s.nLimit = 66;
	s.Run(2.5);
	CHECK(s.AsSet());
}

// a patch that runs well as set, though its slow-clocked GPU times say it
// has no room, isn't left at half resolution by the heavy one before it
TEST(FairlyHeavyPatchAfterAHeavyOne) {
	Sim	s;
	s.bSlowClock = true;
	s.fGpu = 600;
	s.nRings = s.nLimit = 400;
	s.Run(8);
	CHECK(s.aq.GetCap() < 100);
	s.aq.OnPatchChange();
	s.fGpu = 6;
	s.nRings = s.nLimit = 100;
	s.Run(4);
	CHECK(s.AsSet());
	s.nChanges = 0;
	s.Run(30);
	CHECK_EQ(s.nChanges, 0);
}

// and one that can't run as set costs one try
TEST(HeavyPatchAfterAHeavyOneTriesOnce) {
	Sim	s;
	s.bSlowClock = true;
	s.fGpu = 60;
	s.nRings = s.nLimit = 400;
	s.Run(8);
	s.aq.OnPatchChange();
	s.fGpu = 12;
	s.Run(8);
	s.nChanges = 0;
	s.Run(60);
	CHECK(s.nChanges <= 10);
	CHECK(s.nMissedAll <= 7200 * 0.03);
}

// the new patch's rings never reach the cap the last one needed, though its
// limit is above it
TEST(CapThatKeepsNothingGoes) {
	Sim	s;
	s.fGpu = 200;
	s.nRings = s.nLimit = 800;
	s.Run(8);
	CHECK(s.aq.GetCap() < HUGE_VAL);
	s.aq.OnPatchChange();
	s.fGpu = 1;
	s.nRings = 40;
	s.nLimit = 1000;
	s.Run(3);
	CHECK(s.AsSet());
}

TEST(SteadyFewMissesStepDown) {
	Sim	s;
	s.fGpu = 8.6;	// about 3% over
	s.Run(6);
	CHECK(s.aq.GetLevel() > 0);
}

TEST(StallsElsewhereDontLowerQuality) {
	Sim	s;
	s.fnStall = [](int i) { return i % 600 < 24; };	// 200 ms every 5 s, while frames are cheap
	s.Run(30);
	CHECK_EQ(s.nChanges, 0);
}

TEST(DoesNotSeesaw) {
	for (double f = 7; f < 40; f += 0.7) {
		Sim	s;
		s.fGpu = f;
		s.fCpu = f * 0.3;
		s.nRings = s.nLimit = 400;
		s.Run(10);
		s.nChanges = 0;
		s.Run(60);
		if (s.nChanges > 10 || s.nMissedAll > 216) std::printf("gpu %g: %d changes, %d missed\n", f, s.nChanges, s.nMissedAll);
		CHECK(s.nChanges <= 10);
		CHECK(s.nMissedAll <= 7200 * 0.03);
	}
}

TEST(TrimOrderKeepsHalfFirst) {
	Sim	s;
	s.set.nTrimOrder = 0;
	s.fGpu = 14;
	s.nRings = s.nLimit = 800;
	s.Run(6);
	CHECK_EQ(s.aq.GetScale(), 1.0);	// rings were enough
	CHECK(s.aq.GetCap() >= 400);
	s.fGpu = 40;
	s.Run(6);
	CHECK(s.aq.GetScale() < 1);
	s.fGpu = 1;
	s.Run(30);
	CHECK(s.AsSet());
}

TEST(NoTrimmingWhenOff) {
	Sim	s;
	s.set.bTrim = false;
	s.fGpu = 100;
	s.Run(10);
	CHECK_EQ(s.aq.GetLevel(), 7);
	CHECK(s.aq.GetCap() == HUGE_VAL);
}

TEST(FrameRateLimitIsntAShortfall) {
	Sim	s;
	s.nRate = 30;
	s.set.fMinFrameRate = 60;
	s.fGpu = 10;
	s.Run(10);
	CHECK(s.AsSet());
}

TEST(SettingsAlreadyLow) {
	Sim	s;
	s.set.fCurveTol = 1;
	s.set.fRenderScale = 0.5;
	s.set.bAntialias = false;	// no level left: rings only
	s.fGpu = 20;
	s.nRings = s.nLimit = 500;
	s.Run(6);
	CHECK_EQ(s.aq.GetLevel(), 0);
	CHECK(s.aq.GetCap() < 500);
	s.aq.Reset(s.fNow);
	CHECK(s.AsSet());
}

// antialiasing goes off only when half resolution isn't enough, and before rings
TEST(AntialiasingOffIsALateStep) {
	for (double f : {9.0, 12.0, 16.0, 20.0}) {
		Sim	s;
		s.fGpu = f;
		s.Run(20);
		CHECK(!s.aq.GetAntialiasOff());
		CHECK(s.aq.GetCap() == HUGE_VAL);
	}
	Sim	s;
	s.fGpu = 34;	// 9.8 at 50%
	s.fAaOff = 0.2;	// 6.8 at 100%
	s.Run(10);
	CHECK(s.aq.GetAntialiasOff());
	CHECK_EQ(s.aq.GetScale(), 1.0);
	CHECK(s.aq.GetCap() == HUGE_VAL);
	s.fAaOff = 0.5;	// 17 at 100%, dearer than 50% antialiased; 10.1 at 75%, 4.9 at 50%
	s.aq.OnPatchChange();
	s.Run(10);
	CHECK(s.aq.GetAntialiasOff());
	CHECK_EQ(s.aq.GetScale(), 0.5);
	CHECK(s.aq.GetCap() == HUGE_VAL);
}

// what antialiasing cost is remembered: it isn't tried again and again on a
// patch that runs easily without it, and comes back once it's light enough
TEST(AntialiasingIsntRetriedInVain) {
	for (bool bSlow : {false, true}) {
		for (double fAaOff : {0.1, 0.13, 0.2, 0.3, 0.4, 0.55}) {
			for (double f : {31.0, 40.0, 60.0}) {
				Sim	s;
				s.bSlowClock = bSlow;
				s.fGpu = f;
				s.fAaOff = fAaOff;
				s.Run(20);
				CHECK(s.aq.GetAntialiasOff());
				s.nChanges = 0;
				s.Run(300);
				if (s.nChanges > 12 || s.nMissedAll > 720) std::printf("slow %d off %g gpu %g: %d changes, %d missed\n", bSlow, fAaOff, f, s.nChanges, s.nMissedAll);
				CHECK(s.nChanges <= 12);
				CHECK(s.nMissedAll <= 36000 * 0.02);
				s.fGpu = 6;	// the same patch, lighter
				s.Run(bSlow ? 500 : 60);
				if (!s.AsSet()) std::printf("slow %d off %g gpu %g: left at level %d\n", bSlow, fAaOff, f, s.aq.GetLevel());
				CHECK(s.AsSet());
			}
		}
	}
}

// a slowed GPU clock doesn't leave it at half resolution as well, when full
// resolution keeps up without antialiasing
TEST(AntialiasingOffFindsTheBestResolution) {
	for (bool bSlow : {false, true}) {
		Sim	s;
		s.bSlowClock = bSlow;
		s.fGpu = 40;
		s.fAaOff = 0.13;
		s.nRings = s.nLimit = 400;
		s.Run(30);
		CHECK(s.aq.GetAntialiasOff());
		CHECK_EQ(s.aq.GetScale(), 1.0);
	}
}

// a light patch whose rings take long to build up gets its antialiasing back
// soon after a heavy one
TEST(AntialiasingComesBackWhileRingsBuildUp) {
	Sim	s;
	s.bSlowClock = true;
	s.fGpu = 60;
	s.nRings = s.nLimit = 400;
	s.Run(10);
	CHECK(s.aq.GetAntialiasOff());
	s.aq.OnPatchChange();
	s.fGpu = 1;
	s.nLimit = 2000;
	for (int i = 0; i < 6; i++) {	// 3 seconds
		s.nRings += 45;
		s.Run(0.5);
	}
	CHECK(!s.aq.GetAntialiasOff());
}

// just below the minimum frame rate: antialiasing stays when half
// resolution should do
TEST(BelowTheMinimumKeepsAntialiasing) {
	Sim	s;
	s.set.fMinFrameRate = 60;
	s.fGpu = 19;
	s.Run(1);
	CHECK(!s.aq.GetAntialiasOff());
	CHECK(s.aq.GetScale() < 1);
}

// antialiasing switched off by the user meanwhile: the same resolution
TEST(AntialiasingSwitchedOffWhileLowered) {
	Sim	s;
	s.fGpu = 34;
	s.fAaOff = 0.2;
	s.Run(10);
	CHECK(s.aq.GetAntialiasOff());
	double	fScale = s.aq.GetScale();
	s.set.bAntialias = false;
	s.fGpu *= s.fAaOff;
	s.nChanges = 0;
	s.Run(1);
	CHECK(!s.aq.GetAntialiasOff());
	CHECK_EQ(s.aq.GetScale(), fScale);
}

TEST(TrimmingBetweenResolutionsComesBeforeAntialiasing) {
	Sim	s;
	s.set.nTrimOrder = 1;
	s.fGpu = 20;
	s.nRings = s.nLimit = 800;
	s.Run(6);
	CHECK_EQ(s.aq.GetScale(), 0.75);
	CHECK(s.aq.GetCap() < 800);
	CHECK(!s.aq.GetAntialiasOff());
}

int main() { return RunAllTests(); }
