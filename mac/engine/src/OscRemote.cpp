// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#include "whorld/OscRemote.h"
#include "whorld/Controls.h"
#include "whorld/MidiManager.h"
#include "whorld/Patch.h"

#include <cassert>
#include <cmath>
#include <unordered_map>

namespace whorld {

namespace {

// Two-letter codes, in WhorldDef.h's order (PARAMDEF, MASTERDEF).
const char* const	kParamCode[] = {
	"rg",	// Ring Growth
	"rs",	// Ring Spacing
	"lw",	// Line Width
	"sd",	// Ring Sides (PolySides)
	"rt",	// Rotate Speed
	"ar",	// Aspect Ratio
	"kr",	// Skew Radius
	"ka",	// Skew Angle
	"sf",	// Star Factor
	"pn",	// Pinwheel
	"cs",	// Color Speed
	"lt",	// Lightness
	"st",	// Saturation
	"al",	// Alpha
	"bh",	// Bk Hue
	"bl",	// Bk Lightness
	"bs",	// Bk Saturation
	"ba",	// Bk Alpha
	"ec",	// Even Curve
	"oc",	// Odd Curve
	"es",	// Even Shear
	"os",	// Odd Shear
};
static_assert(sizeof(kParamCode) / sizeof(kParamCode[0]) == WhorldBase::PARAM_COUNT, "a code per parameter");

const char* const	kMasterCode[] = {
	"sp",	// Speed
	"zm",	// Zoom
	"dp",	// Damping
	"tr",	// Trail
	"rn",	// Rings
	"tp",	// Tempo
	"hs",	// Hue Span
	"cv",	// Canvas
	"cp",	// Copies
	"sr",	// Spread
	"fd",	// Fade
};
static_assert(sizeof(kMasterCode) / sizeof(kMasterCode[0]) == WhorldBase::MASTER_COUNT, "a code per master property");

// Parameter columns, in PARAMPROPDEF order: Val, Wave, Amp, Freq, PW, Global.
const char* const	kPropCode[] = {"v", "w", "a", "f", "p", "g"};
static_assert(sizeof(kPropCode) / sizeof(kPropCode[0]) == WhorldBase::PARAM_PROP_COUNT, "a code per column");

// The rest, in MappingDef.h's MAPPINGDEF_MISC_TARGET order.
const char* const	kMiscName[] = {
	"org/x",	// OriginX
	"org/y",	// OriginY
	"fill",		// Fill
	"outline",	// Outline
	"mirror",	// Mirror
	"drag",		// OriginDrag
	"random",	// OriginRandom
	"reverse",	// Reverse
	"convex",	// Convex
	"loophue",	// LoopHue
	"zoomctr",	// ZoomCenter
	"aa",		// Antialiasing
	"rndphase",	// RandomPhase
	"rndorg",	// RandomOrigin
	"clear",	// Clear
	"pause",	// Pause
	"patch",	// Patch
	"hue",		// Hue (Mac addition)
	"rothue",	// RotateHue
	"invert",	// InvertColor
	"mod/downbeat",	// MarkDownbeat (the app takes /w/mod/... before the table)
	"mod/on",	// ModOn
	"mod/depth",	// ModDepth
	"geometry",	// GeometryMode
	"mod/bars",	// ResetBars (the app takes /w/mod/... before the table)
	"mod/beatback",	// BeatBack, and the rest likewise
	"mod/beatfwd",	// BeatForward
	"mod/barback",	// BarBack
	"mod/barfwd",	// BarForward
	"mod/halfbeat",	// HalfBeat
	"advance",	// AutoAdvance
	"blackout",	// Blackout
	"cue/go",	// Go (cue, then go; 2026-11-25)
	"cue/gonow",	// GoNow
	"cue/next",	// CueNext
	"cue/prev",	// CuePrevious
	"cue/bankup",	// BankUp
	"cue/bankdown",	// BankDown
	"cue/pad1",
	"cue/pad2",
	"cue/pad3",
	"cue/pad4",
	"cue/pad5",
	"cue/pad6",
	"cue/pad7",
	"cue/pad8",
	"cue/pad9",
	"cue/pad10",
	"cue/pad11",
	"cue/pad12",
	"cue/pad13",
	"cue/pad14",
	"cue/pad15",
	"cue/pad16",	// Pad1 to Pad16
	"xray",		// XRay
	"movie/record",	// RecordMovie (the app's state, sent by the app)
	"tempo/modon",	// TempoModOn (the app takes /w/tempo/... before the table)
	"tempo/depth",	// TempoModDepth
	"tempo/tap",	// TapTempo
	"tempo/follow",	// FollowMusic
	"tempo/source",	// BeatSource (the app takes it before the table: 0, 1 or 2)
};
static_assert(sizeof(kMiscName) / sizeof(kMiscName[0]) == MappingBase::MISC_TARGETS, "a name per miscellaneous target");

std::string Path(const std::string& s) { return std::string(OscRemote::PREFIX) + "/" + s; }

struct Table {
	std::vector<OscRemote::Address>	inputs;
	std::unordered_map<std::string, std::pair<int, int>>	byPath;	// path -> target, column

