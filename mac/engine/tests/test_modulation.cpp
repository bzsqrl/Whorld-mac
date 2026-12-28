// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Tests for modulation (Mac addition, AUDIO_PLAN.md): the Modulator's
// routing and timing, and the engine's render-only offsets.

#include "RecordingRenderer.h"
#include "TestHarness.h"
#include "whorld/Controls.h"
#include "whorld/Modulation.h"
#include "whorld/Random.h"
#include "whorld/Round.h"
#include "whorld/Snapshot.h"
#include "whorld/WhorldEngine.h"

#include <cmath>
#include <cstdio>
#include <filesystem>
#include <memory>

using namespace whorld;
namespace fs = std::filesystem;
using MB = MappingBase;

namespace {

ModRow MakeRow(int iSource, int iTarget, double fAmount, int iProp = MB::PARAM_PROP_Val)
{
	ModRow	row;
	row.iSource = iSource;
	row.iTarget = iTarget;
	row.iProp = iProp;
	row.fAmount = fAmount;
	row.fAttack = 0;
	row.fRelease = 0;
	return row;
}

std::unique_ptr<WhorldEngine> MakeEngine(float w = 800, float h = 600)
{
	whorld::srand(1);
	auto	p = std::make_unique<WhorldEngine>();
	p->OnResize(SizeF{w, h});
	return p;
}

// the default patch with every oscillator still, so values are exact
Patch StillPatch()
{
	Patch	p;
	p.SetDefaults();
	for (int i = 0; i < Patch::PARAM_COUNT; i++)
		p.GetParamRow(i).fAmp = 0;
	return p;
}

void RunFrames(WhorldEngine& eng, int nFrames, RecordingRenderer* pRec = nullptr)
{
	RecordingRenderer	scratch;
	for (int i = 0; i < nFrames; i++) {
		RecordingRenderer&	r = pRec ? *pRec : scratch;
		eng.Draw(r);
	}
}

bool SameCalls(const RecordingRenderer& a, const RecordingRenderer& b)
{
	if (a.calls.size() != b.calls.size())
		return false;
	for (size_t i = 0; i < a.calls.size(); i++) {
		const RecordedCall&	ca = a.calls[i];
		const RecordedCall&	cb = b.calls[i];
		if (ca.type != cb.type || ca.fWidth != cb.fWidth || ca.bFlag != cb.bFlag
		|| ca.clr.r != cb.clr.r || ca.clr.g != cb.clr.g || ca.clr.b != cb.clr.b || ca.clr.a != cb.clr.a
		|| ca.fig.pts.size() != cb.fig.pts.size())
			return false;
		for (size_t j = 0; j < ca.fig.pts.size(); j++) {
			if (ca.fig.pts[j].x != cb.fig.pts[j].x || ca.fig.pts[j].y != cb.fig.pts[j].y)
				return false;
		}
	}
	return true;
}

double ValRange(int iParam)
{
	const auto&	info = WhorldBase::GetParamInfo(iParam);
	return info.fMaxVal - info.fMinVal;
}

} // namespace

// Modulator

TEST(TagsRoundTrip) {
	for (int i = 0; i < ModSources::SOURCES; i++)
		CHECK_EQ(ModSources::FindTag(ModSources::GetTag(i)), i);
	for (int i = 0; i < ModActions::ACTIONS; i++)
		CHECK_EQ(ModActions::FindTag(ModActions::GetTag(i)), i);
	CHECK_EQ(ModSources::FindTag("NoSuchSource"), -1);
	CHECK(ModSources::IsTrigger(ModSources::SRC_Kick));
	CHECK(!ModSources::IsTrigger(ModSources::SRC_Bass));
	CHECK(ModActions::ACTIONS <= 32);	// they're bits in ModOutput::nActions
}

TEST(ModulatableTargets) {
	CHECK(ModRow::IsModulatable(MB::TARGET_RingSpacing, MB::PARAM_PROP_Val));
	CHECK(ModRow::IsModulatable(MB::TARGET_Pinwheel, MB::PARAM_PROP_Global));
	CHECK(!ModRow::IsModulatable(MB::TARGET_RingGrowth, MB::PARAM_PROP_Global));	// not a global
	CHECK(ModRow::IsModulatable(MB::TARGET_RingSpacing, MB::PARAM_PROP_Amp));	// the oscillator's swing
	CHECK(ModRow::IsModulatable(MB::TARGET_RingGrowth, MB::PARAM_PROP_Amp));
	CHECK(!ModRow::IsModulatable(MB::TARGET_RingSpacing, MB::PARAM_PROP_Freq));
	CHECK(!ModRow::IsModulatable(MB::TARGET_RingSpacing, MB::PARAM_PROP_PW));
	CHECK(ModRow::IsModulatable(MB::TARGET_Zoom, 0));
	CHECK(ModRow::IsModulatable(MB::TARGET_Hue, 0));
	CHECK(ModRow::IsModulatable(MB::TARGET_OriginY, 0));
	CHECK(!ModRow::IsModulatable(MB::TARGET_Fill, 0));
}

TEST(AttackAndReleaseAreTimeConstants) {
	Modulator	m;
	ModRow	row = MakeRow(ModSources::SRC_Level, MB::TARGET_RingSpacing, 1);
	row.fAttack = 0.1;
	row.fRelease = 0.2;
	m.SetRows({row});
	ModSources	src;
	ModOutput	out;
	src.aValue[ModSources::SRC_Level] = 1;
	m.Step(src, 0.1, out);	// one attack time: 63% of the way
	double	fUp = 1 - std::exp(-1.0);
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], fUp, 1e-12);
	CHECK(out.bActive);
	src.aValue[ModSources::SRC_Level] = 0;
	m.Step(src, 0.2, out);	// one release time: 37% left
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], fUp * std::exp(-1.0), 1e-12);
}

TEST(SmoothingIsFrameRateIndependent) {
	ModRow	row = MakeRow(ModSources::SRC_Bass, MB::TARGET_LineWidth, 1);
	row.fAttack = 0.05;
	Modulator	a, b;
	a.SetRows({row});
	b.SetRows({row});
	ModSources	src;
	src.aValue[ModSources::SRC_Bass] = 0.8;
	ModOutput	oa, ob;
	a.Step(src, 0.1, oa);
	for (int i = 0; i < 12; i++)	// 120 Hz for the same 0.1 s
		b.Step(src, 0.1 / 12, ob);
	CHECK_NEAR(oa.aParam[MB::TARGET_LineWidth], ob.aParam[MB::TARGET_LineWidth], 1e-12);
}

TEST(OscillatorRowsBecomeSyncs) {
	// a row on a parameter's Frequency column locks its oscillator (the
	// Routing table's Frequency targets); it moves nothing itself
	CHECK(ModRow::IsOscillatorLock(MB::TARGET_StarFactor, MB::PARAM_PROP_Freq));
	CHECK(!ModRow::IsOscillatorLock(MB::TARGET_StarFactor, MB::PARAM_PROP_Val));
	CHECK(!ModRow::IsOscillatorLock(MB::TARGET_Zoom, MB::PARAM_PROP_Freq));	// not a parameter
	ModRow	lock = MakeRow(ModSources::SRC_Bar, MB::TARGET_StarFactor, 0, MB::PARAM_PROP_Freq);
	lock.fLfoBeats = 2;
	lock.fLfoPhase = 0.25;
	lock.fOffset = -0.02;
	ModRow	off = MakeRow(ModSources::SRC_Beat, MB::TARGET_PolySides, 0, MB::PARAM_PROP_Freq);
	off.bOn = false;
	ModRow	plain = MakeRow(ModSources::SRC_Level, MB::TARGET_StarFactor, 1);
	ModRow	action = MakeRow(ModSources::SRC_Hit, MB::TARGET_StarFactor, 0, MB::PARAM_PROP_Freq);
	action.iAction = ModActions::ACT_Clear;	// an action, whatever its target says
	auto	aSync = ModRow::SyncsFromRows({lock, plain, off, action});
	CHECK_EQ(aSync.size(), size_t(2));
	if (aSync.size() == 2) {
		CHECK(aSync[0].bOn);
		CHECK_EQ(aSync[0].iParam, int(MB::TARGET_StarFactor));
		CHECK_EQ(aSync[0].fBeats, 2.0);
		CHECK_EQ(aSync[0].fPhase, 0.25);
		CHECK_EQ(aSync[0].fOffset, -0.02);
		CHECK(!aSync[1].bOn);	// kept, off: its oscillator runs free
		CHECK_EQ(aSync[1].iParam, int(MB::TARGET_PolySides));
	}
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;
	src.aValue[ModSources::SRC_Bar] = 1;
	Modulator	m;
	m.SetRows({lock});
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.aParam[MB::TARGET_StarFactor], 0.0);	// moves no control
	CHECK(!out.bActive);
	m.SetSyncs(aSync);	// as the app and the video export pass it
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aOscFreq[MB::TARGET_StarFactor], 120.0 / 60 / 2, 1e-12);	// a cycle every 2 beats
	CHECK_EQ(out.aOscFreq[MB::TARGET_PolySides], 0.0);
}

