// Copyleft 2005 Chris Korda (original Patch.cpp)
// Port to macOS: Copyright 2026 Jeff Matson. Part of Whorld for macOS.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. The original Whorld source is licensed GPL version 2 or
// any later version. See the LICENSE file at the repository root.

#include "whorld/Patch.h"
#include "whorld/FormatIO.h"
#include "MsvcFormat.h"

#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <sstream>

namespace whorld {

namespace {

// ported from StringTpl.h ValToString: convert value via ostream
template <typename T>
std::string ValToString(const T& inVal)
{
	std::ostringstream oss;
	oss << inVal;	// convert value to string
	return oss.str();
}

// CString::TrimLeft() with no arguments: trims _istspace characters
void TrimLeft(std::string& s)
{
	size_t	i = s.find_first_not_of(" \t\n\v\f\r");
	s.erase(0, i == std::string::npos ? s.size() : i);
}

// CStdioFile::ReadString in text mode: strips the line terminator. Text
// mode turns CRLF into LF before ReadString sees it.
bool ReadLine(std::istream& in, std::string& sLine)
{
	if (!std::getline(in, sLine))
		return false;
	if (!sLine.empty() && sLine.back() == '\r')
		sLine.pop_back();
	return true;
}

const char* const kNewline = "\r\n";	// CStdioFile text mode writes CRLF

} // namespace

std::ostream& operator<<(std::ostream& os, const DPoint& pt)
{
	os << "(" << pt.x << "," << pt.y << ")";
	return os;
}

std::ostream& operator<<(std::ostream& os, const PointF& pt)
{
	os << "(" << pt.x << "," << pt.y << ")";
	return os;
}

std::ostream& operator<<(std::ostream& os, const SizeF& sz)
{
	os << "(" << sz.width << "," << sz.height << ")";
	return os;
}

std::ostream& operator<<(std::ostream& os, const ColorF& clr)
{
	os << "(" << clr.r << "," << clr.g << "," << clr.b << "," << clr.a << ")";
	return os;
}

const char* const Patch::FILE_ID = "WHORLD%d";	// placeholder for version number

// ported from Patch.cpp CPatch::SetDefaults
void Patch::SetDefaults()
{
	SetParamDefaults(m_aParam);
	m_master = m_masterDefault;
	m_main = m_mainDefault;
	m_sAuthor.clear();	// Mac addition
	m_fOriginBeats = -1;	// Mac addition: from the Tempo
	std::fill(std::begin(m_aMasterOsc), std::end(m_aMasterOsc), m_oscDefault);	// Mac addition
	std::fill(std::begin(m_aGlobalOsc), std::end(m_aGlobalOsc), m_oscDefault);
	m_oscHue = m_oscDefault;
	std::fill(std::begin(m_abParamOscOff), std::end(m_abParamOscOff), false);
	std::fill(std::begin(m_afParamOscBeats), std::end(m_afParamOscBeats), 0.0);
}

// Mac addition: oscillators for the master properties, globals and Hue
const Patch::OSC_ROW	Patch::m_oscDefault = {0, 0, 0, 0.5};

bool Patch::IsValidOsc(int nOwner, int iIndex)
{
	switch (nOwner) {
	case OSC_Master: return IsValidMasterProp(iIndex);
	case OSC_Global: return IsValidParamIdx(iIndex) && MapParamToGlobal(iIndex) >= 0;
	case OSC_Hue: return iIndex == 0;
	default: return false;
	}
}

bool Patch::IsValidOscOff(int nOwner, int iIndex)
{
	return nOwner == OSC_Param ? IsValidParamIdx(iIndex) : IsValidOsc(nOwner, iIndex);
}

bool Patch::IsOscOff(int nOwner, int iIndex) const
{
	if (!IsValidOscOff(nOwner, iIndex))
		return false;
	return nOwner == OSC_Param ? m_abParamOscOff[iIndex] : GetOscRow(nOwner, iIndex).bOff;
}

void Patch::SetOscOff(int nOwner, int iIndex, bool bOff)
{
	if (!IsValidOscOff(nOwner, iIndex))
		return;
	if (nOwner == OSC_Param)
		m_abParamOscOff[iIndex] = bOff;
	else
		GetOscRow(nOwner, iIndex).bOff = bOff;
}

double Patch::GetOscBeats(int nOwner, int iIndex) const
{
	if (!IsValidOscOff(nOwner, iIndex))
		return 0;
	return nOwner == OSC_Param ? m_afParamOscBeats[iIndex] : GetOscRow(nOwner, iIndex).fBeats;
}

void Patch::SetOscBeats(int nOwner, int iIndex, double fBeats)
{
	if (!IsValidOscOff(nOwner, iIndex))
		return;
	if (!(fBeats > 0 && fBeats <= kMaxOscBeats))
		fBeats = 0;
	if (nOwner == OSC_Param)
		m_afParamOscBeats[iIndex] = fBeats;
	else
		GetOscRow(nOwner, iIndex).fBeats = fBeats;
}

void Patch::SetOscBeatsTempo(double fTempo)
{
	if (!(fTempo > 0))
		return;
	for (int nOwner : {OSC_Param, OSC_Master, OSC_Hue, OSC_Global}) {
		for (int i = 0; IsValidOscOff(nOwner, i) || i < PARAM_COUNT; i++) {	// (not every parameter has a global)
			double	fBeats = GetOscBeats(nOwner, i);	// 0 where there's none
			if (fBeats > 0)	// not through SetOscProp, which would unlock it
				(nOwner == OSC_Param ? m_aParam.row[i].fFreq : GetOscRow(nOwner, i).fFreq) = fTempo / 60 / fBeats;
		}
	}
}

double Patch::WaveTop(int iWave)
{
	return iWave == WAVEFORM_TRIANGLE || iWave == WAVEFORM_SINE ? 0.25 : 0;	// these start halfway up
}

// as Mapping's targets (MappingBase::GetTargetTag): "RingGrowth" for a
// parameter's own, "SpeedOsc", "HueOsc", "LineWidthGlobalOsc"
std::string Patch::OscOffTag(int nOwner, int iIndex)
{
	switch (nOwner) {
	case OSC_Param: return GetParamInfo(iIndex).pszTag;
	case OSC_Master: return std::string(GetMasterInfo(iIndex).pszTag) + "Osc";
	case OSC_Global: return std::string(GetParamInfo(iIndex).pszTag) + "GlobalOsc";
	default: return "HueOsc";
	}
}

bool Patch::FindOscOffTag(const std::string& sTag, int& nOwner, int& iIndex)
{
	for (int i = 0; i < PARAM_COUNT; i++) {
		if (sTag == OscOffTag(OSC_Param, i)) { nOwner = OSC_Param; iIndex = i; return true; }
		if (MapParamToGlobal(i) >= 0 && sTag == OscOffTag(OSC_Global, i)) { nOwner = OSC_Global; iIndex = i; return true; }
	}
	for (int i = 0; i < MASTER_COUNT; i++) {
		if (sTag == OscOffTag(OSC_Master, i)) { nOwner = OSC_Master; iIndex = i; return true; }
	}
	if (sTag == OscOffTag(OSC_Hue, 0)) { nOwner = OSC_Hue; iIndex = 0; return true; }
	return false;
}

Patch::OSC_ROW& Patch::GetOscRow(int nOwner, int iIndex)
{
	assert(IsValidOsc(nOwner, iIndex));
	return nOwner == OSC_Master ? m_aMasterOsc[iIndex] : nOwner == OSC_Global ? m_aGlobalOsc[iIndex] : m_oscHue;
}

const Patch::OSC_ROW& Patch::GetOscRow(int nOwner, int iIndex) const
{
	assert(IsValidOsc(nOwner, iIndex));
	return nOwner == OSC_Master ? m_aMasterOsc[iIndex] : nOwner == OSC_Global ? m_aGlobalOsc[iIndex] : m_oscHue;
}

double Patch::GetOscProp(int nOwner, int iIndex, int iProp) const
{
	const OSC_ROW&	row = GetOscRow(nOwner, iIndex);
	switch (iProp) {
	case PARAM_PROP_Wave: return row.iWave;
	case PARAM_PROP_Amp: return row.fAmp;
	case PARAM_PROP_Freq: return row.fFreq;
	case PARAM_PROP_PW: return row.fPW;
	default: assert(0); return 0;
	}
}

void Patch::SetOscProp(int nOwner, int iIndex, int iProp, double fVal)
{
	OSC_ROW&	row = GetOscRow(nOwner, iIndex);
	switch (iProp) {
	case PARAM_PROP_Wave: row.iWave = static_cast<int>(fVal); break;
	case PARAM_PROP_Amp: row.fAmp = fVal; break;
	case PARAM_PROP_Freq: row.fFreq = fVal; row.fBeats = 0; break;	// unlocked from the beat
	case PARAM_PROP_PW: row.fPW = fVal; break;
	default: assert(0); break;
	}
}

namespace {
// Mac addition: the four oscillator numbers after a line's own, if there
// (sscanf reads them or leaves the row as it was)
void ScanOsc(const char* psz, int nSkip, Patch::OSC_ROW& row)
{
	const char	*p = psz;
	for (int i = 0; i < nSkip && *p; i++) {	// past the line's own numbers
		while (*p == ' ' || *p == '\t')
			p++;
		while (*p && *p != ' ' && *p != '\t')
			p++;
	}
	Patch::OSC_ROW	r = row;
	if (std::sscanf(p, "%d %lf %lf %lf", &r.iWave, &r.fAmp, &r.fFreq, &r.fPW) == 4)
		row = r;
}

std::string OscFields(const Patch::OSC_ROW& row)
{
	return detail::FormatMsvc("\t%d\t%g\t%g\t%g", row.iWave, row.fAmp, row.fFreq, row.fPW);
}
}	// namespace

bool Patch::IsGeometryParam(int iParam)
{
	switch (iParam) {
	case PARAM_ColorSpeed:
	case PARAM_Lightness:
	case PARAM_Saturation:
	case PARAM_Alpha:
	case PARAM_BkHue:
	case PARAM_BkLightness:
	case PARAM_BkSaturation:
	case PARAM_BkAlpha:
		return false;
	default:
		return IsValidParamIdx(iParam);
	}
}

const char* const Patch::GeometryMask::m_aDrawModeTag[3] = {"Fill", "Outline", "XRay"};

Patch::GeometryMask Patch::GeometryMask::Default()
{
	GeometryMask	m = {};
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++)
		m.abParam[iParam] = IsGeometryParam(iParam);
	m.bOscillators = true;
	return m;
}

