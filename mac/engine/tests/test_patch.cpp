// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Tests for Patch (.whp) read/write.

#include "TestHarness.h"
#include "whorld/Patch.h"

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <sstream>
#include <cstdlib>
#include <string>
#include <vector>

using namespace whorld;
namespace fs = std::filesystem;

namespace {

// What Windows Whorld 2.0.20 writes for a default patch, written out by
// hand from the format strings in Patch.cpp (CRLF line endings).
const char* const kDefaultPatchLines[] = {
	"WHORLD4",
	"RingGrowth\t1\t0\t0\t0\t0.5\t0",
	"RingSpacing\t5\t0\t0\t0\t0.5\t0",
	"LineWidth\t1\t0\t0\t0\t0.5\t0",
	"PolySides\t5\t0\t0\t0\t0.5\t0",
	"RotateSpeed\t0\t0\t0\t0\t0.5\t0",
	"AspectRatio\t0\t0\t0\t0\t0.5\t0",
	"SkewRadius\t0\t0\t0\t0\t0.5\t0",
	"SkewAngle\t0\t0\t0\t0\t0.5\t0",
	"StarFactor\t0\t0\t0\t0\t0.5\t0",
	"Pinwheel\t0\t0\t0\t0\t0.5\t0",
	"ColorSpeed\t0.5\t0\t0\t0\t0.5\t0",
	"Lightness\t0.5\t0\t0\t0\t0.5\t0",
	"Saturation\t1\t0\t0\t0\t0.5\t0",
	"Alpha\t1\t0\t0\t0\t0.5\t0",
	"BkHue\t0\t0\t0\t0\t0.5\t0",
	"BkLightness\t0\t0\t0\t0\t0.5\t0",
	"BkSaturation\t1\t0\t0\t0\t0.5\t0",
	"BkAlpha\t1\t0\t0\t0\t0.5\t0",
	"EvenCurve\t0\t0\t0\t0\t0.5\t0",
	"OddCurve\t0\t0\t0\t0\t0.5\t0",
	"EvenShear\t0\t0\t0\t0\t0.5\t0",
	"OddShear\t0\t0\t0\t0\t0.5\t0",
	"Speed\t1",
	"Zoom\t1",
	"Damping\t0.186261",
	"Trail\t0",
	"Rings\t1000",
	"Tempo\t100",
	"HueSpan\t30",
	"CanvasScale\t1.4",
	"Copies\t1",
	"Spread\t100",
	"Origin\t0.5 0.5",
	"DrawMode\t0",
	"OrgMotion\t0",
	"Hue\t0",
	"Mirror\t0",
	"Reverse\t0",
	"Convex\t0",
	"InvertColor\t0",
	"LoopHue\t0",
	"ZoomCenter\t0",
	"Antialiasing\t1",
};

std::string Join(const char* const* lines, size_t n, const char* eol)
{
	std::string	s;
	for (size_t i = 0; i < n; i++)
		s += std::string(lines[i]) + eol;
	return s;
}

std::string WriteToString(const Patch& patch)
{
	std::ostringstream	os;
	patch.Write(os);
	return os.str();
}

bool ReadFromString(Patch& patch, const std::string& text, std::string* pError = nullptr)
{
	std::istringstream	is(text);
	return patch.Read(is, pError);
}

std::string ReadFileBytes(const fs::path& path)
{
	std::ifstream	f(path, std::ios::binary);
	return std::string(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
}

void CheckPatchesEqual(const Patch& a, const Patch& b)
{
	for (int i = 0; i < Patch::PARAM_COUNT; i++) {
		const auto&	ra = a.m_aParam.row[i];
		const auto&	rb = b.m_aParam.row[i];
		CHECK_EQ(ra.fVal, rb.fVal);
		CHECK_EQ(ra.iWave, rb.iWave);
		CHECK_EQ(ra.fAmp, rb.fAmp);
		CHECK_EQ(ra.fFreq, rb.fFreq);
		CHECK_EQ(ra.fPW, rb.fPW);
		CHECK_EQ(ra.fGlobal, rb.fGlobal);
	}
	for (int i = 0; i < Patch::MASTER_COUNT; i++)
		CHECK_EQ(a.m_master.a[i], b.m_master.a[i]);
	CHECK_EQ(a.m_main.dptOrigin.x, b.m_main.dptOrigin.x);
	CHECK_EQ(a.m_main.dptOrigin.y, b.m_main.dptOrigin.y);
	CHECK_EQ(a.m_main.nDrawMode, b.m_main.nDrawMode);
	CHECK_EQ(a.m_main.nOrgMotion, b.m_main.nOrgMotion);
	CHECK_EQ(a.m_main.fHue, b.m_main.fHue);
	CHECK_EQ(a.m_main.bMirror, b.m_main.bMirror);
	CHECK_EQ(a.m_main.bReverse, b.m_main.bReverse);
	CHECK_EQ(a.m_main.bConvex, b.m_main.bConvex);
	CHECK_EQ(a.m_main.bInvertColor, b.m_main.bInvertColor);
	CHECK_EQ(a.m_main.bLoopHue, b.m_main.bLoopHue);
	CHECK_EQ(a.m_main.bZoomCenter, b.m_main.bZoomCenter);
	CHECK_EQ(a.m_main.bAntialiasing, b.m_main.bAntialiasing);
}

Patch MakeCustomPatch()
{
	Patch	p;
	p.SetDefaults();
	auto&	row = p.GetParamRow(Patch::PARAM_StarFactor);
	row.fVal = -1.25;
	row.iWave = Patch::WAVEFORM_PULSE;
	row.fAmp = 0.75;
	row.fFreq = 0.0625;
	row.fPW = 0.3;
	row.fGlobal = -0.5;
	p.GetParamRow(Patch::PARAM_RotateSpeed).fVal = 0.0174533;
	p.SetMasterProp(Patch::MASTER_Rings, 250);
	p.SetMasterProp(Patch::MASTER_Tempo, 128.5);
	p.m_main.dptOrigin = DPoint(0.25, 0.875);
	p.m_main.nDrawMode = Patch::DM_FILL | Patch::DM_OUTLINE;
	p.m_main.nOrgMotion = Patch::OM_RANDOM;
	p.m_main.fHue = 271.5;
	p.m_main.bMirror = true;
	p.m_main.bConvex = true;
	p.m_main.bAntialiasing = false;
	return p;
}

} // namespace

TEST(WriteDefaultsMatchesWindowsFormat) {
	Patch	p;
	p.SetDefaults();
	std::string	expected = Join(kDefaultPatchLines, std::size(kDefaultPatchLines), "\r\n");
	CHECK_EQ(WriteToString(p), expected);
}

TEST(ReadDefaultsCrlfAndLf) {
	for (const char* eol : {"\r\n", "\n"}) {
		Patch	p;
		CHECK(ReadFromString(p, Join(kDefaultPatchLines, std::size(kDefaultPatchLines), eol)));
		Patch	d;
		d.SetDefaults();
		CheckPatchesEqual(p, d);
	}
}

TEST(RoundTripCustomPatch) {
	Patch	src = MakeCustomPatch();
	std::string	text = WriteToString(src);
	CHECK(text.find("StarFactor\t-1.25\t5\t0.75\t0.0625\t0.3\t-0.5\r\n") != std::string::npos);
	CHECK(text.find("Origin\t0.25 0.875\r\n") != std::string::npos);
	CHECK(text.find("DrawMode\t3\r\n") != std::string::npos);
	CHECK(text.find("Mirror\t1\r\n") != std::string::npos);
	Patch	dst;
	CHECK(ReadFromString(dst, text));
	CheckPatchesEqual(src, dst);
	CHECK_EQ(WriteToString(dst), text);
}

TEST(WriteRoundsToSixSignificantDigits) {
	// %g is lossy, as on Windows; a second round trip is then stable
	Patch	p;
	p.SetDefaults();
	p.GetParamRow(Patch::PARAM_SkewAngle).fVal = 1.0 / 3;
	std::string	text = WriteToString(p);
	CHECK(text.find("SkewAngle\t0.333333\t") != std::string::npos);
	Patch	q;
	CHECK(ReadFromString(q, text));
	CHECK_EQ(q.GetParamRow(Patch::PARAM_SkewAngle).fVal, 0.333333);
	CHECK_EQ(WriteToString(q), text);
}

TEST(FadeIsWrittenOnlyWhenOn) {
	// Fade is a Mac addition: off, a patch is exactly the Windows format;
	// on, a Fade line is added (Windows Whorld skips lines it doesn't know)
	Patch	p;
	p.SetDefaults();
	std::ostringstream	off;
	p.Write(off);
	CHECK(off.str().find("Fade") == std::string::npos);
	p.m_master.fFade = 24;
	std::ostringstream	on;
	p.Write(on);
	CHECK(on.str().find("Fade\t24") != std::string::npos);
	Patch	q;
	std::istringstream	in(on.str());
	CHECK(q.Read(in));
	CHECK_EQ(q.m_master.fFade, 24.0);
	// a Windows patch (no Fade line) reads as Fade 0: off
	Patch	w;
	std::istringstream	win(off.str());
	CHECK(w.Read(win));
	CHECK_EQ(w.m_master.fFade, 0.0);
}

TEST(AuthorIsWrittenOnlyWhenKnown) {
	// Author is a Mac addition: without one, a patch is exactly the Windows
	// format; with one, an Author line is added (Windows Whorld skips it)
	Patch	p;
	p.SetDefaults();
	CHECK(WriteToString(p).find("Author") == std::string::npos);
	p.m_sAuthor = "  Jane\tDoe \u00e9\r\nand  Co ";	// tabs, breaks, runs of spaces, UTF-8
	std::string	text = WriteToString(p);
	CHECK(text.find("Author\tJane Doe \u00e9 and Co\r\n") != std::string::npos);
	Patch	q;
	CHECK(ReadFromString(q, text));
	CHECK_EQ(q.m_sAuthor, std::string("Jane Doe \u00e9 and Co"));
	CHECK_EQ(q.GetMasterProp(Patch::MASTER_Rings), p.GetMasterProp(Patch::MASTER_Rings));
	CHECK_EQ(WriteToString(q), text);	// stable
	// reading another patch forgets it; a Windows patch has none
	CHECK(ReadFromString(q, Join(kDefaultPatchLines, std::size(kDefaultPatchLines), "\r\n")));
	CHECK_EQ(q.m_sAuthor, std::string());
	// "Author" alone, or spaces only, is no author
	CHECK(ReadFromString(q, "WHORLD4\nAuthor\nRings\t12\n"));
	CHECK_EQ(q.m_sAuthor, std::string());
	CHECK_EQ(q.GetMasterProp(Patch::MASTER_Rings), 12.0);
}

TEST(OriginBeatsFromTheTempoOrTheFile) {
	// Mac addition (2026-12-17): Origin Random's beats, from the patch's
	// Tempo until set, then an OriginBeats line (Windows Whorld skips it)
	CHECK_EQ(Patch::OriginBeatsFromTempo(120), 1.0);
	CHECK_EQ(Patch::OriginBeatsFromTempo(100), 1.0);	// the default
	CHECK_EQ(Patch::OriginBeatsFromTempo(40), 4.0);		// 3 beats: the nearer, as music counts, is 4
	CHECK_EQ(Patch::OriginBeatsFromTempo(250), 0.5);
	CHECK_EQ(Patch::OriginBeatsFromTempo(5), 16.0);		// at most 16
	CHECK_EQ(Patch::OriginBeatsFromTempo(0), 0.0);		// none, as Tempo 0
	Patch	p;
	p.SetDefaults();
	CHECK_EQ(p.m_fOriginBeats, -1.0);
	CHECK_EQ(p.GetOriginBeats(), 1.0);
	CHECK(WriteToString(p).find("OriginBeats") == std::string::npos);	// the Windows format
	p.m_fOriginBeats = 0.5;
	std::string	text = WriteToString(p);
	CHECK(text.find("OriginBeats\t0.5\r\n") != std::string::npos);
	Patch	q;
	CHECK(ReadFromString(q, text));
	CHECK_EQ(q.GetOriginBeats(), 0.5);
	CHECK_EQ(q.GetMasterProp(Patch::MASTER_Tempo), p.GetMasterProp(Patch::MASTER_Tempo));	// kept as it was
	CHECK_EQ(WriteToString(q), text);
	CHECK(ReadFromString(q, Join(kDefaultPatchLines, std::size(kDefaultPatchLines), "\r\n")));
	CHECK_EQ(q.m_fOriginBeats, -1.0);	// another patch: from its Tempo
}

TEST(BadHeaderFails) {
	Patch	p;
	std::string	err;
	CHECK(!ReadFromString(p, "NOT A PATCH\r\nRings\t5\r\n", &err));
	CHECK_EQ(err, std::string("Unexpected file format."));
	CHECK(!ReadFromString(p, ""));
	CHECK(ReadFromString(p, "WHORLD1\n"));	// any version number is accepted
}

TEST(MissingLinesAndFieldsKeepDefaults) {
	// older files may lack lines and trailing fields; unknown tags are ignored
	const char*	text =
		"WHORLD3\n"
		"  RingGrowth 2.5 1 0.5\n"		// leading spaces, space separators, 3 fields
		"NoSuchTag\t42\n"
		"Rings\t300\n"
		"Reverse\t1\n";
	Patch	p;
	CHECK(ReadFromString(p, text));
	const auto&	row = p.GetParamRow(Patch::PARAM_RingGrowth);
	CHECK_EQ(row.fVal, 2.5);
	CHECK_EQ(row.iWave, 1);
	CHECK_EQ(row.fAmp, 0.5);
	CHECK_EQ(row.fFreq, 0.0);	// default
	CHECK_EQ(row.fPW, 0.5);	// default
	CHECK_EQ(p.GetMasterProp(Patch::MASTER_Rings), 300.0);
	CHECK_EQ(p.GetMasterProp(Patch::MASTER_Tempo), 100.0);	// default
	CHECK_EQ(p.m_main.bReverse, true);
	CHECK_EQ(p.m_main.bAntialiasing, true);	// default
	CHECK_EQ(p.GetParamRow(Patch::PARAM_OddShear).fVal, 0.0);
}

TEST(ReadResetsPreviousContents) {
	Patch	p = MakeCustomPatch();
	CHECK(ReadFromString(p, "WHORLD4\n"));
	Patch	d;
	d.SetDefaults();
	CheckPatchesEqual(p, d);
}

TEST(VariantAccessors) {
	Patch	p = MakeCustomPatch();
	Patch::VARIANT_PROP	prop;
	p.GetParamRC(Patch::PARAM_StarFactor, Patch::PARAM_PROP_Wave, prop);
	CHECK_EQ(prop.intVal, int(Patch::WAVEFORM_PULSE));
	p.GetParamRC(Patch::PARAM_StarFactor, Patch::PARAM_PROP_Global, prop);
	CHECK_EQ(prop.dblVal, -0.5);
	prop.dblVal = 9;
	p.SetParamRC(Patch::PARAM_LineWidth, Patch::PARAM_PROP_Val, prop);
	CHECK_EQ(p.GetParamRow(Patch::PARAM_LineWidth).fVal, 9.0);
	// origin goes through a float pair, losing precision, as in the original
	p.m_main.dptOrigin = DPoint(0.1, 0.2);
	p.GetMainProp(Patch::MAIN_Origin, prop);
	CHECK_EQ(prop.fltPt.x, 0.1f);
	p.SetMainProp(Patch::MAIN_Origin, prop);
	CHECK_EQ(p.m_main.dptOrigin.x, double(0.1f));
	p.GetMainProp(Patch::MAIN_Mirror, prop);
	CHECK_EQ(prop.boolVal, true);
	CHECK_EQ(Patch::MainToString(Patch::MAIN_Mirror, prop), std::string("1"));
	prop.intVal = 7;
	p.SetMainProp(Patch::MAIN_DrawMode, prop);
	CHECK_EQ(p.m_main.nDrawMode, 7u);
	prop.dblVal = 0.125;
	CHECK_EQ(Patch::MasterToString(Patch::MASTER_Zoom, prop), std::string("0.125"));
	prop.fltPt = PointF{0.5f, 0.25f};
	CHECK_EQ(Patch::MainToString(Patch::MAIN_Origin, prop), std::string("(0.5,0.25)"));
}

TEST(FileReadWrite) {
	fs::path	dir = fs::temp_directory_path() / "whorld_test_patch";
	fs::create_directories(dir);
	fs::path	path = dir / "custom.whp";
	Patch	src = MakeCustomPatch();
	std::string	err;
	CHECK(src.Write(path.string(), &err));
	CHECK_EQ(ReadFileBytes(path), WriteToString(src));
	Patch	dst;
	CHECK(dst.Read(path.string(), &err));
	CheckPatchesEqual(src, dst);
	CHECK(!dst.Read((dir / "missing.whp").string(), &err));
	CHECK(!err.empty());
	fs::remove_all(dir);
}

// True if a line looks like Whorld wrote it: tag, then tab-separated
// fields, each field one or more space-separated numbers that parse fully.
// Hand-edited lines (empty fields, typos like "0.92.85") are not canonical.
bool IsCanonicalLine(const std::string& line)
{
	std::vector<std::string>	fields;
	size_t	pos = 0;
	for (;;) {
		size_t	tab = line.find('\t', pos);
		fields.push_back(line.substr(pos, tab == std::string::npos ? std::string::npos : tab - pos));
		if (tab == std::string::npos)
			break;
		pos = tab + 1;
	}
	if (fields.size() < 2)
		return false;
	for (size_t i = 1; i < fields.size(); i++) {
		std::istringstream	ss(fields[i]);
		std::string	tok;
		int	nTok = 0;
		while (ss >> tok) {
			char*	end = nullptr;
			std::strtod(tok.c_str(), &end);
			if (end != tok.c_str() + tok.size())
				return false;
			nTok++;
		}
		if (!nTok || fields[i].front() == ' ' || fields[i].back() == ' ')
			return false;
	}
	return true;
}

std::vector<std::string> SplitCrlf(const std::string& s)
{
	std::vector<std::string>	lines;
	size_t	pos = 0;
	while (pos < s.size()) {
		size_t	eol = s.find("\r\n", pos);
		if (eol == std::string::npos) {
			lines.push_back(s.substr(pos));
			break;
		}
		lines.push_back(s.substr(pos, eol - pos));
		pos = eol + 2;
	}
	return lines;
}

TEST(SamplePatchesRoundTrip) {
	// Patches exported from Windows Whorld (mac/testdata/patches). Every
	// file must parse. For version 4 files, every line Whorld wrote must be
	// reproduced byte for byte; hand-edited lines only need to parse.
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "patches";
	if (!fs::exists(dir)) {
		std::printf("  (no sample patches in %s; skipped)\n", dir.string().c_str());
		return;
	}
	int	nFiles = 0, nV4 = 0, nLines = 0, nHandEdited = 0;
	for (const auto& entry : fs::recursive_directory_iterator(dir)) {
		if (entry.path().extension() != ".whp")
			continue;
		nFiles++;
		std::string	name = entry.path().filename().string();
		std::string	bytes = ReadFileBytes(entry.path());
		Patch	p;
		std::string	err;
		bool	bOk = p.Read(entry.path().string(), &err);
		if (!bOk)
			std::fprintf(stderr, "  can't read %s: %s\n", name.c_str(), err.c_str());
		CHECK(bOk);
		std::string	out = WriteToString(p);
		if (bytes.compare(0, 9, "WHORLD4\r\n") == 0) {
			nV4++;
			std::vector<std::string>	inLines = SplitCrlf(bytes);
			std::vector<std::string>	outLines = SplitCrlf(out);
			CHECK_EQ(inLines.size(), outLines.size());
			CHECK(bytes.size() >= 2 && bytes.compare(bytes.size() - 2, 2, "\r\n") == 0);
			for (size_t i = 0; i < inLines.size() && i < outLines.size(); i++) {
				nLines++;
				if (inLines[i] == outLines[i])
					continue;
				if (i > 0 && !IsCanonicalLine(inLines[i])) {
					nHandEdited++;
					continue;
				}
				std::fprintf(stderr, "  %s line %zu:\n    windows: %s\n    port:    %s\n",
					name.c_str(), i + 1, inLines[i].c_str(), outLines[i].c_str());
				CHECK(inLines[i] == outLines[i]);
			}
		}
		Patch	q;	// whatever the version, a rewrite is stable
		CHECK(ReadFromString(q, out));
		CHECK_EQ(WriteToString(q), out);
	}
	std::printf("  %d sample patches; %d version 4 files, %d lines compared, %d hand-edited lines skipped\n",
		nFiles, nV4, nLines, nHandEdited);
}

// a damaged file's waveform number crashed the app when it asked its name;
// the number is kept, and drawn as no wave
TEST(UnknownWaveformIsHarmless) {
	Patch	p;
	CHECK(ReadFromString(p, "WHORLD4\nStarFactor\t1\t2091060512\t1\t0.5\t0.5\t0\nSkewAngle\t0\t-7\t1\t0.5\t0.5\t0\n"));
	CHECK_EQ(p.m_aParam.row[Patch::PARAM_StarFactor].iWave, 2091060512);
	CHECK_EQ(WhorldBase::GetWaveformName(2091060512), std::string());
	CHECK_EQ(WhorldBase::GetWaveformName(-7), std::string());
	CHECK_EQ(WhorldBase::GetWaveformName(0), std::string("Triangle"));
}

int main() { return RunAllTests(); }

TEST(MergeGeometryKeepsColorsMasterMainAndGlobals) {
	// Mac addition, Geometry patch mode: only the shape and motion rows
	// (value and oscillator) come from the new patch
	Patch	cur, next;
	cur.SetDefaults();
	next.SetDefaults();
	for (int i = 0; i < WhorldBase::PARAM_COUNT; i++) {
		WhorldBase::PARAM_ROW&	a = cur.GetParamRow(i);
		WhorldBase::PARAM_ROW&	b = next.GetParamRow(i);
		a.fVal = 1; a.iWave = 1; a.fAmp = 0.1; a.fFreq = 0.2; a.fPW = 0.3; a.fGlobal = 0.4;
		b.fVal = 2; b.iWave = 4; b.fAmp = 0.5; b.fFreq = 0.6; b.fPW = 0.7; b.fGlobal = 0.8;
	}
	cur.m_master.fZoom = 1.5;
	next.m_master.fZoom = 0.5;
	cur.m_main.bMirror = true;
	next.m_main.bMirror = false;
	cur.m_main.fHue = 90;
	next.m_main.fHue = 200;
	cur.m_main.bAntialiasing = false;
	next.m_main.bAntialiasing = true;
	Patch	merged = cur;
	merged.MergeGeometry(next);
	int	nGeometry = 0;
	for (int i = 0; i < WhorldBase::PARAM_COUNT; i++) {
		const WhorldBase::PARAM_ROW&	r = merged.GetParamRow(i);
		const WhorldBase::PARAM_ROW&	want = Patch::IsGeometryParam(i) ? next.GetParamRow(i) : cur.GetParamRow(i);
		CHECK_EQ(r.fVal, want.fVal);
		CHECK_EQ(r.iWave, want.iWave);
		CHECK_EQ(r.fAmp, want.fAmp);
		CHECK_EQ(r.fFreq, want.fFreq);
		CHECK_EQ(r.fPW, want.fPW);
		CHECK_EQ(r.fGlobal, 0.4);	// Global always kept
		nGeometry += Patch::IsGeometryParam(i);
	}
	CHECK_EQ(nGeometry, 14);	// RingGrowth ... Pinwheel and the four curve rows
	CHECK(Patch::IsGeometryParam(WhorldBase::PARAM_StarFactor));
	CHECK(Patch::IsGeometryParam(WhorldBase::PARAM_LineWidth));
	CHECK(!Patch::IsGeometryParam(WhorldBase::PARAM_ColorSpeed));
	CHECK(!Patch::IsGeometryParam(WhorldBase::PARAM_BkAlpha));
	CHECK(!Patch::IsGeometryParam(-1));
	CHECK(!Patch::IsGeometryParam(WhorldBase::PARAM_COUNT));
	CHECK_EQ(merged.m_master.fZoom, 1.5);
	CHECK(merged.m_main.bMirror);
	CHECK_EQ(merged.m_main.fHue, 90.0);
	CHECK(!merged.m_main.bAntialiasing);
}

// Mac addition (2026-12-09): Geometry mode's items chosen in Settings
TEST(MergeGeometryTakesWhatTheMaskChooses) {
	Patch	cur, next;
	cur.SetDefaults();
	next.SetDefaults();
	for (int i = 0; i < WhorldBase::PARAM_COUNT; i++) {
		WhorldBase::PARAM_ROW&	a = cur.GetParamRow(i);
		WhorldBase::PARAM_ROW&	b = next.GetParamRow(i);
		a.fVal = 1; a.iWave = 1; a.fAmp = 0.1; a.fGlobal = 0.4;
		b.fVal = 2; b.iWave = 4; b.fAmp = 0.5; b.fGlobal = 0.8;
		next.m_aGlobalOsc[i] = {2, 0.25, 1, 0.5};
	}
	cur.m_master.fZoom = 1.5;
	next.m_master.fZoom = 0.5;
	cur.m_master.fCopies = 1;
	next.m_master.fCopies = 4;
	next.m_aMasterOsc[Patch::MASTER_Copies] = {1, 2, 0.5, 0.5};
	cur.m_main.nDrawMode = WhorldBase::DM_OUTLINE;
	next.m_main.nDrawMode = WhorldBase::DM_FILL | WhorldBase::DM_XRAY;
	cur.m_main.bReverse = false;
	next.m_main.bReverse = true;
	cur.m_main.fHue = 90;
	next.m_main.fHue = 200;
	next.m_oscHue = {2, 90, 0.05, 0.5};

	// the default is the shape and motion rows: the same as before Settings
	Patch::GeometryMask	mask = Patch::GeometryMask::Default();
	for (int i = 0; i < WhorldBase::PARAM_COUNT; i++)
		CHECK_EQ(mask.abParam[i], Patch::IsGeometryParam(i));
	for (int i = 0; i < WhorldBase::MASTER_COUNT; i++)
		CHECK(!mask.abMaster[i]);
	for (int i = 0; i < WhorldBase::MAIN_COUNT; i++)
		CHECK(!mask.abMain[i]);
	CHECK_EQ(mask.nDrawMode, 0u);
	CHECK(!mask.bGlobals);
	CHECK(mask.bOscillators);

	// by tag
	bool	bOn = false;
	CHECK(mask.Get("PolySides", bOn) && bOn);
	CHECK(mask.Get("Lightness", bOn) && !bOn);
	CHECK(mask.Set("Lightness", true));
	CHECK(mask.Set("PolySides", false));
	CHECK(mask.Set("Copies", true));
	CHECK(mask.Set("Fill", true));
	CHECK(mask.Set("Reverse", true));
	CHECK(mask.Set("Hue", true));
	CHECK(mask.Set("Globals", true));
	CHECK(!mask.Set("DrawMode", true));	// its bits are separate
	CHECK(!mask.Set("NoSuchThing", true));
	CHECK(mask.Get("Fill", bOn) && bOn);
	CHECK(mask.Get("XRay", bOn) && !bOn);
	CHECK(mask != Patch::GeometryMask::Default());

	Patch	merged = cur;
	merged.MergeGeometry(next, mask);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_Lightness).fVal, 2.0);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_Lightness).iWave, 4);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_PolySides).fVal, 1.0);	// kept
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_RingGrowth).fVal, 2.0);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_Saturation).fVal, 1.0);	// kept
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_PolySides).fGlobal, 0.8);	// Globals taken, every row
	CHECK_EQ(merged.m_aGlobalOsc[WhorldBase::PARAM_PolySides].iWave, 2);
	CHECK_EQ(merged.m_master.fCopies, 4.0);
	CHECK_EQ(merged.m_aMasterOsc[Patch::MASTER_Copies].iWave, 1);
	CHECK_EQ(merged.m_master.fZoom, 1.5);	// kept
	CHECK_EQ(merged.m_main.nDrawMode, unsigned(WhorldBase::DM_OUTLINE | WhorldBase::DM_FILL));	// Fill taken, Outline and XRay kept
	CHECK(merged.m_main.bReverse);
	CHECK_EQ(merged.m_main.fHue, 200.0);
	CHECK_EQ(merged.m_oscHue.iWave, 2);

	// values without their oscillators
	mask.bOscillators = false;
	merged = cur;
	merged.MergeGeometry(next, mask);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_RingGrowth).fVal, 2.0);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_RingGrowth).iWave, 1);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_RingGrowth).fAmp, 0.1);
	CHECK_EQ(merged.GetParamRow(WhorldBase::PARAM_RingGrowth).fGlobal, 0.8);
	CHECK_EQ(merged.m_aGlobalOsc[WhorldBase::PARAM_PolySides].iWave, 0);
	CHECK_EQ(merged.m_master.fCopies, 4.0);
	CHECK_EQ(merged.m_aMasterOsc[Patch::MASTER_Copies].iWave, 0);
	CHECK_EQ(merged.m_oscHue.iWave, 0);
}