TEST(CurvesPolarityDepthAndSums) {
	ModSources	src;
	src.aValue[ModSources::SRC_Level] = 0.25;
	ModOutput	out;
	Modulator	m;
	ModRow	soft = MakeRow(ModSources::SRC_Level, MB::TARGET_RingSpacing, 1);
	soft.nCurve = ModRow::CURVE_Soft;
	ModRow	hard = MakeRow(ModSources::SRC_Level, MB::TARGET_LineWidth, 1);
	hard.nCurve = ModRow::CURVE_Hard;
	ModRow	gate = MakeRow(ModSources::SRC_Level, MB::TARGET_PolySides, 1);
	gate.nCurve = ModRow::CURVE_Gate;
	gate.fThreshold = 0.2;
	ModRow	centered = MakeRow(ModSources::SRC_Level, MB::TARGET_StarFactor, 0.5);
	centered.bCentered = true;
	ModRow	twice = MakeRow(ModSources::SRC_Level, MB::TARGET_StarFactor, 0.5);	// adds to the row above
	ModRow	global = MakeRow(ModSources::SRC_Level, MB::TARGET_Pinwheel, -1, MB::PARAM_PROP_Global);
	ModRow	master = MakeRow(ModSources::SRC_Level, MB::TARGET_Speed, 1);
	ModRow	hue = MakeRow(ModSources::SRC_Level, MB::TARGET_Hue, 1);
	ModRow	orgX = MakeRow(ModSources::SRC_Level, MB::TARGET_OriginX, 0.4);
	ModRow	amp = MakeRow(ModSources::SRC_Level, MB::TARGET_SkewRadius, 0.8, MB::PARAM_PROP_Amp);
	m.SetRows({soft, hard, gate, centered, twice, global, master, hue, orgX, amp});
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], 0.5, 1e-12);
	CHECK_NEAR(out.aParam[MB::TARGET_LineWidth], 0.0625, 1e-12);
	CHECK_NEAR(out.aParam[MB::TARGET_PolySides], 1, 1e-12);
	CHECK_NEAR(out.aParam[MB::TARGET_StarFactor], (0.25 - 0.5) * 0.5 + 0.25 * 0.5, 1e-12);
	CHECK_NEAR(out.aGlobal[MB::TARGET_Pinwheel], -0.25, 1e-12);
	CHECK_EQ(out.aParam[MB::TARGET_Pinwheel], 0.0);	// the Global column, not Val
	CHECK_NEAR(out.aMaster[Patch::MASTER_Speed], 0.25, 1e-12);
	CHECK_NEAR(out.fHue, 0.25, 1e-12);
	CHECK_NEAR(out.fOriginX, 0.1, 1e-12);
	CHECK_NEAR(out.aAmp[MB::TARGET_SkewRadius], 0.2, 1e-12);
	CHECK_EQ(out.aParam[MB::TARGET_SkewRadius], 0.0);	// the Amplitude column, not Val
	m.SetDepth(0.5);
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], 0.25, 1e-12);
	m.SetBypass(true);
	m.Step(src, 1.0 / 60, out);
	CHECK(!out.bActive);
	CHECK_EQ(out.aParam[MB::TARGET_RingSpacing], 0.0);
}

TEST(OffRowsAndOtherTargetsDoNothing) {
	ModSources	src;
	src.aValue[ModSources::SRC_Level] = 1;
	ModRow	off = MakeRow(ModSources::SRC_Level, MB::TARGET_RingSpacing, 1);
	off.bOn = false;
	ModRow	freq = MakeRow(ModSources::SRC_Level, MB::TARGET_RingSpacing, 1, MB::PARAM_PROP_Freq);
	ModRow	fill = MakeRow(ModSources::SRC_Level, MB::TARGET_Fill, 1);
	Modulator	m;
	m.SetRows({off, freq, fill});
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);
	CHECK(!out.bActive);
	CHECK_EQ(out.aParam[MB::TARGET_RingSpacing], 0.0);
}

TEST(TriggersPulseAndDecay) {
	ModRow	row = MakeRow(ModSources::SRC_Kick, MB::TARGET_LineWidth, 0.5);
	row.fRelease = 0.1;
	Modulator	m;
	m.SetRows({row});
	ModSources	src;
	src.aCount[ModSources::SRC_Kick] = 7;	// hits before the row existed don't fire
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.aParam[MB::TARGET_LineWidth], 0.0);
	src.aCount[ModSources::SRC_Kick] = 9;	// two hits in one frame: one pulse
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aParam[MB::TARGET_LineWidth], 0.5, 1e-12);
	m.Step(src, 0.1, out);	// decays over the release
	CHECK_NEAR(out.aParam[MB::TARGET_LineWidth], 0.5 * std::exp(-1.0), 1e-12);
	CHECK_NEAR(m.GetRowLevel(0), std::exp(-1.0), 1e-12);
}

TEST(ActionsFireOnceAndRearm) {
	ModRow	kick;
	kick.iSource = ModSources::SRC_Kick;
	kick.iAction = ModActions::ACT_NextPatch;
	ModRow	loud;
	loud.iSource = ModSources::SRC_Level;
	loud.iAction = ModActions::ACT_RandomPhase;
	loud.fAttack = 0;
	loud.fRelease = 0;
	loud.fThreshold = 0.5;
	Modulator	m;
	m.SetRows({kick, loud});
	ModSources	src;
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);	// primes the trigger count
	CHECK_EQ(out.nActions, 0u);
	CHECK(!out.bActive);	// actions don't move controls
	src.aCount[ModSources::SRC_Kick] = 1;
	src.aValue[ModSources::SRC_Level] = 0.9;
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.nActions, (1u << ModActions::ACT_NextPatch) | (1u << ModActions::ACT_RandomPhase));
	m.Step(src, 1.0 / 60, out);	// still loud, no new hit: nothing
	CHECK_EQ(out.nActions, 0u);
	src.aValue[ModSources::SRC_Level] = 0.1;	// re-arms below the threshold
	m.Step(src, 1.0 / 60, out);
	src.aValue[ModSources::SRC_Level] = 0.9;
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.nActions, 1u << ModActions::ACT_RandomPhase);
	m.SetBypass(true);	// bypass fires nothing
	src.aCount[ModSources::SRC_Kick] = 2;
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.nActions, 0u);
}

// Beat-based rows and offsets

namespace {

// steps a modulator through a steady beat at fBpm from position fStart, in
// steps of dt, and returns the positions (unshifted) at which the row fired
std::vector<double> FirePositions(Modulator& m, double fBpm, double fStart, double fEnd, double dt = 1.0 / 120)
{
	ModSources	src;
	src.bBeat = true;
	src.fTempo = fBpm;
	std::vector<double>	fired;
	ModOutput	out;
	for (double pos = fStart; pos < fEnd; pos += dt * fBpm / 60) {
		src.fBeatPos = pos;
		m.Step(src, dt, out);
		if (m.GetRowLevel(0) > 0.999)	// a pulse starts at 1
			fired.push_back(pos);
	}
	return fired;
}

ModRow BeatRow(int iSource, double fOffset)
{
	ModRow	row = MakeRow(iSource, MB::TARGET_Zoom, 0.1);
	row.fOffset = fOffset;
	row.fRelease = 0.05;
	return row;
}

} // namespace

TEST(BeatRowsFireOnTheBeat) {
	Modulator	m;
	m.SetRows({BeatRow(ModSources::SRC_Beat, 0)});
	std::vector<double>	f = FirePositions(m, 120, 0.5, 8.5);
	CHECK_EQ(f.size(), size_t(8));	// beats 1 to 8
	for (double pos : f)
		CHECK(pos - std::floor(pos) < 1.0 / 60 * 2 + 1e-9);	// within a frame after the beat
}

TEST(OffsetsFireEarlyOrLate) {
	// at 120 BPM, 100 ms is 0.2 beat: -100 ms fires 0.2 beat before each
	// beat, +100 ms 0.2 beat after
	for (double fOffset : {-0.1, 0.1}) {
		Modulator	m;
		m.SetRows({BeatRow(ModSources::SRC_Beat, fOffset)});
		std::vector<double>	f = FirePositions(m, 120, 0.5, 8.5, 1.0 / 1000);
		CHECK(f.size() >= 7);
		for (double pos : f) {
			double	fRel = pos - std::round(pos);	// beats from the nearest beat
			CHECK_NEAR(fRel, fOffset * 2, 0.005);
		}
	}
}

