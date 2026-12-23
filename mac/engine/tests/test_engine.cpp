// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Tests for WhorldEngine (ported CWhorldDraw) using a recording renderer.

#include "RecordingRenderer.h"
#include "TestHarness.h"
#include "whorld/Controls.h"
#include "whorld/HLS.h"
#include "whorld/Random.h"
#include "whorld/WhorldEngine.h"

#include <climits>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <map>
#include <set>
#include <memory>

using namespace whorld;
namespace fs = std::filesystem;
using RC = RecordedCall;

namespace {

void RunFrames(WhorldEngine& eng, int nFrames, RecordingRenderer* pRec = nullptr)
{
	RecordingRenderer	scratch;
	for (int i = 0; i < nFrames; i++) {
		RecordingRenderer&	r = pRec ? *pRec : scratch;
		r.Reset();
		eng.Draw(r);
	}
}

std::unique_ptr<WhorldEngine> MakeEngine(float w = 800, float h = 600)
{
	whorld::srand(1);
	auto	p = std::make_unique<WhorldEngine>();
	p->OnResize(SizeF{w, h});
	return p;
}

Patch DefaultPatch()
{
	Patch	p;
	p.SetDefaults();
	return p;
}

bool AllFinite(const RecordingRenderer& rec)
{
	for (const auto& c : rec.calls) {
		for (const auto& pt : c.fig.pts)
			if (!std::isfinite(pt.x) || !std::isfinite(pt.y))
				return false;
	}
	return true;
}

} // namespace

TEST(DefaultPatchAddsRingEveryFiveFrames) {
	// growth 1 px/tick, spacing 5 px: first ring on frame 2, then every 5
	auto	eng = MakeEngine();
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetRingCount(), size_t(0));
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetRingCount(), size_t(1));
	RunFrames(*eng, 98);	// 100 frames total: rings from frames 2, 7, ..., 97
	CHECK_EQ(eng->GetRingCount(), size_t(20));
	CHECK_NEAR(eng->GetRings().front().fRadius, 4, 1e-9);	// newest, from frame 97
	CHECK_NEAR(eng->GetRings().back().fRadius, 99, 1e-9);	// oldest, from frame 2
	CHECK_EQ(eng->GetFrameCount(), uint64_t(100));
}

TEST(DefaultPatchDrawCalls) {
	auto	eng = MakeEngine();
	RecordingRenderer	rec;
	RunFrames(*eng, 100, &rec);	// rec holds the last frame
	CHECK_EQ(rec.calls.front().type, RC::ANTIALIAS);
	CHECK(rec.calls.front().bFlag);	// antialiasing on by default
	const RC*	clear = rec.First(RC::CLEAR);
	CHECK(clear != nullptr);
	CHECK_EQ(clear->clr.r, 0.0f);	// default background: lightness 0 = black
	CHECK_EQ(clear->clr.a, 1.0f);
	// draw mode 0: every ring is a stroked, hollow, straight pentagon
	CHECK_EQ(rec.Count(RC::BEGIN_PATH), 20);
	CHECK_EQ(rec.Count(RC::STROKE_PATH), 20);
	CHECK_EQ(rec.Count(RC::FILL_PATH), 0);
	CHECK_EQ(rec.Count(RC::BEGIN_MIRROR), 0);
	const RC*	fig = rec.First(RC::ADD_FIGURE);
	CHECK(fig != nullptr);
	if (!fig)
		return;
	CHECK(!fig->fig.bCurved);
	CHECK(!fig->fig.bFilled);
	CHECK_EQ(fig->fig.nSegments, 10);	// 5 sides, 2 vertices each
	CHECK_EQ(rec.First(RC::STROKE_PATH)->fWidth, 1.0f);
	// newest ring first: radius 4, star ratio cos(pi/5), centered in 800x600
	const double	r = 4, rOdd = 4 * std::cos(kPi / 5);
	CHECK_NEAR(fig->fig.pts[0].x, 400, 1e-4);
	CHECK_NEAR(fig->fig.pts[0].y, 300 + r, 1e-4);
	CHECK_NEAR(fig->fig.pts[1].x, 400 + std::sin(kPi / 5) * rOdd, 1e-4);
	CHECK_NEAR(fig->fig.pts[1].y, 300 + std::cos(kPi / 5) * rOdd, 1e-4);
	CHECK_NEAR(fig->fig.pts[2].x, 400 + std::sin(2 * kPi / 5) * r, 1e-4);
	CHECK_EQ(fig->fig.pts[10].x, fig->fig.pts[0].x);	// closing point repeats start
	CHECK_EQ(fig->fig.pts[10].y, fig->fig.pts[0].y);
	// ring color: hue advances 0.5 degrees per tick, HLS(hue, 0.5, 1)
	const auto&	ring = eng->GetRings().front();
	double	rr, gg, bb;
	HLS::hls2rgb(ring.fHue, 0.5, 1, rr, gg, bb);
	CHECK_NEAR(ring.clrCur.g, gg, 1e-6);
	CHECK_EQ(rec.First(RC::STROKE_PATH)->clr.g, ring.clrCur.g);
}

TEST(FillModeFillsBetweenRings) {
	auto	eng = MakeEngine();
	eng->OnSetDrawMode(Patch::DM_FILL, Patch::DM_FILL);
	RecordingRenderer	rec;
	RunFrames(*eng, 100, &rec);
	CHECK_EQ(rec.Count(RC::FILL_PATH), 20);
	CHECK_EQ(rec.Count(RC::STROKE_PATH), 20);	// outline to close gaps, width 1
	CHECK_EQ(rec.First(RC::STROKE_PATH)->fWidth, 1.0f);
	// first ring has one figure, each later ring two (it and the previous)
	CHECK_EQ(rec.Count(RC::ADD_FIGURE), 1 + 2 * 19);
	CHECK(rec.First(RC::ADD_FIGURE)->fig.bFilled);
}

TEST(OutlineModeStrokesWithBackground) {
	auto	eng = MakeEngine();
	eng->OnSetDrawMode(Patch::DM_FILL | Patch::DM_OUTLINE, Patch::DM_FILL | Patch::DM_OUTLINE);
	eng->OnSetParam(Patch::PARAM_LineWidth, 3);
	RecordingRenderer	rec;
	RunFrames(*eng, 50, &rec);
	const RC*	stroke = rec.First(RC::STROKE_PATH);
	CHECK(stroke != nullptr);
	if (!stroke)
		return;
	CHECK_EQ(stroke->fWidth, 3.0f);
	CHECK_EQ(stroke->clr.r, rec.First(RC::CLEAR)->clr.r);	// background color
}

TEST(ConvexDrawsBullseye) {
	auto	eng = MakeEngine();
	eng->OnSetDrawMode(Patch::DM_FILL, Patch::DM_FILL);
	Patch::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.boolVal = true;
	eng->OnSetMainProp(Patch::MAIN_Convex, prop);
	RecordingRenderer	rec;
	RunFrames(*eng, 100, &rec);
	// oldest ring is drawn first and only primes the previous points; the
	// other 19 fill with the previous ring's color; then the bullseye
	CHECK_EQ(rec.Count(RC::FILL_PATH), 19 + 1);
	CHECK_EQ(rec.Count(RC::ADD_FIGURE), 2 * 19 + 1);
	const auto&	rings = eng->GetRings();
	CHECK_EQ(rec.calls.back().type, RC::STROKE_PATH);	// bullseye outline is last
	const RC*	lastFill = nullptr;
	for (const auto& c : rec.calls)
		if (c.type == RC::FILL_PATH)
			lastFill = &c;
	CHECK(lastFill != nullptr && lastFill->clr.g == rings.front().clrCur.g);
}

TEST(MirrorBracketsDrawing) {
	auto	eng = MakeEngine();
	Patch::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.boolVal = true;
	eng->OnSetMainProp(Patch::MAIN_Mirror, prop);
	RecordingRenderer	rec;
	RunFrames(*eng, 20, &rec);
	CHECK_EQ(rec.calls[1].type, RC::BEGIN_MIRROR);	// before Clear
	CHECK_EQ(rec.calls[2].type, RC::CLEAR);
	CHECK_EQ(rec.calls.back().type, RC::END_MIRROR);
	rec.bMirrorOk = false;	// a failing backend still gets the End call
	rec.Reset();
	eng->Draw(rec);
	CHECK_EQ(rec.Count(RC::END_MIRROR), 1);
}

TEST(MaxRingsLimitsList) {
	auto	eng = MakeEngine();
	eng->OnSetMasterProp(Patch::MASTER_Rings, 3);
	RunFrames(*eng, 200);
	CHECK_EQ(eng->GetRingCount(), size_t(3));
}

