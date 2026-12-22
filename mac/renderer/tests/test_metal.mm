// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Metal renderer tests (PORT_PLAN Phase 8, task 3), in coverage mode, as the
// app draws:
//   - the Windows golden images, as test_golden does for Core Graphics;
//   - every sample patch over several frames, against Core Graphics drawing
//     the same frames, with antialiasing on (where both follow Direct2D
//     closely), off (the patches' own setting) and mirrored.
// Skipped, with a message, where this Mac has no Apple GPU.
// WHORLD_METAL_REPORT=1 prints every comparison.

#include "ImageCompare.h"
#include "MetalRenderer.h"
#include "RenderJobs.h"
#include "TestHarness.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <string>
#include <vector>

using namespace whorld;
namespace fs = std::filesystem;

namespace {

// as test_golden
const int		kThreshold = 32;
const double	kMaxFracOver = 0.01;
const double	kMaxMeanAbs = 1.5;

// Metal against Core Graphics on the same frames. Antialiased, they agree
// well within the golden tolerance (worst when written: bloom_cvx, mean 0.49;
// 0.14% over), so it's the bound. Aliased, both draw by Direct2D's
// pixel-center rule (CGBitmapRenderer through AliasedRaster), and agree
// closer still (worst when written: mean 0.04, 0.009% over); before that,
// Core Graphics' own aliased rasterizer differed on up to 11% of pixels.
const double	kAAMaxFracOver = kMaxFracOver;
const double	kAAMaxMeanAbs = kMaxMeanAbs;
// Oil Sheen draws hundreds of 1-pixel antialiased rings about a pixel
// apart (its Line Width is below 1, drawn at 1 since lines have a 1-pixel
// floor): their moiré magnifies the small difference between Core
// Graphics' exact coverage and Metal's sampled coverage, to 1.42% over
// (mean 0.80) when written, with both pictures alike to the eye. Aliased,
// it agrees as closely as the rest.
const char	*kMoirePatch = "oil sheen_cvx";
const double	kMoireMaxFracOver = 0.02;
const double	kAliasedMaxFracOver = 0.001;
const double	kAliasedMaxMeanAbs = 0.25;

const IntSize	kSize = {1024, 768};
const int		kFrames[] = {40, 160};	// frames compared; the last one ends the run

bool	g_bReport = std::getenv("WHORLD_METAL_REPORT") != nullptr;

fs::path OutDir()
{
	fs::path	dir = fs::temp_directory_path() / "whorld_metal";
	fs::create_directories(dir);
	return dir;
}

ImageRGBA MetalImage(MetalRenderer& r)
{
	std::vector<uint8_t>	px;
	size_t	nStride = 0;
	r.ReadPixels(px, nStride);
	return FromBGRA(px.data(), r.GetPixelWidth(), r.GetPixelHeight(), nStride);
}

ImageRGBA CoreGraphicsImage(CGBitmapRenderer& r)
{
	return FromBGRA(r.GetPixels(), r.GetPixelWidth(), r.GetPixelHeight(), r.GetStride());
}

bool MetalAvailable()
{
	static const bool	b = MetalRenderer::IsCoverageModeSupported();
	if (!b)
		std::printf("  skipped: no Apple GPU (Metal coverage mode needs one)\n");
	return b;
}

// Sends every call to two renderers, so both draw the same frame
class TeeRenderer : public IRenderer {
public:
	TeeRenderer(IRenderer& a, IRenderer& b) : m_a(a), m_b(b) {}
	void	SetAntialiasing(bool b) override { m_a.SetAntialiasing(b); m_b.SetAntialiasing(b); }
	void	Clear(const ColorF& c) override { m_a.Clear(c); m_b.Clear(c); }
	void	BeginPath() override { m_a.BeginPath(); m_b.BeginPath(); }
	void	AddFigure(const PointF* p, int n, bool bCurved, bool bClosed) override
	{
		m_a.AddFigure(p, n, bCurved, bClosed);
		m_b.AddFigure(p, n, bCurved, bClosed);
	}
	void	EndPath() override { m_a.EndPath(); m_b.EndPath(); }
	void	FillPath(const ColorF& c) override { m_a.FillPath(c); m_b.FillPath(c); }
	void	StrokePath(const ColorF& c, float w) override { m_a.StrokePath(c, w); m_b.StrokePath(c, w); }
	void	FillRect(const RectF& r, const ColorF& c) override { m_a.FillRect(r, c); m_b.FillRect(r, c); }
	bool	BeginQuadMirror() override
	{
		bool	a = m_a.BeginQuadMirror();
		bool	b = m_b.BeginQuadMirror();
		return a && b;
	}
	bool	EndQuadMirror() override
	{
		bool	a = m_a.EndQuadMirror();
		bool	b = m_b.EndQuadMirror();
		return a && b;
	}

private:
	IRenderer&	m_a;
	IRenderer&	m_b;
};

// Draws as the one it wraps, but without XOR mode: Windows Whorld V2
// ignores the X-Ray bit, so frames compared with its images (fish eye's
// rings have it) draw those rings normally
class NoXorRenderer : public IRenderer {
public:
	explicit NoXorRenderer(IRenderer& r) : m_r(r) {}
	void	SetAntialiasing(bool b) override { m_r.SetAntialiasing(b); }
	void	Clear(const ColorF& c) override { m_r.Clear(c); }
	void	BeginPath() override { m_r.BeginPath(); }
	void	AddFigure(const PointF* p, int n, bool bCurved, bool bClosed) override { m_r.AddFigure(p, n, bCurved, bClosed); }
	void	EndPath() override { m_r.EndPath(); }
	void	FillPath(const ColorF& c) override { m_r.FillPath(c); }
	void	StrokePath(const ColorF& c, float w) override { m_r.StrokePath(c, w); }
	void	FillRect(const RectF& r, const ColorF& c) override { m_r.FillRect(r, c); }
	bool	BeginQuadMirror() override { return m_r.BeginQuadMirror(); }
	bool	EndQuadMirror() override { return m_r.EndQuadMirror(); }

private:
	IRenderer&	m_r;
};

// draws nothing, so the engine runs between the compared frames cheaply
class NullRenderer : public IRenderer {
public:
	void	SetAntialiasing(bool) override {}
	void	Clear(const ColorF&) override {}
	void	BeginPath() override {}
	void	AddFigure(const PointF*, int, bool, bool) override {}
	void	EndPath() override {}
	void	FillPath(const ColorF&) override {}
	void	StrokePath(const ColorF&, float) override {}
	void	FillRect(const RectF&, const ColorF&) override {}
	bool	BeginQuadMirror() override { return true; }
	bool	EndQuadMirror() override { return true; }
};

void SetMainBool(WhorldEngine& eng, int iProp, bool b)
{
	WhorldEngine::VARIANT_PROP	prop{};
	prop.boolVal = b;
	eng.OnSetMainProp(iProp, prop);
}

// All the sample patches; in a Debug build every third, since the engine
// runs about 20 times slower there (all: 90 s; optimized: 6 s)
std::vector<fs::path> SamplePatches()
{
	std::vector<fs::path>	a;
	for (const auto& e : fs::directory_iterator(fs::path(WHORLD_TESTDATA_DIR) / "patches")) {
		if (e.path().extension() == ".whp")
			a.push_back(e.path());
	}
	std::sort(a.begin(), a.end());
#ifndef NDEBUG
	std::vector<fs::path>	b;
	for (size_t i = 0; i < a.size(); i += 3)
		b.push_back(a[i]);
	a.swap(b);
#endif
	return a;
}

enum Mode { AA_ON, AA_OFF, MIRRORED, MIRRORED_ALIASED };

struct Worst {
	double	fMean = 0, fFrac = 0;
	std::string	sMean, sFrac;
	int		nCompared = 0;
	void	Add(const ImageDiff& d, const std::string& s)
	{
		if (d.fMeanAbs > fMean) { fMean = d.fMeanAbs; sMean = s; }
		if (d.fFracOver > fFrac) { fFrac = d.fFracOver; sFrac = s; }
		nCompared++;
	}
};

// Run each sample patch from a fresh engine and compare Metal with Core
// Graphics on the chosen frames. Core Graphics draws immediately, the
// simplest exact reference (its deferred mode, drawing bands on many
// threads, wasn't repeatable on antialiased frames; PORT_PLAN Phase 8,
// "Core Graphics in parallel").
void ComparePatches(Mode mode, double fMaxMean, double fMaxFrac)
{
	if (!MetalAvailable())
		return;
	const char	*sMode = mode == AA_ON ? "antialiased" : mode == AA_OFF ? "aliased"
		: mode == MIRRORED ? "mirrored, antialiased" : "mirrored, aliased";
	MetalRenderer	mr(kSize.cx, kSize.cy, 1, 0);
	CGBitmapRenderer	cg(kSize.cx, kSize.cy, 1);
	CHECK(mr.IsValid() && cg.IsValid());
	if (!mr.IsValid() || !cg.IsValid())
		return;
	TeeRenderer	tee(cg, mr);
	NullRenderer	null;
	Worst	worst;
	int	nLast = kFrames[std::size(kFrames) - 1];
	for (const fs::path& path : SamplePatches()) {
		std::string	name = path.stem().string(), err;
		Patch	patch;
		CHECK(patch.Read(path.string(), &err));
		WhorldEngine	eng;
		eng.SetFrameRate(60);
		eng.OnResize(cg.GetSizeDIPs());
		eng.OnSetPatch(patch);
		if (mode == AA_ON || mode == MIRRORED)
			SetMainBool(eng, WhorldBase::MAIN_Antialiasing, true);
		if (mode == MIRRORED || mode == MIRRORED_ALIASED)
			SetMainBool(eng, WhorldBase::MAIN_Mirror, true);
		size_t	iNext = 0;
		for (int i = 0; i <= nLast; i++) {
			if (i != kFrames[iNext]) {
				eng.Draw(null);
				continue;
			}
			iNext++;
			cg.BeginFrame();
			mr.BeginFrame();
			eng.Draw(tee);
			cg.EndFrame();
			mr.EndFrame();
			mr.WaitUntilDone();
			ImageRGBA	a = CoreGraphicsImage(cg), b = MetalImage(mr), diff;
			ImageDiff	d = CompareImages(a, b, kThreshold, &diff);
			char	label[256];
			std::snprintf(label, sizeof(label), "%s, frame %d", name.c_str(), i);
			worst.Add(d, label);
			double	fFracLimit = fMaxFrac;
			if (name == kMoirePatch && (mode == AA_ON || mode == MIRRORED))
				fFracLimit = std::max(fMaxFrac, kMoireMaxFracOver);
			bool	bPass = d.bSameSize && d.fMeanAbs <= fMaxMean && d.fFracOver <= fFracLimit;
			if (g_bReport || !bPass)
				std::printf("  %-36s mean %.3f, %.3f%% over %d %s\n", label, d.fMeanAbs,
					d.fFracOver * 100, kThreshold, bPass ? "ok" : "FAIL");
			if (!bPass) {
				std::string	base = (OutDir() / (name + "-" + std::to_string(i) + "-" + std::to_string(mode))).string();
				SaveImageRGBA(base + "-cg.png", a);
				SaveImageRGBA(base + "-metal.png", b);
				SaveImageRGBA(base + "-diff.png", diff);
				std::fprintf(stderr, "  images: %s-{cg,metal,diff}.png\n", base.c_str());
			}
			CHECK(bPass);
		}
	}
	std::printf("  %d frames compared with Core Graphics (%s); worst mean %.3f (%s), worst %.3f%% over (%s)\n",
		worst.nCompared, sMode, worst.fMean, worst.sMean.c_str(), worst.fFrac * 100, worst.sFrac.c_str());
	CHECK(worst.nCompared > 0);
}

} // namespace

