// Copyleft 2025 Chris Korda (original WhorldDraw.h, WhorldThread.h)
// Port to macOS: Copyright 2026 Jeff Matson. Part of Whorld for macOS.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. The original Whorld source is licensed GPL version 2 or
// any later version. See the LICENSE file at the repository root.

#pragma once

// ported from WhorldDraw.h CWhorldDraw, plus the command handlers from
// WhorldThread.h CWhorldThread (the parts that run in the render thread's
// context and aren't Windows-specific).
//
// On Windows, CWhorldDraw inherits the render thread and Direct2D device
// context. Here the engine owns no thread and no device: the host calls
// Draw() once per displayed frame with an IRenderer, and calls the command
// handlers (or OnRenderCommand) between frames on the same thread.
//
// Bitmap capture is split: the engine draws the capture (DrawCapture);
// creating the offscreen target and writing the image file are the host's
// job. Movie export likewise: the host loops MovieExportStart /
// MovieExportStep / DrawCapture (CWhorldThread::OnMovieExport).

#include "whorld/IRenderer.h"
#include "whorld/Modulation.h"
#include "whorld/Oscillator.h"
#include "whorld/Patch.h"
#include "whorld/SnapMovie.h"
#include "whorld/Snapshot.h"

#include <cstdint>
#include <functional>
#include <list>
#include <memory>
#include <string>