// Mac addition (2026-12-08): the master properties', globals' and Hue's
// oscillators, as four more numbers on their lines, written only when set
TEST(ExtraOscillatorsAreWrittenOnlyWhenSet) {
	Patch	p;
	p.SetDefaults();
	std::string	plain = WriteToString(p);
	p.m_aMasterOsc[Patch::MASTER_Zoom] = {1, 0.25, 0.5, 0.5};
	p.m_aMasterOsc[Patch::MASTER_Fade] = {0, 10, 1, 0.5};	// Fade 0, but an oscillator: the line is written
	p.m_aGlobalOsc[Patch::PARAM_StarFactor] = {4, 0.75, 0.125, 0.3};
	p.m_oscHue = {2, 90, 0.05, 0.5};
	std::string	text = WriteToString(p);
	CHECK(text.find("Zoom\t1\t1\t0.25\t0.5\t0.5\r\n") != std::string::npos);
	CHECK(text.find("Fade\t0\t0\t10\t1\t0.5\r\n") != std::string::npos);
	CHECK(text.find("StarFactor\t0\t0\t0\t0\t0.5\t0\t4\t0.75\t0.125\t0.3\r\n") != std::string::npos);
	CHECK(text.find("Hue\t0\t2\t90\t0.05\t0.5\r\n") != std::string::npos);
	Patch	q;
	CHECK(ReadFromString(q, text));
	CHECK_EQ(q.m_aMasterOsc[Patch::MASTER_Zoom].iWave, 1);
	CHECK_EQ(q.m_aMasterOsc[Patch::MASTER_Zoom].fAmp, 0.25);
	CHECK_EQ(q.m_aMasterOsc[Patch::MASTER_Fade].fAmp, 10.0);
	CHECK_EQ(q.m_aGlobalOsc[Patch::PARAM_StarFactor].fPW, 0.3);
	CHECK_EQ(q.m_oscHue.fFreq, 0.05);
	CHECK_EQ(q.GetMasterProp(Patch::MASTER_Zoom), 1.0);	// the values themselves as before
	CHECK_EQ(q.GetParamRow(Patch::PARAM_StarFactor).fGlobal, 0.0);
	CHECK_EQ(WriteToString(q), text);	// stable
	// a patch without them (Windows, or written before) reads as none
	CHECK(ReadFromString(q, plain));
	CHECK(q.m_aMasterOsc[Patch::MASTER_Zoom].IsDefault());
	CHECK(q.m_oscHue.IsDefault());
	CHECK_EQ(WriteToString(q), plain);	// and is written exactly as before
	// a non-global parameter's line with more numbers: ignored, as Windows does
	CHECK(ReadFromString(q, "WHORLD4\nRingGrowth\t2\t0\t0\t0\t0.5\t0\t1\t1\t1\t0.5\n"));
	CHECK_EQ(q.GetParamRow(Patch::PARAM_RingGrowth).fVal, 2.0);
	CHECK(q.m_aGlobalOsc[Patch::PARAM_RingGrowth].IsDefault());
}