TEST(BeatOffsetAddsToEachRowsOffset) {
	// Beat Offset (2026-12-18) adds to a row's own: -60 ms and -40 ms fire
	// 100 ms (0.2 beat at 120 BPM) before each beat; +100 ms and 0 after
	for (auto [fRow, fBeat] : {std::pair{-0.04, -0.06}, std::pair{0.0, 0.1}}) {
		Modulator	m;
		m.SetBeatOffset(fBeat);
		m.SetRows({BeatRow(ModSources::SRC_Beat, fRow)});
		std::vector<double>	f = FirePositions(m, 120, 0.5, 8.5, 1.0 / 1000);
		CHECK(f.size() >= 7);
		for (double pos : f)
			CHECK_NEAR(pos - std::round(pos), (fRow + fBeat) * 2, 0.005);
	}
	// and the beat passed on (Origin Random's) is shifted as much
	Modulator	m;
	m.SetBeatOffset(-0.1);
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;
	src.fBeatPos = 3;
	ModOutput	out;
	m.Step(src, 0.01, out);
	CHECK_NEAR(out.fBeatPos, 3.2, 1e-9);
}

TEST(BeatOffsetDelaysHitsOnlyLate) {
	// a kick row: +100 ms of Beat Offset holds it back 100 ms; -100 ms can't advance it
	for (double fBeat : {0.1, -0.1}) {
		Modulator	m;
		m.SetBeatOffset(fBeat);
		m.SetRows({BeatRow(ModSources::SRC_Kick, 0)});
		ModSources	src;
		ModOutput	out;
		m.Step(src, 0.01, out);	// primes the count
		src.aCount[ModSources::SRC_Kick] = 1;
		double	fAt = -1;
		for (int i = 1; i <= 40 && fAt < 0; i++) {
			m.Step(src, 0.01, out);
			if (m.GetRowLevel(0) > 0.999)
				fAt = i * 0.01;
		}
		CHECK_NEAR(fAt, fBeat > 0 ? 0.01 + fBeat : 0.01, 0.011);
	}
}

TEST(ChangingBeatOffsetDoesNotFire) {
	// moved early past a beat (the setting changed mid-beat): taken as a move
	Modulator	m;
	m.SetRows({BeatRow(ModSources::SRC_Beat, 0)});
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;
	ModOutput	out;
	src.fBeatPos = 0.5;
	m.Step(src, 1.0 / 60, out);
	src.fBeatPos = 0.95;
	m.Step(src, 1.0 / 60, out);
	m.SetBeatOffset(-0.1);	// 0.2 beat early: the position is 1.15 now
	m.Step(src, 1.0 / 60, out);
	CHECK(m.GetRowLevel(0) < 0.999);
	src.fBeatPos = 1.85;	// and the next beat, early, does
	m.Step(src, 1.0 / 60, out);
	CHECK(m.GetRowLevel(0) > 0.999);
}

TEST(LiveOffsetAddsToBeatOffset) {
	// Live Offset (beats) adds to Beat Offset (seconds): -50 ms (0.1 beat at
	// 120 BPM) and -0.1 beat fire 0.2 beat before each beat
	Modulator	m;
	m.SetBeatOffset(-0.05);
	m.SetLiveOffset(-0.1, 0);
	m.SetRows({BeatRow(ModSources::SRC_Beat, 0)});
	std::vector<double>	f = FirePositions(m, 120, 0.5, 8.5, 1.0 / 1000);
	CHECK(f.size() >= 7);
	for (double pos : f)
		CHECK_NEAR(pos - std::round(pos), -0.2, 0.005);
}

TEST(LiveOffsetBendsFireJumpsDoNot) {
	// gliding later (a bend) every beat still fires, once; a jump that
	// crosses a beat doesn't fire
	Modulator	m;
	m.SetRows({BeatRow(ModSources::SRC_Beat, 0)});
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;
	ModOutput	out;
	double	dt = 1.0 / 60, fLive = 0;
	int	nFired = 0;
	for (double pos = 0.5; pos < 8.5; pos += dt * 2) {	// 120 BPM: 2 beats a second
		fLive = std::min(fLive + 0.04 * 2 * dt, 0.5);	// 4% later
		m.SetLiveOffset(fLive, 0);
		src.fBeatPos = pos;
		m.Step(src, dt, out);
		if (m.GetRowLevel(0) > 0.999)
			nFired++;
	}
	CHECK(nFired == 7 || nFired == 8);	// beats 1 to 7 or 8, at most once each
	Modulator	j;
	j.SetRows({BeatRow(ModSources::SRC_Beat, 0)});
	src.fBeatPos = 0.95;
	j.Step(src, dt, out);
	j.SetLiveOffset(-0.2, 1);	// a jump earlier, past beat 1
	j.Step(src, dt, out);
	CHECK(j.GetRowLevel(0) < 0.999);
	CHECK_NEAR(out.fBeatPos, 1.15, 1e-9);
}

TEST(BarRowsFireOnTheirSpans) {
	Modulator	m;
	m.SetRows({BeatRow(ModSources::SRC_Bar, 0)});
	std::vector<double>	f = FirePositions(m, 124, 0.5, 40.5);
	CHECK_EQ(f.size(), size_t(10));	// beats 4, 8 ... 40
	for (double pos : f)
		CHECK_NEAR(std::fmod(pos, 4), 0, 0.05);
	Modulator	m8;
	m8.SetRows({BeatRow(ModSources::SRC_Bar8, -0.2)});	// a phrase change 200 ms early
	f = FirePositions(m8, 124, 0.5, 100);
	CHECK_EQ(f.size(), size_t(3));	// before beats 32, 64, 96
	for (double pos : f)
		CHECK_NEAR(std::fmod(pos + 0.2 * 124 / 60, 32), 0, 0.05);
}

TEST(BeatsRowsFireOnAnySpanAndPhase) {
	// every 3 beats (a polyrhythm over 4/4): beats 3, 6, 9 ...
	ModRow	row = BeatRow(ModSources::SRC_Beats, 0);
	row.fLfoBeats = 3;
	Modulator	m;
	m.SetRows({row});
	std::vector<double>	f = FirePositions(m, 120, 0.5, 24.5);
	CHECK_EQ(f.size(), size_t(8));
	for (double pos : f)
		CHECK_NEAR(std::fmod(pos, 3), 0, 0.05);
	// every 4 bars at 90 degrees: a bar in, so bars 2, 6, 10 (beats 4, 20, 36)
	row.fLfoBeats = 16;
	row.fLfoPhase = 0.25;
	Modulator	m4;
	m4.SetRows({row});
	f = FirePositions(m4, 120, 0.5, 40.5);
	CHECK_EQ(f.size(), size_t(3));
	for (double pos : f)
		CHECK_NEAR(std::fmod(pos - 4, 16), 0, 0.05);
	// triplets: every 1/3 beat, three a beat
	row.fLfoBeats = 1.0 / 3;
	row.fLfoPhase = 0;
	Modulator	m3;
	m3.SetRows({row});
	f = FirePositions(m3, 100, 0.5, 4.5, 1.0 / 1000);
	CHECK_EQ(f.size(), size_t(12));
	for (double pos : f) {
		double	fThirds = pos * 3;
		CHECK_NEAR(fThirds - std::floor(fThirds), 0, 0.01);
	}
}

TEST(MovesDontFireAndWavesGlide) {
	// a nudge (a jump with a new ModSources::nBeatMoves) moves a bar row's
	// count without firing it; a Beat LFO eases to its new place over a beat
	ModRow	bar = BeatRow(ModSources::SRC_Bar, 0);
	ModRow	lfo = MakeRow(ModSources::SRC_BeatLFO, MB::TARGET_Zoom, 0.1);
	lfo.fLfoBeats = 4;
	lfo.nLfoShape = ModRow::LFO_RampUp;	// its value is the place in the cycle
	Modulator	m;
	m.SetRows({bar, lfo});
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;	// a beat is 0.5 s
	ModOutput	out;
	const double	dt = 1.0 / 120;
	double	pos = 2.5;
	for (int i = 0; i < 10; i++, pos += dt * 2) {
		src.fBeatPos = pos;
		m.Step(src, dt, out);
	}
	double	fBefore = m.GetRowLevel(1);
	// nudged on to the next bar's start: no pulse
	pos += 4 - std::fmod(pos, 4) + 0.01;
	src.fBeatPos = pos;
	src.nBeatMoves++;
	m.Step(src, dt, out);
	CHECK(m.GetRowLevel(0) < 0.5);
	// the LFO hasn't jumped: about where it was, a step on
	CHECK_NEAR(m.GetRowLevel(1), fBefore + dt * 2 / 4, 0.02);
	// a beat later it's where the new position puts it
	for (int i = 0; i < 70; i++) {
		pos += dt * 2;
		src.fBeatPos = pos;
		m.Step(src, dt, out);
	}
	CHECK_NEAR(m.GetRowLevel(1), std::fmod(pos, 4) / 4, 0.01);
	// the next bar fires as usual
	bool	bFired = false;
	for (int i = 0; i < 300 && !bFired; i++) {
		pos += dt * 2;
		src.fBeatPos = pos;
		m.Step(src, dt, out);
		bFired = m.GetRowLevel(0) > 0.999;
	}
	CHECK(bFired);
	CHECK_NEAR(std::fmod(pos, 4), 0, 0.05);
}