// the item a tag names: a flag, or a DrawMode bit (pnBit)
static bool* FindGeometryItem(Patch::GeometryMask& m, const std::string& sTag, unsigned int& nBit)
{
	nBit = 0;
	const char	*pszTag = sTag.c_str();
	int	i = WhorldBase::FindParamByTag(pszTag);
	if (i >= 0)
		return &m.abParam[i];
	i = WhorldBase::FindMasterByTag(pszTag);
	if (i >= 0)
		return &m.abMaster[i];
	i = WhorldBase::FindMainByTag(pszTag);
	if (i >= 0)
		return i == WhorldBase::MAIN_DrawMode ? nullptr : &m.abMain[i];
	for (i = 0; i < 3; i++) {
		if (sTag == Patch::GeometryMask::m_aDrawModeTag[i]) {
			nBit = 1u << i;
			return nullptr;
		}
	}
	if (sTag == "Globals")
		return &m.bGlobals;
	if (sTag == "Oscillators")
		return &m.bOscillators;
	return nullptr;
}

bool Patch::GeometryMask::Get(const std::string& sTag, bool& bOn) const
{
	GeometryMask	m = *this;
	unsigned int	nBit;
	if (bool *p = FindGeometryItem(m, sTag, nBit)) {
		bOn = *p;
		return true;
	}
	if (nBit) {
		bOn = (nDrawMode & nBit) != 0;
		return true;
	}
	return false;
}