// Rings at its maximum is no limit, but for a ceiling (Mac, 2026-12-22)
TEST(UnlimitedRingsHaveACeiling) {
	for (int nFade : {0, 20}) {
		auto	eng = MakeEngine();
		Patch	p = DefaultPatch();
		p.SetMasterProp(Patch::MASTER_Rings, Patch::MAX_RINGS);
		p.SetMasterProp(Patch::MASTER_CanvasScale, 1000);	// the canvas ends no ring
		p.SetMasterProp(Patch::MASTER_Fade, nFade);
		p.m_aParam.row[Patch::PARAM_RingGrowth].fVal = 20;
		p.m_aParam.row[Patch::PARAM_RingSpacing].fVal = 1;
		eng->OnSetPatch(p);
		eng->SetRingFadeTrace(true);
		RunFrames(*eng, 100);
		CHECK(eng->GetRingCount() > size_t(Patch::MAX_RINGS));	// 1000 isn't a limit
		CHECK_EQ(eng->GetRingLimit(), INT_MAX);
		RunFrames(*eng, 300);
		CHECK_EQ(eng->GetRingCount(), size_t(WhorldEngine::kMostRings));
		float	fOldest = eng->GetRingFadeTrace().back().fFade;
		CHECK(nFade ? fOldest < 0.1f : fOldest == 1);	// Fade counts from it
		p.SetMasterProp(Patch::MASTER_Rings, 999);
		eng->OnSetPatch(p);
		RunFrames(*eng, 5);
		CHECK_EQ(eng->GetRingCount(), size_t(999));	// and 999 is
	}
}

TEST(InvisibleRingsCascadeDelete) {
	// rings grow until every vertex is off the canvas, then die
	auto	eng = MakeEngine(100, 100);
	eng->OnSetParam(Patch::PARAM_RingGrowth, 10);
	RunFrames(*eng, 500);
	// canvas is 140 x 140, so no ring survives much past radius ~100;
	// rings appear every half frame, 10 px apart
	CHECK(eng->GetRingCount() > 0);
	CHECK(eng->GetRingCount() < 30);
	for (const auto& r : eng->GetRings())
		CHECK(r.fRadius < 200);
}

TEST(PauseFreezesAndSingleStepAdvances) {
	auto	eng = MakeEngine();
	RunFrames(*eng, 50);
	eng->OnSetPause(true);
	double	fRadius = eng->GetRings().back().fRadius;
	RunFrames(*eng, 10);
	CHECK_EQ(eng->GetRings().back().fRadius, fRadius);
	eng->OnSingleStep();
	CHECK_NEAR(eng->GetRings().back().fRadius, fRadius + 1, 1e-9);
	eng->OnSetPause(false);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetRings().back().fRadius, fRadius + 2, 1e-9);
}

TEST(SetEmptyRestartsLikeAFreshEngine) {
	// offset 0 isn't > 0, so the first ring comes on the second frame
	auto	eng = MakeEngine();
	RunFrames(*eng, 30);
	eng->OnSetEmpty();
	CHECK_EQ(eng->GetRingCount(), size_t(0));
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetRingCount(), size_t(0));
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetRingCount(), size_t(1));
}

TEST(Determinism) {
	auto	a = MakeEngine();
	auto	b = MakeEngine();
	Patch	p = DefaultPatch();
	p.GetParamRow(Patch::PARAM_StarFactor).fAmp = 1;
	p.GetParamRow(Patch::PARAM_StarFactor).fFreq = 0.3;
	a->OnSetPatch(p);
	b->OnSetPatch(p);
	RecordingRenderer	ra, rb;
	RunFrames(*a, 120, &ra);
	RunFrames(*b, 120, &rb);
	CHECK_EQ(ra.calls.size(), rb.calls.size());
	bool	bSame = ra.calls.size() == rb.calls.size();
	for (size_t i = 0; bSame && i < ra.calls.size(); i++) {
		const auto&	fa = ra.calls[i].fig.pts;
		const auto&	fb = rb.calls[i].fig.pts;
		bSame = fa.size() == fb.size();
		for (size_t j = 0; bSame && j < fa.size(); j++)
			bSame = fa[j].x == fb[j].x && fa[j].y == fb[j].y;
	}
	CHECK(bSame);
}

TEST(PatchSetsOscillatorWaveformAndPulseWidth) {
	// Fix (not in the original, which left each oscillator's waveform and
	// pulse width as they were until the row was edited): a loaded patch's
	// oscillators use its waveforms and pulse widths from the first frame.
	auto	eng = MakeEngine();
	Patch	p = DefaultPatch();
	auto&	rowLW = p.GetParamRow(Patch::PARAM_LineWidth);
	rowLW.iWave = Patch::WAVEFORM_SINE;
	rowLW.fAmp = 1;
	rowLW.fFreq = 1;
	auto&	rowPS = p.GetParamRow(Patch::PARAM_PolySides);
	rowPS.fVal = 5;
	rowPS.iWave = Patch::WAVEFORM_PULSE;
	rowPS.fAmp = 1;
	rowPS.fFreq = 1;
	rowPS.fPW = 0.01;	// high only for the first 1% of each cycle
	eng->OnSetPatch(p);
	RunFrames(*eng, 1);	// clock 1 at 60 Hz: phase 1/60
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 1 + std::sin(2 * kPi / 60), 1e-12);	// not the triangle
	CHECK_NEAR(eng->GetParamValues().fPolySides, 5 - 1, 1e-12);	// phase 1/60 is past 0.01; at 0.5 it would be high
	// a second patch replaces them, as opening another file does
	Patch	q = DefaultPatch();
	auto&	rowQ = q.GetParamRow(Patch::PARAM_LineWidth);
	rowQ.iWave = Patch::WAVEFORM_SQUARE;
	rowQ.fAmp = 1;
	rowQ.fFreq = 1;
	eng->OnSetPatch(q);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 1 + 1, 1e-12);	// square, first half of its cycle
}

TEST(OscillatorOutputIsKeptForThePanels) {
	// Mac addition: the panels' oscillator markers read each oscillator's
	// output and frequency; the value drawn is Val + output x Amp
	auto	eng = MakeEngine();
	Patch	p = DefaultPatch();
	auto&	row = p.GetParamRow(Patch::PARAM_LineWidth);
	row.iWave = Patch::WAVEFORM_SINE;
	row.fAmp = 2;
	row.fFreq = 0.5;
	eng->OnSetPatch(p);
	RunFrames(*eng, 3);
	double	out = eng->GetOscillatorOutput(Patch::PARAM_LineWidth);
	CHECK_NEAR(out, std::sin(2 * kPi * 0.5 * 3 / 60), 1e-12);
	CHECK_NEAR(eng->GetParamValues().fLineWidth, row.fVal + out * 2, 1e-12);
	CHECK_NEAR(eng->GetOscillatorFreq(Patch::PARAM_LineWidth), 0.5, 1e-12);
	CHECK_EQ(eng->GetOscillatorOutput(Patch::PARAM_PolySides), 0.0);	// frequency 0: its phase stays at 0
}

// Ring fade (Mac port): alpha of each ring's stroke, newest first.
static std::vector<float> RingAlphas(WhorldEngine& eng)
{
	RecordingRenderer	rec;
	RunFrames(eng, 1, &rec);
	std::vector<float>	a;
	for (const auto& c : rec.calls)
		if (c.type == RC::STROKE_PATH)
			a.push_back(c.clr.a);
	return a;
}

TEST(LinesAreNeverThinnerThanOnePixel) {
	// Mac (the user's request, 2026-11-24): an oscillator swinging Line
	// Width below 1, or a negative global, can't blank the picture; with the
	// floor off (the Windows image tests) they're drawn as Windows draws them
	for (bool bFloor : {true, false}) {
		auto	eng = MakeEngine();
		eng->SetLineWidthFloor(bFloor);
		Patch	p = DefaultPatch();
		auto&	row = p.GetParamRow(Patch::PARAM_LineWidth);
		row.fVal = 1;
		row.iWave = Patch::WAVEFORM_SINE;
		row.fAmp = 3;
		row.fFreq = 1;
		eng->OnSetPatch(p);
		RunFrames(*eng, 120);
		RecordingRenderer	rec;
		RunFrames(*eng, 1, &rec);
		float	fMin = 1e9f;
		for (const auto& c : rec.calls)
			if (c.type == RC::STROKE_PATH)
				fMin = std::min(fMin, c.fWidth);
		if (bFloor)
			CHECK_EQ(fMin, 1.0f);
		else
			CHECK(fMin < 0);
	}
}