// As test_golden: each snapshot exported as Windows "Snapshot > Export All"
// does (antialiased), against the PNG Windows Whorld exported
TEST(MetalGoldenSnapshots) {
	if (!MetalAvailable())
		return;
	fs::path	dirSnap = fs::path(WHORLD_TESTDATA_DIR) / "snapshots";
	fs::path	dirGold = fs::path(WHORLD_TESTDATA_DIR) / "golden";
	int	nCompared = 0;
	for (const auto& entry : fs::directory_iterator(dirSnap)) {
		if (entry.path().extension() != ".whs")
			continue;
		std::string	name = entry.path().stem().string(), err;
		fs::path	pathGold = dirGold / (name + ".png");
		if (!fs::exists(pathGold))
			continue;
		auto	pSnap = Snapshot::Read(entry.path().string(), &err);
		CHECK(pSnap != nullptr);
		if (!pSnap)
			continue;
		SnapshotExportOptions	opts;
		opts.bLineWidthFloor = false;	// as Windows draws it
		WhorldEngine	eng;
		IntSize	sz = PrepareSnapshotExport(eng, *pSnap, opts);
		MetalRenderer	mr(sz.cx, sz.cy, 1, 0);
		CHECK(mr.IsValid());
		if (!mr.IsValid())
			continue;
		mr.BeginFrame();
		NoXorRenderer	noXor(mr);	// as Windows V2 draws it
		eng.DrawCapture(noXor, opts.nFlags, opts.szImage);
		mr.EndFrame();
		mr.WaitUntilDone();
		ImageRGBA	gold, mine = MetalImage(mr);
		CHECK(LoadImageRGBA(pathGold.string(), gold, &err));
		bool	bMirror = pSnap->m_drawState.bMirror;
		if (bMirror) {
			// Windows' mirrored exports are only good in the upper-left
			// quadrant (upstream bug, see test_golden); the whole mirrored
			// image is checked against Core Graphics below
			auto	pCG = RenderSnapshotExport(*pSnap, opts);
			CHECK(pCG != nullptr);
			if (pCG) {
				ImageDiff	dc = CompareImages(CoreGraphicsImage(*pCG), mine, kThreshold);
				bool	bPass = dc.bSameSize && dc.fMeanAbs <= kAAMaxMeanAbs && dc.fFracOver <= kAAMaxFracOver;
				std::printf("  %-28s mean %.3f, %.3f%% over %d against Core Graphics, whole image %s\n",
					name.c_str(), dc.fMeanAbs, dc.fFracOver * 100, kThreshold, bPass ? "ok" : "FAIL");
				CHECK(bPass);
			}
			gold = CropImage(gold, 0, 0, gold.nWidth / 2, gold.nHeight / 2);
			mine = CropImage(mine, 0, 0, mine.nWidth / 2, mine.nHeight / 2);
		}
		ImageRGBA	diff;
		ImageDiff	d = CompareImages(gold, mine, kThreshold, &diff);
		bool	bPass = d.bSameSize && d.fFracOver <= kMaxFracOver && d.fMeanAbs <= kMaxMeanAbs;
		std::printf("  %-28s mean %.3f, %.3f%% over %d%s %s\n", name.c_str(), d.fMeanAbs,
			d.fFracOver * 100, kThreshold, bMirror ? " (UL quadrant)" : "", bPass ? "ok" : "FAIL");
		if (!bPass) {
			fs::path	pathOut = OutDir() / (name + ".png"), pathDiff = OutDir() / (name + "-diff.png");
			SaveImageRGBA(pathOut.string(), mine);
			SaveImageRGBA(pathDiff.string(), diff);
			std::fprintf(stderr, "  output: %s\n  diff:   %s\n", pathOut.string().c_str(),
				pathDiff.string().c_str());
		}
		CHECK(bPass);
		nCompared++;
	}
	std::printf("  %d snapshots compared with Windows golden images (Metal, coverage mode)\n", nCompared);
	CHECK(nCompared > 0);
}

