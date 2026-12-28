// Copyleft 2005 Chris Korda (original Patch.h)
// Port to macOS: Copyright 2026 Jeff Matson. Part of Whorld for macOS.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. The original Whorld source is licensed GPL version 2 or
// any later version. See the LICENSE file at the repository root.

#pragma once

// ported from Patch.h CPatch: patch container and .whp file I/O.
//
// Differences from the original:
//   - Read/Write return false (with an optional error message) instead of
//     throwing CFileException or showing a message box;
//   - Read/Write also accept streams, for testing;
//   - the CComVariant GetParam/SetParam overloads are UI-side and not
//     ported; the VARIANT_PROP versions (GetParamRC/SetParamRC) are.
//
// File format: text, one "tag<TAB>values" line per item, as written by
// MFC CStdioFile in text mode, so lines end in CRLF. Write emits CRLF so
// output is byte-identical to Windows; Read accepts CRLF or LF.

#include "whorld/WhorldBase.h"

#include <iosfwd>
#include <ostream>
#include <string>

namespace whorld {

// DPoint to string conversion; needed for Origin in main properties
std::ostream& operator<<(std::ostream& os, const DPoint& pt);
// replaces the D2D_POINT_2F, D2D1_SIZE_F and D2D1_COLOR_F operators
std::ostream& operator<<(std::ostream& os, const PointF& pt);
std::ostream& operator<<(std::ostream& os, const SizeF& sz);
std::ostream& operator<<(std::ostream& os, const ColorF& clr);

class Patch : public WhorldBase {
public:
// Construction
	Patch() {}	// use SetDefaults to initialize this object
	~Patch() {}

// Public data
	PARAM_TABLE		m_aParam;	// table of parameter rows
	MASTER_PROPS	m_master;	// master properties
	MAIN_PROPS		m_main;		// main properties
	// Mac addition: who made the patch (UTF-8, one line), "" if not known.
	// Saved as an "Author" line, which Windows Whorld ignores.
	std::string		m_sAuthor;
	// Mac addition (the user's request, 2026-12-08): oscillators for the
	// master properties, the global parameters and Hue, as the parameters
	// have (waveform, amplitude in the control's units, frequency, pulse
	// width). Saved as four more numbers on the property's line (a global's,
	// after its Global), only when set: Windows Whorld reads the numbers it
	// expects and ignores the rest, and drops them if it saves the patch.
	struct OSC_ROW {
		int		iWave;
		double	fAmp;
		double	fFreq;
		double	fPW;
		bool	bOff = false;	// switched off (see m_abParamOscOff); not part of IsDefault
		double	fBeats = 0;		// locked to the beat (see m_afParamOscBeats); not part of IsDefault
		bool	IsDefault() const { return !iWave && !fAmp && !fFreq && fPW == 0.5; }
	};
	enum {	// which control an extra oscillator belongs to
		OSC_Master,	// index: master property
		OSC_Global,	// index: parameter (a global parameter's)
		OSC_Hue,	// index: 0
		OSC_Param,	// index: parameter; its own oscillator (only IsOscOff, SetOscOff)
	};
	OSC_ROW		m_aMasterOsc[MASTER_COUNT];
	OSC_ROW		m_aGlobalOsc[PARAM_COUNT];	// by parameter; only the global parameters' are used
	OSC_ROW		m_oscHue;
	static const OSC_ROW	m_oscDefault;	// none
	OSC_ROW&	GetOscRow(int nOwner, int iIndex);
	const OSC_ROW&	GetOscRow(int nOwner, int iIndex) const;
	// iProp: PARAM_PROP_Wave, _Amp, _Freq or _PW
	double	GetOscProp(int nOwner, int iIndex, int iProp) const;
	void	SetOscProp(int nOwner, int iIndex, int iProp, double fVal);
	static bool	IsValidOsc(int nOwner, int iIndex);
	// Mac addition (the user's request, 2026-12-08): an oscillator switched
	// off by the click on its row's wave: it keeps running, so switching it
	// on resumes in step, but moves nothing; its settings are kept. A
	// parameter's in m_abParamOscOff, the others' in OSC_ROW::bOff. Saved
	// as one "OscOff" line naming them by their MIDI targets' tags
	// (RingGrowth, SpeedOsc, HueOsc, LineWidthGlobalOsc), only when one is
	// off: Windows Whorld skips the line, and drops it if it saves the patch.
	bool		m_abParamOscOff[PARAM_COUNT] = {};
	static bool	IsValidOscOff(int nOwner, int iIndex);
	bool	IsOscOff(int nOwner, int iIndex) const;
	void	SetOscOff(int nOwner, int iIndex, bool bOff);
	static std::string	OscOffTag(int nOwner, int iIndex);
	static bool	FindOscOffTag(const std::string& sTag, int& nOwner, int& iIndex);
	static const char* const kOscOffTag;	// "OscOff"
	// Mac addition (the user's request, 2026-12-28): an oscillator locked to
	// the beat: one cycle every so many beats of the app's Tempo, the top of
	// its swing on the one (WhorldEngine::LockToBeat), whether or not Tempo
	// Modulation is on. 0: not locked, it runs at its frequency. Its
	// frequency is kept at about the same speed, for where there's no beat
	// and for Windows Whorld; setting the frequency (SetParamRC, SetOscProp)
	// unlocks it. A parameter's in m_afParamOscBeats, the others' in
	// OSC_ROW::fBeats. Saved as one "OscBeats" line of tags (as OscOff's)
	// and beats, only when one is locked: Windows Whorld skips the line, and
	// drops it if it saves the patch.
	double		m_afParamOscBeats[PARAM_COUNT] = {};
	static constexpr double	kMaxOscBeats = 1024;
	double	GetOscBeats(int nOwner, int iIndex) const;
	void	SetOscBeats(int nOwner, int iIndex, double fBeats);	// 0: unlocked
	// the locked oscillators' frequencies at a tempo (BPM), as a patch is
	// saved (the user's request, 2026-12-28): what Windows Whorld runs them at
	void	SetOscBeatsTempo(double fTempo);
	// where in its cycle a waveform is at the top of its swing, 0 to 1 (a
	// ramp up: where it's just been; the random ones: where they change)
	static double	WaveTop(int iWave);
	static const char* const kOscBeatsTag;	// "OscBeats"
	// Mac addition (the user's request, 2026-12-17: one Tempo for the
	// app): Origin Random jumps every so many beats of the app's Tempo
	// (0.25 to 16), instead of at the patch's own Tempo. -1 until set:
	// then it's the Tempo's (OriginBeatsFromTempo), so a patch from Windows
	// keeps about its rhythm. Saved as an "OriginBeats" line, only when
	// set: Windows Whorld skips the line, and drops it if it saves the
	// patch; its Tempo line is kept as it was.
	double		m_fOriginBeats = -1;
	double	GetOriginBeats() const { return m_fOriginBeats >= 0 ? m_fOriginBeats : OriginBeatsFromTempo(m_master.fTempo); }
	// the nearest of 1/4, 1/2, 1, 2, 4, 8 and 16 beats to a jump at fTempo
	// jumps a minute, at 120 BPM (0 for none: a Tempo of 0)
	static double	OriginBeatsFromTempo(double fTempo);
	static const char* const kOriginBeatsTag;	// "OriginBeats"

// Attributes
	void	SetDefaults();
	const PARAM_ROW&	GetParamRow(int iParam) const;
	PARAM_ROW&	GetParamRow(int iParam);
	void	GetParamRC(int iParam, int iProp, VARIANT_PROP& prop) const;
	void	SetParamRC(int iParam, int iProp, const VARIANT_PROP& prop);
	double	GetMasterProp(int iProp) const;
	void	SetMasterProp(int iProp, double fVal);
	void	GetMainProp(int iProp, VARIANT_PROP& prop) const;
	void	SetMainProp(int iProp, const VARIANT_PROP& prop);
	double	GetGlobalParam(int iParam) const;
	void	SetGlobalParam(int iParam, double fVal);
	// Mac addition, Geometry patch mode (V1's Edit > Patch Mode > Geometry,
	// narrowed at the user's request): what a patch played in Geometry mode
	// changes. Chosen in Settings (the user's request, 2026-12-09); by
	// default the ring's shape and motion, keeping ring color (Color Speed,
	// Lightness, Saturation, Alpha), background color (Bk Hue ... Bk
	// Alpha), master and main properties and the Global column.
	struct GeometryMask {
		bool	abParam[PARAM_COUNT];	// parameter rows taken (Val, and the oscillator with bOscillators)
		bool	abMaster[MASTER_COUNT];	// master properties taken (and the oscillator with bOscillators)
		bool	abMain[MAIN_COUNT];		// main properties taken; DrawMode's is unused (nDrawMode)
		unsigned int	nDrawMode;		// the DrawMode bits taken (DM_FILL, DM_OUTLINE, DM_XRAY)
		bool	bGlobals;		// the Global column (and the globals' oscillators with bOscillators)
		bool	bOscillators;	// a control taken takes its oscillator too (else only its value)
		static GeometryMask	Default();
		// Items by tag: a parameter's, master or main property's (RingGrowth,
		// Zoom, Mirror; not DrawMode), Fill, Outline, XRay, Globals,
		// Oscillators. False if the tag isn't one.
		static const char* const	m_aDrawModeTag[3];	// Fill, Outline, XRay
		bool	Get(const std::string& sTag, bool& bOn) const;
		bool	Set(const std::string& sTag, bool bOn);
		bool	operator==(const GeometryMask& m) const;
		bool	operator!=(const GeometryMask& m) const { return !(*this == m); }
	};
	// a parameter the default mask takes
	static bool	IsGeometryParam(int iParam);
	// Copies what the mask takes from src (by default, the geometry rows'
	// value and oscillator: Val, Wave, Amp, Freq, PW, not their Global)
	void	MergeGeometry(const Patch& src, const GeometryMask& mask = GeometryMask::Default());

// Operations
	static std::string	ParamToString(int iProp, const VARIANT_PROP& prop);
	static std::string	MasterToString(int iProp, const VARIANT_PROP& prop);
	static std::string	MainToString(int iProp, const VARIANT_PROP& prop);
	bool	Read(const std::string& sPath, std::string* pError = nullptr);
	bool	Write(const std::string& sPath, std::string* pError = nullptr) const;
	bool	Read(std::istream& in, std::string* pError = nullptr);
	bool	Write(std::ostream& out) const;
	static std::string	AuthorForFile(const std::string& sAuthor);	// as written: one line, trimmed
	static const char* const kAuthorTag;	// "Author"

protected:
// Constants
	enum {
		FILE_VERSION = 4	// file format version number
	};
	static const char* const FILE_ID;		// file format signature

// Helpers
	bool	ParseLine(std::string sLine);
};

inline const Patch::PARAM_ROW& Patch::GetParamRow(int iParam) const
{
	return m_aParam.row[iParam];
}

inline Patch::PARAM_ROW& Patch::GetParamRow(int iParam)
{
	return m_aParam.row[iParam];
}

inline double Patch::GetMasterProp(int iProp) const
{
	return m_master.a[iProp];
}

inline void Patch::SetMasterProp(int iProp, double fVal)
{
	m_master.a[iProp] = fVal;
}

inline double Patch::GetGlobalParam(int iParam) const
{
	return m_aParam.row[iParam].fGlobal;
}

inline void Patch::SetGlobalParam(int iParam, double fVal)
{
	m_aParam.row[iParam].fGlobal = fVal;
}

} // namespace whorld