TEST(RingFadeFadesTheOldestRings) {
	// default patch: a ring every 5 frames, lines; limit 10 rings, Fade 4
	auto	eng = MakeEngine();
	eng->OnSetMasterProp(Patch::MASTER_Rings, 10);
	RunFrames(*eng, 201);	// full: 10 rings
	auto	off = RingAlphas(*eng);
	CHECK_EQ(off.size(), size_t(10));
	bool	allOpaque = true;
	for (float x : off)
		allOpaque = allOpaque && x == 1.0f;
	CHECK(allOpaque);	// off by default: unchanged from Windows
	eng->OnSetMasterProp(Patch::MASTER_Fade, 4);
	RunFrames(*eng, 1);
	auto	lin = RingAlphas(*eng);
	CHECK_EQ(lin.size(), size_t(10));
	if (lin.size() != 10)
		return;
	for (int i = 0; i < 6; i++)
		CHECK_EQ(lin[i], 1.0f);	// more than 4 rings from the limit: their own alpha
	for (int i = 6; i < 10; i++)
		CHECK(lin[i] < lin[i - 1]);	// the last 4 fade, oldest faintest
	CHECK(lin[9] <= 0.25f && lin[9] > 0);	// under one ring from removal
	// smooth: one frame later (no ring added in between) the oldest is 1/(4 * 5) fainter
	auto	next = RingAlphas(*eng);
	if (next.size() == 10 && next[0] == lin[0])
		CHECK_NEAR(lin[9] - next[9], 1.0 / 20, 1e-5);
	// eased: two identical engines in step, one linear and one eased; each
	// eased alpha is the S-curve (smoothstep) of the linear one
	auto	engL = MakeEngine(), engE = MakeEngine();
	for (auto* e : {engL.get(), engE.get()}) {
		e->OnSetMasterProp(Patch::MASTER_Rings, 10);
		RunFrames(*e, 203);
	}
	for (auto* x : {engL.get(), engE.get()})
		x->OnSetMasterProp(Patch::MASTER_Fade, 4);
	engE->SetRingFadeEased(true);
	auto	l = RingAlphas(*engL), e = RingAlphas(*engE);
	CHECK_EQ(e.size(), l.size());
	for (size_t i = 0; i < l.size() && i < e.size(); i++) {
		double	f = l[i];
		CHECK_NEAR(e[i], f * f * (3 - 2 * f), 1e-6);
	}
	// unlimited rings (the Rings maximum) still inside the view: the faded
	// rings come back at once (2026-11-23; slowly, they looked as if Fade
	// faded more rings than it said)
	eng->OnSetMasterProp(Patch::MASTER_Rings, Patch::MAX_RINGS);
	auto	back = RingAlphas(*eng);
	CHECK(back.size() >= 10);
	if (back.size() >= 10)
		CHECK_EQ(back.back(), 1.0f);
	// and a fresh engine without a limit: nothing fades
	auto	engU = MakeEngine();
	engU->OnSetMasterProp(Patch::MASTER_Rings, Patch::MAX_RINGS);
	engU->OnSetMasterProp(Patch::MASTER_Fade, 4);
	RunFrames(*engU, 201);
	auto	unl = RingAlphas(*engU);
	bool	none = true;
	for (float x : unl)
		none = none && x == 1.0f;
	CHECK(none);
}