namespace whorld {

class WhorldEngine : protected Patch {
public:
// Construction
	WhorldEngine();

// Types
	using Patch::PARAM_VALS;
	using Patch::PARAM_ROW;
	using Patch::RenderCmd;
	using Patch::Status;
	using Patch::VARIANT_PROP;
	using Patch::RING;
	using Patch::GLOB_RING;
	using Patch::DRAW_STATE;
	// Replaces PostMsgToMainWnd for replies (UWM_GET_PATCH_REPLY,
	// UWM_GET_STATUS_REPLY, UWM_GET_ORIGIN_REPLY, UWM_SNAPSHOT_CAPTURE).
	// The app supplies the callback and hops to its main queue.
	struct Reply {
		uint32_t	nCmd;		// command that produced the reply (RC_*)
		void*		pData;		// Patch*, Status* or Snapshot* (owned by the receiver)
		DPoint		ptOrigin;	// for RC_GET_ORIGIN: normalized origin
		std::string	sError;		// for movie errors (replaces OnMovieError's message box)
	};
	struct MovieState {	// for the movie bar
		int		nIOState;		// SnapMovie::IO_*
		int64_t	nFrameCount;	// frames in the movie being played
		int64_t	iFrame;			// next frame to read, or frames written
		float	fFrameRate;
		SizeF	szFrame;		// movie frame size (header target size), in DIPs
		bool	bPaused;		// movie playback paused
	};
	typedef std::function<void(const Reply&)> ReplyCallback;

// Host interface (replaces CRenderThread / CD2DDevCtx callbacks)
	void	SetReplyCallback(ReplyCallback fn) { m_fnReply = std::move(fn); }
	void	OnResize(SizeF szTarget);	// size of render target in DIPs
	bool	Draw(IRenderer& renderer);	// OnDraw: one frame; ticks unless paused
	bool	SetFrameRate(uint32_t nFrameRate);
	// OM_DRAG reads the cursor every frame on Windows (GetCursorPos). The
	// host reports it instead, normalized to the view: (0, 0) top left,
	// (1, 1) bottom right; values outside are clamped by the engine.
	void	SetCursorPosition(DPoint ptNormalized);
	void	SetSnapshotLetterbox(bool bEnable) { m_bSnapshotLetterbox = bEnable; }
	bool	GetSnapshotLetterbox() const { return m_bSnapshotLetterbox; }	// Mac addition
	// Ring fade (new in the Mac port, not in Windows Whorld): when the Rings
	// limit is about to remove a ring, it fades out over its last rings
	// (the Fade master property, 0 = off), from its own alpha to zero,
	// instead of vanishing. Eased: along an S-curve instead of a straight
	// line (an app setting, not part of the patch). Snapshots and movie
	// frames, which don't record the limit, fade toward their own ring count.
	void	SetRingFadeEased(bool bEased) { m_bRingFadeEased = bEased; }
	// Oldest first (Mac addition, 2026-12-22): a ring off the canvas waits
	// until every older one is off too, instead of going at once and taking
	// the older ones after it a ring a frame, as on Windows. Rings that drift
	// different ways (Skew Radius) leave out of order, and that left gaps.
	// Each fades out as it leaves, and when an old ring leaves that held up
	// many, they go a few at a time. When more than a quarter of the rings
	// are waiting, the oldest leave though they're on the canvas, so one that
	// never does can't hold up the rest. The Rings limit holds either way. Rings growing outward only.
	void	SetOldestFirst(bool bEnable) {
		m_bOldestFirst = bEnable;
		m_bWaitMany = false;
		m_fLeaveRate = m_fLeaveDue = 0;
	}
	// Ring trimming (Mac addition, 2026-12-08): Automatic Quality's cap on
	// the rings, below the Rings limit, when a patch is too heavy to draw in
	// time. Never saved: the patch, the Rings slider, MIDI and OSC keep the
	// limit. The cap eases toward fTarget by at most fRatePerSecond rings a
	// second; the rings near it fade out over kTrimFadeRings rings (as Fade
	// does, whatever the patch's Fade), and those past it go. Raising it
	// brings no ring back: new rings fill out to it at the patch's pace.
	// HUGE_VAL: none (once the cap has eased past the rings). Live only: a
	// snapshot or movie frame shows the rings it has.
	void	SetRingCap(double fTarget, double fRatePerSecond);
	double	GetRingCap() const { return m_fRingCap; }	// HUGE_VAL: none
	bool	IsAntialiasing() const { return m_bAntialiasMode; }	// as frames are drawn now
	int		GetRingLimit() const { return m_nMaxRings; }	// the Rings limit as applied (INT_MAX: none)
	static const int	kTrimFadeRings = 16;
	// Rings at its maximum (1000, MAX_RINGS) is no limit, as on Windows; the
	// canvas ends the rings. So nothing runs away, there are never more than
	// this (Mac addition, 2026-12-22): over any patch measured, at 4K too
	// (3400), so it changes no picture.
	static const int	kMostRings = 5000;
	// Ring fade as last drawn, for tests (off unless enabled): each ring's
	// fade factor, in drawing order
	struct RingFadeTrace {
		const RING*	pRing;
		float	fFade;
	};
	void	SetRingFadeTrace(bool bEnable) { m_bFadeTrace = bEnable; }
	const std::vector<RingFadeTrace>&	GetRingFadeTrace() const { return m_aFadeTrace; }
	// Mac addition: a loaded patch starts the hue from its own Hue (the
	// running hue resets), instead of carrying on from the previous patch
	void	SetHueFromPatch(bool bEnable) { m_bHueFromPatch = bEnable; }
	// Bitmap capture (CWhorldDraw::CaptureBitmap). GetCaptureSize applies
	// EF_USE_VIEW_SIZE; the host creates an offscreen renderer of that many
	// pixels at scale 1 and calls DrawCapture, which renders the frozen
	// frame with antialiasing on, as OnCaptureBitmap does.
	IntSize	GetCaptureSize(uint32_t nFlags, IntSize szImage) const;
	bool	DrawCapture(IRenderer& renderer, uint32_t nFlags, IntSize szImage);
	// The current frame again as if the view were szTarget DIPs, without
	// advancing, with the live antialiasing (Mac port: Syphon output).
	bool	DrawAtSize(IRenderer& renderer, SizeF szTarget);
	// Modulation (Mac addition, AUDIO_PLAN.md): render-only offsets, in
	// slider travel, added beside each control's oscillator from the next
	// frame on. They never change the patch (OnGetPatch, GetPatch).
	// Actions in the output are the host's to carry out; ignored here.
	void	SetModulation(const ModOutput& mod) { m_mod = mod; }
	// the master properties as drawing uses them: the patch's plus offsets
	const MASTER_PROPS&	GetEffectiveMaster() const { return m_masterEff; }
	// and the rest, as the last frame applied them (for the panels' markers):
	// the Val and Global offsets in value units (clamped to the sliders),
	// degrees added to Hue, and whether any row moves a control
	double	GetParamModulation(int iParam) const { return m_aParamMod[iParam]; }
	double	GetGlobalModulation(int iParam) const { return m_aGlobalMod[iParam]; }
	double	GetAmpModulation(int iParam) const { return m_aAmpMod[iParam]; }
	double	GetHueModulation() const { return m_fHueMod; }
	bool	IsModulationActive() const { return m_mod.bActive; }
	// Mac addition, for the panels' oscillator bands and markers: each
	// oscillator's output (-1 to 1) as the last frame ended, and its
	// frequency in Hz (a locked oscillator's follows the beat)
	double	GetOscillatorOutput(int iParam) const { return m_aOscOut[iParam]; }
	double	GetOscillatorFreq(int iParam) const { return m_aOsc[iParam].GetFreq(); }
	// Mac addition (2026-12-08): the master properties', globals' and Hue's
	// oscillators (Patch::OSC_ROW; nOwner Patch::OSC_*): setting a property,
	// and each one's output (-1 to 1, 0 at no amplitude) and frequency
	void	OnSetOscProp(int nOwner, int iIndex, int iProp, double fVal);
	double	GetExtraOscOutput(int nOwner, int iIndex) const;
	double	GetExtraOscFreq(int nOwner, int iIndex) const;
	double	GetExtraOscAmp(int nOwner, int iIndex) const;	// the patch's amplitude plus modulation's (0 while off)
	// Mac addition: an oscillator switched off (Patch::IsOscOff): it keeps
	// running, its output unused; nOwner OSC_Param for a parameter's own
	void	OnSetOscOff(int nOwner, int iIndex, bool bOff) { SetOscOff(nOwner, iIndex, bOff); }
	bool	GetOscOff(int nOwner, int iIndex) const { return IsOscOff(nOwner, iIndex); }
	// Mac addition: an oscillator locked to the beat (Patch::GetOscBeats)
	// from the next frame, or with 0 beats back at fFreq, from where it is
	void	OnSetOscBeats(int nOwner, int iIndex, double fBeats, double fFreq);
	// Mac addition: lines are never drawn thinner than 1 pixel (the user's
	// request, 2026-11-24); off draws them as Windows does, for the tests
	// that compare with its images
	void	SetLineWidthFloor(bool bEnable) { m_bLineWidthFloor = bEnable; }

// Commands (ported from CWhorldThread::OnRenderCommand and handlers)
	void	OnRenderCommand(const RenderCmd& cmd);
	void	OnSetParam(int iParam, double fVal);
	void	OnSetWaveform(int iParam, int iWave);
	void	OnSetAmplitude(int iParam, double fAmp);
	void	OnSetFrequency(int iParam, double fFreq);
	void	OnSetPulseWidth(int iParam, double fPW);
	void	OnSetGlobalParam(int iParam, double fGlobal);
	void	OnSetMasterProp(int iProp, double fVal);
	void	OnSetMainProp(int iProp, const VARIANT_PROP& prop);
	void	OnSetPatch(const Patch& patch, bool bKeepHue = false);	// bKeepHue: Geometry mode (Mac)
	void	OnGetPatch(Patch& patch) const;
	void	OnGetStatus(Status& status) const;
	bool	OnSetFrameRate(uint32_t nFrameRate);
	void	OnSetPause(bool bIsPaused);
	void	OnSingleStep();
	void	OnSetEmpty();
	void	OnRandomPhase();
	void	OnRandomOrigin();
	void	OnSetZoom(double fZoom, bool bDamping);
	void	OnSetOrigin(DPoint ptOrigin, bool bDamping);
	void	OnSetOriginX(double fOriginX, bool bDamping);
	void	OnSetOriginY(double fOriginY, bool bDamping);
	DPoint	GetOrigin() const;
	std::unique_ptr<Snapshot>	OnCaptureSnapshot() const;
	bool	OnDisplaySnapshot(const Snapshot& snapshot);
	void	OnSetDampedGlobal(int iParam, double fGlobal);
	void	OnSetDrawMode(uint32_t nMask, uint32_t nVal);
	void	OnSetSnapshotSize(IntSize szSnapshot);
	void	OnRotateHue(double fDegrees);	// Mac addition (V1's Rotate Hue)
	void	OnMovieRecord(const std::string* psPath);	// null stops recording
	// Mac addition (PORT_PLAN Phase 10.3): writes the frame as it is now
	// (the one just drawn and recorded) nTimes more, so a recording keeps
	// real time when the app misses frames. Nothing unless recording;
	// false, reported as a recording error, if a write fails.
	bool	RepeatMovieFrame(int nTimes);
	// Mac addition (seamless loops, 2026-12-16): writes a frame kept from
	// before the recording started (GetSnapshot), as its next frame.
	// Nothing unless recording; false, reported as above, if it fails.
	bool	WriteMovieSnapshot(const Snapshot& snapshot);
	void	OnMoviePlay(const std::string* psPath, bool bPaused);	// null stops playback
	void	OnMoviePause(bool bEnable);
	void	OnMovieSeek(int64_t iFrame);
	bool	MovieExportStart(int64_t iStartFrame);	// pauses playback and seeks
	bool	MovieExportStep();		// reads exactly one frame
	MovieState	GetMovieState() const;

// Attributes (for the host and tests)
	const Patch&	GetPatch() const { return *this; }
	bool	IsPaused() const { return m_bIsPaused; }
	bool	IsSnapshotMode() const { return m_bSnapshotMode; }
	size_t	GetRingCount() const { return m_aRing.size(); }
	const std::list<RING>&	GetRings() const { return m_aRing; }
	const PARAM_VALS&	GetParamValues() const { return m_params; }
	ColorF	GetBackgroundColor() const { return m_clrBkgnd; }
	double	GetZoom() const { return m_fZoom; }
	uint64_t	GetFrameCount() const { return m_nFrameCount; }
	uint32_t	GetFrameRate() const { return m_nFrameRate; }

protected:
// Constants
	enum {
		MAX_SIDES = 50,			// maximum number of sides a ring can have
		MAX_VERTICES = MAX_SIDES * 2,	// rings have 2 vertices per side (even/odd)
		MAX_POINTS = MAX_VERTICES * 3 + 2,	// enough for worst-case curved ring
		DEFAULT_FRAME_RATE = 60,	// in Hertz
	};
	static const double MIN_ASPECT_RATIO;
	static const double MIN_STAR_RATIO;
	typedef std::list<RING>::iterator RingPos;	// replaces POSITION

// Data members
	ColorF	m_clrBkgndBrush;	// background brush color (replaces m_pBkgndBrush)
	ColorF	m_clrDrawBrush;		// drawing brush color (replaces m_pDrawBrush)
	PARAM_VALS	m_params;	// parameters
	PARAM_VALS	m_globs;	// global parameters
	GLOB_RING	m_globRing;	// global ring offsets
	std::list<RING>	m_aRing;	// array of rings
	Oscillator	m_aOsc[PARAM_COUNT];	// array of oscillators
	PARAM_TABLE	m_aPrevParam;	// previous parameter table
	PointF	m_aPt[MAX_POINTS * 2];	// enough for two rings
	uint64_t	m_nFrameCount;	// frame count
	RingPos	m_posDel;		// if not end, position of ring after last deletion
	SizeF	m_szTarget;		// size of render target in DIPs
	RectF	m_rCanvas;		// ring dies when ALL its vertices are off canvas
	double	m_fNewGrowth;	// new ring growth, computed at start of TimerHook
	int		m_nMaxRings;	// maximum number of rings
	bool	m_bRingFadeEased;	// ring fade along an S-curve instead of a line
	double	m_fRingCapTarget = HUGE_VAL;	// ring trimming (SetRingCap): where the cap is going,
	double	m_fRingCap = HUGE_VAL;	// where it is (HUGE_VAL: none),
	double	m_fRingCapDrawn = HUGE_VAL;	// where it was when last drawn,
	double	m_fRingCapRate = 60;	// and how fast it moves, in rings a second
	bool	m_bOldestFirst = false;	// see SetOldestFirst
	bool	m_bWaitMany = false;	// too many rings are waiting: the oldest leave
	double	m_fLeaveRate = 0;	// how many rings start to leave a frame,
	double	m_fLeaveDue = 0;	// and the part of one left over
	void	RemoveOldestFirst(double fEndAge);
	bool	m_bFadeTrace = false;	// see SetRingFadeTrace
	int		m_nFadeRingsShown = -1;	// Fade and the Rings limit as last drawn
	int		m_nFadeLimitShown = -1;
	double	m_fFadeEndAge = -1;	// the ring fade's end at the canvas, in age, as last drawn (-1: not known; HUGE_VAL: no ring off yet)
	uint64_t	m_nFadeEndRingsAdded = 0;	// m_nRingsAdded then
	uint64_t	m_nRingsAdded = 0;	// rings ever added
	std::vector<RingFadeTrace>	m_aFadeTrace;
	bool	m_bHueFromPatch;	// see SetHueFromPatch
	bool	m_bIsPaused;	// if true, we're paused
	bool	m_bRedrawing;	// Mac port: in DrawAtSize, which mustn't read a movie frame
	bool	m_bSnapshotMode;	// if true, we're displaying a snapshot
	bool	m_bFlushHistory;	// if true, next TimerHook won't interpolate oscillators
	bool	m_bCopying;		// if true, add a rotating skew to new ring origins
	double	m_fRingOffset;	// size of gap since last ring, in pixels
	double	m_fHue;			// hue of new rings, in degrees
	ColorF	m_clrRing;		// color of new rings
	ColorF	m_clrBkgnd;		// background color
	double	m_fHueLoopPos;	// hue loop position, in degrees
	double	m_fHueLoopBase;	// hue loop's base hue, in degrees
	double	m_fCopyTheta;	// copy rotation angle, in radians
	double	m_fCopyDelta;	// copy rotation angle increment, in radians per frame
	TriggerOscillator	m_oscOrigin;	// trigger oscillator for origin motion
	DPoint	m_ptOrigin;		// distance from origin to window center, in DIPs
	DPoint	m_ptOriginTarget;	// target point for damped origin motion
	double	m_fZoom;		// current zoom, as a scaling factor
	double	m_fZoomTarget;	// target zoom for damped zooming
	uint32_t	m_nFrameRate;	// current frame rate in Hertz
	std::unique_ptr<const Snapshot>	m_pPrevSnapshot;	// render state before snapshot mode
	DRAW_STATE	m_dsSnapshot;	// snapshot draw state
	// replacements for state the original reads from the device or app
	bool	m_bAntialiasMode;	// device antialiasing mode (SetAntialiasing)
	bool	m_bHasCursor;		// true once the host has reported a cursor position
	DPoint	m_ptCursor;			// normalized cursor position (OM_DRAG)
	bool	m_bSnapshotLetterbox;	// theApp.m_options.m_Snapshot_bLetterbox
	ReplyCallback	m_fnReply;	// replaces PostMsgToMainWnd
	SnapMovie	m_movie;		// snapshot movie for recording and playback
	bool	m_bIsMoviePaused;	// true if movie playback is paused
	bool	m_bMovieSingleStep;	// true to single-step movie while it's paused
	// Modulation (Mac addition): see SetModulation. With no modulation the
	// effective master equals m_master and the offsets are zero, and the
	// ported code runs exactly as before.
	ModOutput	m_mod;			// offsets for the coming frames
	// Origin Random on the app's Tempo (2026-12-17): the span of
	// m_fOriginBeats beats the beat was in last frame
	int64_t	m_iOriginSpan = 0;
	bool	m_bOriginSpanKnown = false;
	MASTER_PROPS	m_masterEff;	// m_master plus offsets; drawing reads this
	double	m_aParamMod[PARAM_COUNT];	// Val offsets, in value units (clamped)
	double	m_aGlobalMod[PARAM_COUNT];	// Global offsets, in value units (clamped)
	double	m_aAmpMod[PARAM_COUNT];		// Amplitude offsets, in value units (not clamped: amplitude has no range)
	double	ParamOscGain(int iParam) const { return m_abParamOscOff[iParam] ? 0 : 1; }	// Mac: 0 while switched off
	Oscillator	m_aMasterOscGen[MASTER_COUNT];	// Mac addition: the extra oscillators (OnSetOscProp)
	Oscillator	m_aGlobalOscGen[PARAM_COUNT];	// by parameter, as Patch::m_aGlobalOsc
	Oscillator	m_hueOscGen;
	double	m_aMasterOscOut[MASTER_COUNT] = {};	// their outputs times nothing: -1 to 1, 0 at no amplitude
	double	m_aGlobalOscOut[PARAM_COUNT] = {};
	double	m_fHueOscOut = 0;
	bool	m_bMasterOscActive = false;	// a master property's oscillator has amplitude
	Oscillator&	ExtraOsc(int nOwner, int iIndex);
	const Oscillator&	ExtraOsc(int nOwner, int iIndex) const;
	void	SyncExtraOscillators();	// from the patch's rows: waveform, pulse width, frequency (in sync)
	void	AdvanceExtraOscillators();	// a tick
	double	m_aOscOut[PARAM_COUNT] = {};	// Mac addition: each oscillator's output (-1 to 1) as the frame ended, for the panels
	double	m_fHueMod;		// degrees added to the patch's Hue
	DPoint	m_ptOriginMod;	// DIPs added to the origin target
	double	m_fZoomMod;		// zoom target factor
	bool	m_bModWasActive;	// last frame had modulation (so its end is applied)
	bool	m_bLineWidthFloor = true;	// Mac: lines at least 1 pixel wide (SetLineWidthFloor)
	bool	m_abOscLocked[PARAM_COUNT];	// the oscillator is locked to the beat (LockOscillators)
	bool	m_abXOscLocked[MappingBase::OSC_TARGETS] = {};	// Mac: an extra oscillator is (AdvanceExtraOscillators)
	// Oscillators the patch locks to the beat (Mac, 2026-12-28:
	// Patch::GetOscBeats): the beat as of this frame, going on at the last
	// Tempo while none is known; a Tempo of 0: never known
	double	m_fSyncBeatPos = 0;
	double	m_fSyncTempo = 0;
	bool	m_bLockFresh = false;	// this frame is a new patch's first (m_bFlushHistory, for all of the frame)
	struct BeatLock {
		bool	bOn = false;
		double	fBeats = 0;		// what it's locked to
		double	fTop = 0;
		double	fCycle = 0;		// the beat's place in the cycle last frame
		double	fOffset = 0;	// cycles added to it, easing to 0
		double	fRate = 0;		// and how much of that goes in a beat
	};
	BeatLock	m_aBeatLock[PARAM_COUNT];
	BeatLock	m_aXBeatLock[MappingBase::OSC_TARGETS];
	bool	LockToBeat(BeatLock& lock, const Oscillator& osc, double fBeats, int iWave, double& fFreq, double& fCycle);
	double	m_aXOscAmpMod[MappingBase::OSC_TARGETS] = {};	// Mac: their Amplitude offsets, in amplitude units (ComputeModulation)

// Helpers
	static double	Wrap(double fVal, double fLimit);
	static double	Reflect(double fVal, double fLimit);
	void	UpdateHue(double fDeltaTick);
	void	OnHueSpanChange();
	void	SetAntialiasing(bool bEnable);
	void	ResizeCanvas();
	void	OnCopiesChange();
	void	RemoveAllRings();
	void	AddRing();
	static double	RandDouble();
	void	OnTempoChange();
	void	OnOriginMotionChange();
	void	SetOriginTarget(DPoint ptOrigin, bool bDamping);
	void	UpdateOrigin();
	void	UpdateZoom();
	void	OnGlobalsChange();
	void	UpdateGlobals();
	void	TimerHook();
	void	DrawRing(IRenderer& renderer, bool bFilled,
		int iFirstPoint, int nPoints, int nVertices, bool bCurved) const;
	void	DrawOutline(IRenderer& renderer, const RING& ring, float fLineWidth, float fFade = 1) const;
	ColorF	RingBrush(const ColorF& clr, float fFade) const;	// Mac: ring fade and Invert Color
	float	RingFadeFactor(double fRingsLeft, int nFadeRings) const;
	size_t	RingKeep() const;	// ring trimming (Mac): rings kept, the limit or the cap
	void	UpdateRingCap();
	// Ring fade at the canvas (Mac port): how far, in DIPs, the ring's
	// vertices are off the canvas (Draw then deletes it); positive once off
	double	RingCanvasMargin(const RING& ring, double fZoom, double fSnapshotScale, DPoint ptWndCenter) const;
	std::unique_ptr<Snapshot>	GetSnapshot() const;
	void	SetSnapshot(const Snapshot& snapshot);
	void	EnterSnapshotMode();
	void	ExitSnapshotMode();
	void	GetSnapshotDrawState(int nRings, DRAW_STATE& drawState) const;
	int		SetSnapshotDrawState(const DRAW_STATE& drawState);
	void	DrawSnapshotLetterbox(IRenderer& renderer);
	void	OnMasterPropChange(int iProp);
	void	OnMainPropChange(int iProp);
	void	OnMasterPropChange();
	void	OnMainPropChange();
	void	PostReply(uint32_t nCmd, void* pData, DPoint ptOrigin = DPoint(0, 0)) const;
	bool	ReadMovieFrame();
	void	OnMovieError(uint32_t nCmd);
	void	ComputeModulation();
	void	UpdateModulation();
	void	LockOscillators();
};

} // namespace whorld
