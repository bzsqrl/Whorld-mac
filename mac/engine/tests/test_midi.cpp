// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Tests for IniFile, Mapping, MidiManager and Playlist.

#include "TestHarness.h"
#include "whorld/Controls.h"
#include "whorld/IniFile.h"
#include "whorld/MidiManager.h"
#include "whorld/Patch.h"
#include "whorld/Playlist.h"

#include <fstream>
#include <unistd.h>

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <sstream>
#include <string>
#include <vector>

using namespace whorld;
namespace fs = std::filesystem;
using MB = MappingBase;

namespace {

std::string ReadBytes(const fs::path& path)
{
	std::ifstream	f(path, std::ios::binary);
	return std::string(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
}

std::string WriteIni(const IniFile& ini)
{
	std::ostringstream	os;
	ini.Write(os);
	return os.str();
}

struct RecordingSink : MidiManager::Sink {
	std::vector<WhorldBase::RenderCmd>	cmds;
	std::vector<MidiManager::Post>	posts;
	void	PushCommand(const WhorldBase::RenderCmd& cmd) override { cmds.push_back(cmd); }
	void	PostToMain(const MidiManager::Post& post) override { posts.push_back(post); }
	void	Clear() { cmds.clear(); posts.clear(); }
};

Mapping MakeMapping(int iEvent, int iChan, int iCtrl, int iTarget, int iProp = 0,
	double fStart = 0, double fEnd = 100)
{
	Mapping	m;
	m.m_iEvent = iEvent;
	m.m_iChannel = iChan;
	m.m_iControl = iCtrl;
	m.m_iTarget = iTarget;
	m.m_iProp = iProp;
	m.m_fStart = fStart;
	m.m_fEnd = fEnd;
	return m;
}

} // namespace

TEST(IniBinaryEncoding) {
	IniFile	ini;
	double	d = 50;
	ini.Put("S", "Start", d);
	CHECK_EQ(ini.GetString("S", "Start"), std::string("AAAAAAAAAAAAJEAE"));	// as in Windows files
	double	back = 0;
	ini.Get("S", "Start", back);
	CHECK_EQ(back, 50.0);
	ini.Put("S", "N", -12);
	CHECK_EQ(ini.GetString("S", "N"), std::string("-12"));
	bool	b = true;
	ini.Put("S", "B", b);
	CHECK_EQ(ini.GetString("S", "B"), std::string("1"));
	int	n = 7;
	ini.Get("S", "Missing", n);
	CHECK_EQ(n, 7);	// missing keys keep the value
	double	d2 = 3;
	ini.Get("S", "Missing", d2);
	CHECK_EQ(d2, 3.0);
}

TEST(IniUnicodeStrings) {
	IniFile	ini;
	ini.WriteUnicodeString("P", "Path", "C:\\plain.whp");
	CHECK_EQ(ini.GetString("P", "Path"), std::string("C:\\plain.whp"));
	std::string	sNonAscii = "C:\\Musik\\Fl\xC3\xBCgel \xE2\x80\x94 \xF0\x9F\x8E\xB5.whp";	// ü, em dash, emoji
	ini.WriteUnicodeString("P", "Path2", sNonAscii);
	CHECK(ini.GetString("P", "Path2").empty());	// stored under "Path2#" instead
	std::string	sHex = ini.GetString("P", "Path2#");
	CHECK_EQ(sHex.substr(0, 4), std::string("DEAA"));	// 'C' = 0x43 as UTF-16LE: 43 00
	std::string	back;
	ini.GetUnicodeString("P", "Path2", back);
	CHECK_EQ(back, sNonAscii);
}

TEST(IniOrderAndCrlf) {
	std::istringstream	in("[B]\nx=1\n[A]\ny=2\r\nx=3\n[B]\nz=4\n");
	IniFile	ini;
	ini.Read(in);
	CHECK_EQ(WriteIni(ini), std::string("[B]\r\nx=1\r\nz=4\r\n[A]\r\ny=2\r\nx=3\r\n"));
	CHECK_EQ(ini.GetInt("A", "x"), 3);
}

TEST(SamplePlaylistsRoundTrip) {
	fs::path	dir = fs::path(WHORLD_TESTDATA_DIR) / "playlists";
	if (!fs::exists(dir)) {
		std::printf("  (no sample playlists; skipped)\n");
		return;
	}
	int	nFiles = 0;
	for (const auto& entry : fs::directory_iterator(dir)) {
		if (entry.path().extension() != ".whl")
			continue;
		nFiles++;
		std::string	bytes = ReadBytes(entry.path());
		Playlist	pl;
		std::string	err;
		bool	bNewer = true;
		CHECK(pl.Read(entry.path().string(), &err, &bNewer));
		CHECK(!bNewer);
		IniFile	out;
		pl.Write(out);
		std::string	written = WriteIni(out);
		if (written != bytes)
			std::fprintf(stderr, "  not byte-identical: %s\n", entry.path().filename().string().c_str());
		CHECK(written == bytes);
		std::printf("  %s: %zu patches, %zu mappings, byte-identical\n",
			entry.path().filename().string().c_str(), pl.m_arrPatch.size(), pl.m_arrMapping.size());
	}
	CHECK(nFiles > 0);
}

TEST(PlaylistLayoutSection) {
	// Mac addition: a [Layout] section, last, only when there's a layout
	Playlist	pl;
	pl.m_arrPatch = {"a.whp", "b.whp"};
	IniFile	plain;
	pl.Write(plain);
	CHECK(WriteIni(plain).find("Layout") == std::string::npos);
	pl.m_sLayout = R"({"version":1,"layout":{"left":{"panel":{"_0":"params"}}},"note":"a=b [c]"})";
	IniFile	with;
	pl.Write(with);
	std::string	text = WriteIni(with);
	CHECK(text.size() > WriteIni(plain).size());
	std::string	tail = "[Layout]\r\nData=" + pl.m_sLayout + "\r\n";
	CHECK(text.size() >= tail.size() && text.compare(text.size() - tail.size(), tail.size(), tail) == 0);	// last
	std::istringstream	in(text);
	IniFile	back;
	back.Read(in);
	Playlist	q;
	CHECK(q.Read(back));
	CHECK_EQ(q.m_sLayout, pl.m_sLayout);	// '=' and brackets in the value survive
	CHECK_EQ(q.m_arrPatch.size(), size_t(2));
	pl.m_sLayout = "two\nlines";	// can't be one INI line: not written
	IniFile	bad;
	pl.Write(bad);
	CHECK(WriteIni(bad).find("Layout") == std::string::npos);
}

TEST(PlaylistDamagedCounts) {
	// Mac addition: an absurd patch count fails rather than reading billions
	// of empty entries; an absurd mapping count reads no mappings
	auto	read = [](const std::string& text, Playlist& pl, std::string& sError) {
		std::istringstream	in(text);
		IniFile	f;
		f.Read(in);
		return pl.Read(f, &sError);
	};
	const std::string	head = "[Settings]\nFileID=WhorldPlay\nFileVersion=1\n";
	Playlist	pl;
	std::string	sError;
	CHECK(!read(head + "[Patch]\nCount=2000000000\n", pl, sError));
	CHECK_EQ(sError, std::string("Invalid patch count."));
	CHECK(read(head + "[Patch]\nCount=3\n[Patch\\1]\nPath=b.whp\n", pl, sError));
	CHECK_EQ(pl.m_arrPatch.size(), size_t(3));	// missing sections are empty, as on Windows
	CHECK_EQ(pl.m_arrPatch[1], std::string("b.whp"));
	CHECK(read(head + "[Mapping]\nCount=2000000000\n", pl, sError));
	CHECK(pl.m_arrMapping.empty());
}

TEST(PlaylistRelativePaths) {
	// Mac addition: RelPath beside Path, for Mac paths only, so a playlist
	// and its patches moved together still find each other
	fs::path	root = fs::temp_directory_path() / ("whorld-relpath-" + std::to_string(::getpid()));
	std::error_code	ec;
	fs::remove_all(root, ec);
	fs::path	a = root / "A";
	fs::create_directories(a / "Patches" / "Sub");
	fs::create_directories(a / "Playlists");
	for (const char* name : {"Patches/one.whp", "Patches/Sub/two.whp"}) {
		std::ofstream	f(a / name);
		f << "x";
	}
	Playlist	pl;
	pl.m_arrPatch = {(a / "Patches/one.whp").string(), (a / "Patches/Sub/two.whp").string(), "C:\\Users\\user\\three.whp"};
	fs::path	list = a / "Playlists" / "set.whl";
	CHECK(pl.Write(list.string()));
	std::string	text = ReadBytes(list);
	CHECK(text.find("RelPath=../Patches/one.whp\r\n") != std::string::npos);
	CHECK(text.find("RelPath=../Patches/Sub/two.whp\r\n") != std::string::npos);
	CHECK(text.find("three.whp\r\nRelPath") == std::string::npos);	// none for a Windows path
	// the whole folder moves: Path no longer exists, RelPath finds the patches
	fs::path	b = root / "B";
	fs::rename(a, b);
	Playlist	q;
	CHECK(q.Read((b / "Playlists" / "set.whl").string()));
	CHECK_EQ(q.m_arrPatch.size(), size_t(3));
	CHECK_EQ(q.m_arrPatch[0], (b / "Patches" / "one.whp").string());
	CHECK_EQ(q.m_arrPatch[1], (b / "Patches" / "Sub" / "two.whp").string());
	CHECK_EQ(q.m_arrPatch[2], std::string("C:\\Users\\user\\three.whp"));	// as stored
	// a Path that exists wins over RelPath
	Playlist	r;
	r.m_arrPatch = {(b / "Patches/one.whp").string()};
	r.m_arrRelPath = {"../Patches/Sub/two.whp"};
	IniFile	ini;
	r.Write(ini);	// no folder: no RelPath written
	CHECK(WriteIni(ini).find("RelPath") == std::string::npos);
	fs::remove_all(root, ec);
}

TEST(PlaylistPatchMode) {
	// Mac addition, V1's patch mode: a [MacPlaylist] section, only for Geometry
	Playlist	pl;
	pl.m_arrPatch = {"a.whp"};
	IniFile	full;
	pl.Write(full);
	CHECK(WriteIni(full).find("MacPlaylist") == std::string::npos);	// Full: the Windows format
	pl.m_nPatchMode = Playlist::PM_GEOMETRY;
	IniFile	geo;
	pl.Write(geo);
	std::string	text = WriteIni(geo);
	CHECK(text.find("[MacPlaylist]\r\nPatchMode=1\r\n") != std::string::npos);
	std::istringstream	in(text);
	IniFile	back;
	back.Read(in);
	Playlist	q;
	CHECK(q.Read(back));
	CHECK_EQ(q.m_nPatchMode, int(Playlist::PM_GEOMETRY));
	std::istringstream	inFull(WriteIni(full));	// a playlist without it: Full
	IniFile	backFull;
	backFull.Read(inFull);
	q.m_nPatchMode = Playlist::PM_GEOMETRY;
	CHECK(q.Read(backFull));
	CHECK_EQ(q.m_nPatchMode, int(Playlist::PM_FULL));
}

TEST(PlaylistAutoAdvance) {
	// Mac addition: the length and unit in [MacPlaylist], only when not 30 seconds
	Playlist	pl;
	pl.m_arrPatch = {"a.whp"};
	IniFile	plain;
	pl.Write(plain);
	CHECK(WriteIni(plain).find("Advance") == std::string::npos);
	pl.m_fAdvanceLength = 8.5;
	pl.m_nAdvanceUnit = AutoAdvance::UNIT_Bars;
	IniFile	ini;
	pl.Write(ini);
	std::string	text = WriteIni(ini);
	CHECK(text.find("AdvanceLength=8.5\r\n") != std::string::npos);
	CHECK(text.find("AdvanceUnit=2\r\n") != std::string::npos);
	std::istringstream	in(text);
	IniFile	back;
	back.Read(in);
	Playlist	q;
	CHECK(q.Read(back));
	CHECK_EQ(q.m_fAdvanceLength, 8.5);
	CHECK_EQ(q.m_nAdvanceUnit, int(AutoAdvance::UNIT_Bars));
	std::istringstream	inPlain(WriteIni(plain));	// without them: 30 seconds
	IniFile	backPlain;
	backPlain.Read(inPlain);
	CHECK(q.Read(backPlain));
	CHECK_EQ(q.m_fAdvanceLength, AutoAdvance::kDefaultLength);
	CHECK_EQ(q.m_nAdvanceUnit, int(AutoAdvance::UNIT_Seconds));
}

TEST(SamplePlaylistValues) {
	fs::path	path = fs::path(WHORLD_TESTDATA_DIR) / "playlists" / "SMC-Mixer_Logitech_8BitDo.whl";
	if (!fs::exists(path))
		return;
	Playlist	pl;
	CHECK(pl.Read(path.string()));
	CHECK_EQ(pl.m_arrPatch.size(), size_t(82));
	CHECK_EQ(pl.m_arrPatch[3], std::string("C:\\Users\\user\\Documents\\Whorld\\bloom_cvx.whp"));
	CHECK_EQ(pl.m_arrMapping.size(), size_t(105));
	const Mapping&	m0 = pl.m_arrMapping[0];
	CHECK_EQ(m0.m_iEvent, int(MIDI_CVM_CONTROL));
	CHECK_EQ(m0.m_iTarget, int(MB::TARGET_StarFactor));
	CHECK_EQ(m0.m_iProp, int(WhorldBase::PARAM_PROP_Val));
	CHECK_EQ(m0.m_iChannel, 0);
	CHECK_EQ(m0.m_iControl, 16);
	CHECK_EQ(m0.m_fStart, 0.0);
	CHECK_EQ(m0.m_fEnd, 100.0);
	const Mapping&	m4 = pl.m_arrMapping[4];	// Start=AAAAAAAAAAAMAFAE, End=AAAAAAAAAAAILEAE
	CHECK_EQ(m4.m_iProp, int(WhorldBase::PARAM_PROP_Amp));
	CHECK_EQ(m4.m_fStart, 67.0);
	CHECK_EQ(m4.m_fEnd, 55.0);
}

TEST(MappingDefaultsAndNames) {
	Mapping	m;
	CHECK_EQ(m.m_iEvent, int(MIDI_CVM_CONTROL));
	CHECK_EQ(m.m_iControl, 1);
	CHECK_EQ(m.m_fEnd, 100.0);
	// 17 miscellaneous targets on Windows, plus the Mac's Hue, Rotate Hue, Invert Color,
	// Mark Downbeat, Modulation On, Modulation Depth, Geometry Mode, Reset Bar Count, the
	// beat and bar steps, Half Beat, Auto Advance, Blackout, and cue then go's Go, Go Now,
	// Cue Next and Previous, Bank Up and Down and Pad 1 to 16, XRay, Record Movie, and
	// Tempo Modulation, Tempo Depth, Tap Tempo, Beat Sync and Beat Source;
	// then the oscillators of the master properties, Hue and the globals,
	// then every oscillator's on/off (the parameters' too)
	CHECK_EQ(int(MB::MISC_TARGETS), 61);
	CHECK_EQ(int(MB::TARGETS), WhorldBase::PARAM_COUNT + WhorldBase::MASTER_COUNT + 61
		+ WhorldBase::MASTER_COUNT + 1 + WhorldBase::GLOBAL_COUNT
		+ WhorldBase::PARAM_COUNT + WhorldBase::MASTER_COUNT + 1 + WhorldBase::GLOBAL_COUNT);
	CHECK_EQ(MB::GetTargetName(MB::TARGET_RecordMovie), std::string("Record Movie"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_RecordMovie), int(MB::TT_BOOL));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_RecordMovie));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_ResetBars), std::string("Reset Bar Count"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_ResetBars), int(MB::TT_ACTION));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_ResetBars));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_GeometryMode), std::string("Geometry Mode"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_GeometryMode), int(MB::TT_BOOL));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_ModDepth), std::string("Audio Depth"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_TempoModOn), std::string("Tempo Modulation"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_TapTempo), int(MB::TT_ACTION));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_FollowMusic), int(MB::TT_BOOL));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_FollowMusic));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_BeatSource), std::string("Beat Source"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_BeatSource), int(MB::TT_RANGE));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_BeatSource));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_ModOn), int(MB::TT_BOOL));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_ModDepth));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_MarkDownbeat), std::string("Reset to 1.1"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_MarkDownbeat), int(MB::TT_ACTION));
	CHECK(!MB::IsMacOnlyTarget(MB::TARGET_Patch));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_Hue));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_MarkDownbeat));
	CHECK(!MB::IsMacOnlyTarget(MB::TARGETS));
	CHECK_EQ(std::string(MB::GetTargetTag(MB::TARGET_RotateHue)), std::string("RotateHue"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_InvertColor), std::string("Invert Color"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_Hue), int(MB::TT_RANGE));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_RotateHue), int(MB::TT_ACTION));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_InvertColor), int(MB::TT_BOOL));
	CHECK_EQ(std::string(MB::GetTargetTag(MB::TARGET_Patch)), std::string("Patch"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_OriginX), std::string("Origin X"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_CanvasScale), std::string("Canvas"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_Clear), int(MB::TT_ACTION));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_Mirror), int(MB::TT_BOOL));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_Zoom), int(MB::TT_RANGE));
	CHECK_EQ(MB::GetEventName(MIDI_CVM_CHAN_AFT), std::string("Channel Aftertouch"));
	CHECK_EQ(MB::FindTargetTag("NoSuch"), -1);
}