TEST(DownbeatJumpsFireOrWait) {
	// Mark Downbeat a little late: the position jumps back to just past 0
	// and Bar fires at once; a little early: it jumps to just below 0 and
	// fires when 0 comes
	Modulator	m;
	m.SetRows({BeatRow(ModSources::SRC_Bar, 0)});
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;
	ModOutput	out;
	src.fBeatPos = 17.5;
	m.Step(src, 1.0 / 60, out);
	src.fBeatPos = 0.2;	// late mark
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(m.GetRowLevel(0), 1, 1e-9);
	src.fBeatPos = 2.6;
	m.Step(src, 1.0, out);	// (let the pulse fade)
	src.fBeatPos = -0.3;	// early mark: nothing yet
	m.Step(src, 1.0 / 60, out);
	CHECK(m.GetRowLevel(0) < 0.5);
	src.fBeatPos = 0.01;	// the one
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(m.GetRowLevel(0), 1, 1e-9);
	src.bBeat = false;	// no beat: nothing
	src.fBeatPos = 4.01;
	m.Step(src, 1.0, out);
	CHECK(m.GetRowLevel(0) < 0.5);
}

TEST(HitOffsetsOnlyDelay) {
	// +150 ms holds a kick's pulse back 150 ms; -150 ms can't advance it
	for (double fOffset : {0.15, -0.15}) {
		Modulator	m;
		m.SetRows({BeatRow(ModSources::SRC_Kick, fOffset)});
		ModSources	src;
		ModOutput	out;
		m.Step(src, 0.01, out);	// primes the count
		src.aCount[ModSources::SRC_Kick] = 1;
		double	fAt = -1;
		for (int i = 1; i <= 40 && fAt < 0; i++) {
			m.Step(src, 0.01, out);
			if (m.GetRowLevel(0) > 0.999)
				fAt = i * 0.01;
		}
		CHECK_NEAR(fAt, fOffset > 0 ? 0.01 + fOffset : 0.01, 0.011);
	}
}

TEST(TheBeatReachesTheOutputWhateverIsOn) {
	// the beat goes to the engine (for Origin Random) with both kinds off
	// too (the user's request, 2026-12-17: one Tempo, always running)
	Modulator	m;
	m.SetRows({});
	m.SetBypass(true);
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 124;
	src.fBeatPos = 3.2;
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);
	CHECK(out.bBeat);
	CHECK_EQ(out.fTempo, 124.0);
	CHECK_EQ(out.fBeatPos, 3.2);
	src.bBeat = false;	// no beat: none
	m.Step(src, 1.0 / 60, out);
	CHECK(!out.bBeat);
	CHECK_EQ(out.fTempo, 0.0);
}

TEST(AudioAndTempoKindsSwitchApart) {
	// Audio Modulation (Sound, Hits) and Tempo Modulation (Beat ... Beats,
	// the Beat LFO, locked oscillators), each with its switch and depth
	CHECK(!ModSources::IsTempoSource(ModSources::SRC_Level));
	CHECK(!ModSources::IsTempoSource(ModSources::SRC_Hats));
	CHECK(ModSources::IsTempoSource(ModSources::SRC_Beat));
	CHECK(ModSources::IsTempoSource(ModSources::SRC_BeatLFO));
	CHECK(ModSources::IsTempoSource(ModSources::SRC_Beats));
	Modulator	m;
	ModRow	audio = MakeRow(ModSources::SRC_Level, MB::TARGET_RingSpacing, 0.5);
	ModRow	tempo = MakeRow(ModSources::SRC_BeatLFO, MB::TARGET_LineWidth, 0.5);
	tempo.nLfoShape = ModRow::LFO_Square;	// 1 for the first half
	tempo.fLfoBeats = 4;
	ModRow	lock = MakeRow(ModSources::SRC_Beat, MB::TARGET_PolySides, 0, MB::PARAM_PROP_Freq);
	lock.fLfoBeats = 2;
	m.SetRows({audio, tempo});
	m.SetSyncs(ModRow::SyncsFromRows({lock}));
	ModSources	src;
	src.aValue[ModSources::SRC_Level] = 1;
	src.bBeat = true;
	src.fTempo = 120;
	src.fBeatPos = 1;
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], 0.5, 1e-12);
	CHECK_NEAR(out.aParam[MB::TARGET_LineWidth], 0.5, 1e-12);
	CHECK(out.aOscFreq[MB::TARGET_PolySides] > 0);
	m.SetKindDepth(Modulator::KIND_Tempo, 0.5);	// the tempo rows' alone
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], 0.5, 1e-12);
	CHECK_NEAR(out.aParam[MB::TARGET_LineWidth], 0.25, 1e-12);
	m.SetKindOn(Modulator::KIND_Audio, false);	// audio off: the tempo rows still move
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.aParam[MB::TARGET_RingSpacing], 0.0);
	CHECK_NEAR(out.aParam[MB::TARGET_LineWidth], 0.25, 1e-12);
	CHECK(out.aOscFreq[MB::TARGET_PolySides] > 0);
	m.SetKindOn(Modulator::KIND_Audio, true);	// tempo off: the lock and the tempo rows stop
	m.SetKindOn(Modulator::KIND_Tempo, false);
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aParam[MB::TARGET_RingSpacing], 0.5, 1e-12);
	CHECK_EQ(out.aParam[MB::TARGET_LineWidth], 0.0);
	CHECK_EQ(out.aOscFreq[MB::TARGET_PolySides], 0.0);
	CHECK(out.bBeat);	// the beat still goes on
}

TEST(OriginRandomJumpsOnTheBeat) {
	// with the app's beat, Origin Random jumps as the beat enters each span
	// of the patch's Origin beats, not at the patch's Tempo
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	p.m_main.nOrgMotion = Patch::OM_RANDOM;
	p.m_fOriginBeats = 2;
	eng->OnSetPatch(p);
	ModOutput	mod;
	mod.bBeat = true;
	mod.fTempo = 120;
	auto	target = [&](double fPos) {
		mod.fBeatPos = fPos;
		eng->SetModulation(mod);
		eng->OnSetOrigin(DPoint(0.5, 0.5), false);	// to see where it heads, undamped by then
		RunFrames(*eng, 1);
		return eng->GetOrigin();
	};
	DPoint	a = target(0.1);	// the first span: known, no jump
	CHECK_NEAR(a.x, 0.5, 1e-12);
	DPoint	b = target(1.9);	// the same span
	CHECK_NEAR(b.x, 0.5, 1e-12);
	CHECK_NEAR(b.y, 0.5, 1e-12);
	DPoint	c = target(2.05);	// the next: a jump
	CHECK(std::fabs(c.x - 0.5) > 1e-9 || std::fabs(c.y - 0.5) > 1e-9);
	DPoint	d = target(3.5);	// the same span again
	CHECK_NEAR(d.x, 0.5, 1e-12);
}

TEST(SyncsFollowTheBeatAndCarryOn) {
	// a locked oscillator runs at the beat's rate, at the beat's place in its
	// cycle (shifted by the phase and offset); without the beat it carries
	// on at the last tempo; never locked or off: the patch's own
	Modulator	m;
	m.SetRows({});
	ModSync	sync;
	sync.iParam = MB::PARAM_LineWidth;
	sync.fBeats = 4;	// a bar
	sync.fPhase = 0.25;
	m.SetSyncs({sync});
	ModSources	src;
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);	// no beat yet
	CHECK_EQ(out.aOscFreq[MB::PARAM_LineWidth], 0.0);
	src.bBeat = true;
	src.fTempo = 120;
	src.fBeatPos = 5;	// a quarter into the second bar
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aOscFreq[MB::PARAM_LineWidth], 0.5, 1e-12);	// 2 beats a second, 4 a cycle
	CHECK_NEAR(out.aOscCycle[MB::PARAM_LineWidth], 1.5, 1e-12);	// 0.25 + 0.25
	src.bBeat = false;	// the beat goes: half a second on at 120, 1/4 cycle
	m.Step(src, 0.5, out);
	CHECK_NEAR(out.aOscCycle[MB::PARAM_LineWidth], 1.75, 1e-12);
	CHECK_NEAR(out.aOscFreq[MB::PARAM_LineWidth], 0.5, 1e-12);
	src.bBeat = true;	// an offset of 100 ms late is 0.2 beat at 120
	src.fBeatPos = 0;
	sync.fOffset = 0.1;
	sync.fPhase = 0;
	m.SetSyncs({sync});
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(out.aOscCycle[MB::PARAM_LineWidth], 1 + 1 - 0.2 / 4, 1e-12);
	m.SetBypass(true);
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.aOscFreq[MB::PARAM_LineWidth], 0.0);
}