bool Patch::GeometryMask::Set(const std::string& sTag, bool bOn)
{
	unsigned int	nBit;
	if (bool *p = FindGeometryItem(*this, sTag, nBit)) {
		*p = bOn;
		return true;
	}
	if (nBit) {
		nDrawMode = bOn ? nDrawMode | nBit : nDrawMode & ~nBit;
		return true;
	}
	return false;
}

bool Patch::GeometryMask::operator==(const GeometryMask& m) const
{
	return std::equal(abParam, abParam + PARAM_COUNT, m.abParam)
		&& std::equal(abMaster, abMaster + MASTER_COUNT, m.abMaster)
		&& std::equal(abMain, abMain + MAIN_COUNT, m.abMain)
		&& nDrawMode == m.nDrawMode && bGlobals == m.bGlobals && bOscillators == m.bOscillators;
}

void Patch::MergeGeometry(const Patch& src, const GeometryMask& mask)
{
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {
		PARAM_ROW&	row = m_aParam.row[iParam];
		const PARAM_ROW&	from = src.m_aParam.row[iParam];
		if (mask.abParam[iParam]) {
			if (mask.bOscillators) {
				double	fGlobal = row.fGlobal;	// the Global column has its own switch
				row = from;
				row.fGlobal = fGlobal;
				m_abParamOscOff[iParam] = src.m_abParamOscOff[iParam];	// Mac: with its oscillator
				m_afParamOscBeats[iParam] = src.m_afParamOscBeats[iParam];
			} else {
				row.fVal = from.fVal;	// the value alone, the oscillator kept
			}
		}
		if (mask.bGlobals) {	// globals belong to the performance by default (V1 kept them in the playlist)
			row.fGlobal = from.fGlobal;
			if (mask.bOscillators)
				m_aGlobalOsc[iParam] = src.m_aGlobalOsc[iParam];
		}
	}
	if (mask.abMaster[MASTER_Tempo])	// Mac: Origin Random's beats go with the Tempo it replaces
		m_fOriginBeats = src.m_fOriginBeats;
	for (int i = 0; i < MASTER_COUNT; i++) {
		if (mask.abMaster[i]) {
			m_master.a[i] = src.m_master.a[i];
			if (mask.bOscillators)
				m_aMasterOsc[i] = src.m_aMasterOsc[i];
		}
	}
	for (int i = 0; i < MAIN_COUNT; i++) {
		if (i == MAIN_DrawMode) {
			m_main.nDrawMode = (m_main.nDrawMode & ~mask.nDrawMode) | (src.m_main.nDrawMode & mask.nDrawMode);
		} else if (mask.abMain[i]) {
			VARIANT_PROP	prop;
			src.GetMainProp(i, prop);
			SetMainProp(i, prop);
			if (i == MAIN_Hue && mask.bOscillators)
				m_oscHue = src.m_oscHue;
		}
	}
}