TEST(MappingInputMatch) {
	Mapping	cc = MakeMapping(MIDI_CVM_CONTROL, 2, 7, 0);
	CHECK_EQ(cc.IsInputMatch(MakeMidiMsg(CONTROL, 2, 7, 99)), 99);
	CHECK_EQ(cc.IsInputMatch(MakeMidiMsg(CONTROL, 3, 7, 99)), -1);	// channel
	CHECK_EQ(cc.IsInputMatch(MakeMidiMsg(CONTROL, 2, 8, 99)), -1);	// controller
	CHECK_EQ(cc.IsInputMatch(MakeMidiMsg(NOTE_ON, 2, 7, 99)), -1);	// event
	Mapping	wheel = MakeMapping(MIDI_CVM_WHEEL, 0, 0, 0);
	CHECK_EQ(wheel.IsInputMatch(MakeMidiMsg(WHEEL, 0, 0x7f, 0x40)), 0x7f | (0x40 << 7));
	Mapping	prog = MakeMapping(MIDI_CVM_PATCH, 0, 0, 0);
	CHECK_EQ(prog.IsInputMatch(MakeMidiMsg(PATCH, 0, 42, 0)), 42);	// data is P1
	Mapping	learned;
	learned.SetInputMidiMsg(MakeMidiMsg(NOTE_ON, 9, 36, 0));
	CHECK_EQ(learned.m_iEvent, int(MIDI_CVM_NOTE_ON));
	CHECK_EQ(learned.m_iChannel, 9);
	CHECK_EQ(learned.m_iControl, 36);
	CHECK_EQ(learned.GetInputMidiMsg(), MakeMidiMsg(NOTE_ON, 9, 36, 0));
}