// Windows Whorld's window showing a snapshot, full screen, with
// antialiasing off ("<name>.png") and on ("<name>-aa.png"): the only
// reference for aliased frames, since Windows' exports always antialias.
// Each snapshot is drawn as the window shows it, at the screenshot's size.
// Both renderers draw aliased frames by Windows' rule (pixel centers);
// Core Graphics is shown here and checked in test_golden.
TEST(MetalMatchesWindowsScreenshots) {
	if (!MetalAvailable())
		return;
	fs::path	dirShot = fs::path(WHORLD_TESTDATA_DIR) / "screenshots";
	fs::path	dirSnap = fs::path(WHORLD_TESTDATA_DIR) / "snapshots";
	int	nCompared = 0;
	for (const auto& entry : fs::directory_iterator(dirShot)) {
		if (entry.path().extension() != ".png")
			continue;
		std::string	stem = entry.path().stem().string(), err;
		bool	bAA = stem.size() > 3 && stem.compare(stem.size() - 3, 3, "-aa") == 0;
		std::string	name = bAA ? stem.substr(0, stem.size() - 3) : stem;
		auto	pSnap = Snapshot::Read((dirSnap / (name + ".whs")).string(), &err);
		CHECK(pSnap != nullptr);
		if (!pSnap)
			continue;
		ImageRGBA	shot;
		CHECK(LoadImageRGBA(entry.path().string(), shot, &err));
		if (shot.nWidth <= 0)
			continue;
		WhorldEngine	eng;	// CWhorldDraw::SetSnapshot, in a full-screen view
		eng.SetLineWidthFloor(false);	// as Windows draws it
		eng.OnResize(SizeF{float(shot.nWidth), float(shot.nHeight)});
		eng.OnDisplaySnapshot(*pSnap);
		SetMainBool(eng, WhorldBase::MAIN_Antialiasing, bAA);
		MetalRenderer	mr(shot.nWidth, shot.nHeight, 1, 0);
		CGBitmapRenderer	cg(shot.nWidth, shot.nHeight, 1);
		CHECK(mr.IsValid() && cg.IsValid());
		if (!mr.IsValid() || !cg.IsValid())
			continue;
		TeeRenderer	tee(cg, mr);
		cg.BeginFrame();
		mr.BeginFrame();
		eng.Draw(tee);
		cg.EndFrame();
		mr.EndFrame();
		mr.WaitUntilDone();
		ImageRGBA	mine = MetalImage(mr), diff;
		ImageDiff	d = CompareImages(shot, mine, kThreshold, &diff);
		ImageDiff	dc = CompareImages(shot, CoreGraphicsImage(cg), kThreshold);
		// measured: aliased mean 0.002, 0.001% over; antialiased 0.33, 0.027%
		double	fMaxMean = bAA ? kAAMaxMeanAbs : 0.1, fMaxFrac = bAA ? kAAMaxFracOver : 0.0005;
		bool	bPass = d.bSameSize && d.fMeanAbs <= fMaxMean && d.fFracOver <= fMaxFrac;
		std::printf("  %-36s mean %.3f, %.3f%% over %d %s (Core Graphics: mean %.3f, %.3f%%)\n",
			stem.c_str(), d.fMeanAbs, d.fFracOver * 100, kThreshold, bPass ? "ok" : "FAIL",
			dc.fMeanAbs, dc.fFracOver * 100);
		if (!bPass) {
			fs::path	pathOut = OutDir() / (stem + ".png"), pathDiff = OutDir() / (stem + "-diff.png");
			SaveImageRGBA(pathOut.string(), mine);
			SaveImageRGBA(pathDiff.string(), diff);
			std::fprintf(stderr, "  output: %s\n  diff:   %s\n", pathOut.string().c_str(),
				pathDiff.string().c_str());
		}
		CHECK(bPass);
		nCompared++;
	}
	std::printf("  %d Windows screenshots compared (Metal, coverage mode)\n", nCompared);
	CHECK(nCompared > 0);
}