TEST(BeatLfoShapesAreWhorldsWaveforms) {
	// the Beat LFO's shapes are the oscillators' waveforms, 0 to 1
	const int	aWave[ModRow::LFO_SHAPES] = {Oscillator::SINE, Oscillator::TRIANGLE,
		Oscillator::RAMP_UP, Oscillator::RAMP_DOWN, Oscillator::SQUARE};
	for (int nShape = 0; nShape < ModRow::LFO_SHAPES; nShape++) {
		Oscillator	osc(1, aWave[nShape], 1);
		for (int i = 0; i < 64; i++) {
			double	fPhase = (i + 0.3) / 64;
			osc.SetPhase(fPhase);
			CHECK_NEAR(ModRow::LfoValue(nShape, fPhase + 3), (osc.GetVal() + 1) / 2, 1e-9);
		}
	}
	CHECK_NEAR(ModRow::LfoValue(ModRow::LFO_Sine, 0.25), 1.0, 1e-12);
	CHECK_EQ(ModRow::LfoValue(ModRow::LFO_RampDown, 0), 1.0);
	CHECK_EQ(ModRow::LfoValue(ModRow::LFO_Square, 0.6), 0.0);
}

TEST(BeatLfoFollowsTheBeatAndCarriesOn) {
	// the Beat LFO is at the beat's place in its cycle (shifted by the phase
	// and offset), with no smoothing; without the beat it carries on at the
	// last tempo; never locked: 0
	Modulator	m;
	ModRow	row;
	row.iSource = ModSources::SRC_BeatLFO;
	row.iTarget = MB::TARGET_LineWidth;
	row.fAmount = 1;
	row.fAttack = 1;	// ignored
	row.fRelease = 1;
	row.fLfoBeats = 4;	// a bar
	row.nLfoShape = ModRow::LFO_RampUp;
	row.fLfoPhase = 0.25;
	m.SetRows({row});
	ModSources	src;
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);	// no beat yet
	CHECK_EQ(m.GetRowLevel(0), 0.0);
	CHECK_EQ(out.aParam[MB::PARAM_LineWidth], 0.0);
	src.bBeat = true;
	src.fTempo = 120;
	src.fBeatPos = 5;	// a quarter into the second bar
	m.Step(src, 1.0 / 60, out);
	CHECK_NEAR(m.GetRowLevel(0), 0.5, 1e-12);	// 0.25 + 0.25 of the ramp
	CHECK_NEAR(out.aParam[MB::PARAM_LineWidth], 0.5, 1e-12);
	src.bBeat = false;	// the beat goes: half a second on at 120, 1/4 cycle
	m.Step(src, 0.5, out);
	CHECK_NEAR(m.GetRowLevel(0), 0.75, 1e-12);
	src.bBeat = true;	// an offset of 100 ms late is 0.2 beat at 120
	src.fBeatPos = 2;
	row.fOffset = 0.1;
	row.fLfoPhase = 0;
	row.nLfoShape = ModRow::LFO_Square;
	m.SetRows({row});
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(m.GetRowLevel(0), 1.0);	// 1.8 beats: in the first half
	src.fBeatPos = 2.1;	// 1.9 shifted: still the first half; 2.3 would be past
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(m.GetRowLevel(0), 1.0);
	src.fBeatPos = 2.3;
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(m.GetRowLevel(0), 0.0);
	m.SetBypass(true);
	m.Step(src, 1.0 / 60, out);
	CHECK_EQ(out.aParam[MB::PARAM_LineWidth], 0.0);
}

TEST(EngineLocksOscillators) {
	// a locked oscillator's value is the waveform at the beat's place as
	// the frame ends; unlocked, it carries on from there at the patch's rate
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	Patch::PARAM_ROW&	row = p.GetParamRow(MB::PARAM_LineWidth);
	row.fVal = 5;
	row.fAmp = 2;
	row.fFreq = 0.1;
	row.iWave = Oscillator::RAMP_UP;
	eng->OnSetPatch(p);
	RunFrames(*eng, 3);
	ModOutput	mod;
	for (double fCycle : {1.25, 1.6, 1.9, 1.05}) {
		mod.aOscFreq[MB::PARAM_LineWidth] = 2;
		mod.aOscCycle[MB::PARAM_LineWidth] = fCycle;
		eng->SetModulation(mod);
		RunFrames(*eng, 1);
		double	fPhase = fCycle - 1;
		CHECK_NEAR(eng->GetParamValues().fLineWidth, 5 + (fPhase * 2 - 1) * 2, 1e-9);
	}
	CHECK_EQ(eng->GetPatch().GetParamRow(MB::PARAM_LineWidth).fFreq, 0.1);	// the patch is unchanged
	eng->SetModulation(ModOutput());	// unlocked: from phase 0.05, at 0.1 Hz
	RunFrames(*eng, 1);
	double	fPhase = 0.05 + 0.1 / eng->GetFrameRate();
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 5 + (fPhase * 2 - 1) * 2, 1e-9);
}

TEST(ExtraOscillatorsLockToo) {
	// Mac (2026-12-08): a Frequency row on a Master control's, Hue's or a
	// global's oscillator locks it as a parameter's
	CHECK(ModRow::IsOscillatorLock(MB::TARGET_HueOsc, MB::PARAM_PROP_Freq));
	CHECK(ModRow::IsOscillatorLock(MB::TARGET_ZoomOsc, MB::PARAM_PROP_Freq));
	CHECK(!ModRow::IsOscillatorLock(MB::TARGET_ZoomOsc, MB::PARAM_PROP_Amp));
	CHECK(!ModRow::IsModulatable(MB::TARGET_ZoomOsc, MB::PARAM_PROP_Freq));	// moves no control
	ModRow	lock = MakeRow(ModSources::SRC_Bar, MB::TARGET_LineWidthGlobalOsc, 0, MB::PARAM_PROP_Freq);
	lock.fLfoBeats = 4;
	lock.fLfoPhase = 0.25;
	auto	aSync = ModRow::SyncsFromRows({lock});
	CHECK_EQ(aSync.size(), size_t(1));
	if (aSync.size() == 1)
		CHECK_EQ(aSync[0].iOscTarget, int(MB::TARGET_LineWidthGlobalOsc));
	Modulator	m;
	m.SetRows({lock});
	m.SetSyncs(aSync);
	ModSources	src;
	src.bBeat = true;
	src.fTempo = 120;
	src.fBeatPos = 5;
	ModOutput	out;
	m.Step(src, 1.0 / 60, out);
	int	i = MB::TARGET_LineWidthGlobalOsc - MB::TARGET_OSC_FIRST;
	CHECK_NEAR(out.aXOscFreq[i], 0.5, 1e-12);
	CHECK_NEAR(out.aXOscCycle[i], 1.5, 1e-12);
	CHECK_EQ(out.aOscFreq[MB::PARAM_LineWidth], 0.0);	// not the parameter's own
	// the engine: Hue's oscillator at the beat's place, then free again
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	p.SetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Wave, Oscillator::RAMP_UP);
	p.SetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Amp, 30);
	p.SetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Freq, 0.1);
	eng->OnSetPatch(p);
	RunFrames(*eng, 3);
	int	iHue = MB::TARGET_HueOsc - MB::TARGET_OSC_FIRST;
	ModOutput	mod;
	for (double fCycle : {1.25, 1.6, 1.9, 1.05}) {
		mod.aXOscFreq[iHue] = 2;
		mod.aXOscCycle[iHue] = fCycle;
		eng->SetModulation(mod);
		RunFrames(*eng, 1);
		CHECK_NEAR(eng->GetExtraOscOutput(Patch::OSC_Hue, 0), (fCycle - 1) * 2 - 1, 1e-9);
		CHECK_NEAR(eng->GetExtraOscFreq(Patch::OSC_Hue, 0), 2, 1e-12);
	}
	CHECK_EQ(eng->GetPatch().GetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Freq), 0.1);	// the patch is unchanged
	eng->SetModulation(ModOutput());	// unlocked: from phase 0.05, at 0.1 Hz
	RunFrames(*eng, 1);
	double	fPhase = 0.05 + 0.1 / eng->GetFrameRate();
	CHECK_NEAR(eng->GetExtraOscOutput(Patch::OSC_Hue, 0), fPhase * 2 - 1, 1e-9);
	CHECK_NEAR(eng->GetExtraOscFreq(Patch::OSC_Hue, 0), 0.1, 1e-12);
}