TEST(Normalization) {
	CHECK_EQ(MidiManager::NormalizeMidiValue(MIDI_CVM_CONTROL, 0), 0.0);
	CHECK_EQ(MidiManager::NormalizeMidiValue(MIDI_CVM_CONTROL, 64), 0.5);	// exact center
	CHECK_EQ(MidiManager::NormalizeMidiValue(MIDI_CVM_CONTROL, 127), 1.0);
	CHECK_NEAR(MidiManager::NormalizeMidiValue(MIDI_CVM_CONTROL, 65), 64.0 / 126, 1e-15);
	CHECK_EQ(MidiManager::NormalizeMidiValue(MIDI_CVM_WHEEL, 8192), 0.5);
	CHECK_EQ(MidiManager::NormalizeMidiValue(MIDI_CVM_WHEEL, 16383), 1.0);
}

TEST(DispatchParameter) {
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 16, MB::TARGET_StarFactor, WhorldBase::PARAM_PROP_Val));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 17, MB::TARGET_StarFactor, WhorldBase::PARAM_PROP_Wave));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 18, MB::TARGET_LineWidth, WhorldBase::PARAM_PROP_Global));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 19, MB::TARGET_RingGrowth, WhorldBase::PARAM_PROP_Global));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 20, MB::TARGET_Alpha, WhorldBase::PARAM_PROP_Freq, 100, 0));
	mgr.m_midiMaps.SetArray(maps);
	// Star Factor value: -3..3, CC 64 is the exact center
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 16, 64));
	CHECK_EQ(sink.cmds.size(), size_t(1));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_PARAM_Val));
	CHECK_EQ(sink.cmds[0].m_nParam, uint32_t(WhorldBase::PARAM_StarFactor));
	CHECK_EQ(sink.cmds[0].m_prop.dblVal, 0.0);
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::PARAM_CHANGE);
	CHECK_EQ(sink.posts[0].fVal, 0.0);
	// waveform: Trunc(norm * 8), clamped
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 17, 127));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_PARAM_Wave));
	CHECK_EQ(sink.cmds[0].m_prop.intVal, int(WhorldBase::WAVEFORM_COUNT - 1));
	CHECK_EQ(sink.posts[0].iVal, int(WhorldBase::WAVEFORM_COUNT - 1));
	// global: (norm - 0.5) * max * 2, damped
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 18, 127));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_DAMPED_GLOBAL));
	CHECK_EQ(sink.cmds[0].m_prop.dblVal, 50.0);
	// a parameter without a global does nothing
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 19, 127));
	CHECK(sink.cmds.empty() && sink.posts.empty());
	// reversed range: start 100, end 0
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 20, 0));
	CHECK_EQ(sink.cmds[0].m_prop.dblVal, 1.0);
}