// Letterbox bars (FillRect): snapshots exported wider and taller than they
// were taken, so bars are drawn left and right, then above and below
TEST(MetalLetterboxMatchesCoreGraphics) {
	if (!MetalAvailable())
		return;
	std::string	err;
	auto	pSnap = Snapshot::Read((fs::path(WHORLD_TESTDATA_DIR) / "snapshots" / "yin yang_cvx.whs").string(), &err);
	CHECK(pSnap != nullptr);
	if (!pSnap)
		return;
	for (IntSize sz : {IntSize{1600, 600}, IntSize{600, 1000}}) {
		SnapshotExportOptions	opts;
		opts.szImage = sz;
		auto	pCG = RenderSnapshotExport(*pSnap, opts);
		CHECK(pCG != nullptr);
		WhorldEngine	eng;
		IntSize	szCap = PrepareSnapshotExport(eng, *pSnap, opts);
		MetalRenderer	mr(szCap.cx, szCap.cy, 1, 0);
		CHECK(mr.IsValid());
		if (!pCG || !mr.IsValid())
			continue;
		mr.BeginFrame();
		eng.DrawCapture(mr, opts.nFlags, opts.szImage);
		mr.EndFrame();
		mr.WaitUntilDone();
		ImageRGBA	cg = CoreGraphicsImage(*pCG), mine = MetalImage(mr);
		// the bars are there: the middle of each outer edge is black
		bool	bWide = sz.cx * 3 > sz.cy * 4;
		int	x = bWide ? 1 : mine.nWidth / 2, y = bWide ? mine.nHeight / 2 : 1;
		const uint8_t	*p = &mine.aPixel[(static_cast<size_t>(y) * mine.nWidth + x) * 4];
		CHECK(p[0] == 0 && p[1] == 0 && p[2] == 0);
		ImageDiff	d = CompareImages(cg, mine, kThreshold);
		bool	bPass = d.bSameSize && d.fMeanAbs <= kAAMaxMeanAbs && d.fFracOver <= kAAMaxFracOver;
		std::printf("  letterboxed %dx%d: mean %.3f, %.3f%% over %d against Core Graphics %s\n", sz.cx, sz.cy,
			d.fMeanAbs, d.fFracOver * 100, kThreshold, bPass ? "ok" : "FAIL");
		CHECK(bPass);
	}
}