// ported from Patch.cpp CPatch::GetParamRC
void Patch::GetParamRC(int iParam, int iProp, VARIANT_PROP& prop) const
{
	// assign parameter row property to caller's variant
	assert(IsValidParamIdx(iParam));	// check parameter index range
	assert(IsValidParamProp(iProp));	// check parameter property index range
	const PARAM_ROW&	row = m_aParam.row[iParam];	// reference specified parameter row
	switch (iProp) {
	#define PARAMPROPDEF(name, type, prefix, variant) \
	case PARAM_PROP_##name: prop.variant = row.prefix##name; break;
	#include "whorld/WhorldDef.h"	// generate cases for each property type
	}
}

// ported from Patch.cpp CPatch::SetParamRC
void Patch::SetParamRC(int iParam, int iProp, const VARIANT_PROP& prop)
{
	// assign caller's variant to parameter row property
	assert(IsValidParamIdx(iParam));	// check parameter index range
	assert(IsValidParamProp(iProp));	// check parameter property index range
	PARAM_ROW&	row = m_aParam.row[iParam];	// reference specified parameter row
	switch (iProp) {
	#define PARAMPROPDEF(name, type, prefix, variant) \
	case PARAM_PROP_##name: row.prefix##name = prop.variant; break;
	#include "whorld/WhorldDef.h"	// generate cases for each property type
	}
	if (iProp == PARAM_PROP_Freq)	// Mac addition: unlocked from the beat
		m_afParamOscBeats[iParam] = 0;
}