	Table()
	{
		for (int iParam = 0; iParam < WhorldBase::PARAM_COUNT; iParam++) {
			std::string	base = Path(std::string("p/") + kParamCode[iParam]);
			byPath[base] = {iParam, WhorldBase::PARAM_PROP_Val};	// shorthand
			for (int iProp = 0; iProp < WhorldBase::PARAM_PROP_COUNT; iProp++) {
				if (iProp == WhorldBase::PARAM_PROP_Global && WhorldBase::MapParamToGlobal(iParam) < 0)
					continue;	// no global
				std::string	path = base + "/" + kPropCode[iProp];
				inputs.push_back({path, iParam, iProp});
				byPath[path] = {iParam, iProp};
			}
		}
		for (int iMaster = 0; iMaster < WhorldBase::MASTER_COUNT; iMaster++) {
			std::string	path = Path(std::string("m/") + kMasterCode[iMaster]);
			int	iTarget = WhorldBase::PARAM_COUNT + iMaster;
			inputs.push_back({path, iTarget, -1});
			byPath[path] = {iTarget, -1};
		}
		for (int iMisc = 0; iMisc < MappingBase::MISC_TARGETS; iMisc++) {
			std::string	path = Path(kMiscName[iMisc]);
			int	iTarget = WhorldBase::PARAM_COUNT + WhorldBase::MASTER_COUNT + iMisc;
			inputs.push_back({path, iTarget, -1});
			byPath[path] = {iTarget, -1};
		}
		// Mac addition (2026-12-08): the extra oscillators' columns, after
		// their control's address: /w/m/sp/a (Speed's amplitude), /w/hue/f,
		// and a global's with g: /w/p/lw/ga (Line Width's global's)
		for (int iTarget = MappingBase::TARGET_OSC_FIRST; iTarget < MappingBase::TARGET_SWITCH_FIRST; iTarget++) {
			int	nOwner, iIndex;
			MappingBase::GetOscTarget(iTarget, nOwner, iIndex);
			std::string	base = nOwner == Patch::OSC_Master ? Path(std::string("m/") + kMasterCode[iIndex]) + "/"
				: nOwner == Patch::OSC_Global ? Path(std::string("p/") + kParamCode[iIndex]) + "/g"
				: Path("hue/");
			for (int iProp = WhorldBase::PARAM_PROP_Wave; iProp <= WhorldBase::PARAM_PROP_PW; iProp++) {
				std::string	path = base + kPropCode[iProp];
				inputs.push_back({path, iTarget, iProp});
				byPath[path] = {iTarget, iProp};
			}
		}
		// and each oscillator's on/off, likewise: /w/p/sf/on (Star Factor's),
		// /w/m/sp/on, /w/hue/on, /w/p/lw/gon (Line Width's global's)
		for (int iTarget = MappingBase::TARGET_SWITCH_FIRST; iTarget < MappingBase::TARGETS; iTarget++) {
			int	nOwner, iIndex;
			MappingBase::GetOscSwitchTarget(iTarget, nOwner, iIndex);
			std::string	path = nOwner == Patch::OSC_Param ? Path(std::string("p/") + kParamCode[iIndex]) + "/on"
				: nOwner == Patch::OSC_Master ? Path(std::string("m/") + kMasterCode[iIndex]) + "/on"
				: nOwner == Patch::OSC_Global ? Path(std::string("p/") + kParamCode[iIndex]) + "/gon"
				: Path("hue/on");
			inputs.push_back({path, iTarget, -1});
			byPath[path] = {iTarget, -1};
		}
	}
};

const Table& GetTable()
{
	static const Table	table;
	return table;
}

int MiscOf(int iTarget) { return iTarget - WhorldBase::PARAM_COUNT - WhorldBase::MASTER_COUNT; }

double Norm(double v, const WhorldBase::PARAM_INFO& info)
{
	return (v - info.fMinVal) / (info.fMaxVal - info.fMinVal);
}

}	// namespace

const std::vector<OscRemote::Address>& OscRemote::Inputs() { return GetTable().inputs; }

int OscRemote::Find(const std::string& sPath, int& iProp)
{
	const auto&	m = GetTable().byPath;
	auto	it = m.find(sPath);
	if (it == m.end()) {
		iProp = -1;
		return -1;
	}
	iProp = it->second.second;
	return it->second.first;
}

const char* OscRemote::ParamCode(int iParam) { assert(IsValidParamIdx(iParam)); return kParamCode[iParam]; }
const char* OscRemote::MasterCode(int iProp) { assert(IsValidMasterProp(iProp)); return kMasterCode[iProp]; }
const char* OscRemote::PropCode(int iProp) { assert(IsValidParamProp(iProp)); return kPropCode[iProp]; }
const char* OscRemote::MiscName(int iMisc) { assert(iMisc >= 0 && iMisc < MISC_TARGETS); return kMiscName[iMisc]; }

OscRemote::Request OscRemote::Handle(const OscMessage& msg, MidiManager& midi)
{
	Request	req;
	const std::string&	path = msg.path;
	if (path == Path("ping")) {
		req.type = Request::PING;
		return req;
	}
	if (path == Path("sync")) {
		req.type = Request::SYNC;
		return req;
	}
	const OscArg*	pArg = !msg.args.empty() && msg.args[0].IsNumber() ? &msg.args[0] : nullptr;
	if (path == Path("org")) {	// an XY pad: x and y in one message
		if (msg.args.size() >= 2 && msg.args[0].IsNumber() && msg.args[1].IsNumber()) {
			int	iFirst = PARAM_COUNT + MASTER_COUNT;
			midi.DispatchTarget(iFirst + MT_OriginX, -1, msg.args[0].Number());
			midi.DispatchTarget(iFirst + MT_OriginY, -1, msg.args[1].Number());
			req.type = Request::DISPATCHED;
		}
		return req;
	}
	int	iProp;
	int	iTarget = Find(path, iProp);
	if (iTarget < 0)
		return req;	// not ours
	req.iTarget = iTarget;
	if (iTarget < PARAM_COUNT + MASTER_COUNT || MappingBase::IsOscTarget(iTarget)) {	// parameter, master property or oscillator: needs a number
		if (!pArg)
			return req;
		double	f = pArg->Number();
		if (iProp == PARAM_PROP_Wave && pArg->type != OscArg::FLOAT)	// an index
			f = (f + 0.5) / WAVEFORM_COUNT;
		midi.DispatchTarget(iTarget, iProp, f);
		req.type = Request::DISPATCHED;
		return req;
	}
	int	iMisc = MiscOf(iTarget);
	switch (iMisc) {
	case MT_Pause:
		req.type = Request::PAUSE;
		req.iVal = pArg ? (pArg->Number() != 0) : -1;
		return req;
	case MT_Patch:
		if (pArg) {
			req.type = Request::PATCH;
			req.iVal = pArg->type == OscArg::FLOAT	// normalized, as MIDI's note number
				? static_cast<int>(std::lround(pArg->f * 127)) : static_cast<int>(pArg->i);
		}
		return req;
	}
	switch (GetTargetType(iTarget)) {
	case TT_ACTION:	// a button: on press (no argument, or nonzero), not on release
		if (!pArg || pArg->Number() != 0) {
			midi.DispatchTarget(iTarget, -1, 1);
			req.type = Request::DISPATCHED;
		}
		return req;
	case TT_BOOL:
		if (!pArg) {	// no argument: the app toggles it (it knows the state)
			req.type = Request::TOGGLE;
			return req;
		}
		midi.DispatchTarget(iTarget, -1, pArg->Number() != 0 ? 1 : 0);
		req.type = Request::DISPATCHED;
		return req;
	default:	// a range: the origin
		if (pArg) {
			midi.DispatchTarget(iTarget, -1, pArg->Number());
			req.type = Request::DISPATCHED;
		}
		return req;
	}
}

bool OscRemote::StateValue(const Patch& doc, int iTarget, int iProp, OscArg& arg)
{
	if (iTarget < 0)
		return false;
	if (iTarget < PARAM_COUNT) {	// the inverse of MidiManager::PushParameter
		const PARAM_INFO&	info = GetParamInfo(iTarget);
		const PARAM_ROW&	row = doc.m_aParam.row[iTarget];
		switch (iProp) {
		case PARAM_PROP_Val: arg = OscArg::Float(Norm(row.fVal, info)); return true;
		case PARAM_PROP_Amp: arg = OscArg::Float(Norm(row.fAmp, info)); return true;
		case PARAM_PROP_Freq: arg = OscArg::Float(row.fFreq); return true;
		case PARAM_PROP_PW: arg = OscArg::Float(row.fPW); return true;
		case PARAM_PROP_Wave: arg = OscArg::Int(row.iWave); return true;
		case PARAM_PROP_Global:
			if (MapParamToGlobal(iTarget) < 0)
				return false;
			arg = OscArg::Float(row.fGlobal / (info.fMaxVal * 2) + 0.5);
			return true;
		}
		return false;
	}
	int	nOwner, iIndex;
	if (MappingBase::GetOscSwitchTarget(iTarget, nOwner, iIndex)) {	// Mac addition: an oscillator's on/off, 1 on
		arg = OscArg::Float(doc.IsOscOff(nOwner, iIndex) ? 0 : 1);
		return true;
	}
	if (MappingBase::GetOscTarget(iTarget, nOwner, iIndex)) {	// Mac addition: the inverse of MidiManager::PushOscillator
		if (!MappingBase::IsOscProperty(iProp))
			return false;
		double	f = doc.GetOscProp(nOwner, iIndex, iProp);
		if (iProp == PARAM_PROP_Wave)
			arg = OscArg::Int(static_cast<int>(f));
		else
			arg = OscArg::Float(MidiManager::OscNorm(nOwner, iIndex, iProp, f));
		return true;
	}
	if (iTarget < PARAM_COUNT + MASTER_COUNT) {
		int	iMaster = iTarget - PARAM_COUNT;
		arg = OscArg::Float(Controls::MasterNorm01(iMaster, doc.m_master.a[iMaster]));
		return true;
	}
	const MAIN_PROPS&	m = doc.m_main;
	switch (MiscOf(iTarget)) {
	case MT_OriginX: arg = OscArg::Float(m.dptOrigin.x); return true;
	case MT_OriginY: arg = OscArg::Float(m.dptOrigin.y); return true;
	case MT_Fill: arg = OscArg::Float((m.nDrawMode & DM_FILL) ? 1 : 0); return true;
	case MT_Outline: arg = OscArg::Float((m.nDrawMode & DM_OUTLINE) ? 1 : 0); return true;
	case MT_XRay: arg = OscArg::Float((m.nDrawMode & DM_XRAY) ? 1 : 0); return true;
	case MT_Mirror: arg = OscArg::Float(m.bMirror); return true;
	case MT_OriginDrag: arg = OscArg::Float(m.nOrgMotion == OM_DRAG); return true;
	case MT_OriginRandom: arg = OscArg::Float(m.nOrgMotion == OM_RANDOM); return true;
	case MT_Reverse: arg = OscArg::Float(m.bReverse); return true;
	case MT_Convex: arg = OscArg::Float(m.bConvex); return true;
	case MT_LoopHue: arg = OscArg::Float(m.bLoopHue); return true;
	case MT_ZoomCenter: arg = OscArg::Float(m.bZoomCenter); return true;
	case MT_Antialiasing: arg = OscArg::Float(m.bAntialiasing); return true;
	case MT_Hue: arg = OscArg::Float(m.fHue / 360); return true;
	case MT_InvertColor: arg = OscArg::Float(m.bInvertColor); return true;
	default: return false;	// actions, pause and patch
	}
}

}	// namespace whorld