// Settings > Rendering > Curve quality: the default tolerance (High, 0.1 px)
// draws exactly as before; the lowest (1 px) changes little, on a patch
// of large curved rings
TEST(CurveToleranceOnlyCoarsensCurves) {
	if (!MetalAvailable())
		return;
	std::string	err;
	Patch	patch;
	CHECK(patch.Read((fs::path(WHORLD_TESTDATA_DIR) / "patches" / "typhoon_cvx.whp").string(), &err));
	auto	Draw = [&](bool bMetal, bool bAA, float fTol) {	// frame 160, as the sweeps
		WhorldEngine	eng;
		eng.SetFrameRate(60);
		eng.OnResize(SizeF{float(kSize.cx), float(kSize.cy)});
		eng.OnSetPatch(patch);
		SetMainBool(eng, WhorldBase::MAIN_Antialiasing, bAA);
		NullRenderer	null;
		for (int i = 0; i < 160; i++)
			eng.Draw(null);
		if (bMetal) {
			MetalRenderer	mr(kSize.cx, kSize.cy, 1, 0);
			if (fTol > 0)
				mr.SetTolerance(fTol);
			mr.BeginFrame();
			eng.Draw(mr);
			mr.EndFrame();
			mr.WaitUntilDone();
			return MetalImage(mr);
		}
		CGBitmapRenderer	cg(kSize.cx, kSize.cy, 1);
		if (fTol > 0)
			cg.SetTolerance(fTol);
		cg.BeginFrame();
		eng.Draw(cg);
		cg.EndFrame();
		return CoreGraphicsImage(cg);
	};
	for (bool bMetal : {true, false}) {
		bool	bAA = bMetal;	// Metal antialiased; Core Graphics aliased (its own flattening)
		ImageRGBA	def = Draw(bMetal, bAA, 0), high = Draw(bMetal, bAA, 0.1f), low = Draw(bMetal, bAA, 1);
		ImageDiff	dSame = CompareImages(def, high, kThreshold), dLow = CompareImages(def, low, kThreshold);
		std::printf("  %s: default vs 0.1 px mean %.3f; vs 1 px mean %.3f, %.3f%% over %d\n",
			bMetal ? "Metal, antialiased" : "Core Graphics, aliased", dSame.fMeanAbs, dLow.fMeanAbs,
			dLow.fFracOver * 100, kThreshold);
		CHECK_EQ(dSame.nMaxDiff, 0);	// High is the default, exactly
		CHECK(dLow.fMeanAbs > 0);	// Low does flatten more coarsely
		CHECK(dLow.fMeanAbs < 2.0 && dLow.fFracOver < 0.02);	// but only a little
	}
}