// ported from Patch.cpp CPatch::GetMainProp
void Patch::GetMainProp(int iProp, VARIANT_PROP& prop) const
{
	assert(IsValidMainProp(iProp));
	switch (iProp) {
	#define MAINDEF(name, type, prefix, initval, variant) \
	case MAIN_##name: prop.variant = m_main.prefix##name; break;
	#include "whorld/WhorldDef.h"	// generate cases for each property type
	}
}

// ported from Patch.cpp CPatch::SetMainProp
void Patch::SetMainProp(int iProp, const VARIANT_PROP& prop)
{
	assert(IsValidMainProp(iProp));
	switch (iProp) {
	#define MAINDEF(name, type, prefix, initval, variant) \
	case MAIN_##name: m_main.prefix##name = prop.variant; break;
	#include "whorld/WhorldDef.h"	// generate cases for each property type
	}
}

// ported from Patch.cpp CPatch::ParamToString
std::string Patch::ParamToString(int iProp, const VARIANT_PROP& prop)
{
	assert(IsValidParamProp(iProp));	// check parameter property index range
	std::string	sOut;
	switch (iProp) {
	#define PARAMPROPDEF(name, type, prefix, variant) \
	case PARAM_PROP_##name: sOut = ValToString(prop.variant); break;
	#include "whorld/WhorldDef.h"	// generate cases for each property type
	}
	return sOut;
}

// ported from Patch.cpp CPatch::MasterToString
std::string Patch::MasterToString(int iProp, const VARIANT_PROP& prop)
{
	(void)iProp;
	return ValToString(prop.dblVal);
}

// ported from Patch.cpp CPatch::MainToString
std::string Patch::MainToString(int iProp, const VARIANT_PROP& prop)
{
	assert(IsValidMainProp(iProp));	// check parameter property index range
	std::string	sOut;
	switch (iProp) {
	#define MAINDEF(name, type, prefix, initval, variant) \
	case MAIN_##name: sOut = ValToString(prop.variant); break;
	#include "whorld/WhorldDef.h"	// generate cases for each property type
	}
	return sOut;
}

const char* const Patch::kAuthorTag = "Author";
const char* const Patch::kOscOffTag = "OscOff";
const char* const Patch::kOscBeatsTag = "OscBeats";
const char* const Patch::kOriginBeatsTag = "OriginBeats";

double Patch::OriginBeatsFromTempo(double fTempo)
{
	if (!(fTempo > 0))
		return 0;	// no jumps, as the Tempo of 0 had
	double	fLog = std::round(std::log2(120 / fTempo));	// the nearest, as music counts
	return std::exp2(std::clamp(fLog, -2.0, 4.0));
}

// An author as one line: tabs and line breaks become spaces, runs of spaces
// one, and the ends are trimmed.
std::string Patch::AuthorForFile(const std::string& sAuthor)
{
	std::string	s;
	for (char c : sAuthor) {
		if (c == '\t' || c == '\r' || c == '\n')
			c = ' ';
		if (c == ' ' && (s.empty() || s.back() == ' '))
			continue;
		s += c;
	}
	while (!s.empty() && s.back() == ' ')
		s.pop_back();
	return s;
}