// Mac addition (2026-12-08): oscillators switched off are saved as one
// OscOff line, only when one is off; the rest of the file is unchanged
TEST(OscillatorsOffAreWrittenOnlyWhenOff) {
	Patch	p;
	p.SetDefaults();
	std::string	plain = WriteToString(p);
	p.SetOscOff(Patch::OSC_Param, Patch::PARAM_StarFactor, true);
	p.SetOscOff(Patch::OSC_Master, Patch::MASTER_Speed, true);
	p.SetOscOff(Patch::OSC_Hue, 0, true);
	p.SetOscOff(Patch::OSC_Global, Patch::PARAM_LineWidth, true);
	p.SetOscOff(Patch::OSC_Global, Patch::PARAM_RingGrowth, true);	// not a global: ignored
	std::string	text = WriteToString(p);
	CHECK(text.find("OscOff\tStarFactor\tSpeedOsc\tHueOsc\tLineWidthGlobalOsc\r\n") != std::string::npos);
	CHECK_EQ(text.substr(0, plain.size()), plain);	// the line is added at the end
	Patch	q;
	CHECK(ReadFromString(q, text));
	CHECK(q.IsOscOff(Patch::OSC_Param, Patch::PARAM_StarFactor));
	CHECK(!q.IsOscOff(Patch::OSC_Param, Patch::PARAM_RingGrowth));
	CHECK(q.IsOscOff(Patch::OSC_Master, Patch::MASTER_Speed));
	CHECK(q.IsOscOff(Patch::OSC_Hue, 0));
	CHECK(q.IsOscOff(Patch::OSC_Global, Patch::PARAM_LineWidth));
	CHECK(q.m_aMasterOsc[Patch::MASTER_Speed].IsDefault());	// off isn't a setting of its own
	CHECK_EQ(WriteToString(q), text);	// stable
	CHECK(ReadFromString(q, plain));	// none off without the line
	CHECK(!q.IsOscOff(Patch::OSC_Master, Patch::MASTER_Speed));
	CHECK(!q.IsOscOff(Patch::OSC_Param, Patch::PARAM_StarFactor));
	// unknown tags are skipped
	CHECK(ReadFromString(q, "WHORLD4\nOscOff\tNoSuchOsc\tZoomOsc\n"));
	CHECK(q.IsOscOff(Patch::OSC_Master, Patch::MASTER_Zoom));
}