TEST(ExtraOscillatorAmplitudeModulates) {
	// Mac (2026-12-08): a row on an extra oscillator's Amplitude, in the
	// control's slider travel; it swings even from the patch's 0
	CHECK(ModRow::IsModulatable(MB::TARGET_HueOsc, MB::PARAM_PROP_Amp));
	CHECK(!ModRow::IsModulatable(MB::TARGET_HueOsc, MB::PARAM_PROP_Wave));
	ModRow	row = MakeRow(ModSources::SRC_Level, MB::TARGET_HueOsc, 0.5, MB::PARAM_PROP_Amp);
	Modulator	m;
	m.SetRows({row});
	ModSources	src;
	src.aValue[ModSources::SRC_Level] = 0.5;
	ModOutput	out;
	for (int i = 0; i < 200; i++)	// past the attack
		m.Step(src, 1.0 / 60, out);
	int	iHue = MB::TARGET_HueOsc - MB::TARGET_OSC_FIRST;
	CHECK(out.bActive);
	CHECK_NEAR(out.aXOscAmp[iHue], 0.25, 1e-6);
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	p.SetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Wave, Oscillator::RAMP_UP);
	p.SetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Freq, 0.5);	// amplitude 0
	eng->OnSetPatch(p);
	RunFrames(*eng, 3);
	CHECK_EQ(eng->GetExtraOscOutput(Patch::OSC_Hue, 0), 0.0);	// no swing
	ModOutput	mod;
	mod.bActive = true;
	mod.aXOscAmp[iHue] = 0.25;	// a quarter of the hue wheel: 90 degrees each way
	eng->SetModulation(mod);
	RunFrames(*eng, 2);
	CHECK_NEAR(eng->GetExtraOscAmp(Patch::OSC_Hue, 0), 90, 1e-9);
	CHECK(eng->GetExtraOscOutput(Patch::OSC_Hue, 0) != 0);
	CHECK_EQ(eng->GetPatch().GetOscProp(Patch::OSC_Hue, 0, MB::PARAM_PROP_Amp), 0.0);	// the patch is untouched
	// a Master control's: Zoom's slider travel, onto its own amplitude
	p.SetOscProp(Patch::OSC_Master, MB::MASTER_Zoom, MB::PARAM_PROP_Amp, 0.5);
	eng->OnSetPatch(p);
	ModOutput	mod2;
	mod2.bActive = true;
	mod2.aXOscAmp[MB::TARGET_ZoomOsc - MB::TARGET_OSC_FIRST] = 0.1;
	eng->SetModulation(mod2);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetExtraOscAmp(Patch::OSC_Master, MB::MASTER_Zoom),
		0.5 + 0.1 * (Controls::MasterDenorm01(MB::MASTER_Zoom, 1) - Controls::MasterDenorm01(MB::MASTER_Zoom, 0)), 1e-9);
	eng->SetModulation(ModOutput());
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetExtraOscAmp(Patch::OSC_Master, MB::MASTER_Zoom), 0.5);
}

// Bend

TEST(BendHoldsAndSpringsBack) {
	Bender	b;
	const double	dt = 1.0 / 120;
	auto	step = [&](int nFrames, double fTempo) {
		ModOutput	out;
		for (int i = 0; i < nFrames; i++) {
			out.Clear();
			b.Step(dt, fTempo, out);
		}
		return out;
	};
	b.Set(MB::TARGET_Speed, 0, 0, 0.25);	// nothing bent: nothing to bring back
	CHECK(!b.IsBending());
	CHECK(!step(1, 120).bActive);
	b.Set(MB::TARGET_Speed, 0, 0.4, 0);
	double	fFirst = step(1, 120).aMaster[MB::MASTER_Speed];
	CHECK(fFirst > 0 && fFirst < 0.4);	// smoothed, not a jump
	CHECK_EQ(step(240, 120).aMaster[MB::MASTER_Speed], 0.4);	// and held for as long as it's held
	// let go: a quarter beat at 120 BPM is 0.125 s, 15 frames, halfway at 7.5
	b.Set(MB::TARGET_Speed, 0, 0, 0.25);
	double	fPrev = 0.4;
	for (int i = 0; i < 14; i++) {
		double	f = step(1, 120).aMaster[MB::MASTER_Speed];
		CHECK(f < fPrev && f > 0);	// only ever nearer
		if (i == 6)
			CHECK(f > 0.2);
		if (i == 7)
			CHECK(f < 0.2);
		fPrev = f;
	}
	step(2, 120);
	CHECK(!b.IsBending());
	CHECK(!step(1, 120).bActive);
	// at 60 BPM it takes twice as long
	b.Set(MB::TARGET_Speed, 0, 0.4, 0);
	step(240, 60);
	b.Set(MB::TARGET_Speed, 0, 0, 0.25);
	step(28, 60);
	CHECK(b.IsBending());
	step(4, 60);
	CHECK(!b.IsBending());
	// the glide's length is the caller's (a setting): a whole beat at 120 BPM
	// is 60 frames
	b.Set(MB::TARGET_Speed, 0, 0.4, 0);
	step(240, 120);
	b.Set(MB::TARGET_Speed, 0, 0, 1);
	double	fHalf = step(30, 120).aMaster[MB::MASTER_Speed];
	CHECK(std::fabs(fHalf - 0.2) < 1e-6);	// halfway
	step(28, 120);
	CHECK(b.IsBending());
	step(4, 120);
	CHECK(!b.IsBending());
	// none: back at once, but for the smoothing
	b.Set(MB::TARGET_Speed, 0, 0.4, 0);
	step(240, 120);
	b.Set(MB::TARGET_Speed, 0, 0, 0);
	CHECK(step(12, 120).aMaster[MB::MASTER_Speed] < 0.01);
	step(48, 120);
	CHECK(!b.IsBending());
}

TEST(BendGlidesOutToo) {
	Bender	b;
	auto	step = [&](int nFrames) {
		ModOutput	out;
		for (int i = 0; i < nFrames; i++) {
			out.Clear();
			b.Step(1.0 / 120, 120, out);
		}
		return out.aMaster[MB::MASTER_Speed];
	};
	b.Set(MB::TARGET_Speed, 0, 0.4, 1);	// over a beat: 60 frames
	double	f = step(1);
	CHECK(f > 0 && f < 0.01);
	CHECK(std::fabs(step(29) - 0.2) < 1e-6);	// halfway
	// a swipe meanwhile moves where it ends, not when, and no jump
	b.Set(MB::TARGET_Speed, 0, 0.42, Bender::kKeepGlide);
	f = step(1);
	CHECK(f > 0.2 && f < 0.23);
	CHECK(step(27) < 0.42);
	CHECK(std::fabs(step(4) - 0.42) < 1e-6);
	// with no glide under way it's as 0: at once but for the smoothing
	b.Set(MB::TARGET_Speed, 0, 0.5, Bender::kKeepGlide);
	CHECK(step(12) > 0.49);
	// let go partway out: back from where it is
	b.Set(MB::TARGET_Speed, 0, 0, 0);
	step(120);
	CHECK(!b.IsBending());
	b.Set(MB::TARGET_Speed, 0, 0.4, 1);
	step(30);
	b.Set(MB::TARGET_Speed, 0, 0, 0.25);
	f = step(1);
	CHECK(f > 0.19 && f < 0.2);
	step(16);
	CHECK(!b.IsBending());
}

TEST(BendsOverlapAndAddToModulation) {
	// one on its way back while the next is held; a bend caught again before
	// it's home goes on from where it is; both on top of what rows add
	Bender	b;
	const double	dt = 1.0 / 120;
	ModOutput	out;
	b.Set(MB::PARAM_StarFactor, MB::PARAM_PROP_Val, 0.5, 0);
	for (int i = 0; i < 240; i++) {
		out.Clear();
		b.Step(dt, 120, out);
	}
	b.Set(MB::PARAM_StarFactor, MB::PARAM_PROP_Val, 0, 0.25);
	b.Set(MB::TARGET_Hue, 0, -0.25, 0);
	for (int i = 0; i < 7; i++) {
		out.Clear();
		out.Add(MB::TARGET_Hue, 0, 0.1);
		b.Step(dt, 120, out);
	}
	double	fMid = out.aParam[MB::PARAM_StarFactor];
	CHECK(fMid > 0.2 && fMid < 0.35);
	CHECK(out.fHue < 0);
	b.Set(MB::PARAM_StarFactor, MB::PARAM_PROP_Val, 0.5, 0);
	out.Clear();
	b.Step(dt, 120, out);
	CHECK(out.aParam[MB::PARAM_StarFactor] > fMid);
	for (int i = 0; i < 240; i++) {
		out.Clear();
		out.Add(MB::TARGET_Hue, 0, 0.1);
		b.Step(dt, 120, out);
	}
	CHECK_NEAR(out.fHue, -0.15, 1e-9);
	// a column no offset can move, and a target that isn't one: ignored
	b.Set(MB::PARAM_StarFactor, MB::PARAM_PROP_Freq, 0.5, 0);
	b.Set(-1, 0, 0.5, 0);
	out.Clear();
	b.Step(dt, 120, out);
	CHECK_EQ(out.aParam[MB::PARAM_StarFactor], 0.5);
}