// ported from Patch.cpp CPatch::ParseLine
bool Patch::ParseLine(std::string sLine)
{
	TrimLeft(sLine);
	std::string	sName = sLine.substr(0, sLine.find_first_of(" \t"));	// SpanExcluding
	std::string	sArg = sLine.substr(sName.size());
	int	iParam = FindParamByTag(sName.c_str());
	if (iParam >= 0) {	// if parameter found
		PARAM_ROW&	row = m_aParam.row[iParam];
		std::sscanf(sArg.c_str(), "%lf %d %lf %lf %lf %lf",
			&row.fVal, &row.iWave, &row.fAmp, &row.fFreq, &row.fPW, &row.fGlobal);
		if (MapParamToGlobal(iParam) >= 0)	// Mac addition: the global's oscillator
			ScanOsc(sArg.c_str(), 6, m_aGlobalOsc[iParam]);
		return true;
	}
	int	iMaster = FindMasterByTag(sName.c_str());
	if (iMaster >= 0) {	// if master property found
		std::sscanf(sArg.c_str(), "%lf", &m_master.a[iMaster]);
		ScanOsc(sArg.c_str(), 1, m_aMasterOsc[iMaster]);	// Mac addition: its oscillator
		return true;
	}
	int	iMain = FindMainByTag(sName.c_str());
	if (iMain >= 0) {	// if main property found
		const MAIN_INFO& info = GetMainInfo(iMain);
		FormatIO::StrToVal(info.nFIOType, sArg.c_str(),
			reinterpret_cast<uint8_t *>(&m_main) + info.nOffset);
		if (iMain == MAIN_Hue)	// Mac addition: its oscillator
			ScanOsc(sArg.c_str(), 1, m_oscHue);
		return true;
	}
	if (sName == kOscOffTag) {	// Mac addition: the oscillators switched off, by tag
		std::istringstream	in(sArg);
		std::string	sTag;
		int	nOwner, iIndex;
		while (in >> sTag) {
			if (FindOscOffTag(sTag, nOwner, iIndex))
				SetOscOff(nOwner, iIndex, true);
		}
		return true;
	}
	if (sName == kOscBeatsTag) {	// Mac addition: those locked to the beat, tag and beats
		std::istringstream	in(sArg);
		std::string	sTag, sBeats;
		int	nOwner, iIndex;
		while (in >> sTag >> sBeats) {
			double	f = 0;
			if (FindOscOffTag(sTag, nOwner, iIndex) && std::sscanf(sBeats.c_str(), "%lf", &f) == 1)
				SetOscBeats(nOwner, iIndex, f);
		}
		return true;
	}
	if (sName == kOriginBeatsTag) {	// Mac addition: Origin Random's beats
		double	f = -1;
		if (std::sscanf(sArg.c_str(), "%lf", &f) == 1 && f >= 0 && f <= 64)
			m_fOriginBeats = f;
		return true;
	}
	if (sName == kAuthorTag) {	// Mac addition: the rest of the line, trimmed
		TrimLeft(sArg);
		size_t	iEnd = sArg.find_last_not_of(" \t\r\n");
		m_sAuthor = iEnd == std::string::npos ? std::string() : sArg.substr(0, iEnd + 1);
		return true;
	}
	return false;	// unknown symbol; parse failed
}

// ported from Patch.cpp CPatch::Read
bool Patch::Read(std::istream& in, std::string* pError)
{
	std::string	sLine;
	int	nVersion;
	if (!ReadLine(in, sLine) || std::sscanf(sLine.c_str(), FILE_ID, &nVersion) != 1) {
		if (pError)
			*pError = "Unexpected file format.";	// IDS_DOC_BAD_FORMAT
		return false;
	}
	SetDefaults();	// in case some lines are missing
	while (ReadLine(in, sLine)) {
		ParseLine(sLine);
	}
	return true;
}

bool Patch::Read(const std::string& sPath, std::string* pError)
{
	std::ifstream	fIn(sPath, std::ios::binary);
	if (!fIn) {	// original throws CFileException here
		if (pError)
			*pError = "Can't open file: " + sPath;
		return false;
	}
	return Read(fIn, pError);
}