TEST(RingFadeLeavesTheViewAlone) {
	// The user's report (2026-11-23): glassFlower at Rings 1000, Canvas 300
	// (its largest) and Fade 200 disappeared, where Fade should fade only
	// the 200 oldest rings. The view's edge isn't an end: only the Rings
	// limit and the canvas are, so the rings on screen keep their strength.
	fs::path	file = fs::path(WHORLD_TESTDATA_DIR) / "patches" / "glassFlower.whp";
	if (!fs::exists(file)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	auto	eng = MakeEngine(1512, 800);
	eng->SetRingFadeTrace(true);
	Patch	p;
	CHECK(p.Read(file.string()));
	p.SetMasterProp(Patch::MASTER_Rings, 1000);
	p.SetMasterProp(Patch::MASTER_CanvasScale, 300);
	p.SetMasterProp(Patch::MASTER_Fade, 200);
	eng->OnSetPatch(p);
	RecordingRenderer	r;
	for (int f = 0; f < 20000; f++) {	// till rings are far off screen
		r.Reset();
		eng->Draw(r);
	}
	std::map<const void*, float>	fade;
	for (const auto& t : eng->GetRingFadeTrace())
		fade[t.pRing] = t.fFade;
	int	nRings = static_cast<int>(eng->GetRings().size()), iAge = 0, nFaded = 0, nAll = 0;
	for (const auto& ring : eng->GetRings()) {	// newest first
		nAll += fade[&ring] < 1;
		if (iAge < nRings - 201)
			nFaded += fade[&ring] < 1;
		iAge++;
	}
	std::printf("  %d rings, %d faded; among all but the oldest 201: %d\n", nRings, nAll, nFaded);
	CHECK(nRings > 300);	// far past the view's edge
	CHECK(nAll <= 201);
	CHECK_EQ(nFaded, 0);
}

TEST(RingFadeOneLooksLikeFadeOff) {
	// The user's report (2026-11-23): glassFlower at Canvas 1000, Fade 0 to
	// 1: many rings disappeared. Fade 1 shows the rings Fade 0 does, but for
	// the oldest fading out instead of blinking out. Rings shown (alpha
	// above 0), averaged over 10 s, before and after.
	fs::path	file = fs::path(WHORLD_TESTDATA_DIR) / "patches" / "glassFlower.whp";
	if (!fs::exists(file)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	auto	eng = MakeEngine(1512, 800);
	eng->SetRingFadeTrace(true);
	Patch	p;
	CHECK(p.Read(file.string()));
	p.SetMasterProp(Patch::MASTER_CanvasScale, 10);
	eng->OnSetPatch(p);
	RecordingRenderer	r;
	auto	Run = [&](int nFrames, int& nMostPart) {
		double	fShown = 0;
		for (int f = 0; f < nFrames; f++) {
			r.Reset();
			eng->Draw(r);
			int	nPart = 0;
			for (const auto& t : eng->GetRingFadeTrace()) {
				fShown += t.fFade > 0;
				nPart += t.fFade > 0 && t.fFade < 1;
			}
			nMostPart = std::max(nMostPart, nPart);
		}
		return fShown / nFrames;
	};
	int		nPart0 = 0, nPart1 = 0;
	Run(6000, nPart0);	// till the canvas removes rings
	double	fOff = Run(600, nPart0);
	eng->OnSetMasterProp(Patch::MASTER_Fade, 1);
	double	fOne = Run(600, nPart1);
	std::printf("  rings shown: Fade 0 %.1f, Fade 1 %.1f; part faded at once at Fade 1: %d\n", fOff, fOne, nPart1);
	CHECK(fOff > 60);
	CHECK(fOne > fOff - 1.5);	// the oldest, fading out
	CHECK(nPart1 <= 2);
}

TEST(RingFadeMovesSmoothlyWithFade) {
	// The user's report (2026-11-23): while the Fade slider moved, every
	// ring came back to full strength, and faded again when it stopped.
	// Fade swept 10 to 30 and back, a step every other frame: each ring,
	// followed from frame to frame, changes only a little.
	fs::path	file = fs::path(WHORLD_TESTDATA_DIR) / "patches" / "glassFlower.whp";
	if (!fs::exists(file)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	auto	eng = MakeEngine(1512, 800);
	eng->SetRingFadeTrace(true);
	Patch	p;
	CHECK(p.Read(file.string()));
	p.SetMasterProp(Patch::MASTER_CanvasScale, 10);
	p.SetMasterProp(Patch::MASTER_Fade, 10);
	eng->OnSetPatch(p);
	RecordingRenderer	r;
	for (int f = 0; f < 6000; f++) {	// till the canvas removes rings
		r.Reset();
		eng->Draw(r);
	}
	std::map<const void*, std::pair<float, double>>	prev;
	float	fWorst = 0;
	int		nFadedMid = 0;
	for (int f = 0; f < 160; f++) {
		int	nFade = f < 80 ? 10 + f / 4 : 30 - (f - 80) / 4;
		eng->OnSetMasterProp(Patch::MASTER_Fade, nFade);
		r.Reset();
		eng->Draw(r);
		std::map<const void*, std::pair<float, double>>	cur;
		int	nFaded = 0;
		for (const auto& t : eng->GetRingFadeTrace()) {
			cur[t.pRing] = {t.fFade, t.pRing->fRadius};
			nFaded += t.fFade < 1;
			auto	it = prev.find(t.pRing);
			if (it != prev.end() && std::fabs(t.pRing->fRadius - it->second.second) < 50)	// the same ring
				fWorst = std::max(fWorst, std::fabs(t.fFade - it->second.first));
		}
		if (f == 79)
			nFadedMid = nFaded;
		prev.swap(cur);
	}
	std::printf("  largest change in a ring's alpha a frame: %.3f; rings faded at Fade 29: %d\n", fWorst, nFadedMid);
	CHECK(fWorst < 0.1f);
	CHECK(nFadedMid >= 20);	// still faded while it moves
}

TEST(RingFadeBeforeTheCanvasRemovesThem) {
	// A ring with no vertex left on the canvas is deleted, which with a
	// small canvas and the origin off center happens while it's still on
	// screen (a user's report: bullseye at Canvas 140, Rings 1000). With
	// Fade on, a ring must be faded out by then, not blink out.
	for (int nFade : {0, 6}) {
		auto	eng = MakeEngine(400, 300);
		eng->OnSetMasterProp(Patch::MASTER_CanvasScale, 1.4);
		eng->OnSetOrigin(DPoint(0.8, 0.2), false);
		eng->OnSetMasterProp(Patch::MASTER_Fade, nFade);
		RunFrames(*eng, 300);
		std::vector<float>	prev;
		size_t	nPrevRings = 0;
		double	fPrevFront = 0;
		float	fWorst = 0;	// the brightest a removed ring was in its last frame
		float	fJump = 0;	// the largest drop in a ring's alpha from one frame to the next
		int		nRemoved = 0;
		for (int f = 0; f < 200; f++) {
			auto	a = RingAlphas(*eng);	// newest first, one stroke per ring
			size_t	nRings = eng->GetRings().size();
			size_t	nAdded = eng->GetRings().front().fRadius < fPrevFront ? 1 : 0;
			if (!prev.empty() && nRings < nPrevRings + nAdded) {	// the oldest went
				size_t	nGone = nPrevRings + nAdded - nRings;
				for (size_t i = 0; i < nGone && i < prev.size(); i++) {
					fWorst = std::max(fWorst, prev[prev.size() - 1 - i]);
					nRemoved++;
				}
			}
			if (nFade && !prev.empty()) {	// each ring, followed: only fainter, in small steps
				for (size_t i = 0; i < prev.size() && i + nAdded < a.size(); i++) {
					CHECK(a[i + nAdded] <= prev[i] + 1e-6f);
					CHECK(prev[i] - a[i + nAdded] < 0.15f);
					fJump = std::max(fJump, prev[i] - a[i + nAdded]);
				}
			}
			prev = a;
			nPrevRings = nRings;
			fPrevFront = eng->GetRings().front().fRadius;
		}
		CHECK(nRemoved > 0);
		if (nFade) {
			CHECK(fWorst < 0.05f);	// faded out first
			std::printf("  Fade %d: %d rings removed, brightest at removal %.3f, largest step %.3f\n",
				nFade, nRemoved, fWorst, fJump);
		}
		else
			CHECK_EQ(fWorst, 1.0f);	// Fade off: rings vanish at full strength, as on Windows
	}
}

TEST(RingFadeNeverFlickers) {
	// A user's report (2026-11-20): with Fade on, the outer rings of many
	// patches fluttered, and more so while a new patch's rings joined the
	// last one's. The view's edge was one place for all the rings, at the
	// first ring past it, which jumped back and forth where rings of
	// different shapes poke out in no order; now each ring fades by its own
	// distance, and comes back only slowly. Each ring, followed from frame
	// to frame (std::list: its address stays; its radius, to tell a new
	// ring at a freed address): never brighter by more than the slow
	// return, and never a sudden drop.
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	if (!fs::exists(dir)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	struct Run { const char* a; const char* b; };	// b: switched to halfway
	for (Run run : {Run{"horn worm_cvx.whp", nullptr}, Run{"louvers_cvx.whp", nullptr},
		Run{"backspin coarse_cvx.whp", nullptr}, Run{"louvers_cvx.whp", "cross_cvx.whp"}}) {
		auto	eng = MakeEngine(1280, 800);
		eng->SetRingFadeTrace(true);
		auto	Load = [&](const char* name) {
			Patch	p;
			CHECK(p.Read((dir / name).string()));
			p.SetMasterProp(Patch::MASTER_Fade, 20);
			eng->OnSetPatch(p);
		};
		Load(run.a);
		RecordingRenderer	r;
		std::map<const void*, std::pair<float, double>>	prev, cur;
		float	fRise = 0, fDrop = 0;
		const int	nFrames = 900;
		for (int f = 0; f < nFrames; f++) {
			if (run.b && f == nFrames / 2)
				Load(run.b);
			r.Reset();
			eng->Draw(r);
			cur.clear();
			for (const auto& t : eng->GetRingFadeTrace()) {
				double	fRad = t.pRing->fRadius;
				cur[t.pRing] = {t.fFade, fRad};
				auto	it = prev.find(t.pRing);
				if (f < 300 || it == prev.end()
				|| std::fabs(fRad - it->second.second) > 0.25 * std::fabs(it->second.second) + 5)
					continue;
				fRise = std::max(fRise, t.fFade - it->second.first);
				fDrop = std::max(fDrop, it->second.first - t.fFade);
			}
			prev.swap(cur);
		}
		std::printf("  %s%s%s: largest rise %.4f, largest drop %.3f per frame\n",
			run.a, run.b ? " -> " : "", run.b ? run.b : "", fRise, fDrop);
		CHECK(fRise <= 0.25f / 60 + 1e-4f);	// the slow return, at 60 Hz
		CHECK(fDrop < 0.2f);	// before: up to 1, a ring snapping out
	}
}

TEST(DrawAtSizeDoesNotAdvance) {
	// Syphon's fixed size (Mac port): the same frame at another size, no tick
	auto	eng = MakeEngine(800, 600);
	RunFrames(*eng, 100);
	size_t	nRings = eng->GetRings().size();
	double	fRadius = eng->GetRings().front().fRadius;
	RecordingRenderer	a, b;
	CHECK(eng->DrawAtSize(a, SizeF{1066.67f, 600}));
	CHECK(eng->DrawAtSize(b, SizeF{1066.67f, 600}));
	CHECK_EQ(eng->GetRings().size(), nRings);
	CHECK_EQ(eng->GetRings().front().fRadius, fRadius);	// not advanced
	CHECK_EQ(a.calls.size(), b.calls.size());	// the same picture twice
	const RC*	aa = a.First(RC::ANTIALIAS);
	CHECK(aa != nullptr && aa->bFlag == eng->GetPatch().m_main.bAntialiasing);	// live setting, not forced
	RecordingRenderer	c;
	RunFrames(*eng, 1, &c);	// and the live frame after it is the next one, at the live size
	CHECK(eng->GetRings().front().fRadius != fRadius || eng->GetRings().size() != nRings);
}

TEST(RandomOriginUsesMsvcSequence) {
	auto	eng = MakeEngine(800, 600);
	Patch::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.intVal = Patch::OM_RANDOM;
	eng->OnSetMainProp(Patch::MAIN_OrgMotion, prop);
	whorld::srand(1);
	RunFrames(*eng, 1);	// trigger fires on the first tick
	// y is drawn first (MSVC argument order): rand() 41 -> y, 18467 -> x
	double	fX = 18467.0 / kRandMax, fY = 41.0 / kRandMax;
	double	fDamp = Patch::m_masterDefault.fDamping;
	DPoint	org = eng->GetOrigin();
	CHECK_NEAR(org.x, 0.5 + (fX - 0.5) * fDamp, 1e-12);
	CHECK_NEAR(org.y, 0.5 + (fY - 0.5) * fDamp, 1e-12);
}

// Mac (2026-12-18): on the app's beat, Origin Random jumps only as the beat
// moves on into a new span; a small step back is ignored (no second jump at
// the span's start), a large one (a new count) jumps on the next span, not at once
TEST(RandomOriginOnTheBeatJumpsOnlyForward) {
	auto	eng = MakeEngine(800, 600);
	Patch	p = DefaultPatch();
	p.m_master.fDamping = 1;	// the origin at its target at once
	p.m_fOriginBeats = 4;	// a bar
	eng->OnSetPatch(p);
	Patch::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.intVal = Patch::OM_RANDOM;
	eng->OnSetMainProp(Patch::MAIN_OrgMotion, prop);
	int	nJumps = 0;
	DPoint	last = eng->GetOrigin();
	auto	at = [&](double fPos) {
		ModOutput	mod;
		mod.bBeat = true;
		mod.fBeatPos = fPos;
		mod.fTempo = 120;
		eng->SetModulation(mod);
		RunFrames(*eng, 1);
		DPoint	o = eng->GetOrigin();
		if (o.x != last.x || o.y != last.y)
			nJumps++;
		last = o;
	};
	at(2.5);	// the first frame: the span taken up, no jump
	CHECK_EQ(nJumps, 0);
	at(3.9);
	CHECK_EQ(nJumps, 0);
	at(4.01);	// bar 2
	CHECK_EQ(nJumps, 1);
	at(3.995);	// a tracker's small correction, back over the bar line
	at(4.02);
	CHECK_EQ(nJumps, 1);	// not twice
	at(9);	// on past bar 3 (a nudge): a jump
	CHECK_EQ(nJumps, 2);
	at(-0.8);	// a new count: no jump now
	CHECK_EQ(nJumps, 2);
	at(0.01);	// its 1.1: a jump on the beat
	CHECK_EQ(nJumps, 3);
}

TEST(OriginAndZoomCommands) {
	auto	eng = MakeEngine(800, 600);
	eng->OnSetOrigin(DPoint(0.75, 0.25), false);
	CHECK_NEAR(eng->GetOrigin().x, 0.75, 1e-12);
	CHECK_NEAR(eng->GetOrigin().y, 0.25, 1e-12);
	eng->OnSetOriginX(0.5, true);	// damped: target moves, origin follows
	RunFrames(*eng, 1);
	double	fDamp = Patch::m_masterDefault.fDamping;
	CHECK_NEAR(eng->GetOrigin().x, 0.75 - 0.25 * fDamp, 1e-12);
	eng->OnSetZoom(2, false);
	CHECK_EQ(eng->GetZoom(), 2.0);
	eng->OnSetMasterProp(Patch::MASTER_Zoom, 0.5);	// master zoom sets zoom undamped
	CHECK_EQ(eng->GetZoom(), 0.5);
}

// Mac change: a resize keeps the origin's share of the picture, and moves
// the rings' centers with it
TEST(ResizeKeepsOriginShare) {
	auto	eng = MakeEngine(800, 600);
	eng->OnSetPatch(DefaultPatch());
	eng->OnSetOrigin(DPoint(0.2, 0.3), false);
	RunFrames(*eng, 20);	// some rings, born at the origin
	CHECK(eng->GetRingCount() > 0);
	DPoint	ringOrg(eng->GetRings().back().ptOrigin);
	eng->OnResize(SizeF{1600, 900});	// wider and taller, a different shape
	CHECK_NEAR(eng->GetOrigin().x, 0.2, 1e-9);
	CHECK_NEAR(eng->GetOrigin().y, 0.3, 1e-9);
	DPoint	ringOrg2(eng->GetRings().back().ptOrigin);
	CHECK_NEAR(ringOrg2.x, ringOrg.x * 2, 1e-3);
	CHECK_NEAR(ringOrg2.y, ringOrg.y * 1.5, 1e-3);
	RunFrames(*eng, 5);	// the target was scaled too: damping doesn't drift it
	CHECK_NEAR(eng->GetOrigin().x, 0.2, 1e-9);
	CHECK_NEAR(eng->GetOrigin().y, 0.3, 1e-9);
	eng->OnResize(SizeF{0, 0});	// a zero size (minimized) changes nothing...
	eng->OnResize(SizeF{1600, 900});
	CHECK_NEAR(eng->GetOrigin().x, 0.2, 1e-9);
}

namespace {
std::unique_ptr<Snapshot> MakeSquareSnapshot()
{
	auto	s = Snapshot::Alloc(1);
	s->m_drawState.szTarget = SizeF{200, 100};
	s->m_drawState.fZoom = 1;
	s->m_drawState.nRings = 1;
	s->m_drawState.clrBkgnd = ColorF{0.1f, 0.2f, 0.3f, 1};
	s->m_globRing.fStarRatio = 1;
	s->m_globRing.ptScale = DPOINT{1, 1};
	s->m_globRing.fEvenShear = 1;
	s->m_globRing.fOddShear = 1;
	auto&	r = s->m_aRing[0];
	r.nSides = 4;
	r.fRadius = 10;
	r.fStarRatio = 1;
	r.ptScale = DPOINT{1, 1};
	r.fLineWidth = 2;
	r.clrCur = ColorF{1, 0, 0, 1};
	return s;
}
} // namespace

TEST(DisplaySnapshotScalesToView) {
	auto	eng = MakeEngine(500, 200);	// wider than the 2:1 snapshot
	RunFrames(*eng, 30);
	size_t	nLiveRings = eng->GetRingCount();
	auto	snap = MakeSquareSnapshot();
	eng->OnDisplaySnapshot(*snap);
	CHECK(eng->IsPaused());
	CHECK(eng->IsSnapshotMode());
	RecordingRenderer	rec;
	eng->Draw(rec);
	CHECK_EQ(eng->GetRingCount(), size_t(1));
	CHECK_EQ(rec.First(RC::CLEAR)->clr.b, 0.3f);
	// scale = min(500 / 200, 200 / 100) = 2; radius 20 around (250, 100)
	const RC*	fig = rec.First(RC::ADD_FIGURE);
	CHECK(fig != nullptr);
	if (!fig)
		return;
	CHECK_EQ(fig->fig.nSegments, 8);
	for (int k = 0; k < 8; k++) {
		double	theta = k * kPi / 4;
		CHECK_NEAR(fig->fig.pts[k].x, 250 + std::sin(theta) * 20, 1e-4);
		CHECK_NEAR(fig->fig.pts[k].y, 100 + std::cos(theta) * 20, 1e-4);
	}
	CHECK_EQ(rec.First(RC::STROKE_PATH)->fWidth, 4.0f);	// line width scaled too
	// letterbox: black bars (500 - 400) / 2 = 50 wide, left and right
	CHECK_EQ(rec.Count(RC::FILL_RECT), 2);
	const RC*	bar = rec.First(RC::FILL_RECT);
	CHECK_EQ(bar->rect.right, 50.0f);
	CHECK_EQ(bar->clr.r, 0.0f);
	CHECK_EQ(bar->clr.a, 1.0f);
	eng->SetSnapshotLetterbox(false);
	rec.Reset();
	eng->Draw(rec);
	CHECK_EQ(rec.Count(RC::FILL_RECT), 0);
	// unpausing restores the live state from before the snapshot
	eng->OnSetPause(false);
	CHECK(!eng->IsSnapshotMode());
	CHECK_EQ(eng->GetRingCount(), nLiveRings);
}

TEST(CaptureSnapshotRoundTrip) {
	auto	eng = MakeEngine();
	RunFrames(*eng, 60);
	auto	snap = eng->OnCaptureSnapshot();
	CHECK_EQ(snap->m_drawState.nRings, int(eng->GetRingCount()));
	CHECK_EQ(snap->m_drawState.szTarget.width, 800.0f);
	CHECK_EQ(snap->m_aRing.front().fRadius, eng->GetRings().front().fRadius);
	std::vector<uint8_t>	data = Snapshot::Encode(*snap);
	auto	back = Snapshot::Read(data);
	CHECK(back != nullptr && Snapshot::Encode(*back) == data);
}

TEST(DrawCaptureRestoresState) {
	auto	eng = MakeEngine(640, 480);
	Patch::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.boolVal = false;
	eng->OnSetMainProp(Patch::MAIN_Antialiasing, prop);
	RunFrames(*eng, 40);
	size_t	nRings = eng->GetRingCount();
	double	fRadius = eng->GetRings().front().fRadius;
	IntSize	sz = eng->GetCaptureSize(Patch::EF_USE_VIEW_SIZE, IntSize{10, 10});
	CHECK_EQ(sz.cx, 640);
	CHECK_EQ(sz.cy, 480);
	RecordingRenderer	rec;
	CHECK(eng->DrawCapture(rec, Patch::EF_SCALE_FIT_BOTH, IntSize{1280, 960}));
	CHECK(rec.calls.front().bFlag);	// antialiasing forced on for capture
	// frozen geometry, scaled by 2 around the new center
	const RC*	fig = rec.First(RC::ADD_FIGURE);
	CHECK(fig != nullptr && std::fabs(fig->fig.pts[0].y - (480 + fRadius * 2)) < 1e-3);
	CHECK_EQ(eng->GetRingCount(), nRings);
	CHECK_EQ(eng->GetRings().front().fRadius, fRadius);
	CHECK_EQ(eng->GetZoom(), 1.0);
	CHECK(!eng->IsPaused());
	rec.Reset();
	eng->Draw(rec);
	CHECK(!rec.calls.front().bFlag);	// back to the patch setting
}

TEST(RenderCommandDispatch) {
	auto	eng = MakeEngine();
	double	fVal = 7;
	eng->OnRenderCommand(WhorldEngine::RenderCmd(Patch::RC_SET_PARAM_Val, Patch::PARAM_RingSpacing, fVal));
	CHECK_EQ(eng->GetPatch().GetParamRow(Patch::PARAM_RingSpacing).fVal, 7.0);
	Patch*	pPatch = new Patch(DefaultPatch());
	pPatch->SetMasterProp(Patch::MASTER_Rings, 12);
	WhorldEngine::RenderCmd	cmd(Patch::RC_SET_PATCH);
	cmd.m_prop.byref = pPatch;	// engine takes ownership
	eng->OnRenderCommand(cmd);
	CHECK_EQ(eng->GetPatch().GetMasterProp(Patch::MASTER_Rings), 12.0);
	// replies go through the callback
	int	nReplies = 0;
	DPoint	ptReply(-1, -1);
	eng->SetReplyCallback([&](const WhorldEngine::Reply& r) {
		nReplies++;
		if (r.nCmd == Patch::RC_GET_ORIGIN)
			ptReply = r.ptOrigin;
		if (r.nCmd == Patch::RC_CAPTURE_SNAPSHOT)
			delete static_cast<Snapshot*>(r.pData);
	});
	eng->OnRenderCommand(WhorldEngine::RenderCmd(Patch::RC_GET_ORIGIN));
	CHECK_NEAR(ptReply.x, 0.5, 1e-12);
	eng->OnRenderCommand(WhorldEngine::RenderCmd(Patch::RC_CAPTURE_SNAPSHOT));
	Patch	out;
	WhorldEngine::RenderCmd	get(Patch::RC_GET_PATCH);
	get.m_prop.byref = &out;
	eng->OnRenderCommand(get);
	CHECK_EQ(out.GetMasterProp(Patch::MASTER_Rings), 12.0);
	CHECK_EQ(nReplies, 3);
}

TEST(SamplePatchesRunCleanly) {
	// every sample patch runs 300 frames with finite geometry
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	if (!fs::exists(dir)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	int	nFiles = 0;
	size_t	nMaxRings = 0;
	for (const auto& entry : fs::directory_iterator(dir)) {
		if (entry.path().extension() != ".whp")
			continue;
		Patch	p;
		if (!p.Read(entry.path().string()))
			continue;
		nFiles++;
		auto	eng = MakeEngine(1024, 768);
		eng->OnSetPatch(p);
		RecordingRenderer	rec;
		bool	bFinite = true;
		for (int i = 0; i < 300; i++) {
			rec.Reset();
			eng->Draw(rec);
			bFinite = bFinite && AllFinite(rec);
		}
		if (!bFinite)
			std::fprintf(stderr, "  non-finite geometry: %s\n", entry.path().filename().string().c_str());
		CHECK(bFinite);
		int	nLimit = int(std::lround(p.GetMasterProp(Patch::MASTER_Rings)));
		if (nLimit < Patch::MAX_RINGS)
			CHECK(eng->GetRingCount() <= size_t(nLimit));
		nMaxRings = std::max(nMaxRings, eng->GetRingCount());
	}
	std::printf("  %d sample patches ran 300 frames; largest ring count %zu\n", nFiles, nMaxRings);
}

int main() { return RunAllTests(); }

// V1's hue controls (Mac additions)

namespace {

// a patch whose running hue stays put (Color Speed 0), with the given Hue
Patch StillHuePatch(double fHue = 0, double fAlpha = 1)
{
	Patch	p = DefaultPatch();
	p.GetParamRow(Patch::PARAM_ColorSpeed).fVal = 0;
	p.GetParamRow(Patch::PARAM_ColorSpeed).fAmp = 0;
	p.GetParamRow(Patch::PARAM_Alpha).fVal = fAlpha;
	p.m_main.fHue = fHue;
	return p;
}

WhorldBase::VARIANT_PROP DoubleProp(double f)
{
	WhorldBase::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.dblVal = f;
	return prop;
}

WhorldBase::VARIANT_PROP BoolProp(bool b)
{
	WhorldBase::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.boolVal = b;
	return prop;
}

ColorF HueColor(double fHue, double fLightness, double fSaturation, float fAlpha)
{
	double	r, g, b;
	HLS::hls2rgb(fHue, fLightness, fSaturation, r, g, b);
	return ColorF{float(r), float(g), float(b), fAlpha};
}

} // namespace

TEST(HueOffsetsNewRingsOnly) {
	auto	eng = MakeEngine();
	eng->OnSetPatch(StillHuePatch());
	RunFrames(*eng, 50);
	CHECK(eng->GetRingCount() > 0);
	for (const auto& ring : eng->GetRings())
		CHECK_EQ(ring.fHue, 0.0);
	eng->OnSetMainProp(Patch::MAIN_Hue, DoubleProp(90));	// rings made from now on
	RunFrames(*eng, 50);
	int	nNew = 0, nOld = 0;
	for (const auto& ring : eng->GetRings()) {
		if (ring.fHue == 90) {
			nNew++;
			ColorF	c = HueColor(90, ring.fLightness, ring.fSaturation, 1);
			CHECK_NEAR(ring.clrCur.r, c.r, 1e-6);
			CHECK_NEAR(ring.clrCur.g, c.g, 1e-6);
			CHECK_NEAR(ring.clrCur.b, c.b, 1e-6);
		} else {
			CHECK_EQ(ring.fHue, 0.0);	// existing rings keep theirs
			nOld++;
		}
	}
	CHECK(nNew > 0);
	CHECK(nOld > 0);
}

TEST(RotateHueRotatesExistingRings) {
	auto	eng = MakeEngine();
	eng->OnSetPatch(StillHuePatch(0, 0.5));
	RunFrames(*eng, 50);
	WhorldBase::RenderCmd	cmd(WhorldBase::RC_ROTATE_HUE);
	cmd.m_prop.dblVal = 90;
	eng->OnRenderCommand(cmd);
	for (const auto& ring : eng->GetRings()) {
		CHECK_EQ(ring.fHue, 90.0);
		ColorF	c = HueColor(90, ring.fLightness, ring.fSaturation, 0.5f);
		CHECK_NEAR(ring.clrCur.r, c.r, 1e-6);
		CHECK_NEAR(ring.clrCur.g, c.g, 1e-6);
		CHECK_NEAR(ring.clrCur.b, c.b, 1e-6);
		CHECK_EQ(ring.clrCur.a, 0.5f);	// alpha kept
	}
	for (int i = 0; i < 3; i++)	// cumulative: four rotations are a full turn
		eng->OnRenderCommand(cmd);
	for (const auto& ring : eng->GetRings())
		CHECK_NEAR(ring.fHue, 0.0, 1e-9);
}

TEST(InvertColorInvertsRingsNotBackground) {
	auto	eng = MakeEngine();
	eng->OnSetPatch(StillHuePatch(0, 0.5));
	RunFrames(*eng, 50);
	SizeF	sz{800, 600};
	RecordingRenderer	plain, inverted, again;
	eng->DrawAtSize(plain, sz);	// the same frame each time
	eng->OnSetMainProp(Patch::MAIN_InvertColor, BoolProp(true));
	eng->DrawAtSize(inverted, sz);
	CHECK_EQ(plain.calls.size(), inverted.calls.size());
	int	nStrokes = 0;
	for (size_t i = 0; i < plain.calls.size() && i < inverted.calls.size(); i++) {
		const auto&	a = plain.calls[i];
		const auto&	b = inverted.calls[i];
		if (a.type == RC::CLEAR) {
			CHECK_EQ(b.clr.r, a.clr.r);	// background unchanged
			CHECK_EQ(b.clr.g, a.clr.g);
			CHECK_EQ(b.clr.b, a.clr.b);
		} else if (a.type == RC::STROKE_PATH || a.type == RC::FILL_PATH) {
			nStrokes++;
			CHECK_NEAR(b.clr.r, 1 - a.clr.r, 1e-6);	// RGB inversion, as V1
			CHECK_NEAR(b.clr.g, 1 - a.clr.g, 1e-6);
			CHECK_NEAR(b.clr.b, 1 - a.clr.b, 1e-6);
			CHECK_EQ(b.clr.a, a.clr.a);	// alpha kept
		}
	}
	CHECK(nStrokes > 0);
	for (const auto& ring : eng->GetRings())	// stored colors untouched: inverted as drawn
		CHECK_EQ(ring.clrCur.a, 0.5f);
	eng->OnSetMainProp(Patch::MAIN_InvertColor, BoolProp(false));
	eng->DrawAtSize(again, sz);
	CHECK_EQ(again.calls.size(), plain.calls.size());
	for (size_t i = 0; i < plain.calls.size() && i < again.calls.size(); i++)
		CHECK_EQ(again.calls[i].clr.r, plain.calls[i].clr.r);
}

TEST(HueFromPatchSettingResetsRunningHue) {
	for (bool bFromPatch : {false, true}) {
		auto	eng = MakeEngine();
		eng->OnSetPatch(DefaultPatch());	// Color Speed 0.5: the running hue moves
		RunFrames(*eng, 101);
		eng->SetHueFromPatch(bFromPatch);
		eng->OnSetPatch(StillHuePatch(30));
		size_t	nBefore = eng->GetRingCount();
		RunFrames(*eng, 50);
		CHECK(eng->GetRingCount() > nBefore);
		int	nAt30 = 0;
		for (const auto& ring : eng->GetRings())
			nAt30 += ring.fHue == 30;
		if (bFromPatch)
			CHECK(nAt30 > 0);	// new rings start at the patch's Hue
		else
			CHECK_EQ(nAt30, 0);	// carried on: the old running hue plus 30
	}
}

TEST(XRayRingsDrawInXorMode) {
	// The draw mode's X-Ray bit (V1's XOR pen; V2 keeps it but ignores it):
	// its rings draw in XOR mode, the rest normally (the user's request,
	// 2026-11-23). lw pinwheel fab color has it; the default patch doesn't.
	fs::path	file = fs::path(WHORLD_TESTDATA_DIR) / "patches" / "lw pinwheel fab color_cvx.whp";
	if (!fs::exists(file)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	for (bool bXRay : {true, false}) {
		auto	eng = MakeEngine();
		if (bXRay) {
			Patch	p;
			CHECK(p.Read(file.string()));
			CHECK((p.m_main.nDrawMode & WhorldBase::DM_XRAY) != 0);
			eng->OnSetPatch(p);
		}
		RunFrames(*eng, 100);
		RecordingRenderer	r;
		eng->Draw(r);
		int	nOn = 0, nOff = 0;
		bool	bOn = false, bDrewInXor = false;
		for (const auto& c : r.calls) {
			if (c.type == RecordedCall::XOR) {
				(c.bFlag ? nOn : nOff)++;
				bOn = c.bFlag;
			}
			if (bOn && (c.type == RecordedCall::FILL_PATH || c.type == RecordedCall::STROKE_PATH))
				bDrewInXor = true;
		}
		if (bXRay) {
			CHECK(nOn == 1 && nOff == 1);	// on for its rings, off after them
			CHECK(bDrewInXor);
			CHECK(!bOn);
		} else {
			CHECK_EQ(nOn + nOff, 0);
		}
	}
}

TEST(RingFadeIsByAge) {
	// A user's report (2026-11-23): in glassFlower and others, Fade seemed
	// to fade more rings than it said. Fade fades the oldest Fade rings
	// shown, from full to nothing, and no younger ring. Spiky rings meet the
	// view's edge and leave the canvas at scattered ages, so fading each by
	// its own distance spread the fade over many younger rings. Each patch
	// run long enough for its rings to reach their end.
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	if (!fs::exists(dir)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	for (const char* name : {"glassFlower.whp", "louvers_cvx.whp", "horn worm_cvx.whp"}) {
		for (int nFade : {5, 20}) {
			auto	eng = MakeEngine(1512, 800);
			eng->SetRingFadeTrace(true);
			Patch	p;
			CHECK(p.Read((dir / name).string()));
			p.SetMasterProp(Patch::MASTER_Fade, nFade);
			eng->OnSetPatch(p);
			RecordingRenderer	r;
			int		nMostFaded = 0;
			bool	bInOrder = true;
			for (int f = 0; f < 6000; f++) {
				r.Reset();
				eng->Draw(r);
				if (f < 1000 || f % 50)
					continue;
				std::map<const void*, float>	fade;
				for (const auto& t : eng->GetRingFadeTrace())
					fade[t.pRing] = t.fFade;
				int		nFaded = 0;
				float	fPrev = 1;
				for (const auto& ring : eng->GetRings()) {	// newest first
					float	x = fade[&ring];
					nFaded += x > 0 && x < 0.999f;	// part faded (older ones, out, wait for the canvas)
					bInOrder = bInOrder && x <= fPrev + 1e-5f;	// never brighter than a younger ring
					fPrev = x;
				}
				nMostFaded = std::max(nMostFaded, nFaded);
			}
			std::printf("  %s, Fade %d: at most %d rings faded\n", name, nFade, nMostFaded);
			CHECK(bInOrder);
			CHECK(nMostFaded > 0);
			CHECK(nMostFaded <= nFade + 1);	// a ring part of the way to the next
		}
	}
}

namespace {
// Runs a sample patch, following each ring by its color and birth: how many
// went while an older one stayed, and the most there were
struct RingRun {
	int		nRemoved = 0, nOutOfOrder = 0;
	size_t	nMost = 0, nLast = 0;
};

RingRun RunRings(const std::string& sPath, bool bOldestFirst, double fFade, int nFrames)
{
	auto	eng = MakeEngine(1512, 982);
	eng->SetFrameRate(60);
	eng->SetOldestFirst(bOldestFirst);
	Patch	p;
	CHECK(p.Read(sPath));
	p.SetMasterProp(Patch::MASTER_Fade, fFade);
	eng->OnSetPatch(p);
	RecordingRenderer	r;
	RingRun	run;
	// a ring's list node keeps its address while it lives; the hue tells it
	// from a new ring in the same place
	std::vector<std::pair<const void*, double>>	prev;
	for (int f = 0; f < nFrames; f++) {
		r.Reset();
		eng->Draw(r);
		std::set<std::pair<const void*, double>>	now;
		std::vector<std::pair<const void*, double>>	order;
		for (const auto& ring : eng->GetRings()) {	// newest first
			order.push_back({&ring, ring.fHue});
			now.insert(order.back());
		}
		bool	bOlderStays = false;
		for (auto it = prev.rbegin(); it != prev.rend(); ++it) {	// oldest first
			if (now.count(*it)) {
				bOlderStays = true;
			} else {
				run.nRemoved++;
				run.nOutOfOrder += bOlderStays;
			}
		}
		prev.swap(order);
		run.nMost = std::max(run.nMost, prev.size());
	}
	run.nLast = prev.size();
	return run;
}
}

// Oldest first (Mac addition, 2026-12-22; a user's report): horn smoke's
// rings drift every way, and leave the canvas out of order
TEST(OldestFirstRemovesRingsInOrder) {
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	if (!fs::exists(dir)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	std::string	sPath = (dir / "horn smoke_cvx.whp").string();
	RingRun	win = RunRings(sPath, false, 0, 3000);
	std::printf("  off: %d of %d out of order, at most %zu rings\n", win.nOutOfOrder, win.nRemoved, win.nMost);
	CHECK(win.nOutOfOrder > win.nRemoved / 2);	// as on Windows
	for (double fFade : {0.0, 1.0, 20.0}) {
		RingRun	run = RunRings(sPath, true, fFade, 3000);
		std::printf("  on, Fade %g: %d of %d out of order, at most %zu rings\n", fFade, run.nOutOfOrder, run.nRemoved, run.nMost);
		CHECK_EQ(run.nOutOfOrder, 0);
		CHECK(run.nRemoved > 400);
		CHECK(run.nMost <= 100);	// its Rings limit
	}
}

// and those an old ring held up go gradually once it has left, each fading
// out (the user's report, 2026-12-22: they all went at once)
TEST(OldestFirstRemovesRingsGradually) {
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	if (!fs::exists(dir)) {
		std::printf("  (no sample patches; skipped)\n");
		return;
	}
	auto	eng = MakeEngine(1512, 982);
	eng->SetFrameRate(60);
	eng->SetOldestFirst(true);
	eng->SetRingFadeTrace(true);
	Patch	p;
	CHECK(p.Read((dir / "horn smoke_cvx.whp").string()));
	p.SetMasterProp(Patch::MASTER_Fade, 0);
	p.SetMasterProp(Patch::MASTER_Rings, 1000);	// only the canvas removes rings
	eng->OnSetPatch(p);
	RecordingRenderer	r;
	std::map<const void*, float>	prev;
	int		nGone = 0, nMost = 0;
	float	fLost = 0;	// the most of one ring's fade lost in a frame
	for (int f = 0; f < 3000; f++) {
		r.Reset();
		eng->Draw(r);
		std::map<const void*, float>	now;
		for (const auto& t : eng->GetRingFadeTrace())
			now[t.pRing] = t.fFade;
		int		nNow = 0;
		for (const auto& [pRing, fFade] : prev) {
			auto	it = now.find(pRing);
			bool	bGone = it == now.end() || it->second > fFade;	// or a new ring in its place
			nNow += bGone;
			fLost = std::max(fLost, bGone ? fFade : fFade - it->second);
		}
		nGone += nNow;
		nMost = std::max(nMost, nNow);
		prev.swap(now);
	}
	std::printf("  %d went, at most %d in a frame, fading by at most %.3f a frame\n", nGone, nMost, fLost);
	CHECK(nGone > 200);
	CHECK(nMost <= 3);
	CHECK(fLost < 0.05f);
}

// and a ring that never leaves the canvas doesn't hold up the rest forever
TEST(OldestFirstDoesntPileUp) {
	auto	eng = MakeEngine(400, 400);
	eng->SetOldestFirst(true);
	Patch	p = DefaultPatch();
	eng->OnSetPatch(p);
	RunFrames(*eng, 200);
	p.m_aParam.row[Patch::PARAM_RingGrowth].fVal = 0.02;	// the rings there hardly move
	p.m_aParam.row[Patch::PARAM_RingSpacing].fVal = 0.02;
	p.m_aParam.row[Patch::PARAM_SkewRadius].fVal = 1000;	// and new ones are gone in no time
	eng->OnSetPatch(p);
	size_t	nMost = 0;
	for (int f = 0; f < 3000; f++) {
		RunFrames(*eng, 1);
		nMost = std::max(nMost, eng->GetRingCount());
	}
	std::printf("  at most %zu rings, %zu at the end\n", nMost, eng->GetRingCount());
	CHECK(nMost < 200);
}

// Fade's end keeps up with the rings being born, however few it fades
// (2026-12-22: at Fade 1 they went on far past the canvas)
TEST(LowFadeKeepsNoMoreRingsThanNone) {
	auto	Most = [](double fFade) {
		auto	eng = MakeEngine(1512, 982);
		Patch	p = DefaultPatch();
		p.SetMasterProp(Patch::MASTER_Fade, fFade);
		eng->OnSetPatch(p);
		RunFrames(*eng, 4000);
		return eng->GetRingCount();
	};
	size_t	nNone = Most(0), nOne = Most(1), nFive = Most(5);
	std::printf("  rings at Fade 0 %zu, 1 %zu, 5 %zu\n", nNone, nOne, nFive);
	CHECK(nOne <= nNone + 3);
	CHECK(nFive <= nNone + 6);
}

// Ring trimming (Mac addition, 2026-12-08): Automatic Quality's cap on the
// rings eases down, the rings near it fade out before they go (none goes
// while it can be seen), and raising it lets the rings fill back out.
TEST(RingTrimmingFadesRingsOutAndBack) {
	auto	eng = MakeEngine();
	eng->SetRingFadeTrace(true);
	Patch	p = DefaultPatch();
	p.SetMasterProp(Patch::MASTER_Rings, 300);
	p.SetMasterProp(Patch::MASTER_CanvasScale, 1000);	// the canvas ends no ring
	eng->OnSetPatch(p);
	RecordingRenderer	r;
	for (int f = 0; f < 20000 && eng->GetRingCount() < 300; f++) {
		r.Reset();
		eng->Draw(r);
	}
	CHECK_EQ(eng->GetRingCount(), size_t(300));
	CHECK(eng->GetRingCap() == HUGE_VAL);
	std::map<const void*, float>	fade;	// as last drawn
	int	nGoneVisible = 0, nMaxDrop = 0;
	auto	Frame = [&]() {
		size_t	nBefore = eng->GetRingCount();
		r.Reset();
		eng->Draw(r);
		std::map<const void*, float>	now;
		for (const auto& t : eng->GetRingFadeTrace())
			now[t.pRing] = t.fFade;
		for (const auto& [pRing, f] : fade) {	// gone since: was it faded out?
			if (!now.count(pRing) && f > 0.01f)	// as the Rings limit: under 1% as the next ring is born
				nGoneVisible++;
		}
		fade.swap(now);
		nMaxDrop = std::max(nMaxDrop, int(nBefore) - int(eng->GetRingCount()));
	};
	eng->SetRingCap(100, 60);	// a ring a frame at 60 Hz
	for (int f = 0; f < 600; f++)
		Frame();
	std::printf("  trimmed to %zu rings (cap %.1f); most gone in a frame %d; gone while visible %d\n",
		eng->GetRingCount(), eng->GetRingCap(), nMaxDrop, nGoneVisible);
	CHECK(eng->GetRingCount() <= 100);
	CHECK(eng->GetRingCount() >= 90);
	CHECK(nMaxDrop <= 2);	// eased, not cut
	CHECK_EQ(nGoneVisible, 0);
	CHECK_EQ(eng->GetRingLimit(), 300);	// the patch's limit is untouched
	// raised again: the cap lifts and new rings fill back out to the limit
	eng->SetRingCap(HUGE_VAL, 60);
	for (int f = 0; f < 20000 && eng->GetRingCount() < 300; f++)
		Frame();
	CHECK(eng->GetRingCap() == HUGE_VAL);
	CHECK_EQ(eng->GetRingCount(), size_t(300));
	CHECK_EQ(nGoneVisible, 0);
}

// Mac addition (2026-12-08): the master properties', globals' and Hue's
// oscillators move their controls' effective values, within range; with
// no amplitude, nothing changes
TEST(ExtraOscillatorsMoveTheirControls) {
	auto	eng = MakeEngine();
	eng->OnSetPatch(DefaultPatch());
	RunFrames(*eng, 5);
	CHECK_EQ(eng->GetEffectiveMaster().fSpeed, 1.0);
	// Speed: a square wave of amplitude 0.5 at 1 Hz swings it between 0.5 and 1.5
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Speed, Patch::PARAM_PROP_Wave, Patch::WAVEFORM_SQUARE);
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Speed, Patch::PARAM_PROP_Freq, 1);
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Speed, Patch::PARAM_PROP_Amp, 0.5);
	double	fMin = 99, fMax = -99;
	for (int f = 0; f < 120; f++) {
		RunFrames(*eng, 1);
		fMin = std::min(fMin, eng->GetEffectiveMaster().fSpeed);
		fMax = std::max(fMax, eng->GetEffectiveMaster().fSpeed);
	}
	std::printf("  Speed swung %.3f to %.3f\n", fMin, fMax);
	CHECK(fMin < 0.6 && fMin > 0.4);
	CHECK(fMax > 1.4 && fMax < 1.6);
	CHECK_EQ(eng->GetPatch().m_master.fSpeed, 1.0);	// the patch keeps its value
	// Damping can't leave its range, however large the amplitude
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Damping, Patch::PARAM_PROP_Freq, 1);
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Damping, Patch::PARAM_PROP_Amp, 10);
	ControlInfo	ci = Controls::MasterInfo(Patch::MASTER_Damping);
	bool	bInRange = true;
	for (int f = 0; f < 120; f++) {
		RunFrames(*eng, 1);
		double	d = eng->GetEffectiveMaster().fDamping;
		bInRange = bInRange && d >= ci.fEditMin - 1e-9 && d <= ci.fEditMax + 1e-9;
	}
	CHECK(bInRange);
	// a global's oscillator moves every ring: the rings' shared star ratio
	// changes from frame to frame though the Global stays 0
	auto	eng2 = MakeEngine();
	eng2->OnSetPatch(DefaultPatch());
	RunFrames(*eng2, 60);
	eng2->OnSetOscProp(Patch::OSC_Global, Patch::PARAM_StarFactor, Patch::PARAM_PROP_Freq, 2);
	eng2->OnSetOscProp(Patch::OSC_Global, Patch::PARAM_StarFactor, Patch::PARAM_PROP_Amp, 1);
	double	fOutMin = 9, fOutMax = -9;
	for (int f = 0; f < 60; f++) {
		RunFrames(*eng2, 1);
		double	o = eng2->GetExtraOscOutput(Patch::OSC_Global, Patch::PARAM_StarFactor);
		fOutMin = std::min(fOutMin, o);
		fOutMax = std::max(fOutMax, o);
	}
	CHECK(fOutMin < -0.9 && fOutMax > 0.9);	// it runs, a full swing
	CHECK_EQ(eng2->GetPatch().GetParamRow(Patch::PARAM_StarFactor).fGlobal, 0.0);
	// no amplitude: no output, so nothing moves
	eng2->OnSetOscProp(Patch::OSC_Global, Patch::PARAM_StarFactor, Patch::PARAM_PROP_Amp, 0);
	RunFrames(*eng2, 1);
	CHECK_EQ(eng2->GetExtraOscOutput(Patch::OSC_Global, Patch::PARAM_StarFactor), 0.0);
	// saved with the patch and loaded again: running as before
	Patch	p = eng->GetPatch();
	CHECK_EQ(p.m_aMasterOsc[Patch::MASTER_Speed].fAmp, 0.5);
	auto	eng3 = MakeEngine();
	eng3->OnSetPatch(p);
	RunFrames(*eng3, 60);
	CHECK(eng3->GetEffectiveMaster().fSpeed != 1.0 || eng3->GetExtraOscOutput(Patch::OSC_Master, Patch::MASTER_Speed) == 0);
}

// Mac addition (2026-12-08): an oscillator switched off moves nothing but
// keeps running, so switching it on resumes in step
TEST(OscillatorsOffKeepRunningSilently) {
	auto	eng = MakeEngine();
	Patch	patch = DefaultPatch();
	Patch::PARAM_ROW&	row = patch.GetParamRow(Patch::PARAM_StarFactor);
	row.iWave = Patch::WAVEFORM_SINE;
	row.fAmp = 0.5;
	row.fFreq = 1;
	eng->OnSetPatch(patch);
	RunFrames(*eng, 10);
	eng->OnSetOscOff(Patch::OSC_Param, Patch::PARAM_StarFactor, true);
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Zoom, Patch::PARAM_PROP_Freq, 1);
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Zoom, Patch::PARAM_PROP_Amp, 0.5);
	eng->OnSetOscOff(Patch::OSC_Master, Patch::MASTER_Zoom, true);
	bool	bStill = true, bRunning = false;
	double	fPrevOut = eng->GetOscillatorOutput(Patch::PARAM_StarFactor);
	for (int f = 0; f < 30; f++) {
		RunFrames(*eng, 1);
		bStill = bStill && eng->GetParamValues().fStarFactor == row.fVal
			&& eng->GetEffectiveMaster().fZoom == eng->GetPatch().m_master.fZoom;
		double	o = eng->GetOscillatorOutput(Patch::PARAM_StarFactor);
		bRunning = bRunning || o != fPrevOut;
		fPrevOut = o;
	}
	CHECK(bStill);	// nothing moves
	CHECK(bRunning);	// but the oscillator runs on
	CHECK(eng->GetPatch().IsOscOff(Patch::OSC_Param, Patch::PARAM_StarFactor));
	// on again: it moves from where it has got to
	eng->OnSetOscOff(Patch::OSC_Param, Patch::PARAM_StarFactor, false);
	RunFrames(*eng, 1);
	double	fExpect = row.fVal + eng->GetOscillatorOutput(Patch::PARAM_StarFactor) * row.fAmp;
	CHECK(std::fabs(eng->GetParamValues().fStarFactor - fExpect) < 1e-9);
	CHECK(eng->GetParamValues().fStarFactor != row.fVal);
}