TEST(BendLeavesThePatchAlone) {
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	eng->OnSetPatch(p);
	RunFrames(*eng, 2);
	double	fSpeed = eng->GetPatch().m_master.fSpeed;
	Bender	b;
	auto	run = [&](int nFrames) {
		for (int i = 0; i < nFrames; i++) {
			ModOutput	out;
			b.Step(1.0 / 60, 120, out);
			eng->SetModulation(out);
			RunFrames(*eng, 1);
		}
	};
	b.Set(MB::TARGET_Speed, 0, 0.2, 0);
	run(60);
	CHECK(eng->GetEffectiveMaster().fSpeed > fSpeed);
	CHECK_EQ(eng->GetPatch().m_master.fSpeed, fSpeed);
	b.Set(MB::TARGET_Speed, 0, 5, 0);	// not past the slider's end
	run(60);
	CHECK_NEAR(eng->GetEffectiveMaster().fSpeed, Controls::MasterDenorm01(MB::MASTER_Speed, 1), 1e-9);
	b.Set(MB::TARGET_Speed, 0, 0, 0.25);
	run(30);
	CHECK_EQ(eng->GetEffectiveMaster().fSpeed, fSpeed);
	CHECK(!eng->IsModulationActive());
}

// Engine

TEST(ZeroModulationIsBitIdentical) {
	// active modulation with every offset zero draws exactly what no
	// modulation draws, for the sample patches (oscillators, copies, mirror...)
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	std::vector<Patch>	aPatch;
	aPatch.push_back(StillPatch());
	if (fs::exists(dir)) {
		for (const auto& entry : fs::directory_iterator(dir)) {
			Patch	p;
			if (entry.path().extension() == ".whp" && p.Read(entry.path().string()))
				aPatch.push_back(p);
		}
	}
	ModOutput	zero;
	zero.bActive = true;
	int	nSame = 0;
	for (const Patch& p : aPatch) {
		// one after the other, not in turns: MakeEngine seeds the thread's
		// random numbers, which both would otherwise share, so a patch with
		// Origin Random (swirligig) jumped to different places
		RecordingRenderer	ra, rb;
		auto	a = MakeEngine();
		a->OnSetPatch(p);
		for (int i = 0; i < 90; i++)
			a->Draw(ra);
		auto	b = MakeEngine();
		b->OnSetPatch(p);
		for (int i = 0; i < 90; i++) {
			b->SetModulation(zero);
			b->Draw(rb);
		}
		nSame += SameCalls(ra, rb);
	}
	CHECK_EQ(nSame, static_cast<int>(aPatch.size()));
	std::printf("  %zu patches\n", aPatch.size());
}

TEST(ParamOffsetIsRenderOnly) {
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	eng->OnSetPatch(p);
	const int	RS = Patch::PARAM_RingSpacing;
	double	fBase = p.GetParamRow(RS).fVal;
	ModOutput	mod;
	mod.bActive = true;
	mod.aParam[RS] = 0.1;
	eng->SetModulation(mod);
	RunFrames(*eng, 2);
	CHECK_NEAR(eng->GetParamValues().a[RS], fBase + 0.1 * ValRange(RS), 1e-9);
	CHECK_EQ(eng->GetPatch().GetParamRow(RS).fVal, fBase);	// the patch is untouched
	Patch	out;
	eng->OnGetPatch(out);
	CHECK_EQ(out.GetParamRow(RS).fVal, fBase);
	eng->SetModulation(ModOutput());	// off: back to the patch's value exactly
	RunFrames(*eng, 2);
	CHECK_EQ(eng->GetParamValues().a[RS], fBase);
}

TEST(AmpOffsetWidensTheOscillatorsSwing) {
	// Amplitude offsets are in Val slider travel and scale the oscillator's
	// swing around the value; render-only, as the others
	const int	LW = Patch::PARAM_LineWidth, RG = Patch::PARAM_RingGrowth;
	Patch	p = StillPatch();
	for (int i : {LW, RG}) {
		Patch::PARAM_ROW&	row = p.GetParamRow(i);
		row.iWave = 1;	// sine
		row.fAmp = 2;
		row.fFreq = 0.7;
	}
	auto	a = MakeEngine();
	auto	b = MakeEngine();
	a->OnSetPatch(p);
	b->OnSetPatch(p);
	ModOutput	mod;
	mod.bActive = true;
	mod.aAmp[LW] = 0.1;
	mod.aAmp[RG] = -0.1;
	b->SetModulation(mod);
	const double	fLW = 0.1 * ValRange(LW), fRG = -0.1 * ValRange(RG);
	int	nChecked = 0;
	for (int i = 0; i < 120; i++) {
		RunFrames(*a, 1);
		RunFrames(*b, 1);
		double	fDevA = a->GetParamValues().a[LW] - p.GetParamRow(LW).fVal;
		double	fDevB = b->GetParamValues().a[LW] - p.GetParamRow(LW).fVal;
		if (std::fabs(fDevA) > 0.2) {	// the same phase in both: the swing scales by (amp + offset) / amp
			CHECK_NEAR(fDevB / fDevA, (2 + fLW) / 2, 1e-9);
			nChecked++;
		}
	}
	CHECK(nChecked > 20);
	// Ring Growth's swing too (it has its own path in TimerHook)
	double	fGrowA = a->GetParamValues().a[RG] - p.GetParamRow(RG).fVal;
	double	fGrowB = b->GetParamValues().a[RG] - p.GetParamRow(RG).fVal;
	if (std::fabs(fGrowA) > 0.05)
		CHECK_NEAR(fGrowB / fGrowA, (2 + fRG) / 2, 1e-9);
	CHECK_NEAR(b->GetAmpModulation(LW), fLW, 1e-12);
	CHECK_EQ(b->GetPatch().GetParamRow(LW).fAmp, 2.0);	// the patch is untouched
	b->SetModulation(ModOutput());
	RunFrames(*b, 1);
	CHECK_EQ(b->GetAmpModulation(LW), 0.0);
}

TEST(OffsetsStopAtTheSliderEnds) {
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	const int	LW = Patch::PARAM_LineWidth;
	const auto&	info = WhorldBase::GetParamInfo(LW);
	ModOutput	mod;
	mod.bActive = true;
	mod.aParam[LW] = 1;	// a whole slider up, from the middle
	p.GetParamRow(LW).fVal = (info.fMinVal + info.fMaxVal) / 2;
	eng->OnSetPatch(p);
	eng->SetModulation(mod);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetParamValues().a[LW], info.fMaxVal, 1e-9);
	// a patch value beyond the slider (typed in) isn't pulled back by an
	// offset in the same direction
	p.GetParamRow(LW).fVal = info.fMaxVal * 2;
	eng->OnSetPatch(p);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetParamValues().a[LW], info.fMaxVal * 2, 1e-9);
	mod.aParam[LW] = -3;	// down (rows can add up past a slider) stops at the bottom
	eng->SetModulation(mod);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetParamValues().a[LW], info.fMinVal, 1e-9);
}

TEST(GlobalOffsetIsAddedToTheDampedGlobal) {
	auto	eng = MakeEngine();
	eng->OnSetPatch(StillPatch());
	const int	PW = Patch::PARAM_Pinwheel;
	ModOutput	mod;
	mod.bActive = true;
	mod.aGlobal[PW] = 0.25;	// a quarter of -max to max
	eng->SetModulation(mod);
	RunFrames(*eng, 1);
	auto	snap = eng->OnCaptureSnapshot();
	CHECK_NEAR(snap->m_globRing.fPinwheel, 0.25 * 2 * WhorldBase::GetParamInfo(PW).fMaxVal, 1e-9);
	CHECK_EQ(eng->GetPatch().GetParamRow(PW).fGlobal, 0.0);
}

TEST(MasterOffsetsFollowTheSlider) {
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	eng->OnSetPatch(p);
	ModOutput	mod;
	mod.bActive = true;
	mod.aMaster[Patch::MASTER_Speed] = 0.1;
	mod.aMaster[Patch::MASTER_Damping] = -0.2;	// a logarithmic slider
	eng->SetModulation(mod);
	RunFrames(*eng, 1);
	double	fSpeed = Controls::MasterDenorm01(Patch::MASTER_Speed,
		Controls::MasterNorm01(Patch::MASTER_Speed, p.m_master.fSpeed) + 0.1);
	double	fDamping = Controls::MasterDenorm01(Patch::MASTER_Damping,
		Controls::MasterNorm01(Patch::MASTER_Damping, p.m_master.fDamping) - 0.2);
	CHECK_NEAR(eng->GetEffectiveMaster().fSpeed, fSpeed, 1e-9);
	CHECK_NEAR(eng->GetEffectiveMaster().fDamping, fDamping, 1e-9);
	CHECK_EQ(eng->GetPatch().m_master.fSpeed, p.m_master.fSpeed);
	// Speed scales ring growth, as the slider would
	const int	RG = Patch::PARAM_RingGrowth;
	CHECK_NEAR(eng->GetParamValues().a[RG], p.GetParamRow(RG).fVal * fSpeed, 1e-9);
	eng->SetModulation(ModOutput());
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetEffectiveMaster().fSpeed, p.m_master.fSpeed);
}