// ported from Patch.cpp CPatch::Write
bool Patch::Write(std::ostream& out) const
{
	std::string	sLine;
	sLine = detail::FormatMsvc(FILE_ID, FILE_VERSION);
	out << sLine << kNewline;
	for (int iParam = 0; iParam < PARAM_COUNT; iParam++) {	// for each parameter
		const PARAM_ROW& row = m_aParam.row[iParam];
		const PARAM_INFO& info = GetParamInfo(iParam);
		sLine = detail::FormatMsvc("%s\t%g\t%d\t%g\t%g\t%g\t%g", info.pszTag,
			row.fVal, row.iWave, row.fAmp, row.fFreq, row.fPW, row.fGlobal);
		if (MapParamToGlobal(iParam) >= 0 && !m_aGlobalOsc[iParam].IsDefault())	// Mac addition
			sLine += OscFields(m_aGlobalOsc[iParam]);
		out << sLine << kNewline;
	}
	for (int iMaster = 0; iMaster < MASTER_COUNT; iMaster++) {	// for each master property
		// Fade is a Mac addition: written only when on, so a patch without it
		// is byte for byte what Windows Whorld writes (which ignores the line)
		if (iMaster == MASTER_Fade && m_master.fFade == 0 && m_aMasterOsc[iMaster].IsDefault())
			continue;
		const MASTER_INFO& info = GetMasterInfo(iMaster);
		sLine = detail::FormatMsvc("%s\t%g", info.pszTag, m_master.a[iMaster]);
		if (!m_aMasterOsc[iMaster].IsDefault())	// Mac addition
			sLine += OscFields(m_aMasterOsc[iMaster]);
		out << sLine << kNewline;
	}
	for (int iMain = 0; iMain < MAIN_COUNT; iMain++) {	// for each main property
		const MAIN_INFO& info = GetMainInfo(iMain);
		FormatIO::ValToStr(info.nFIOType,
			reinterpret_cast<const uint8_t *>(&m_main) + info.nOffset, sLine);
		if (iMain == MAIN_Hue && !m_oscHue.IsDefault())	// Mac addition
			sLine += OscFields(m_oscHue);
		out << info.pszTag << '\t' << sLine << kNewline;
	}
	// Author is a Mac addition, like Fade: written only when known, so a
	// patch without one is byte for byte the Windows format. Windows Whorld
	// skips the line (CPatch::ParseLine: unknown tag), and drops it if it
	// saves the patch again.
	// OscOff, a Mac addition like Author: written only when an oscillator
	// is off, in the file's order (parameters, masters, Hue, globals)
	std::string	sOff;
	for (int i = 0; i < PARAM_COUNT; i++)
		if (m_abParamOscOff[i]) sOff += '\t' + OscOffTag(OSC_Param, i);
	for (int i = 0; i < MASTER_COUNT; i++)
		if (m_aMasterOsc[i].bOff) sOff += '\t' + OscOffTag(OSC_Master, i);
	if (m_oscHue.bOff)
		sOff += '\t' + OscOffTag(OSC_Hue, 0);
	for (int i = 0; i < PARAM_COUNT; i++)
		if (MapParamToGlobal(i) >= 0 && m_aGlobalOsc[i].bOff) sOff += '\t' + OscOffTag(OSC_Global, i);
	if (!sOff.empty())
		out << kOscOffTag << sOff << kNewline;
	// OscBeats, likewise: the oscillators locked to the beat, in the same order
	std::string	sBeats;
	auto	AddBeats = [&](int nOwner, int iIndex) {
		if (double f = GetOscBeats(nOwner, iIndex)) {
			char	sz[32];
			std::snprintf(sz, sizeof(sz), "\t%.9g", f);	// 1/3 beat stays on the beat
			sBeats += '\t' + OscOffTag(nOwner, iIndex) + sz;
		}
	};
	for (int i = 0; i < PARAM_COUNT; i++)
		AddBeats(OSC_Param, i);
	for (int i = 0; i < MASTER_COUNT; i++)
		AddBeats(OSC_Master, i);
	AddBeats(OSC_Hue, 0);
	for (int i = 0; i < PARAM_COUNT; i++)
		AddBeats(OSC_Global, i);	// 0 where there's none
	if (!sBeats.empty())
		out << kOscBeatsTag << sBeats << kNewline;
	// OriginBeats, a Mac addition like Author: written only when set
	if (m_fOriginBeats >= 0) {
		char	sz[32];
		std::snprintf(sz, sizeof(sz), "%g", m_fOriginBeats);
		out << kOriginBeatsTag << '\t' << sz << kNewline;
	}
	std::string	sAuthor = AuthorForFile(m_sAuthor);
	if (!sAuthor.empty())
		out << kAuthorTag << '\t' << sAuthor << kNewline;
	return static_cast<bool>(out);
}

bool Patch::Write(const std::string& sPath, std::string* pError) const
{
	std::ofstream	fOut(sPath, std::ios::binary | std::ios::trunc);
	if (!fOut) {	// original throws CFileException here
		if (pError)
			*pError = "Can't create file: " + sPath;
		return false;
	}
	if (!Write(fOut) || !fOut.flush()) {
		if (pError)
			*pError = "Error writing file: " + sPath;
		return false;
	}
	return true;
}

} // namespace whorld