TEST(DispatchMasterAndMisc) {
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 1, MB::TARGET_Zoom));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 2, MB::TARGET_Tempo));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 36, MB::TARGET_Fill));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 37, MB::TARGET_Pause));
	maps.push_back(MakeMapping(MIDI_CVM_PATCH, 0, 0, MB::TARGET_Patch));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 3, MB::TARGET_OriginRandom));
	mgr.m_midiMaps.SetArray(maps);
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 1, 64));	// zoom at the slider center: 1
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_ZOOM));
	CHECK_EQ(sink.cmds[0].m_nParam, 1u);	// damped
	CHECK_NEAR(sink.cmds[0].m_prop.dblVal, 1, 1e-12);
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::MASTER_PROP_CHANGE);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 2, 127));	// tempo 0..250, linear
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_MASTER));
	CHECK_NEAR(sink.cmds[0].m_prop.dblVal, Controls::MasterDenorm01(WhorldBase::MASTER_Tempo, 1), 1e-12);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 36, 0));	// velocity 0: fill off
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_DRAW_MODE));
	CHECK_EQ(sink.cmds[0].m_nParam, uint32_t(WhorldBase::DM_FILL));
	CHECK_EQ(sink.cmds[0].m_prop.uintVal, 0u);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 37, 100));
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::PAUSE);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(PATCH, 0, 5, 0));	// program change 5: Round(5/128 * 127) = 5
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::PLAY_PATCH);
	CHECK_EQ(sink.posts[0].iVal, 5);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 3, 127));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_MAIN));
	CHECK_EQ(sink.cmds[0].m_nParam, uint32_t(WhorldBase::MAIN_OrgMotion));
	CHECK_EQ(sink.cmds[0].m_prop.intVal, int(WhorldBase::OM_RANDOM));
}