// Automatic quality's antialiasing override: an antialiased patch drawn as
// one saved without it, switched between frames of one renderer
TEST(MetalAntialiasingNotAllowed) {
	if (!MetalAvailable())
		return;
	std::string	err;
	Patch	patch;
	CHECK(patch.Read((fs::path(WHORLD_TESTDATA_DIR) / "patches" / "typhoon_cvx.whp").string(), &err));
	WhorldEngine	eng;
	eng.SetFrameRate(60);
	eng.OnResize(SizeF{float(kSize.cx), float(kSize.cy)});
	eng.OnSetPatch(patch);
	NullRenderer	null;
	for (int i = 0; i < 160; i++)
		eng.Draw(null);
	eng.OnSetPause(true);	// the same frame each draw
	MetalRenderer	mr(kSize.cx, kSize.cy, 1, 0);
	auto	Frame = [&](bool bAA, bool bAllowed) {
		SetMainBool(eng, WhorldBase::MAIN_Antialiasing, bAA);
		mr.SetAntialiasingAllowed(bAllowed);
		mr.BeginFrame();
		eng.Draw(mr);
		mr.EndFrame();
		mr.WaitUntilDone();
		return MetalImage(mr);
	};
	ImageRGBA	on = Frame(true, true), off = Frame(false, true), forced = Frame(true, false), back = Frame(true, true);
	CHECK_EQ(CompareImages(off, forced, 0).nMaxDiff, 0);
	CHECK_EQ(CompareImages(on, back, 0).nMaxDiff, 0);
	CHECK(CompareImages(on, off, 0).nMaxDiff > 0);
}

