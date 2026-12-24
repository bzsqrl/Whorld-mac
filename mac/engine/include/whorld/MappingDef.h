// Copyleft 2025 Chris Korda (original MappingDef.h)
// Port to macOS: Copyright 2026 Jeff Matson. Part of Whorld for macOS.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. The original Whorld source is licensed GPL version 2 or
// any later version. See the LICENSE file at the repository root.

// ported from MappingDef.h, row for row. X-macro header: no include guard.

#ifdef MAPPINGDEF

//			name		align	width	type	prefix	member			initval	minval	maxval
#ifdef MAPPINGDEF_INCLUDE_NUMBER
MAPPINGDEF(	NUMBER,		LEFT,	30,		int,	n,		0,				0,		0,		0)
#endif
#if !defined(MAPPINGDEF_OPTIONAL) || !MAPPINGDEF_OPTIONAL	// mandatory members
#ifndef MAPPINGDEF_EXCLUDE_TAGS
MAPPINGDEF(	EVENT,		LEFT,	100,	int,	i,		Event,			MIDI_CVM_CONTROL,	0,	EVENTS - 1)	// MIDI event
#endif
MAPPINGDEF(	CHANNEL,	LEFT,	60,		int,	i,		Channel,		0,		0,		MIDI_CHANNELS - 1)	// MIDI channel
MAPPINGDEF(	CONTROL,	LEFT,	60,		int,	i,		Control,		1,		0,		MIDI_NOTE_MAX)		// MIDI controller
#ifndef MAPPINGDEF_EXCLUDE_TAGS
MAPPINGDEF(	TARGET,		LEFT,	120,	int,	i,		Target,			0,		0,		TARGETS - 1)		// mapping target
MAPPINGDEF(	PROPERTY,	LEFT,	85,		int,	i,		Prop,			0,		0,		PARAM_PROP_COUNT)	// parameter property
#endif
#endif
#if !defined(MAPPINGDEF_OPTIONAL) || MAPPINGDEF_OPTIONAL	// optional members
MAPPINGDEF(	START,		LEFT,	60,		double,	f,		Start,			0,		0,		0)	// range start, as a percentage
MAPPINGDEF(	END,		LEFT,	60,		double,	f,		End,			100,	0,		0)	// range end, as a percentage
// Mac addition (2026-11-26): a switch target flips on each press (a value
// above 0) and ignores the release, instead of following the input (on
// while held); written only when set, so playlists without it are as
// before, and Windows ignores the key
MAPPINGDEF(	TOGGLE,		LEFT,	50,		int,	i,		Toggle,			0,		0,		1)
#endif

#undef MAPPINGDEF
#undef MAPPINGDEF_INCLUDE_NUMBER
#undef MAPPINGDEF_EXCLUDE_TAGS
#undef MAPPINGDEF_OPTIONAL

#endif // MAPPINGDEF

#ifdef MAPPINGUNDODEF

MAPPINGUNDODEF(PROPERTY)
MAPPINGUNDODEF(MULTI_PROPERTY)
MAPPINGUNDODEF(CUT)
MAPPINGUNDODEF(PASTE)
MAPPINGUNDODEF(INSERT)
MAPPINGUNDODEF(DELETE)
MAPPINGUNDODEF(MOVE)
MAPPINGUNDODEF(SORT)
MAPPINGUNDODEF(LEARN)
MAPPINGUNDODEF(LEARN_MULTI)
MAPPINGUNDODEF(PLAYLIST_INSERT)
MAPPINGUNDODEF(PLAYLIST_DELETE)
MAPPINGUNDODEF(PLAYLIST_MOVE)

#undef MAPPINGUNDODEF
#endif	// MAPPINGUNDODEF

#ifdef MAPPINGDEF_MISC_TARGET