TEST(ModulationTargets) {
	// Mac additions, carried out by the app (as OSC's /w/mod/...)
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 40, MB::TARGET_MarkDownbeat));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 41, MB::TARGET_ModOn));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 7, MB::TARGET_ModDepth));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 43, MB::TARGET_ResetBars));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 44, MB::TARGET_TempoModOn));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 8, MB::TARGET_TempoModDepth));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 45, MB::TARGET_TapTempo));
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 46, MB::TARGET_FollowMusic));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 9, MB::TARGET_BeatSource));
	mgr.m_midiMaps.SetArray(maps);
	using Post = MidiManager::Post;
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 40, 100));
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::MODULATION);
	CHECK_EQ(sink.posts[0].iVal, 2);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 40, 0));	// the release: nothing
	CHECK(sink.cmds.empty());
	CHECK(sink.posts.empty());
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 41, 0));	// off
	CHECK_EQ(sink.posts[0].type, Post::MODULATION);
	CHECK_EQ(sink.posts[0].iVal, 0);
	CHECK_EQ(sink.posts[0].fVal, 0.0);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 41, 100));	// on
	CHECK_EQ(sink.posts[0].fVal, 1.0);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 7, 127));	// depth, 0 to 1
	CHECK_EQ(sink.posts[0].iVal, 1);
	CHECK_NEAR(sink.posts[0].fVal, 1.0, 1e-12);
	CHECK(sink.cmds.empty());
	sink.Clear();
	auto	post = [&](uint8_t nType, uint8_t nKey, uint8_t nVal) {
		sink.Clear();
		mgr.OnMidiEvent(MakeMidiMsg(nType, 0, nKey, nVal));
		return sink.posts.empty() ? Post() : sink.posts[0];
	};
	CHECK_EQ(post(NOTE_ON, 44, 100).iVal, 9);	// Tempo Modulation on
	CHECK_EQ(post(NOTE_ON, 44, 100).fVal, 1.0);
	CHECK_EQ(post(NOTE_ON, 44, 0).fVal, 0.0);
	CHECK_EQ(post(CONTROL, 8, 127).iVal, 10);	// its depth
	CHECK_EQ(post(NOTE_ON, 45, 100).iVal, 11);	// a tap
	post(NOTE_ON, 45, 0);	// its release: nothing
	CHECK(sink.posts.empty());
	CHECK_EQ(post(NOTE_ON, 46, 100).iVal, 12);	// Beat Sync
	CHECK_EQ(post(CONTROL, 9, 0).iVal, 14);	// Beat Source: a third each
	CHECK_EQ(post(CONTROL, 9, 0).fVal, 0.0);
	CHECK_EQ(post(CONTROL, 9, 64).fVal, 1.0);
	CHECK_EQ(post(CONTROL, 9, 127).fVal, 2.0);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 43, 100));	// Reset Bar Count, on a press
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::MODULATION);
	CHECK_EQ(sink.posts[0].iVal, 3);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 43, 0));	// not on its release
	CHECK(sink.posts.empty());
	// Beat Back ... Half Beat: kinds 4 to 8, on a press
	MappingArray	nudges;
	int	aTarget[] = {MB::TARGET_BeatBack, MB::TARGET_BeatForward, MB::TARGET_BarBack, MB::TARGET_BarForward, MB::TARGET_HalfBeat};
	for (int i = 0; i < 5; i++)
		nudges.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 50 + i, aTarget[i]));
	mgr.m_midiMaps.SetArray(nudges);
	for (int i = 0; i < 5; i++) {
		sink.Clear();
		mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 50 + i, 100));
		CHECK_EQ(sink.posts.size(), size_t(1));
		CHECK_EQ(sink.posts[0].type, Post::MODULATION);
		CHECK_EQ(sink.posts[0].iVal, 4 + i);
		sink.Clear();
		mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 50 + i, 0));
		CHECK(sink.posts.empty());
	}
	CHECK_EQ(MB::GetTargetName(MB::TARGET_HalfBeat), std::string("Half Beat"));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_HalfBeat));
}

TEST(GeometryModeTarget) {
	// Mac addition: V1's MIDI PatchMode, carried out by the app
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_GeometryMode));	// so in [MacMapping]
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 42, MB::TARGET_GeometryMode));
	mgr.m_midiMaps.SetArray(maps);
	using Post = MidiManager::Post;
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 42, 100));	// on
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::PATCH_MODE);
	CHECK_EQ(sink.posts[0].iVal, 1);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 42, 0));	// off
	CHECK_EQ(sink.posts[0].type, Post::PATCH_MODE);
	CHECK_EQ(sink.posts[0].iVal, 0);
}

TEST(AutoAdvanceTarget) {
	// Mac addition: start and stop the playlist's auto-advance, by the app
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_AutoAdvance));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_AutoAdvance), std::string("Auto Advance"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_AutoAdvance), int(MB::TT_BOOL));
	RecordingSink	sink;
	MidiManager	mgr(sink);
	using Post = MidiManager::Post;
	mgr.DispatchTarget(MB::TARGET_AutoAdvance, -1, 1);
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::AUTO_ADVANCE);
	CHECK_EQ(sink.posts[0].iVal, 1);
	sink.Clear();
	mgr.DispatchTarget(MB::TARGET_AutoAdvance, -1, 0);
	CHECK_EQ(sink.posts[0].iVal, 0);
}

TEST(BlackoutTarget) {
	// Mac addition: fade the picture to black and back, by the app
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_Blackout));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_Blackout), std::string("Blackout"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_Blackout), int(MB::TT_BOOL));
	RecordingSink	sink;
	MidiManager	mgr(sink);
	using Post = MidiManager::Post;
	mgr.DispatchTarget(MB::TARGET_Blackout, -1, 1);
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::BLACKOUT);
	CHECK_EQ(sink.posts[0].iVal, 1);
	sink.Clear();
	mgr.DispatchTarget(MB::TARGET_Blackout, -1, 0);
	CHECK_EQ(sink.posts[0].iVal, 0);
}