// Resize (2026-12-08: automatic quality's render scale steps made a new
// renderer, a hitch of up to 94 ms): a renderer resized draws exactly what a
// new one at that size does, smaller and back, aliased and antialiased,
// mirrored too.
TEST(MetalResizeMatchesANewRenderer) {
	if (!MetalAvailable())
		return;
	std::string	err;
	Patch	patch;
	CHECK(patch.Read((fs::path(WHORLD_TESTDATA_DIR) / "patches" / "typhoon_cvx.whp").string(), &err));
	const int	w = kSize.cx, h = kSize.cy;
	auto	Engine = [&](bool bAA, bool bMirror, std::unique_ptr<WhorldEngine>& eng) {
		eng = std::make_unique<WhorldEngine>();
		eng->SetFrameRate(60);
		eng->OnResize(SizeF{float(w), float(h)});
		eng->OnSetPatch(patch);
		SetMainBool(*eng, WhorldBase::MAIN_Antialiasing, bAA);
		SetMainBool(*eng, WhorldBase::MAIN_Mirror, bMirror);
		NullRenderer	null;
		for (int i = 0; i < 160; i++)
			eng->Draw(null);
		eng->OnSetPause(true);	// the same frame each draw
	};
	auto	Frame = [](WhorldEngine& eng, MetalRenderer& mr) {
		mr.BeginFrame();
		eng.Draw(mr);
		mr.EndFrame();
		mr.WaitUntilDone();
		return MetalImage(mr);
	};
	for (bool bAA : {false, true}) {
		for (bool bMirror : {false, true}) {
			std::unique_ptr<WhorldEngine>	eng;
			Engine(bAA, bMirror, eng);
			MetalRenderer	mr(w, h, 1, 0);
			Frame(*eng, mr);
			// three quarters of the size, as the render scale steps
			int	w2 = w * 3 / 4, h2 = h * 3 / 4;
			CHECK(mr.Resize(w2, h2, 0.75));
			CHECK_EQ(mr.GetPixelWidth(), w2);
			eng->OnResize(mr.GetSizeDIPs());
			ImageRGBA	small = Frame(*eng, mr);
			MetalRenderer	fresh(w2, h2, 0.75, 0);
			ImageRGBA	smallNew = Frame(*eng, fresh);
			// and back
			CHECK(mr.Resize(w, h, 1));
			eng->OnResize(mr.GetSizeDIPs());
			ImageRGBA	full = Frame(*eng, mr);
			MetalRenderer	fresh2(w, h, 1, 0);
			ImageRGBA	fullNew = Frame(*eng, fresh2);
			ImageDiff	d1 = CompareImages(small, smallNew, 0), d2 = CompareImages(full, fullNew, 0);
			std::printf("  %s%s: resized vs new, max %d at 75%%, %d at 100%%\n", bAA ? "antialiased" : "aliased",
				bMirror ? ", mirrored" : "", d1.nMaxDiff, d2.nMaxDiff);
			CHECK(d1.bSameSize && d2.bSameSize);
			CHECK_EQ(d1.nMaxDiff, 0);
			CHECK_EQ(d2.nMaxDiff, 0);
		}
	}
}

TEST(MetalMatchesCoreGraphicsAntialiased) {
	ComparePatches(AA_ON, kAAMaxMeanAbs, kAAMaxFracOver);
}

TEST(MetalMatchesCoreGraphicsAliased) {	// the sample patches' own setting
	ComparePatches(AA_OFF, kAliasedMaxMeanAbs, kAliasedMaxFracOver);
}

TEST(MetalMatchesCoreGraphicsMirrored) {
	ComparePatches(MIRRORED, kAAMaxMeanAbs, kAAMaxFracOver);
}

TEST(MetalMatchesCoreGraphicsMirroredAliased) {
	ComparePatches(MIRRORED_ALIASED, kAliasedMaxMeanAbs, kAliasedMaxFracOver);
}