//					   name				type
MAPPINGDEF_MISC_TARGET(OriginX,			RANGE)
MAPPINGDEF_MISC_TARGET(OriginY,			RANGE)
MAPPINGDEF_MISC_TARGET(Fill,			BOOL)
MAPPINGDEF_MISC_TARGET(Outline,			BOOL)
MAPPINGDEF_MISC_TARGET(Mirror,			BOOL)
MAPPINGDEF_MISC_TARGET(OriginDrag,		BOOL)
MAPPINGDEF_MISC_TARGET(OriginRandom,	BOOL)
MAPPINGDEF_MISC_TARGET(Reverse,			BOOL)
MAPPINGDEF_MISC_TARGET(Convex,			BOOL)
MAPPINGDEF_MISC_TARGET(LoopHue,			BOOL)
MAPPINGDEF_MISC_TARGET(ZoomCenter,		BOOL)
MAPPINGDEF_MISC_TARGET(Antialiasing,	BOOL)
MAPPINGDEF_MISC_TARGET(RandomPhase,		ACTION)
MAPPINGDEF_MISC_TARGET(RandomOrigin,	ACTION)
MAPPINGDEF_MISC_TARGET(Clear,			ACTION)
MAPPINGDEF_MISC_TARGET(Pause,			BOOL)
MAPPINGDEF_MISC_TARGET(Patch,			RANGE)
// Mac additions, from Hue on (MappingBase::IsMacOnlyTarget). Windows Whorld
// reads a target it doesn't know as the first (Ring Growth), so playlists
// keep mappings to these in their own [MacMapping] section, which Windows
// doesn't read. V1's hue controls:
MAPPINGDEF_MISC_TARGET(Hue,				RANGE)
MAPPINGDEF_MISC_TARGET(RotateHue,		ACTION)
MAPPINGDEF_MISC_TARGET(InvertColor,		BOOL)
// audio modulation: the beat's one, 1.1 (Reset to 1.1), on and off, depth
MAPPINGDEF_MISC_TARGET(MarkDownbeat,	ACTION)
MAPPINGDEF_MISC_TARGET(ModOn,			BOOL)
MAPPINGDEF_MISC_TARGET(ModDepth,		RANGE)
// V1's patch mode: on plays patches in Geometry mode (Playlist::m_nPatchMode)
MAPPINGDEF_MISC_TARGET(GeometryMode,	BOOL)
// the bar nearest a press becomes bar 1, keeping the beat (BeatTracker::ResetBars)
MAPPINGDEF_MISC_TARGET(ResetBars,		ACTION)
// the count moved a beat or a bar back or on, and the beat itself half a
// beat later or back (BeatTracker::NudgeBeats, ShiftHalfBeat; 2026-11-18)
MAPPINGDEF_MISC_TARGET(BeatBack,		ACTION)
MAPPINGDEF_MISC_TARGET(BeatForward,		ACTION)
MAPPINGDEF_MISC_TARGET(BarBack,			ACTION)
MAPPINGDEF_MISC_TARGET(BarForward,		ACTION)
MAPPINGDEF_MISC_TARGET(HalfBeat,		ACTION)
// the playlist's auto-advance, on and off (AutoAdvance.h; 2026-11-20)
MAPPINGDEF_MISC_TARGET(AutoAdvance,		BOOL)
// the picture faded to black and back (the Perform Bar; 2026-11-20)
MAPPINGDEF_MISC_TARGET(Blackout,		BOOL)
// cue, then go (the app's AppModel+Cue.swift; 2026-11-25): Go plays the
// cued patch (on Launch Timing), Go Now at once; the cue a patch either
// way; a bank of pads (Bank Up and Down), pad n the bank's nth patch
MAPPINGDEF_MISC_TARGET(Go,				ACTION)
MAPPINGDEF_MISC_TARGET(GoNow,			ACTION)
MAPPINGDEF_MISC_TARGET(CueNext,			ACTION)
MAPPINGDEF_MISC_TARGET(CuePrevious,		ACTION)
MAPPINGDEF_MISC_TARGET(BankUp,			ACTION)
MAPPINGDEF_MISC_TARGET(BankDown,		ACTION)
MAPPINGDEF_MISC_TARGET(Pad1,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad2,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad3,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad4,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad5,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad6,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad7,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad8,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad9,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad10,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad11,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad12,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad13,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad14,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad15,			ACTION)
MAPPINGDEF_MISC_TARGET(Pad16,			ACTION)
// Whorld 1's X-Ray, the XRay draw mode switch (DM_XRAY; 2026-11-26)
MAPPINGDEF_MISC_TARGET(XRay,			BOOL)
// Record Movie started (with the last options) and stopped: the app's (PORT_PLAN Phase 10.4)
MAPPINGDEF_MISC_TARGET(RecordMovie,		BOOL)
// one Tempo (the user's request, 2026-12-17): Tempo Modulation (the rows on
// Beat, Bars and the Beat LFO, the oscillators locked to the beat) on and
// off and its depth (ModOn and ModDepth are Audio Modulation's), a tap of
// Tap Tempo, and the Tempo following the music or not (Manual); the app's
MAPPINGDEF_MISC_TARGET(TempoModOn,		BOOL)
MAPPINGDEF_MISC_TARGET(TempoModDepth,	RANGE)
MAPPINGDEF_MISC_TARGET(TapTempo,		ACTION)
MAPPINGDEF_MISC_TARGET(FollowMusic,		BOOL)
// where the beat comes from (2026-12-23): Manual, Beat Sync or Ableton
// Link, a third of the range each; the app's
MAPPINGDEF_MISC_TARGET(BeatSource,		RANGE)

#undef MAPPINGDEF_MISC_TARGET
#endif // MAPPINGDEF_MISC_TARGET