TEST(RecordMovieTarget) {
	// Mac addition (Phase 10.4): Record Movie, by the app, as Blackout
	RecordingSink	sink;
	MidiManager	mgr(sink);
	using Post = MidiManager::Post;
	mgr.DispatchTarget(MB::TARGET_RecordMovie, -1, 1);
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::RECORD);
	CHECK_EQ(sink.posts[0].iVal, 1);
	sink.Clear();
	mgr.DispatchTarget(MB::TARGET_RecordMovie, -1, 0);
	CHECK_EQ(sink.posts[0].iVal, 0);
}

TEST(ToggleMapping) {
	// Mac addition: a Toggle mapping to a switch asks the main thread to
	// flip it on each press and ignores the release; without Toggle a
	// switch follows the input (on while held), as on Windows
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	Mapping	pad = MakeMapping(MIDI_CVM_NOTE_ON, 0, 36, MB::TARGET_Convex);
	pad.m_iToggle = 1;
	maps.push_back(pad);
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 37, MB::TARGET_Reverse));	// momentary
	mgr.m_midiMaps.SetArray(maps);
	using Post = MidiManager::Post;
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 36, 100));
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::TOGGLE);
	CHECK_EQ(sink.posts[0].iVal, int(MB::TARGET_Convex));
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 36, 0));	// its release: nothing
	CHECK(sink.posts.empty());
	CHECK(sink.cmds.empty());
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 37, 0));	// momentary: off on release
	CHECK_EQ(sink.cmds.size(), size_t(1));
	CHECK_EQ(sink.cmds[0].m_prop.boolVal, false);
	// written only when set, and read back
	IniFile	f;
	MappingArray	out;
	out.push_back(pad);
	out.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 37, MB::TARGET_Reverse));
	out.Write(f);
	std::string	text = WriteIni(f);
	CHECK(text.find("Toggle=1") != std::string::npos);
	CHECK(text.find("Toggle=0") == std::string::npos);
	MappingArray	in;
	in.Read(f);
	CHECK_EQ(in.size(), size_t(2));
	CHECK_EQ(in[0].m_iToggle, 1);
	CHECK_EQ(in[1].m_iToggle, 0);
}

TEST(XRayTarget) {
	// Mac addition: XRay maps as Fill and Outline do, a draw mode bit
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_XRay));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_XRay), std::string("XRay"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_XRay), int(MB::TT_BOOL));
	RecordingSink	sink;
	MidiManager	mgr(sink);
	using Post = MidiManager::Post;
	mgr.DispatchTarget(MB::TARGET_XRay, -1, 1);
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::SET_DRAW_MODE);
	CHECK_EQ(sink.posts[0].nMask, uint32_t(WhorldBase::DM_XRAY));
	CHECK_EQ(sink.posts[0].nValue, uint32_t(WhorldBase::DM_XRAY));
}

TEST(PlaylistSlotMapping) {
	// Mac addition: MIDI Learn maps a Playlist row as the Patch target with
	// one value (start = end), its position; a release as a note on of
	// velocity 0 doesn't play it again
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	const double	slot5 = 5 * 100.0 / 127;
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 40, MB::TARGET_Patch, 0, slot5, slot5));
	mgr.m_midiMaps.SetArray(maps);
	using Post = MidiManager::Post;
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 40, 100));
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::PLAY_PATCH);
	CHECK_EQ(sink.posts[0].iVal, 5);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 40, 0));	// its release
	CHECK(sink.posts.empty());
}

TEST(CueTargets) {
	// Mac addition: cue, then go, for pads; presses only, the app's
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_Go));
	CHECK(MB::IsMacOnlyTarget(MB::TARGET_Pad16));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_GoNow), std::string("Go Now"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_Pad16), std::string("Pad 16"));
	CHECK_EQ(MB::GetTargetType(MB::TARGET_Pad1), int(MB::TT_ACTION));
	RecordingSink	sink;
	MidiManager	mgr(sink);
	using Post = MidiManager::Post;
	mgr.DispatchTarget(MB::TARGET_Go, -1, 1);
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, Post::CUE);
	CHECK_EQ(sink.posts[0].iVal, 0);
	sink.Clear();
	mgr.DispatchTarget(MB::TARGET_BankDown, -1, 1);
	CHECK_EQ(sink.posts[0].iVal, 5);
	sink.Clear();
	mgr.DispatchTarget(MB::TARGET_Pad3, -1, 1);
	CHECK_EQ(sink.posts[0].iVal, 16 + 2);
	sink.Clear();
	mgr.DispatchTarget(MB::TARGET_Pad3, -1, 0);	// its release
	CHECK(sink.posts.empty());
}