// Mac addition (2026-12-28): oscillators locked to the beat are saved as
// one OscBeats line, only when one is; the rest of the file is unchanged
TEST(OscillatorBeatsAreWrittenOnlyWhenLocked) {
	Patch	p;
	p.SetDefaults();
	std::string	plain = WriteToString(p);
	p.SetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor, 4);
	p.SetOscBeats(Patch::OSC_Master, Patch::MASTER_Zoom, 0.25);
	p.SetOscBeats(Patch::OSC_Hue, 0, 128);
	p.SetOscBeats(Patch::OSC_Global, Patch::PARAM_LineWidth, 1.0 / 3);
	p.SetOscBeats(Patch::OSC_Global, Patch::PARAM_RingGrowth, 4);	// not a global: ignored
	std::string	text = WriteToString(p);
	CHECK(text.find("OscBeats\tStarFactor\t4\tZoomOsc\t0.25\tHueOsc\t128\tLineWidthGlobalOsc\t0.333333333\r\n") != std::string::npos);
	CHECK_EQ(text.substr(0, plain.size()), plain);	// the line is added at the end
	Patch	q;
	CHECK(ReadFromString(q, text));
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor), 4.0);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Master, Patch::MASTER_Zoom), 0.25);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Hue, 0), 128.0);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Param, Patch::PARAM_LineWidth), 0.0);
	CHECK_EQ(WriteToString(q), text);	// stable
	// setting a frequency unlocks it; the other columns don't
	q.SetOscProp(Patch::OSC_Hue, 0, Patch::PARAM_PROP_Amp, 30);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Hue, 0), 128.0);
	q.SetOscProp(Patch::OSC_Hue, 0, Patch::PARAM_PROP_Freq, 1);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Hue, 0), 0.0);
	WhorldBase::VARIANT_PROP	v;
	v.dblVal = 1;
	q.SetParamRC(Patch::PARAM_StarFactor, Patch::PARAM_PROP_Freq, v);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor), 0.0);
	CHECK(ReadFromString(q, plain));	// none without the line
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Master, Patch::MASTER_Zoom), 0.0);
	// unknown tags and bad numbers are skipped
	CHECK(ReadFromString(q, "WHORLD4\nOscBeats\tNoSuchOsc\t4\tZoomOsc\t2\tSpeedOsc\t-1\tHueOsc\tx\n"));
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Master, Patch::MASTER_Zoom), 2.0);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Master, Patch::MASTER_Speed), 0.0);
	CHECK_EQ(q.GetOscBeats(Patch::OSC_Hue, 0), 0.0);
	// Geometry mode takes a lock with the oscillator, and one that's gone
	Patch	next;
	next.SetDefaults();
	next.SetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor, 2);
	next.SetOscBeats(Patch::OSC_Param, Patch::PARAM_Lightness, 2);	// color: not taken
	Patch	merged;
	merged.SetDefaults();
	merged.SetOscBeats(Patch::OSC_Param, Patch::PARAM_PolySides, 8);
	merged.MergeGeometry(next);
	CHECK_EQ(merged.GetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor), 2.0);
	CHECK_EQ(merged.GetOscBeats(Patch::OSC_Param, Patch::PARAM_Lightness), 0.0);
	CHECK_EQ(merged.GetOscBeats(Patch::OSC_Param, Patch::PARAM_PolySides), 0.0);
}