TEST(MetalXorMode) {
	// XOR mode (V1's X-Ray, the user's request, 2026-11-23): a shape XORs
	// the pixels under it, 8 bits a channel; the same shape again gives
	// them back exactly. Aliased and antialiased (inside the shape).
	if (!MetalAvailable())
		return;
	for (bool bAA : {false, true}) {
		MetalRenderer	mr(64, 64, 1, 0);
		CHECK(mr.IsValid());
		if (!mr.IsValid())
			return;
		const ColorF	bk = {0x30 / 255.f, 0x60 / 255.f, 0x90 / 255.f, 1};
		const ColorF	clr = {0xF0 / 255.f, 0x0F / 255.f, 0x55 / 255.f, 1};
		const PointF	sq[5] = {{8, 8}, {40, 8}, {40, 40}, {8, 40}, {8, 8}};
		auto	Draw = [&](int nTimes) {
			mr.BeginFrame();
			mr.SetAntialiasing(bAA);
			mr.Clear(bk);
			mr.SetXorMode(true);
			for (int i = 0; i < nTimes; i++) {
				mr.BeginPath();
				mr.AddFigure(sq, 4, false, true);
				mr.EndPath();
				mr.FillPath(clr);
			}
			mr.SetXorMode(false);
			mr.EndFrame();
			mr.WaitUntilDone();
			return MetalImage(mr);
		};
		ImageRGBA	once = Draw(1), twice = Draw(2);
		const uint8_t	*p1 = &once.aPixel[(20 * once.nWidth + 20) * 4], *p2 = &twice.aPixel[(20 * twice.nWidth + 20) * 4];
		std::printf("  %s: once %02X %02X %02X, twice %02X %02X %02X\n", bAA ? "antialiased" : "aliased",
			p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
		CHECK_EQ(int(p1[0]), 0x30 ^ 0xF0);
		CHECK_EQ(int(p1[1]), 0x60 ^ 0x0F);
		CHECK_EQ(int(p1[2]), 0x90 ^ 0x55);
		CHECK_EQ(int(p2[0]), 0x30);
		CHECK_EQ(int(p2[1]), 0x60);
		CHECK_EQ(int(p2[2]), 0x90);
		const uint8_t	*q = &twice.aPixel[(50 * twice.nWidth + 50) * 4];	// outside: the background
		CHECK_EQ(int(q[0]), 0x30);
		// two shapes sharing an edge between pixel centers, as neighboring
		// rings do: drawn aliased in XOR mode even in an antialiased frame,
		// so every pixel along it is XORed once, with no seam
		const PointF	left[5] = {{8, 8}, {24.4f, 8}, {24.4f, 40}, {8, 40}, {8, 8}};
		const PointF	right[5] = {{24.4f, 8}, {40, 8}, {40, 40}, {24.4f, 40}, {24.4f, 8}};
		mr.BeginFrame();
		mr.SetAntialiasing(bAA);
		mr.Clear(bk);
		mr.SetXorMode(true);
		for (const PointF* fig : {left, right}) {
			mr.BeginPath();
			mr.AddFigure(fig, 4, false, true);
			mr.EndPath();
			mr.FillPath(clr);
		}
		mr.SetXorMode(false);
		mr.EndFrame();
		mr.WaitUntilDone();
		ImageRGBA	seam = MetalImage(mr);
		bool	bClean = true;
		for (int x = 20; x < 30; x++) {
			const uint8_t	*s = &seam.aPixel[(20 * seam.nWidth + x) * 4];
			bClean = bClean && s[0] == (0x30 ^ 0xF0) && s[1] == (0x60 ^ 0x0F) && s[2] == (0x90 ^ 0x55);
		}
		std::printf("  %s: shared edge %s\n", bAA ? "antialiased" : "aliased", bClean ? "seamless" : "SEAM");
		CHECK(bClean);
	}
}

// What a heavy patch needed is given back once lighter frames follow, and
// the pictures drawn meanwhile are what a new renderer draws (2026-12-21)
TEST(GeometryMemoryIsGivenBack) {
	if (!MetalRenderer::IsCoverageModeSupported())
		return;
	const int	W = 1512, H = 982;
	MetalRenderer	mr(W, H, 1, 0), fresh(W, H, 1, 0);
	Patch	light, heavy;
	light.SetDefaults();
	light.m_master.fRings = 20;
	heavy.SetDefaults();
	heavy.m_master.fRings = 1000;
	heavy.m_master.fCanvasScale = 4;
	heavy.m_main.nDrawMode = WhorldBase::DM_FILL | WhorldBase::DM_OUTLINE;
	heavy.m_aParam.row[WhorldBase::PARAM_RingSpacing].fVal = 1;
	heavy.m_aParam.row[WhorldBase::PARAM_EvenCurve].fVal = 2;
	heavy.m_aParam.row[WhorldBase::PARAM_OddCurve].fVal = -2;
	NullRenderer	null;
	WhorldEngine	eng;
	eng.SetFrameRate(60);
	eng.OnResize(mr.GetSizeDIPs());
	eng.OnSetPatch(heavy);
	for (int i = 0; i < 1200; i++)
		eng.Draw(null);
	for (int i = 0; i < 4; i++) {
		mr.BeginFrame();
		eng.Draw(mr);
		mr.EndFrame();
	}
	const size_t	nHeavy = mr.GetGeometryBytes();
	WhorldEngine	eng2;
	eng2.SetFrameRate(60);
	eng2.OnResize(mr.GetSizeDIPs());
	eng2.OnSetPatch(light);
	for (int i = 0; i < 500; i++) {
		mr.BeginFrame();
		TeeRenderer	tee(fresh, mr);
		if (i % 50 == 40)
			fresh.BeginFrame(), eng2.Draw(tee), fresh.EndFrame();
		else
			eng2.Draw(mr);
		mr.EndFrame();
		if (i % 50 == 40) {
			mr.WaitUntilDone();
			fresh.WaitUntilDone();
			CHECK_EQ(CompareImages(MetalImage(fresh), MetalImage(mr), 0).nMaxDiff, 0);
		}
	}
	const size_t	nLight = mr.GetGeometryBytes();
	std::printf("  geometry memory: %.0f MB, then %.0f MB\n", nHeavy / 1048576.0, nLight / 1048576.0);
	CHECK(nHeavy > (100u << 20));
	CHECK(nLight < (40u << 20));
}

int main() { return RunAllTests(); }