TEST(MacOnlyMappingsHaveTheirOwnSection) {
	// Windows reads an unknown target as Ring Growth, so mappings to Mac-only
	// targets go in [MacMapping], with their place in the list
	Playlist	pl;
	pl.m_arrPatch = {"a.whp"};
	pl.m_arrMapping.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 1, MB::TARGET_Zoom));
	pl.m_arrMapping.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 40, MB::TARGET_MarkDownbeat));
	pl.m_arrMapping.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 2, MB::TARGET_Tempo));
	pl.m_arrMapping.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 3, MB::TARGET_Hue));
	IniFile	out;
	pl.Write(out);
	std::string	text = WriteIni(out);
	CHECK(text.find("[Mapping]\r\nCount=2\r\n") != std::string::npos);	// what Windows reads
	CHECK(text.find("[MacMapping]\r\nCount=2\r\n") != std::string::npos);
	CHECK(text.find("[Mapping\\1]\r\nEvent=CONTROL\r\nTarget=Tempo") != std::string::npos);
	CHECK(text.find("Target=MarkDownbeat") != std::string::npos);
	CHECK(text.find("Position=1") != std::string::npos);
	CHECK(text.find("Position=3") != std::string::npos);
	std::istringstream	in(text);
	IniFile	back;
	back.Read(in);
	Playlist	q;
	CHECK(q.Read(back));
	CHECK_EQ(q.m_arrMapping.size(), size_t(4));
	if (q.m_arrMapping.size() == 4) {	// back in their places
		CHECK_EQ(q.m_arrMapping[0].m_iTarget, int(MB::TARGET_Zoom));
		CHECK_EQ(q.m_arrMapping[1].m_iTarget, int(MB::TARGET_MarkDownbeat));
		CHECK_EQ(q.m_arrMapping[1].m_iControl, 40);
		CHECK_EQ(q.m_arrMapping[2].m_iTarget, int(MB::TARGET_Tempo));
		CHECK_EQ(q.m_arrMapping[3].m_iTarget, int(MB::TARGET_Hue));
	}
	// an older Mac playlist, with them in [Mapping]: read there, moved on writing
	std::string	old = "[Mapping]\r\nCount=1\r\n[Mapping\\0]\r\nEvent=CONTROL\r\nTarget=Hue\r\nChannel=0\r\nControl=3\r\n";
	std::istringstream	in2(old);
	IniFile	ini2;
	ini2.Read(in2);
	MappingArray	arr;
	arr.Read(ini2);
	CHECK_EQ(arr.size(), size_t(1));
	CHECK_EQ(arr[0].m_iTarget, int(MB::TARGET_Hue));
	// a target a later version added: skipped, not read as Ring Growth
	std::string	later = "[Mapping]\r\nCount=0\r\n[MacMapping]\r\nCount=1\r\n[MacMapping\\0]\r\nEvent=CONTROL\r\nTarget=NoSuch\r\nPosition=0\r\n";
	std::istringstream	in3(later);
	IniFile	ini3;
	ini3.Read(in3);
	MappingArray	arr3;
	arr3.Read(ini3);
	CHECK(arr3.empty());
	// none: no section, as before
	pl.m_arrMapping.resize(1);
	IniFile	plain;
	pl.Write(plain);
	CHECK(WriteIni(plain).find("MacMapping") == std::string::npos);
}

TEST(OscillatorTargets) {
	// Mac addition (2026-12-08): one per master property, Hue and global,
	// after every other target, each with Wave, Amp, Freq and PW
	CHECK_EQ(int(MB::TARGET_OSC_FIRST), int(MB::TARGET_BeatSource) + 1);
	CHECK_EQ(int(MB::OSC_TARGETS), WhorldBase::MASTER_COUNT + 1 + WhorldBase::GLOBAL_COUNT);
	for (int t = MB::TARGET_OSC_FIRST; t < MB::TARGET_SWITCH_FIRST; t++) {
		CHECK(MB::IsMacOnlyTarget(t));
		CHECK(MB::TargetHasProperty(t));
		CHECK_EQ(MB::GetTargetType(t), int(MB::TT_RANGE));
		CHECK_EQ(MB::FindTargetTag(MB::GetTargetTag(t)), t);
		int	nOwner = -1, iIndex = -1;
		CHECK(MB::GetOscTarget(t, nOwner, iIndex));
		CHECK(Patch::IsValidOsc(nOwner, iIndex));
		CHECK_EQ(MB::FindOscTarget(nOwner, iIndex), t);
	}
	CHECK(!MB::IsOscTarget(MB::TARGET_RecordMovie));
	CHECK_EQ(std::string(MB::GetTargetTag(MB::TARGET_SpeedOsc)), std::string("SpeedOsc"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_HueOsc), std::string("Hue Osc"));
	CHECK_EQ(std::string(MB::GetTargetTag(MB::TARGET_LineWidthGlobalOsc)), std::string("LineWidthGlobalOsc"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_LineWidthGlobalOsc), std::string("Line Width Global Osc"));
	CHECK_EQ(MB::FindOscTarget(Patch::OSC_Global, WhorldBase::PARAM_RingGrowth), -1);	// no global
	// dispatch: the render thread's command and the main thread's post
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 1, MB::TARGET_ZoomOsc, WhorldBase::PARAM_PROP_Amp));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 2, MB::TARGET_HueOsc, WhorldBase::PARAM_PROP_Wave));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 3, MB::TARGET_PinwheelGlobalOsc, WhorldBase::PARAM_PROP_Freq));
	maps.push_back(MakeMapping(MIDI_CVM_CONTROL, 0, 4, MB::TARGET_TempoOsc, WhorldBase::PARAM_PROP_Val));	// no such column
	mgr.m_midiMaps.SetArray(maps);
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 1, 127));	// full: a swing over Zoom's whole slider
	CHECK_EQ(sink.cmds.size(), size_t(1));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_OSC));
	int	nOwner, iIndex, iProp;
	MidiManager::OscCmdUnpack(sink.cmds[0].m_nParam, nOwner, iIndex, iProp);
	CHECK_EQ(nOwner, int(Patch::OSC_Master));
	CHECK_EQ(iIndex, int(WhorldBase::MASTER_Zoom));
	CHECK_EQ(iProp, int(WhorldBase::PARAM_PROP_Amp));
	CHECK_NEAR(sink.cmds[0].m_prop.dblVal, (Controls::MasterDenorm01(WhorldBase::MASTER_Zoom, 1)
		- Controls::MasterDenorm01(WhorldBase::MASTER_Zoom, 0)) / 2, 1e-12);
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::OSC_CHANGE);
	CHECK_EQ(sink.posts[0].iVal, int(Patch::OSC_Master));
	CHECK_EQ(sink.posts[0].iParam, int(WhorldBase::MASTER_Zoom));
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 2, 127));	// the last waveform
	CHECK_EQ(sink.posts[0].iVal, int(Patch::OSC_Hue));
	CHECK_EQ(sink.posts[0].fVal, double(WhorldBase::WAVEFORM_COUNT - 1));
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 3, 127));	// 1 Hz, as a parameter's
	CHECK_EQ(sink.posts[0].iVal, int(Patch::OSC_Global));
	CHECK_EQ(sink.posts[0].iParam, int(WhorldBase::PARAM_Pinwheel));
	CHECK_NEAR(sink.posts[0].fVal, 1, 1e-12);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 0, 4, 127));
	CHECK(sink.cmds.empty() && sink.posts.empty());
	// saved by tag, in [MacMapping]; a Value or Global read back as Amp
	Playlist	pl;
	pl.m_arrPatch = {"a.whp"};
	pl.m_arrMapping = maps;
	IniFile	out;
	pl.Write(out);
	std::string	text = WriteIni(out);
	CHECK(text.find("[Mapping]\r\nCount=0\r\n") != std::string::npos);
	CHECK(text.find("Target=PinwheelGlobalOsc\r\nProp=Freq") != std::string::npos);
	std::istringstream	in(text);
	IniFile	back;
	back.Read(in);
	Playlist	q;
	CHECK(q.Read(back));
	CHECK_EQ(q.m_arrMapping.size(), size_t(4));
	if (q.m_arrMapping.size() == 4) {
		CHECK(q.m_arrMapping[2] == maps[2]);
		CHECK_EQ(q.m_arrMapping[3].m_iTarget, int(MB::TARGET_TempoOsc));
		CHECK_EQ(q.m_arrMapping[3].m_iProp, int(WhorldBase::PARAM_PROP_Amp));
	}
}

