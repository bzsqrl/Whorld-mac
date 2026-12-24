// Copyleft 2025 Chris Korda (original MidiManager.cpp)
// Port to macOS: Copyright 2026 Jeff Matson. Part of Whorld for macOS.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. The original Whorld source is licensed GPL version 2 or
// any later version. See the LICENSE file at the repository root.

#include "whorld/MidiManager.h"
#include "whorld/Controls.h"	// for master norm and denorm (MasterRowDlg.h)
#include "whorld/Patch.h"
#include "whorld/Round.h"

#include <algorithm>
#include <cmath>

namespace whorld {

void MidiManager::PushCmd(uint32_t nCmd, uint32_t nParam)
{
	m_sink.PushCommand(RenderCmd(nCmd, nParam));
}

void MidiManager::PushCmd(uint32_t nCmd, uint32_t nParam, double fVal)
{
	m_sink.PushCommand(RenderCmd(nCmd, nParam, fVal));
}

void MidiManager::PushCmd(uint32_t nCmd, uint32_t nParam, VARIANT_PROP prop)
{
	RenderCmd	cmd(nCmd, nParam);
	cmd.m_prop = prop;
	m_sink.PushCommand(cmd);
}

// ported from MidiManager.cpp CMidiManager::PushMasterProperty
void MidiManager::PushMasterProperty(int iProp, double fNormVal)
{
	// This method runs in the MIDI callback's worker thread context;
	// only push render commands or post messages to the main thread.
	double	fVal = Controls::MasterDenorm01(iProp, fNormVal);
	if (iProp == MASTER_Fade)	// Mac port: Fade draws 0 to 200 rings (WhorldEngine::Draw), so it
		fVal = std::min(std::max(fVal, 0.0), 200.0);	// stops there too, for an OSC value or a wide mapping
	if (iProp == MASTER_Zoom) {	// if zoom
		PushCmd(RC_SET_ZOOM, true, fVal);	// with damping
	} else {	// generic case
		PushCmd(RC_SET_MASTER, iProp, fVal);
	}
	Post	post;
	post.type = Post::MASTER_PROP_CHANGE;
	post.iProp = iProp;
	post.fVal = fVal;
	m_sink.PostToMain(post);
}

// ported from MidiManager.cpp CMidiManager::PushParameter
void MidiManager::PushParameter(int iParam, int iProp, double fNormVal)
{
	// This method runs in the MIDI callback's worker thread context;
	// only push render commands or post messages to the main thread.
	const PARAM_INFO&	info = GetParamInfo(iParam);
	Post	post;
	post.type = Post::PARAM_CHANGE;
	post.iParam = iParam;
	post.iProp = iProp;
	switch (iProp) {
	case PARAM_PROP_Wave:
		{
			int	iWaveform = Trunc(fNormVal * WAVEFORM_COUNT);
			iWaveform = std::min(std::max(iWaveform, 0), WAVEFORM_COUNT - 1);
			VARIANT_PROP	prop;
			prop.llVal = 0;
			prop.intVal = iWaveform;
			PushCmd(RC_SET_PARAM_FIRST + PARAM_PROP_Wave, iParam, prop);
			post.iVal = iWaveform;	// waveform is passed as integer
		}
		break;
	case PARAM_PROP_Global:
		{
			int	iGlobal = MapParamToGlobal(iParam);
			if (iGlobal < 0) {	// if parameter lacks a global
				return;	// avoid posting a useless update
			}
			double	fVal = (fNormVal - 0.5) * info.fMaxVal * 2;
			PushCmd(RC_SET_DAMPED_GLOBAL, iParam, fVal);
			post.fVal = fVal;	// globals is passed as float
		}
		break;
	default:
		double	fVal;
		switch (iProp) {
		case PARAM_PROP_Val:
		case PARAM_PROP_Amp:
			fVal = fNormVal * (info.fMaxVal - info.fMinVal) + info.fMinVal;
			break;
		default:
			fVal = fNormVal;
		}
		post.fVal = fVal;	// all other properties are passed as float
		VARIANT_PROP	prop;
		prop.dblVal = fVal;
		PushCmd(RC_SET_PARAM_FIRST + iProp, iParam, prop);
	}
	m_sink.PostToMain(post);
}

// ported from MidiManager.cpp CMidiManager::SetOrClear
uint32_t MidiManager::SetOrClear(uint32_t nDest, uint32_t nMask, bool bIsSet)
{
	return bIsSet ? (nDest | nMask) : (nDest & ~nMask);
}

// ported from MidiManager.cpp CMidiManager::PushMiscTarget
void MidiManager::PushMiscTarget(int iMiscTarget, double fNormVal)
{
	// This method runs in the MIDI callback's worker thread context;
	// only push render commands or post messages to the main thread.
	switch (iMiscTarget) {
	case MT_OriginX:
		PushCmd(RC_SET_ORIGIN_X, true, fNormVal);	// with damping
		break;
	case MT_OriginY:
		PushCmd(RC_SET_ORIGIN_Y, true, fNormVal);	// with damping
		break;
	case MT_Fill:
		PushDrawMode(DM_FILL, fNormVal != 0);
		break;
	case MT_Outline:
		PushDrawMode(DM_OUTLINE, fNormVal != 0);
		break;
	case MT_XRay:	// Mac addition (Whorld 1's X-Ray), a draw mode bit as Fill and Outline
		PushDrawMode(DM_XRAY, fNormVal != 0);
		break;
	case MT_Mirror:
		PushMainBool(MAIN_Mirror, fNormVal != 0);
		break;
	case MT_OriginDrag:
		PushOriginMotion(fNormVal != 0 ? OM_DRAG : OM_PARK);
		break;
	case MT_OriginRandom:
		PushOriginMotion(fNormVal != 0 ? OM_RANDOM : OM_PARK);
		break;
	case MT_Reverse:
		PushMainBool(MAIN_Reverse, fNormVal != 0);
		break;
	case MT_Convex:
		PushMainBool(MAIN_Convex, fNormVal != 0);
		break;
	case MT_LoopHue:
		PushMainBool(MAIN_LoopHue, fNormVal != 0);
		break;
	case MT_ZoomCenter:
		PushMainBool(MAIN_ZoomCenter, fNormVal != 0);
		break;
	case MT_Antialiasing:
		PushMainBool(MAIN_Antialiasing, fNormVal != 0);
		break;
	case MT_RandomPhase:
		PushCmd(RC_RANDOM_PHASE);
		{	// Mac addition: the main thread shows it in the Perform Bar
			Post	post;
			post.type = Post::RANDOM_PHASE;
			m_sink.PostToMain(post);
		}
		break;
	case MT_RandomOrigin:
		PushCmd(RC_RANDOM_ORIGIN);
		break;
	case MT_Clear:
		PushCmd(RC_SET_EMPTY);
		{	// Mac addition: the main thread flashes the Properties' Clear
			Post	post;
			post.type = Post::CLEAR;
			m_sink.PostToMain(post);
		}
		break;
	case MT_Pause:
		{	// let main thread handle pause as its pause state is canonical
			Post	post;
			post.type = Post::PAUSE;
			m_sink.PostToMain(post);
		}
		break;
	case MT_Patch:
		{	// let main thread handle patch as read can fail
			Post	post;
			post.type = Post::PLAY_PATCH;
			post.iVal = Round(fNormVal * MIDI_NOTE_MAX);
			m_sink.PostToMain(post);
		}
		break;
	// Mac additions (V1's hue controls)
	case MT_Hue:	// 0 to 1 covers the hue wheel
		{
			VARIANT_PROP	prop;
			prop.llVal = 0;
			prop.dblVal = fNormVal * 360;
			PushCmd(RC_SET_MAIN, MAIN_Hue, prop);
			Post	post;
			post.type = Post::MAIN_PROP_CHANGE;
			post.iProp = MAIN_Hue;
			post.fVal = prop.dblVal;	// a double, unlike the other main properties
			m_sink.PostToMain(post);
		}
		break;
	case MT_RotateHue:
		{	// the main thread owns the Hue it adds to
			Post	post;
			post.type = Post::ROTATE_HUE;
			m_sink.PostToMain(post);
		}
		break;
	case MT_InvertColor:
		PushMainBool(MAIN_InvertColor, fNormVal != 0);
		break;
	case MT_MarkDownbeat:
	case MT_ResetBars:
	case MT_BeatBack:
	case MT_BeatForward:
	case MT_BarBack:
	case MT_BarForward:
	case MT_HalfBeat:
		if (fNormVal > 0) {	// a press, not its release (a note-on of velocity 0, a button's 0)
			Post	post;
			post.type = Post::MODULATION;
			// the app's kinds (ModMap.osc): 2 Reset to 1.1, 3 Reset Bar Count,
			// 4 to 7 Beat Back, Beat Forward, Bar Back, Bar Forward, 8 Half Beat
			post.iVal = iMiscTarget == MT_MarkDownbeat ? 2 : iMiscTarget == MT_ResetBars ? 3
				: 4 + (iMiscTarget - MT_BeatBack);
			post.fVal = 1;
			m_sink.PostToMain(post);
		}
		break;
	case MT_ModOn:	// the app owns the modulation settings
	case MT_ModDepth:
	case MT_TempoModOn:	// and the Tempo (2026-12-17)
	case MT_TempoModDepth:
	case MT_FollowMusic:
		{
			// the app's kinds (ModMap.osc): 0 Audio Modulation, 1 its depth,
			// 9 Tempo Modulation, 10 its depth, 12 Beat Sync
			Post	post;
			post.type = Post::MODULATION;
			bool	bDepth = iMiscTarget == MT_ModDepth || iMiscTarget == MT_TempoModDepth;
			post.iVal = iMiscTarget == MT_ModOn ? 0 : iMiscTarget == MT_ModDepth ? 1
				: iMiscTarget == MT_TempoModOn ? 9 : iMiscTarget == MT_TempoModDepth ? 10 : 12;
			post.fVal = bDepth ? std::clamp(fNormVal, 0.0, 1.0) : (fNormVal != 0 ? 1 : 0);
			m_sink.PostToMain(post);
		}
		break;
	case MT_BeatSource:	// kind 14: 0 Manual, 1 Beat Sync, 2 Ableton Link
		{
			Post	post;
			post.type = Post::MODULATION;
			post.iVal = 14;
			post.fVal = std::clamp(std::floor(fNormVal * 3), 0.0, 2.0);
			m_sink.PostToMain(post);
		}
		break;
	case MT_TapTempo:	// a tap: kind 11, on a press
		if (fNormVal > 0) {
			Post	post;
			post.type = Post::MODULATION;
			post.iVal = 11;
			post.fVal = 1;
			m_sink.PostToMain(post);
		}
		break;
	case MT_GeometryMode:	// the app owns the playlist's patch mode
		{
			Post	post;
			post.type = Post::PATCH_MODE;
			post.iVal = fNormVal != 0;
			m_sink.PostToMain(post);
		}
		break;
	case MT_AutoAdvance:	// the app runs the playlist
		{
			Post	post;
			post.type = Post::AUTO_ADVANCE;
			post.iVal = fNormVal != 0;
			m_sink.PostToMain(post);
		}
		break;
	case MT_Go:	// cue, then go: the app's (a press, not its release)
	case MT_GoNow:
	case MT_CueNext:
	case MT_CuePrevious:
	case MT_BankUp:
	case MT_BankDown:
		if (fNormVal > 0) {
			Post	post;
			post.type = Post::CUE;
			post.iVal = iMiscTarget - MT_Go;
			m_sink.PostToMain(post);
		}
		break;
	case MT_Pad1:
	case MT_Pad2:
	case MT_Pad3:
	case MT_Pad4:
	case MT_Pad5:
	case MT_Pad6:
	case MT_Pad7:
	case MT_Pad8:
	case MT_Pad9:
	case MT_Pad10:
	case MT_Pad11:
	case MT_Pad12:
	case MT_Pad13:
	case MT_Pad14:
	case MT_Pad15:
	case MT_Pad16:
		if (fNormVal > 0) {	// pad n: 16 + n
			Post	post;
			post.type = Post::CUE;
			post.iVal = 16 + (iMiscTarget - MT_Pad1);
			m_sink.PostToMain(post);
		}
		break;
	case MT_Blackout:	// the app fades the picture
		{
			Post	post;
			post.type = Post::BLACKOUT;
			post.iVal = fNormVal != 0;
			m_sink.PostToMain(post);
		}
		break;
	case MT_RecordMovie:	// the app records (Phase 10.4)
		{
			Post	post;
			post.type = Post::RECORD;
			post.iVal = fNormVal != 0;
			m_sink.PostToMain(post);
		}
		break;
	}
}

// ported from MidiManager.cpp CMidiManager::PushMainBool
void MidiManager::PushMainBool(int iProp, bool bVal)
{
	VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.boolVal = bVal;
	PushCmd(RC_SET_MAIN, iProp, prop);
	Post	post;
	post.type = Post::MAIN_PROP_CHANGE;
	post.iProp = iProp;
	post.iVal = bVal;
	m_sink.PostToMain(post);
}

// ported from MidiManager.cpp CMidiManager::PushOriginMotion
void MidiManager::PushOriginMotion(int nOrgMotion)
{
	VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.intVal = nOrgMotion;
	PushCmd(RC_SET_MAIN, MAIN_OrgMotion, prop);
	Post	post;
	post.type = Post::MAIN_PROP_CHANGE;
	post.iProp = MAIN_OrgMotion;
	post.iVal = prop.intVal;
	m_sink.PostToMain(post);
}

// ported from MidiManager.cpp CMidiManager::PushDrawMode
void MidiManager::PushDrawMode(uint32_t nMask, bool bEnable)
{
	uint32_t	nValue = bEnable ? nMask : 0;
	VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.uintVal = nValue;
	PushCmd(RC_SET_DRAW_MODE, nMask, prop);
	Post	post;
	post.type = Post::SET_DRAW_MODE;
	post.nMask = nMask;
	post.nValue = nValue;
	m_sink.PostToMain(post);
}

// ported from MidiManager.cpp CMidiManager::OnMidiEvent (normalization)
double MidiManager::NormalizeMidiValue(int iEvent, int nMidiVal)
{
	double	fNormVal;
	if (iEvent != MIDI_CVM_WHEEL) {	// if input MIDI value is 7-bit
		// Split normalization into two ranges, to compensate for the fact that an
		// integer range with an even number of values has a fractional midpoint.
		if (nMidiVal <= MIDI_NOTES / 2) {	// if at or below MIDI center
			fNormVal = static_cast<double>(nMidiVal) / MIDI_NOTES;
		} else {	// above MIDI center; scale differently to minimize error
			fNormVal = static_cast<double>(nMidiVal - 1) / (MIDI_NOTE_MAX - 1);
		}
	} else {	// pitch bend event; input MIDI value is 14-bit
		// same as 7-bit case except it substitutes 14-bit constants
		if (nMidiVal <= MIDI_PITCH_BEND_STEPS / 2) {	// if at or below center
			fNormVal = static_cast<double>(nMidiVal) / MIDI_PITCH_BEND_STEPS;
		} else {	// above MIDI center; scale differently to minimize error
			fNormVal = static_cast<double>(nMidiVal - 1) / (MIDI_PITCH_BEND_MAX - 1);
		}
	}
	return fNormVal;
}

// ported from MidiManager.cpp CMidiManager::OnMidiEvent
void MidiManager::OnMidiEvent(uint32_t dwEvent)
{
	// This method runs in the MIDI callback's thread context;
	// data shared with other threads may require serialization.
	if (!MIDI_IS_SHORT_MSG(dwEvent))	// if event is a short MIDI message
		return;	// ignore
	// exclude system status messages
	if (MIDI_STAT(dwEvent) >= SYSEX)	// if not channel voice message
		return;	// ignore
	if (m_bLearnMode) {	// if learning mappings
		// post MIDI message to mapping bar; do NOT access bar's members directly
		Post	post;
		post.type = Post::MIDI_EVENT;
		post.nMsg = dwEvent;
		m_sink.PostToMain(post);
	}
	// lock the mapping array during iteration
	std::lock_guard<std::mutex>	lock(m_midiMaps.GetMutex());
	int	nMaps = m_midiMaps.GetCount();
	for (int iMap = 0; iMap < nMaps; iMap++) {	// for each mapping
		const Mapping&	map = m_midiMaps.GetAt(iMap);
		int	nMidiVal = map.IsInputMatch(dwEvent);	// try to map MIDI message
		// Mac addition: a playlist slot (the Patch target with one value,
		// as MIDI Learn maps a Playlist row; 2026-11-26) ignores a note's
		// release sent as a note on of velocity 0, which would play it again
		if (nMidiVal == 0 && map.m_iTarget == TARGET_Patch && map.m_fStart == map.m_fEnd
			&& map.m_iEvent == EVENT_NOTE_ON)
			continue;
		// Mac addition: a Toggle mapping to a switch flips it on each press
		// and ignores the release (2026-11-26, the user's request: pads send
		// presses only, or presses and releases; without Toggle a switch
		// follows the input, on while held, as on Windows)
		if (nMidiVal >= 0 && map.m_iToggle && GetTargetType(map.m_iTarget) == TT_BOOL) {
			if (nMidiVal > 0) {
				Post	post;
				post.type = Post::TOGGLE;
				post.iVal = map.m_iTarget;
				m_sink.PostToMain(post);
			}
			continue;
		}
		if (nMidiVal >= 0) {	// if message was mapped
			// mapping result is a MIDI data value; account for range and then normalize it
			double	fNormVal = NormalizeMidiValue(map.m_iEvent, nMidiVal);
			double	fStart = map.m_fStart / 100;	// range start and end are both percentages
			double	fEnd = map.m_fEnd / 100;	// and must be converted to normalized coords
			double	fRange = fEnd - fStart;	// range can be negative if start > end
			fNormVal = fNormVal * fRange + fStart;	// apply range to normalized value
			DispatchTarget(map.m_iTarget, map.m_iProp, fNormVal);
		}
	}
}

// ported from MidiManager.cpp CMidiManager::OnMidiEvent (the dispatch, factored out)
void MidiManager::DispatchTarget(int iTarget, int iProp, double fNormVal)
{
	// order must match order of ranges in mapping target enumeration
	if (iTarget < 0)
		return;
	if (iTarget < PARAM_COUNT) {	// if target is parameter
		PushParameter(iTarget, iProp, fNormVal);
	} else {	// target isn't parameter
		iTarget -= PARAM_COUNT;
		if (iTarget < MASTER_COUNT) {	// if target is master property
			PushMasterProperty(iTarget, fNormVal);
		} else {	// target isn't master property
			iTarget -= MASTER_COUNT;
			if (iTarget < MISC_TARGETS) {	// if miscellanous target
				PushMiscTarget(iTarget, fNormVal);
			} else if (IsOscTarget(iTarget + PARAM_COUNT + MASTER_COUNT)) {	// Mac addition: an oscillator's
				PushOscillator(iTarget + PARAM_COUNT + MASTER_COUNT, iProp, fNormVal);
			} else {	// Mac addition: an oscillator's on/off
				PushOscSwitch(iTarget + PARAM_COUNT + MASTER_COUNT, fNormVal);
			}
		}
	}
}

// Mac addition (2026-12-08): the oscillators of the master properties, Hue
// and the globals, a target each (MappingBase::IsOscTarget), the column its
// property. Like a parameter's: the render thread gets the change at once,
// the main thread updates the document.
double MidiManager::OscAmpMax(int nOwner, int iIndex)
{
	switch (nOwner) {
	case Patch::OSC_Master:	// the slider's range (a typed value can go far past it: Speed's to 10000%)
		return std::fabs(Controls::MasterDenorm01(iIndex, 1) - Controls::MasterDenorm01(iIndex, 0)) / 2;
	case Patch::OSC_Global: return GetParamInfo(iIndex).fMaxVal;	// a global goes -max to max
	default: return 180;	// Hue: 0 to 360 degrees
	}
}

double MidiManager::OscDenorm(int nOwner, int iIndex, int iProp, double fNormVal)
{
	switch (iProp) {
	case PARAM_PROP_Wave:
		return std::min(std::max(Trunc(fNormVal * WAVEFORM_COUNT), 0), WAVEFORM_COUNT - 1);
	case PARAM_PROP_Amp:
		return fNormVal * OscAmpMax(nOwner, iIndex);
	default:	// Freq, PW: as a parameter's
		return fNormVal;
	}
}

double MidiManager::OscNorm(int nOwner, int iIndex, int iProp, double fVal)
{
	switch (iProp) {
	case PARAM_PROP_Wave:
		return fVal;	// an index
	case PARAM_PROP_Amp:
		return fVal / OscAmpMax(nOwner, iIndex);
	default:
		return fVal;
	}
}

void MidiManager::PushOscillator(int iTarget, int iProp, double fNormVal)
{
	// This method runs in the MIDI callback's worker thread context;
	// only push render commands or post messages to the main thread.
	int	nOwner, iIndex;
	if (!GetOscTarget(iTarget, nOwner, iIndex) || !IsOscProperty(iProp))
		return;
	double	fVal = OscDenorm(nOwner, iIndex, iProp, fNormVal);
	PushCmd(RC_SET_OSC, OscCmdParam(nOwner, iIndex, iProp), fVal);
	Post	post;
	post.type = Post::OSC_CHANGE;
	post.iVal = nOwner;
	post.iParam = iIndex;
	post.iProp = iProp;
	post.fVal = fVal;
	m_sink.PostToMain(post);
}

// Mac addition (2026-12-08): an oscillator's on/off switch, as the other
// switches: on while the value isn't 0 (a Toggle mapping flips it instead)
void MidiManager::PushOscSwitch(int iTarget, double fNormVal)
{
	int	nOwner, iIndex;
	if (!GetOscSwitchTarget(iTarget, nOwner, iIndex))
		return;
	double	fOff = fNormVal != 0 ? 0 : 1;
	PushCmd(RC_SET_OSC_OFF, OscCmdParam(nOwner, iIndex, 0), fOff);
	Post	post;
	post.type = Post::OSC_SWITCH;
	post.iVal = nOwner;
	post.iParam = iIndex;
	post.fVal = fOff;
	m_sink.PostToMain(post);
}

} // namespace whorld