TEST(CopiesFollowTheirOffsetAndReturn) {
	// Copies take effect through their change handler; the offset turns
	// copying on (more distinct ring origins), and ending it turns it off
	Patch	p = StillPatch();
	p.m_master.fCopies = 1;
	p.m_master.fSpread = 100;
	auto	plain = MakeEngine();
	auto	eng = MakeEngine();
	plain->OnSetPatch(p);
	eng->OnSetPatch(p);
	ModOutput	mod;
	mod.bActive = true;
	mod.aMaster[Patch::MASTER_Copies] = 0.5;
	eng->SetModulation(mod);
	RunFrames(*plain, 60);
	RunFrames(*eng, 60);
	CHECK(Round(eng->GetEffectiveMaster().fCopies) > 1);
	auto	shifted = [](const WhorldEngine& e) {
		int	n = 0;
		for (const auto& ring : e.GetRings())
			n += ring.ptShift.x != 0 || ring.ptShift.y != 0;
		return n;
	};
	CHECK_EQ(shifted(*plain), 0);
	CHECK(shifted(*eng) > 0);
	eng->SetModulation(ModOutput());
	RunFrames(*eng, 1);
	CHECK_EQ(eng->GetEffectiveMaster().fCopies, 1.0);
}

TEST(HueZoomAndOriginOffsets) {
	auto	plain = MakeEngine();
	auto	eng = MakeEngine();
	Patch	p = StillPatch();
	plain->OnSetPatch(p);
	eng->OnSetPatch(p);
	ModOutput	mod;
	mod.bActive = true;
	mod.fHue = 0.25;	// 90 degrees
	mod.fOriginX = 0.1;	// a tenth of the view to the right
	mod.aMaster[Patch::MASTER_Zoom] = 0.1;
	eng->SetModulation(mod);
	RunFrames(*plain, 200);
	RunFrames(*eng, 200);
	double	fHueA = plain->GetRings().front().fHue;
	double	fHueB = eng->GetRings().front().fHue;
	CHECK_NEAR(std::fmod(fHueB - fHueA + 360, 360), 90, 1e-6);
	CHECK_NEAR(eng->GetOrigin().x, 0.6, 1e-3);	// damped toward its target
	CHECK_NEAR(eng->GetOrigin().y, 0.5, 1e-9);
	double	fZoom = eng->GetEffectiveMaster().fZoom;
	CHECK(fZoom > p.m_master.fZoom);
	CHECK_NEAR(eng->GetZoom(), fZoom, 1e-3);
	CHECK_EQ(eng->GetPatch().m_master.fZoom, p.m_master.fZoom);
	CHECK_EQ(eng->GetPatch().m_main.dptOrigin.x, p.m_main.dptOrigin.x);
}

int main() { return RunAllTests(); }

// Mac addition (2026-12-28): oscillators the patch itself locks to the beat
// (Patch::GetOscBeats), with no Modulation row
TEST(PatchLocksOscillatorsToTheBeat) {
	auto	eng = MakeEngine();
	const double	kBeat = 2.0 / eng->GetFrameRate();	// beats a frame at 120 BPM
	const int	LW = MB::PARAM_LineWidth;
	Patch	p = StillPatch();
	Patch::PARAM_ROW&	row = p.GetParamRow(LW);
	row.fVal = 10;
	row.fAmp = 2;
	row.fFreq = 0.5;
	row.iWave = Oscillator::SINE;
	p.SetOscBeats(Patch::OSC_Param, LW, 4);
	p.m_aMasterOsc[Patch::MASTER_Zoom] = {Oscillator::SQUARE, 0.2, 1, 0.5};
	p.SetOscBeats(Patch::OSC_Master, Patch::MASTER_Zoom, 2);
	double	fPos = 0;
	ModOutput	mod;
	mod.bBeat = true;
	mod.fTempo = 120;
	auto	At = [&](double f) {	// a frame that ends at beat f
		fPos = f;
		mod.fBeatPos = f;
		eng->SetModulation(mod);
		RunFrames(*eng, 1);
	};
	auto	Go = [&](int nFrames) {
		for (int i = 0; i < nFrames; i++)
			At(fPos + kBeat);
	};
	// no beat known: the patch's frequency
	eng->OnSetPatch(p);
	RunFrames(*eng, 3);
	CHECK_NEAR(eng->GetOscillatorFreq(LW), 0.5, 1e-12);
	// a patch loaded with the beat known starts on it: the top on the one
	At(8 - kBeat);
	eng->OnSetPatch(p);
	At(8);
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 12, 1e-9);
	CHECK_EQ(eng->GetExtraOscOutput(Patch::OSC_Master, Patch::MASTER_Zoom), 1.0);
	Go(static_cast<int>(std::lround(2 / kBeat)));	// two beats on: the bottom
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 8, 1e-6);
	At(fPos + 1e-6);
	CHECK_EQ(eng->GetExtraOscOutput(Patch::OSC_Master, Patch::MASTER_Zoom), 1.0);	// its own cycle is 2 beats
	CHECK_NEAR(eng->GetExtraOscFreq(Patch::OSC_Master, Patch::MASTER_Zoom), 1, 1e-12);
	// the tempo changes: its frequency follows, and the place in the cycle
	mod.fTempo = 60;
	At(fPos + kBeat / 2);
	CHECK_NEAR(eng->GetOscillatorFreq(LW), 0.25, 1e-12);
	mod.fTempo = 120;
	Go(5);
	// a jump of the beat, a new length and a new waveform: it glides there,
	// never jumping, and is on the beat a beat later
	const double	fOneFrame = kBeat / 4;	// cycles, of 4 beats
	auto	Glides = [&](double fJump, double fMostCycles, double fTop) {
		double	fWas = eng->GetParamValues().fLineWidth;
		fPos += fJump;
		double	fMost = 0;
		for (int i = 0; i < static_cast<int>(std::lround(1 / kBeat)) + 2; i++) {
			Go(1);
			double	f = eng->GetParamValues().fLineWidth;
			fMost = std::max(fMost, std::fabs(f - fWas));
			fWas = f;
		}
		CHECK(fMost < fMostCycles * 2 * 3.1416 * 2 + 1e-9);	// a sine's steepest
		double	fBeats = eng->GetPatch().GetOscBeats(Patch::OSC_Param, LW);
		CHECK_NEAR(fWas, 10 + 2 * std::sin((fPos / fBeats + fTop) * 2 * 3.14159265358979), 1e-6);
	};
	Glides(1.5, fOneFrame + 0.5 * kBeat, 0.25);
	eng->OnSetOscBeats(Patch::OSC_Param, LW, 8, 0.25);
	Glides(0, fOneFrame + 0.5 * kBeat, 0.25);
	CHECK_NEAR(eng->GetOscillatorFreq(LW), 0.25, 1e-12);
	// Random Phase: straight back on the beat
	eng->OnRandomPhase();
	Go(1);
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 10 + 2 * std::sin((fPos / 8 + 0.25) * 2 * 3.14159265358979), 1e-6);
	// a Modulation row's lock wins while there is one
	mod.aOscFreq[LW] = 3;
	mod.aOscCycle[LW] = 1;
	Go(1);
	CHECK_NEAR(eng->GetOscillatorFreq(LW), 3, 1e-12);
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 10, 1e-9);
	mod.aOscFreq[LW] = 0;
	Glides(0, fOneFrame + 0.5 * kBeat, 0.25);
	// the beat goes: on at the last tempo
	eng->SetModulation(ModOutput());
	RunFrames(*eng, 30);
	fPos += 30 * kBeat;
	CHECK_NEAR(eng->GetParamValues().fLineWidth, 10 + 2 * std::sin((fPos / 8 + 0.25) * 2 * 3.14159265358979), 1e-6);
	// a frequency set (MIDI, OSC, a box) unlocks it, from where it is
	double	fWas = eng->GetParamValues().fLineWidth;
	eng->OnSetFrequency(LW, 0.1);
	CHECK_EQ(eng->GetPatch().GetOscBeats(Patch::OSC_Param, LW), 0.0);
	RunFrames(*eng, 1);
	CHECK(std::fabs(eng->GetParamValues().fLineWidth - fWas) < 0.05);
	CHECK_NEAR(eng->GetOscillatorFreq(LW), 0.1, 1e-12);
	eng->OnSetOscProp(Patch::OSC_Master, Patch::MASTER_Zoom, Patch::PARAM_PROP_Freq, 0.3);
	RunFrames(*eng, 1);
	CHECK_NEAR(eng->GetExtraOscFreq(Patch::OSC_Master, Patch::MASTER_Zoom), 0.3, 1e-12);
}
