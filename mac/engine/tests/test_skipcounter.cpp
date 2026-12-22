// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.


#include "TestHarness.h"
#include "whorld/SkipCounter.h"

using namespace whorld;

namespace {

struct Sim {
	SkipCounter	sc;
	double	t = 100;
	int		link = 0;
	const void	*p = &link;
	void	Step(double fGap, double fWork = 0.001) {
		t += fGap;
		sc.OnRefresh(t, p);
		sc.OnDone(t + fWork);
	}
	void	Run(int n, double fGap) { for (int i = 0; i < n; i++) Step(fGap); }
};

const double	P = 1 / 120.0;

}

TEST(SteadyHasNone) {
	Sim	s;
	s.Run(500, P);
	CHECK_EQ(s.sc.Take(), 0);
}

TEST(CountsSkips) {
	Sim	s;
	s.Run(30, P);
	s.Step(2.5 * P);	// 20.83 ms, the usual one on ProMotion
	s.Run(30, P);
	s.Step(2 * P);
	s.Run(30, P);
	s.Step(4 * P);
	s.Run(30, P);
	CHECK_EQ(s.sc.Take(), 5);
	CHECK_EQ(s.sc.Take(), 0);
}

TEST(StretchedIsNotSkipped) {
	Sim	s;
	s.Run(30, P);
	s.Step(1.5 * P);
	s.Run(30, P);
	CHECK_EQ(s.sc.Take(), 0);
}

TEST(OwnLateWorkIsNotSkipped) {
	Sim	s;
	s.Run(30, P);
	s.Step(P, 1.8 * P);	// this callback overran the next refresh
	s.Step(2 * P);
	s.Run(30, P);
	CHECK_EQ(s.sc.Take(), 0);
}

TEST(PauseAndOtherLinkStartAfresh) {
	Sim	s;
	s.Run(30, P);
	s.Step(3);	// hidden for a while
	s.Run(30, P);
	int	other = 0;
	s.p = &other;	// full screen
	s.Step(3 * P);
	s.Run(30, 1 / 60.0);	// and at another rate
	CHECK_EQ(s.sc.Take(), 0);
	s.Step(2 / 60.0);
	CHECK_EQ(s.sc.Take(), 1);
}

TEST(FollowsRateChange) {
	Sim	s;
	s.Run(30, P);
	s.Run(30, 1 / 60.0);	// the frame rate limit, on the same link
	CHECK(s.sc.Take() <= 8);	// until the median follows
	s.Run(300, 1 / 60.0);
	CHECK_EQ(s.sc.Take(), 0);
	s.Run(300, P);
	CHECK_EQ(s.sc.Take(), 0);
}

int main() { return RunAllTests(); }