TEST(LearnModeAndFiltering) {
	RecordingSink	sink;
	MidiManager	mgr(sink);
	mgr.OnMidiEvent(0xF8);	// clock: system message, ignored
	mgr.OnMidiEvent(0x01000090);	// not a short message
	CHECK(sink.posts.empty());
	mgr.SetLearnMode(true);
	mgr.OnMidiEvent(MakeMidiMsg(CONTROL, 4, 21, 9));
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::MIDI_EVENT);
	CHECK_EQ(sink.posts[0].nMsg, MakeMidiMsg(CONTROL, 4, 21, 9));
}

TEST(RandomPhaseTargetTellsTheApp) {
	// Mac addition: the render thread gets the command, and the app a
	// notice, for the Perform Bar's readout
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 43, MB::TARGET_RandomPhase));
	mgr.m_midiMaps.SetArray(maps);
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 43, 100));
	CHECK_EQ(sink.cmds.size(), size_t(1));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_RANDOM_PHASE));
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::RANDOM_PHASE);
}

TEST(ClearTargetTellsTheApp) {
	// Mac addition: the render thread clears, and the app gets a notice, so
	// the Properties' Clear flashes
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 44, MB::TARGET_Clear));
	mgr.m_midiMaps.SetArray(maps);
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 44, 100));
	CHECK_EQ(sink.cmds.size(), size_t(1));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_EMPTY));
	CHECK_EQ(sink.posts.size(), size_t(1));
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::CLEAR);
}

int main() { return RunAllTests(); }

// Mac addition (2026-12-08): every oscillator's on/off, a switch target each
TEST(OscillatorSwitchTargets) {
	CHECK_EQ(int(MB::SWITCH_TARGETS), WhorldBase::PARAM_COUNT + WhorldBase::MASTER_COUNT + 1 + WhorldBase::GLOBAL_COUNT);
	for (int t = MB::TARGET_SWITCH_FIRST; t < MB::TARGETS; t++) {
		CHECK(MB::IsMacOnlyTarget(t));
		CHECK(!MB::IsOscTarget(t));
		CHECK(!MB::TargetHasProperty(t));
		CHECK_EQ(MB::GetTargetType(t), int(MB::TT_BOOL));
		CHECK_EQ(MB::FindTargetTag(MB::GetTargetTag(t)), t);
		int	nOwner = -1, iIndex = -1;
		CHECK(MB::GetOscSwitchTarget(t, nOwner, iIndex));
		CHECK(Patch::IsValidOscOff(nOwner, iIndex));
		CHECK_EQ(MB::FindOscSwitchTarget(nOwner, iIndex), t);
	}
	CHECK_EQ(std::string(MB::GetTargetTag(MB::TARGET_RingGrowthOscOn)), std::string("RingGrowthOscOn"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_StarFactorOscOn), std::string("Star Factor Osc On"));
	CHECK_EQ(std::string(MB::GetTargetTag(MB::TARGET_SpeedOscOn)), std::string("SpeedOscOn"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_HueOscOn), std::string("Hue Osc On"));
	CHECK_EQ(MB::GetTargetName(MB::TARGET_LineWidthGlobalOscOn), std::string("Line Width Global Osc On"));
	// a note: on while held (0 at its release, off); the render thread and the document both told
	RecordingSink	sink;
	MidiManager	mgr(sink);
	MappingArray	maps;
	maps.push_back(MakeMapping(MIDI_CVM_NOTE_ON, 0, 60, MB::TARGET_StarFactorOscOn, 0));
	mgr.m_midiMaps.SetArray(maps);
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 60, 0));	// released: off
	CHECK_EQ(sink.cmds.size(), size_t(1));
	CHECK_EQ(sink.cmds[0].m_nCmd, uint32_t(WhorldBase::RC_SET_OSC_OFF));
	CHECK_EQ(sink.cmds[0].m_prop.dblVal, 1.0);
	int	nOwner, iIndex, iProp;
	MidiManager::OscCmdUnpack(sink.cmds[0].m_nParam, nOwner, iIndex, iProp);
	CHECK_EQ(nOwner, int(Patch::OSC_Param));
	CHECK_EQ(iIndex, int(WhorldBase::PARAM_StarFactor));
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::OSC_SWITCH);
	CHECK_EQ(sink.posts[0].fVal, 1.0);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 60, 100));	// pressed: on
	CHECK_EQ(sink.cmds[0].m_prop.dblVal, 0.0);
	// a Toggle mapping leaves the flip to the app, as other switches
	maps[0].m_iToggle = 1;
	mgr.m_midiMaps.SetArray(maps);
	sink.Clear();
	mgr.OnMidiEvent(MakeMidiMsg(NOTE_ON, 0, 60, 100));
	CHECK(sink.cmds.empty());
	CHECK_EQ(sink.posts[0].type, MidiManager::Post::TOGGLE);
	CHECK_EQ(sink.posts[0].iVal, int(MB::TARGET_StarFactorOscOn));
}