// Mac addition (2026-12-28): saving puts the locked oscillators' frequencies
// at the Tempo, for Windows Whorld; the others keep theirs
TEST(SavingPutsLockedFrequenciesAtTheTempo) {
	Patch	p;
	p.SetDefaults();
	p.m_aParam.row[Patch::PARAM_StarFactor].fFreq = 0.5;
	p.m_aParam.row[Patch::PARAM_LineWidth].fFreq = 0.7;	// not locked
	p.SetOscProp(Patch::OSC_Master, Patch::MASTER_Speed, Patch::PARAM_PROP_Freq, 0.9);	// nor this
	p.SetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor, 4);
	p.SetOscBeats(Patch::OSC_Master, Patch::MASTER_Zoom, 2);
	p.SetOscBeats(Patch::OSC_Hue, 0, 1);
	p.SetOscBeats(Patch::OSC_Global, Patch::PARAM_LineWidth, 8);
	Patch	none = p;
	none.SetOscBeatsTempo(0);	// no tempo: as they were
	CHECK_EQ(WriteToString(none), WriteToString(p));
	p.SetOscBeatsTempo(140);
	CHECK_NEAR(p.m_aParam.row[Patch::PARAM_StarFactor].fFreq, 140.0 / 60 / 4, 1e-12);
	CHECK_NEAR(p.GetOscProp(Patch::OSC_Master, Patch::MASTER_Zoom, Patch::PARAM_PROP_Freq), 140.0 / 60 / 2, 1e-12);
	CHECK_NEAR(p.GetOscProp(Patch::OSC_Hue, 0, Patch::PARAM_PROP_Freq), 140.0 / 60, 1e-12);
	CHECK_NEAR(p.GetOscProp(Patch::OSC_Global, Patch::PARAM_LineWidth, Patch::PARAM_PROP_Freq), 140.0 / 60 / 8, 1e-12);
	CHECK_EQ(p.m_aParam.row[Patch::PARAM_LineWidth].fFreq, 0.7);
	CHECK_EQ(p.GetOscProp(Patch::OSC_Master, Patch::MASTER_Speed, Patch::PARAM_PROP_Freq), 0.9);
	CHECK_EQ(p.GetOscBeats(Patch::OSC_Param, Patch::PARAM_StarFactor), 4.0);	// still locked
	CHECK_EQ(p.GetOscBeats(Patch::OSC_Hue, 0), 1.0);
}
