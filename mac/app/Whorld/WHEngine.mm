// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#import "WHEngine.h"

#import <CoreMIDI/CoreMIDI.h>
#import "WHOscServer.h"
#import "WHSyphon.h"
#import "WHAudioInput.h"
#import "WHLink.h"
#import "WHBeatClock.h"
#include "whorld/OscRemote.h"
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <map>

#include "CGRenderer.h"
#include "MetalRenderer.h"
#include "AudioVideoExport.h"
#include "VideoWriter.h"
#include <IOSurface/IOSurface.h>
#include "whorld/AutoAdvance.h"
#include "whorld/AutoQuality.h"
#include "whorld/SkipCounter.h"
#include "whorld/Controls.h"
#include "whorld/MidiManager.h"
#include "whorld/Playlist.h"
#include "whorld/Patch.h"
#include "whorld/Version.h"
#include "whorld/WhorldEngine.h"

#include <chrono>
#include <cmath>
#include <atomic>
#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <mach/mach_time.h>
#include <pthread.h>
#include <thread>
#include <vector>

using whorld::WhorldBase;
using RenderCmd = WhorldBase::RenderCmd;

using whorld::Controls;

static WHControlInfo ToWH(const whorld::ControlInfo& ci)
{
	return WHControlInfo{ci.nRangeMin, ci.nRangeMax, ci.nDefaultPos, ci.nPageSize, ci.fEditScale,
		ci.nEditPrecision, ci.fEditMin, ci.fEditMax, ci.bEditClamp, ci.fSpinDelta};
}

static whorld::ControlInfo FromWH(const WHControlInfo& c)
{
	return whorld::ControlInfo{c.rangeMin, c.rangeMax, c.defaultPos, c.pageSize, c.editScale,
		c.editPrecision, c.editMin, c.editMax, (bool)c.editClamp, c.spinDelta};
}

static NSString *ToNS(const std::string& s)
{
	return [NSString stringWithUTF8String:s.c_str()];
}

@implementation WHControls
+ (NSInteger)paramCount { return WhorldBase::PARAM_COUNT; }
+ (NSInteger)masterCount { return WhorldBase::MASTER_COUNT; }
+ (NSInteger)globalCount { return WhorldBase::GLOBAL_COUNT; }
+ (NSInteger)waveformCount { return WhorldBase::WAVEFORM_COUNT; }
+ (NSString *)paramName:(NSInteger)i { return ToNS(WhorldBase::GetParamName((int)i)); }
+ (NSString *)masterName:(NSInteger)i { return ToNS(WhorldBase::GetMasterName((int)i)); }
+ (NSString *)waveformName:(NSInteger)i { return ToNS(WhorldBase::GetWaveformName((int)i)); }
+ (NSInteger)paramForGlobal:(NSInteger)i { return WhorldBase::MapGlobalToParam((int)i); }
+ (NSString *)mainName:(NSInteger)i { return ToNS(WhorldBase::GetMainName((int)i)); }
+ (NSString *)paramPropertyName:(NSInteger)i { return ToNS(WhorldBase::GetParamPropName((int)i)); }
+ (double)masterNorm01:(NSInteger)i value:(double)v { return Controls::MasterNorm01((int)i, v); }
+ (double)masterDenorm01:(NSInteger)i value:(double)v { return Controls::MasterDenorm01((int)i, v); }
+ (WHControlInfo)paramControl:(NSInteger)i column:(NSInteger)col { return ToWH(Controls::ParamInfo((int)i, (int)col)); }
+ (WHControlInfo)globalControl:(NSInteger)i { return ToWH(Controls::GlobalInfo((int)i)); }
+ (WHControlInfo)masterControl:(NSInteger)i { return ToWH(Controls::MasterInfo((int)i)); }
+ (double)paramPosition:(NSInteger)i value:(double)v { return Controls::ParamNorm((int)i, v); }
+ (double)paramValue:(NSInteger)i position:(double)p { return Controls::ParamDenorm((int)i, p); }
+ (double)globalPosition:(NSInteger)i value:(double)v { return Controls::GlobalNorm((int)i, v); }
+ (double)globalValue:(NSInteger)i position:(double)p { return Controls::GlobalDenorm((int)i, p); }
+ (double)masterPosition:(NSInteger)i value:(double)v { return Controls::MasterNorm((int)i, v); }
+ (double)masterValue:(NSInteger)i position:(double)p { return Controls::MasterDenorm((int)i, p); }
+ (double)paramDefault:(NSInteger)i column:(NSInteger)col
{
	whorld::WhorldBase::PARAM_TABLE	t;
	whorld::WhorldBase::SetParamDefaults(t);
	const auto&	row = t.row[i];
	switch (col) {
	case 0: return row.fVal;
	case 1: return row.fAmp;
	case 2: return row.fFreq;
	case 3: return row.fPW;
	default: return row.fGlobal;
	}
}
+ (double)masterDefault:(NSInteger)i { return whorld::WhorldBase::m_masterDefault.a[i]; }
+ (NSString *)format:(double)v control:(WHControlInfo)c { return ToNS(Controls::FormatValue(FromWH(c), v)); }
+ (double)parse:(NSString *)t control:(WHControlInfo)c { return Controls::ParseValue(FromWH(c), t.UTF8String); }
+ (NSString *)formatMaster:(NSInteger)i value:(double)v { return ToNS(Controls::FormatMaster((int)i, v)); }
+ (double)parseMaster:(NSInteger)i text:(NSString *)t
{
	double	v = 0;
	Controls::ParseMaster((int)i, t.UTF8String, v);
	return v;
}
+ (double)spin:(double)v control:(WHControlInfo)c direction:(NSInteger)dir
{
	Controls::AddSpin(FromWH(c), v, (int)dir);
	return v;
}

+ (NSString *)upstreamBaseline {
	return @(whorld::UpstreamBaseline());
}
@end

@implementation WHMappingInfo
+ (NSInteger)eventCount { return whorld::MappingBase::EVENTS; }
+ (NSInteger)targetCount { return whorld::MappingBase::TARGETS; }
+ (NSInteger)paramTargetCount { return WhorldBase::PARAM_COUNT; }
+ (NSInteger)masterTargetCount { return WhorldBase::MASTER_COUNT; }
+ (NSString *)eventName:(NSInteger)i { return ToNS(whorld::MappingBase::GetEventName((int)i)); }
+ (NSString *)targetName:(NSInteger)i { return ToNS(whorld::MappingBase::GetTargetName((int)i)); }
+ (BOOL)targetHasProperty:(NSInteger)i { return whorld::MappingBase::TargetHasProperty((int)i); }
+ (NSString *)targetTag:(NSInteger)i { return ToNS(whorld::MappingBase::GetTargetTag((int)i)); }
+ (NSInteger)targetForTag:(NSString *)tag { return whorld::MappingBase::FindTargetTag(tag.UTF8String ?: ""); }
+ (BOOL)targetIsRange:(NSInteger)i { return whorld::MappingBase::GetTargetType((int)i) == whorld::MappingBase::TT_RANGE; }
+ (NSInteger)oscTargetFirst { return whorld::MappingBase::TARGET_OSC_FIRST; }
+ (NSInteger)oscTarget:(WHOscOwner)owner index:(NSInteger)index { return whorld::MappingBase::FindOscTarget((int)owner, (int)index); }
+ (NSInteger)oscSwitchTarget:(WHOscOwner)owner index:(NSInteger)index { return whorld::MappingBase::FindOscSwitchTarget((int)owner, (int)index); }
+ (NSInteger)oscSwitchOwnerOfTarget:(NSInteger)target index:(NSInteger *)index
{
	int	nOwner, iIndex;
	if (!whorld::MappingBase::GetOscSwitchTarget((int)target, nOwner, iIndex))
		return -1;
	if (index)
		*index = iIndex;
	return nOwner;
}
+ (NSInteger)oscOwnerOfTarget:(NSInteger)target index:(NSInteger *)index
{
	int	nOwner, iIndex;
	if (!whorld::MappingBase::GetOscTarget((int)target, nOwner, iIndex))
		return -1;
	if (index)
		*index = iIndex;
	return nOwner;
}
+ (double)oscAmplitudeMax:(WHOscOwner)owner index:(NSInteger)index
{
	return whorld::Patch::IsValidOsc((int)owner, (int)index) ? whorld::MidiManager::OscAmpMax((int)owner, (int)index) : 0;
}
+ (WHMappingData)defaultMapping
{
	whorld::Mapping	m;
	return WHMappingData{m.m_iEvent, m.m_iChannel, m.m_iControl, m.m_iTarget, m.m_iProp, m.m_iToggle, m.m_fStart, m.m_fEnd};
}

+ (BOOL)targetIsSwitch:(NSInteger)iTarget
{
	return iTarget >= 0 && iTarget < whorld::MappingBase::TARGETS
		&& whorld::MappingBase::GetTargetType((int)iTarget) == whorld::MappingBase::TT_BOOL;
}
// ported from MappingBar.cpp CMappingBar::OnMidiEvent and LearnMapping
+ (BOOL)learn:(uint32_t)nInMidiMsg into:(WHMappingData *)pMap
{
	using namespace whorld;
	int	iCmd = MIDI_CMD_IDX(nInMidiMsg);	// convert MIDI status to command index
	if (iCmd < 0 || iCmd >= MIDI_CHANNEL_VOICE_MESSAGES)	// if not channel voice message
		return NO;
	// remove data from message by clearing second or both parameters
	if (iCmd <= MIDI_CVM_CONTROL) {	// if message has a note/controller
		nInMidiMsg &= ~MIDI_P2_MASK;	// only clear its second parameter
	} else {	// message doesn't have a note/controller; only status matters
		nInMidiMsg &= ~(MIDI_P1_MASK | MIDI_P2_MASK);	// clear both parameters
	}
	Mapping	m;
	m.SetInputMidiMsg(nInMidiMsg);
	pMap->event = m.m_iEvent;
	pMap->channel = m.m_iChannel;
	pMap->control = m.m_iControl;
	return YES;
}
@end

static whorld::Mapping FromWHMapping(const WHMappingData& d)
{
	whorld::Mapping	m;
	m.m_iEvent = d.event;
	m.m_iChannel = d.channel;
	m.m_iControl = d.control;
	m.m_iTarget = d.target;
	m.m_iProp = d.prop;
	m.m_fStart = d.start;
	m.m_fEnd = d.end;
	m.m_iToggle = d.toggle;
	return m;
}

static WHMappingData ToWHMapping(const whorld::Mapping& m)
{
	return WHMappingData{m.m_iEvent, m.m_iChannel, m.m_iControl, m.m_iTarget, m.m_iProp, m.m_iToggle, m.m_fStart, m.m_fEnd};
}

@class WHEngine;

// The finished frame waiting for the next refresh, and statistics of frames
// as they finish. Both renderers put frames here; presentFrame takes them.
// Metal completion handlers hold it too, and can run after the engine is
// gone, hence a shared_ptr.
struct WHHandoff {
	std::mutex	m;
	// Finished frames, oldest first, at most two; one is shown per refresh.
	// A queue, not a single slot: a GPU frame can finish just after a
	// refresh, and the next one before the following refresh; with a slot
	// the first would be replaced unseen (a visible skip). Here it's shown a
	// refresh late instead.
	struct Ready {
		IOSurfaceRef	image;	// claimed (see Release)
		double	scale;
	};
	std::deque<Ready>	ready;
	static const size_t	kMaxReady = 2;
	double	gpuSum = 0;		// GPU milliseconds of Metal frames since the last read
	int		gpuFrames = 0;
	double	aqGpuSum = 0;	// the same, for automatic quality's half-second windows
	int		aqGpuFrames = 0;
	std::atomic<bool>	metalFailed{false};	// a Metal frame failed: use Core Graphics
	std::atomic<bool>	metalActive{false};	// the last frame was drawn by Metal
	std::atomic<int>	nDropped{0};	// frames replaced before being shown
	std::atomic<int>	nNoSurface{0};	// frames skipped: no free surface
	std::atomic<int>	nDone{0};		// frames finished

	~WHHandoff()
	{
		for (const Ready& r : ready)
			Release(r.image);
	}
	// A frame's surface is retained and has its use count raised from the
	// moment it's drawn until it's dropped or replaced on the layer; the
	// render thread reuses only surfaces not in use (IOSurfaceIsInUse, which
	// also covers the window server). Retain counts can't tell: Metal keeps
	// its own references to surfaces it has drawn into.
	static void	Release(IOSurfaceRef image)
	{
		IOSurfaceDecrementUseCount(image);
		CFRelease(image);
	}
	// takes over the caller's claim on image; if two frames are already
	// waiting (refreshes stalled), the oldest is dropped
	void	Put(IOSurfaceRef image, double fScale)
	{
		IOSurfaceRef	stale = nullptr;
		{
			std::lock_guard<std::mutex>	lock(m);
			if (ready.size() >= kMaxReady) {
				stale = ready.front().image;
				ready.pop_front();
			}
			ready.push_back(Ready{image, fScale});
		}
		nDone++;
		if (stale) {
			nDropped++;
			Release(stale);
		}
	}
	IOSurfaceRef	Take(double& fScale)	// the oldest frame, claimed, or null
	{
		std::lock_guard<std::mutex>	lock(m);
		if (ready.empty())
			return nullptr;
		Ready	r = ready.front();
		ready.pop_front();
		fScale = r.scale;
		return r.image;
	}
};
// Receives MidiManager output on the CoreMIDI thread.
class WHMidiSink : public whorld::MidiManager::Sink {
public:
	__weak WHEngine	*m_engine = nil;
	void	PushCommand(const WhorldBase::RenderCmd& cmd) override;
	void	PostToMain(const whorld::MidiManager::Post& post) override;
};

@interface WHEngine ()
- (void)pushCommand:(const RenderCmd &)cmd;
- (void)applyMidiPost:(const whorld::MidiManager::Post &)post;
@end

void WHMidiSink::PushCommand(const WhorldBase::RenderCmd& cmd)
{
	[m_engine pushCommand:cmd];
}

void WHMidiSink::PostToMain(const whorld::MidiManager::Post& post)
{
	__weak WHEngine	*engine = m_engine;
	whorld::MidiManager::Post	copy = post;
	dispatch_async(dispatch_get_main_queue(), ^{
		[engine applyMidiPost:copy];
	});
}

@implementation WHAudioVideoOptions
- (instancetype)init
{
	if ((self = [super init])) {
		_width = 1920;
		_height = 1080;
		_frameRate = 60;
		_duration = -1;
		_downbeat = -1;
		_rangeDb = 36;
		_hitThreshold = 4;
		_audioOn = _tempoOn = YES;
		_audioDepth = _tempoDepth = 1;
		_playlistIndex = -1;
		_rows = @[];
		_syncs = @[];
	}
	return self;
}
@end

static std::vector<whorld::ModRow> ModRowsFrom(NSArray<WHModRow *> *rows)
{
	std::vector<whorld::ModRow>	a;
	for (WHModRow *r in rows) {
		whorld::ModRow	row;
		row.bOn = r.on;
		row.iSource = whorld::ModSources::FindTag(r.source.UTF8String);
		row.iAction = r.action.length ? whorld::ModActions::FindTag(r.action.UTF8String) : -1;
		row.iTarget = static_cast<int>(r.target);
		row.iProp = static_cast<int>(r.prop);
		row.fAmount = r.amount;
		row.nCurve = static_cast<int>(r.curve);
		row.bCentered = r.centered;
		row.fAttack = r.attack;
		row.fRelease = r.releaseTime;
		row.fThreshold = r.threshold;
		row.fOffset = std::clamp(r.offset, -0.3, 0.3);
		row.fLfoBeats = r.lfoBeats;
		row.nLfoShape = static_cast<int>(r.lfoShape);
		row.fLfoPhase = r.lfoPhase;
		a.push_back(row);
	}
	return a;
}

static std::vector<whorld::ModSync> ModSyncsFrom(NSArray<WHModSync *> *syncs)
{
	std::vector<whorld::ModSync>	a;
	for (WHModSync *y in syncs) {
		whorld::ModSync	sync;
		sync.bOn = y.on;
		sync.iParam = static_cast<int>(y.param);
		sync.fBeats = y.beats;
		sync.fPhase = y.phase;
		sync.fOffset = std::clamp(y.offset, -0.3, 0.3);
		a.push_back(sync);
	}
	return a;
}

@implementation WHDocumentState {
@public
	whorld::Patch	doc;
	whorld::Patch	loaded;
	BOOL	modified;
	NSString	*path;
}
@end

@implementation WHModState
@end

@implementation WHModSync
- (instancetype)init
{
	if ((self = [super init])) {
		whorld::ModSync	sync;
		_on = sync.bOn;
		_param = sync.iParam;
		_beats = sync.fBeats;
		_phase = sync.fPhase;
		_offset = sync.fOffset;
	}
	return self;
}
@end

@implementation WHModRow
- (instancetype)init
{
	if ((self = [super init])) {
		whorld::ModRow	row;
		_on = row.bOn;
		_source = @(whorld::ModSources::GetTag(row.iSource));
		_target = row.iTarget;
		_prop = row.iProp;
		_amount = row.fAmount;
		_curve = row.nCurve;
		_centered = row.bCentered;
		_attack = row.fAttack;
		_releaseTime = row.fRelease;
		_threshold = row.fThreshold;
		_offset = row.fOffset;
		_lfoBeats = row.fLfoBeats;
		_lfoShape = row.nLfoShape;
		_lfoPhase = row.fLfoPhase;
	}
	return self;
}

+ (NSArray<NSString *> *)sourceTags
{
	NSMutableArray	*a = [NSMutableArray array];
	for (int i = 0; i < whorld::ModSources::SOURCES; i++)
		[a addObject:@(whorld::ModSources::GetTag(i))];
	return a;
}

+ (NSArray<NSString *> *)actionTags
{
	NSMutableArray	*a = [NSMutableArray array];
	for (int i = 0; i < whorld::ModActions::ACTIONS; i++)
		[a addObject:@(whorld::ModActions::GetTag(i))];
	return a;
}

+ (NSString *)sourceName:(NSString *)tag
{
	return @(whorld::ModSources::GetName(whorld::ModSources::FindTag(tag.UTF8String)));
}

+ (NSString *)actionName:(NSString *)tag
{
	return @(whorld::ModActions::GetName(whorld::ModActions::FindTag(tag.UTF8String)));
}

+ (BOOL)isTriggerSource:(NSString *)tag
{
	return whorld::ModSources::IsTrigger(whorld::ModSources::FindTag(tag.UTF8String));
}

+ (BOOL)isTempoSource:(NSString *)tag
{
	return whorld::ModSources::IsTempoSource(whorld::ModSources::FindTag(tag.UTF8String));
}

+ (BOOL)isModulatableTarget:(NSInteger)target prop:(NSInteger)prop
{
	return whorld::ModRow::IsModulatable(static_cast<int>(target), static_cast<int>(prop));
}
@end

// Draws nothing: a recording's catch-up steps (see the render loop), the
// engine's frames made and written without the cost of drawing them
namespace {
class WHNullRenderer : public whorld::IRenderer {
public:
	void	SetAntialiasing(bool) override {}
	void	Clear(const whorld::ColorF&) override {}
	void	BeginPath() override {}
	void	AddFigure(const whorld::PointF*, int, bool, bool) override {}
	void	EndPath() override {}
	void	FillPath(const whorld::ColorF&) override {}
	void	StrokePath(const whorld::ColorF&, float) override {}
	void	FillRect(const whorld::RectF&, const whorld::ColorF&) override {}
	bool	BeginQuadMirror() override { return false; }
	bool	EndQuadMirror() override { return false; }
};
}

@implementation WHEngine {
	// shared between threads, guarded by _mutex
	std::mutex	_mutex;
	std::condition_variable	_cv;
	// replaces CRenderThread's interlocked ring buffer; items are commands
	// or render-thread jobs, run in order
	struct QueueItem {
		RenderCmd	cmd;
		std::function<void()>	job;	// if set, run instead of the command
	};
	std::vector<QueueItem>	_queue;
	bool	_quit;
	bool	_frameRequested;
	int		_reqWidth, _reqHeight;
	double	_reqScale;
	int		_reqRate;
	bool	_cursorChanged;
	bool	_letterbox;
	bool	_letterboxChanged;
	bool	_ringFadeEased;	// the ring fade curve setting
	bool	_oldestFirst;	// the ring removal setting
	bool	_ringFadeChanged;
	bool	_hueFromPatch;	// the patch colors on load setting
	bool	_hueFromPatchChanged;
	std::vector<whorld::ModRow>	_modRows;	// modulation, for the render thread
	std::vector<whorld::ModSync>	_modSyncs;
	// Audio and Tempo Modulation (whorld::Modulator::KIND_*; 2026-12-17)
	bool	_modOn[2];
	double	_modDepths[2];
	bool	_modChanged;
	std::vector<double>	_modLevels;	// from the render thread, for meters
	struct BendChange {
		int		iTarget, iProp;
		double	fOffset;
		double	fGlideBeats;
	};
	std::vector<BendChange>	_bendChanges;	// for the render thread (bendTarget)
	whorld::Bender	_bender;	// render thread
	whorld::DPoint	_cursor;
	double	_statRenderSum;
	int		_statFrames;
	size_t	_statRings;
	whorld::DPoint	_liveOrigin;	// normalized origin after the last frame
	whorld::WhorldEngine::MovieState	_liveMovie;	// movie state after the last frame
	whorld::SizeF	_liveTarget;	// render target size in DIPs
	std::shared_ptr<WHHandoff>	_handoff;	// finished frames, for presentFrame
	bool	_preferMetal;	// the Renderer setting
	std::atomic<bool>	_cancelExport;
	// render thread only
	std::thread	_thread;
	std::unique_ptr<whorld::WhorldEngine>	_engine;
	// Frames are drawn straight into IOSurfaces that the layer displays
	// without copying. A small pool lets the next frame go into a surface
	// the compositor isn't using.
	struct Surface {
		IOSurfaceRef	surface;
		std::unique_ptr<whorld::CGBitmapRenderer>	renderer;
	};
	std::vector<Surface>	_surfaces;
	std::unique_ptr<whorld::MetalRenderer>	_metal;	// the live view's Metal renderer, if in use
	bool	_usingMetal;
	int		_surfWidth, _surfHeight;
	double	_surfScale;
	// Syphon's fixed-size frames (render thread)
	std::vector<Surface>	_syphonSurfaces;
	std::unique_ptr<whorld::MetalRenderer>	_syphonMetal;
	int		_syphonSurfWidth, _syphonSurfHeight;
	double	_syphonSurfScale;
	bool	_syphonUsingMetal;
	// Syphon output: set on the main thread, read by the render and
	// presenter threads, guarded by _syphonMutex
	std::mutex	_syphonMutex;
	WHSyphon	*_syphon;		// nil when off
	int		_syphonWidth, _syphonHeight;	// fixed size in pixels, or 0: the output's own
	int		_curRate;
	int		_lastMovieIO;	// render thread: for movieStateHandler
	int64_t	_recordLimit;	// render thread: frames to record before stopping (0: until stopped)
	std::atomic<int64_t>	_loopIn, _loopOut;	// Phase 10.4: the playing movie loops between them (_loopIn < 0: no loop)
	uint64_t	_recordStartHost;	// render thread: when the recording's first frame was drawn (mach_absolute_time; 0: not recording)
	float	_recordRate;	// its frame rate
	int64_t	_recordCaughtUp;	// render thread: catch-up frames this recording (WHORLD_STATS)
	int64_t	_recordRepeated;	// and frames repeated (a stall over a second)
	int64_t	_recordFrames;	// its frames so far
	// Seamless loops (2026-11-29): a recording waiting for its downbeat
	// (render thread), and the exact sound of one timed in beats
	struct PendingRecord {
		bool	bActive = false;
		std::string	sPath;
		int64_t	nFrames = 0;
		double	fSeconds = 0, fBeats = 0, fLeadBeats = 0;
		int		nEvery = 0;	// beats between the starts it may take (1 a beat, 4 a bar; 0 now)
		double	fTempo = 120;	// without a beat
		double	fTarget = -1;	// the beat it starts on, once chosen
		bool	bPreRoll = false;	// a seamless loop: the frames kept from before it first
	} _pendingRecord;
	// Seamless loops (2026-12-16): the last loopPreRoll seconds of frames,
	// kept while not recording or playing, so a recording can begin with
	// them (its lead-in, which its end fades into) and still start now
	std::deque<std::unique_ptr<whorld::Snapshot>>	_preRoll;	// render thread
	std::atomic<double>	_preRollSeconds;
	int64_t	_recordPre;	// render thread: the recording's frames from before its start
	std::atomic<int64_t>	_recordPreShown;
	std::atomic<double>	_recordLoopSeconds;	// a recording in beats: its exact length after the lead-in (0: its frames')
	int64_t	_recordTotal;	// render thread: the frames it was set to record (0: until stopped)
	uint64_t	_recordSoundHost;	// render thread: where its sound starts (the downbeat), or 0 for its first frame
	double	_recordSoundSeconds;	// render thread: its sound's exact length (bars), or 0 for its frames'
	std::atomic<int64_t>	_recordLoopShown, _recordLeadShown, _recordTotalShown;	// for the movie bar: the loop's frames, its lead-in's, and all of them
	whorld::Modulator	_modulator;	// render thread
	whorld::AutoAdvance	_autoAdvance;	// render thread
	bool	_aaHasLast;		// render thread
	std::chrono::steady_clock::time_point	_aaLast;
	// auto-advance settings from the main thread, and its status back (_mutex)
	double	_aaLength;
	NSInteger	_aaUnit;
	BOOL	_aaRunning;
	bool	_aaChanged, _aaRestart;
	BOOL	_blackout;		// set on the main thread (_mutex)
	double	_blackLevel;	// render thread: 0 the picture, 1 black
	bool	_blackHasLast;
	std::chrono::steady_clock::time_point	_blackLast;
	whorld::AutoAdvance::Status	_aaStatus;
	bool	_modulating;	// render thread: offsets were set
	bool	_modHasLast;
	std::chrono::steady_clock::time_point	_modLast;
	// MIDI
	WHMidiSink	_midiSink;
	std::unique_ptr<whorld::MidiManager>	_midiMgr;
	// OSC (main thread, except where the server's queue says)
	std::unique_ptr<WHOscServer>	_osc;
	std::map<std::string, whorld::OscArg>	_oscSent;	// last value sent (or received) per address
	NSInteger	_oscLastClients;
	MIDIClientRef	_midiClient;
	MIDIPortRef	_midiPort;
	MIDIEndpointRef	_midiSource;	// connected source, or 0
	NSString	*_midiInputName;
	std::vector<std::string>	_playlistPatches;
	// main thread only
	whorld::Patch	_doc;	// the document, as CWhorldDoc
	whorld::Patch	_loaded;	// the patch as it was loaded (Mac addition: what a key-map reset restores)
	whorld::Patch::GeometryMask	_geometryMask;	// what Geometry mode takes (Settings; main thread)
	BOOL	_paused;
	BOOL	_modified;
	BOOL	_snapshotMode;
	std::unique_ptr<whorld::Patch>	_preSnapshotPatch;	// m_pPreSnapshotModePatch
	NSString	*_patchPath;
	__weak CALayer	*_layer;
	int		_deliveredFrames;
	CFTimeInterval	_statStart;
	double	_fps;
	double	_renderMs;
	double	_gpuMs;
	NSString	*_rendererName;
	IOSurfaceRef	_shownImage;	// on the layer, claimed until replaced (main thread)
	NSInteger	_ringCount;
	int		_refreshRate;
	int		_missed;	// refreshes this second with no new frame
	BOOL	_presented;	// a frame has been shown
	NSInteger	_missedFrames;
	whorld::SkipCounter	_skips;	// refreshes macOS skipped (presenter thread)
	NSInteger	_skippedRefreshes;
	std::atomic<double>	_lastMissAt;	// when the live view last missed a refresh (CACurrentMediaTime): video exports yield
	// Automatic quality: its decisions (presenter thread), the render loop's
	// frame times (under _mutex), and their effect, read by the render
	// thread and the view
	whorld::AutoQuality	_aq;
	std::atomic<bool>	_aqPatchChanged;	// a patch was loaded or played
	double	_aqCpuSum;	// the render thread's work, less its waits for the GPU (under _mutex)
	int		_aqRenderFrames;
	std::atomic<float>	_aqTolerance;	// 0: the setting's
	// Audio modulation as the last frame applied it (under _mutex), for the
	// panels' markers
	bool	_modShown;
	double	_modParam[whorld::WhorldBase::PARAM_COUNT];
	double	_modGlobal[whorld::WhorldBase::PARAM_COUNT];
	double	_modMaster[whorld::WhorldBase::MASTER_COUNT];
	double	_modHue;
	double	_modAmp[whorld::WhorldBase::PARAM_COUNT];
	double	_oscOut[whorld::WhorldBase::PARAM_COUNT];	// the oscillators, for the panels' bands
	double	_oscFreq[whorld::WhorldBase::PARAM_COUNT];
	double	_xMasterOut[whorld::WhorldBase::MASTER_COUNT], _xMasterFreq[whorld::WhorldBase::MASTER_COUNT];	// the extra oscillators
	double	_xGlobalOut[whorld::WhorldBase::PARAM_COUNT], _xGlobalFreq[whorld::WhorldBase::PARAM_COUNT];
	double	_xHueOut, _xHueFreq;
	double	_xMasterAmp[whorld::WhorldBase::MASTER_COUNT], _xGlobalAmp[whorld::WhorldBase::PARAM_COUNT], _xHueAmp;	// with modulation
	std::atomic<double>	_aqScale;	// times the view's pixel size
	std::atomic<bool>	_aqAaOff;	// antialiasing lowered to off
	std::atomic<bool>	_aqAntialias;	// the patch has it on
	// ring trimming (2026-12-08): the cap the engine eases toward (HUGE_VAL:
	// none) and how fast, set on the presenter thread; the rings, limit and
	// cap as last drawn, from the render thread
	std::atomic<double>	_aqCapTarget, _aqCapRate, _aqCapDrawn;
	std::atomic<int>	_aqRings, _aqRingLimit;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_quit = false;
		_frameRequested = false;
		_geometryMask = whorld::Patch::GeometryMask::Default();
		_reqWidth = _reqHeight = 0;
		_reqScale = 1;
		_reqRate = 60;
		_cursorChanged = false;
		_letterbox = true;
		_letterboxChanged = false;
		_ringFadeEased = false;
		_oldestFirst = false;
		_ringFadeChanged = false;
		_hueFromPatch = false;
		_hueFromPatchChanged = false;
		_modOn[0] = _modOn[1] = true;
		_modDepths[0] = _modDepths[1] = 1;
		_aaLength = whorld::AutoAdvance::kDefaultLength;
		_aaUnit = whorld::AutoAdvance::UNIT_Seconds;
		_aaRunning = NO;
		_aaChanged = true;
		_aaRestart = false;
		_aaHasLast = false;
		_blackout = NO;
		_blackLevel = 0;
		_blackHasLast = false;
		_modChanged = false;
		_modulating = false;
		_modHasLast = false;
		_statRenderSum = 0;
		_statFrames = 0;
		_statRings = 0;
		_liveOrigin = whorld::DPoint(0.5, 0.5);
		_curRate = 0;
		_lastMovieIO = whorld::SnapMovie::IO_CLOSED;
		_recordLimit = 0;
		_recordTotal = 0;
		_recordSoundHost = 0;
		_recordSoundSeconds = 0;
		_recordLoopShown = 0;
		_recordLeadShown = 0;
		_recordPre = 0;
		_recordPreShown = 0;
		_recordLoopSeconds = 0;
		_recordTotalShown = 0;
		_loopIn = -1;
		_loopOut = INT64_MAX;
		_recordStartHost = 0;
		_recordRate = 0;
		_recordFrames = 0;
		_surfWidth = _surfHeight = 0;
		_surfScale = 0;
		_engine = std::make_unique<whorld::WhorldEngine>();
		_doc.SetDefaults();
		_loaded = _doc;
		_statStart = CACurrentMediaTime();
		_liveMovie = _engine->GetMovieState();
		_liveTarget = whorld::SizeF{0, 0};
		_viewScale = 1;
		_handoff = std::make_shared<WHHandoff>();
		_preferMetal = true;
		_curveTolerance = 0.1f;
		_userRenderScale = 1;
		_aqPatchChanged = false;
		_aqCpuSum = 0;
		_aqTolerance = 0;
		_aqScale = 1;
		_aqAaOff = false;
		_aqAntialias = true;
		_aqCapTarget = HUGE_VAL;
		_aqCapRate = 60;
		_aqCapDrawn = HUGE_VAL;
		_aqRings = 0;
		_aqRingLimit = INT_MAX;
		self.trimRings = YES;
		self.trimOrder = 2;
		self.minFrameRate = 30;
		_usingMetal = false;
		_gpuMs = 0;
		_rendererName = @"";
		_shownImage = nullptr;
		_missed = 0;
		_missedFrames = 0;
		_skippedRefreshes = 0;
		_lastMissAt = 0;
		_cancelExport = false;
		__weak WHEngine	*weakSelf = self;
		_engine->SetReplyCallback([weakSelf](const whorld::WhorldEngine::Reply& r) {
			if (!r.sError.empty()) {	// movie error (OnMovieError's message box)
				NSString	*msg = ToNS(r.sError);
				dispatch_async(dispatch_get_main_queue(), ^{
					WHEngine	*strong = weakSelf;
					if (strong.movieErrorHandler)
						strong.movieErrorHandler(msg);
				});
			}
		});
		_midiSink.m_engine = self;
		_midiMgr = std::make_unique<whorld::MidiManager>(_midiSink);
		[self setUpMidi];
		[self pushPatch];
		// unretained: the thread must not keep the engine alive; dealloc joins it
		__unsafe_unretained WHEngine	*unretained = self;
		_thread = std::thread([unretained] { [unretained renderLoop]; });
	}
	return self;
}

- (void)dealloc
{
	if (_osc)
		_osc->Stop();	// before the MIDI manager it dispatches through goes
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_quit = true;
	}
	_cv.notify_all();
	if (_midiPort)
		MIDIPortDispose(_midiPort);
	if (_midiClient)
		MIDIClientDispose(_midiClient);
	if (_thread.joinable())
		_thread.join();
	_metal.reset();	// waits for its frames on the GPU
	[self releaseSurfaces];
	_syphonMetal.reset();
	[self releaseSyphonSurfaces];
	[_syphon stop];
	if (_shownImage)
		WHHandoff::Release(_shownImage);
	for (const QueueItem& item : _queue) {	// free payloads the thread never took
		if (item.job)
			continue;
		if (item.cmd.m_nCmd == WhorldBase::RC_SET_PATCH)
			delete static_cast<whorld::Patch *>(item.cmd.m_prop.byref);
		else if (item.cmd.m_nCmd == WhorldBase::RC_DISPLAY_SNAPSHOT)
			delete static_cast<whorld::Snapshot *>(item.cmd.m_prop.byref);
		else if (item.cmd.m_nCmd == WhorldBase::RC_MOVIE_RECORD || item.cmd.m_nCmd == WhorldBase::RC_MOVIE_PLAY)
			delete static_cast<std::string *>(item.cmd.m_prop.byref);
	}
}

#pragma mark - Commands

- (void)pushCommand:(const RenderCmd &)cmd
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_queue.push_back(QueueItem{cmd, nullptr});
}

// Runs a block on the render thread, in order with the commands.
- (void)pushJob:(std::function<void()>)job
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_queue.push_back(QueueItem{RenderCmd(0), std::move(job)});
}

// ported from WhorldThread.cpp CWhorldThread::SetPatch: send a heap copy
- (void)pushPatch
{
	RenderCmd	cmd(WhorldBase::RC_SET_PATCH);
	cmd.m_prop.byref = new whorld::Patch(_doc);
	[self pushCommand:cmd];
}

- (void)pushMainProp:(int)iProp
{
	_modified = YES;
	// ported from CWhorldView::OnUpdate HINT_MAIN: send the document's value
	RenderCmd	cmd(WhorldBase::RC_SET_MAIN, iProp);
	_doc.GetMainProp(iProp, cmd.m_prop);
	[self pushCommand:cmd];
}

- (void)setMainBool:(int)iProp value:(bool)b
{
	WhorldBase::VARIANT_PROP	prop;
	prop.llVal = 0;
	prop.boolVal = b;
	_doc.SetMainProp(iProp, prop);
	[self pushMainProp:iProp];
}

#pragma mark - Document

// Makes patch the document and sends it (CWhorldView::OnUpdate HINT_NONE).
// In Geometry mode (Mac addition, V1's CMainFrame::OnNewDocument, which
// restores master and main settings only in Full mode) the document keeps
// everything but the new patch's shape and motion rows.
- (void)applyPatch:(const whorld::Patch&)patch
{
	if (_geometryMode) {
		whorld::Patch	merged = _doc;
		merged.MergeGeometry(patch, _geometryMask);
		merged.m_sAuthor = patch.m_sAuthor;	// whose patch is playing
		[self sendDocument:merged];
	} else {
		[self sendDocument:patch];
	}
	_loaded = _doc;
	_modified = NO;
}

// Makes doc the document, whole, and sends it: in Geometry mode keeping the
// running hue, as playing a patch there does (unless it takes the patch's Hue)
- (void)sendDocument:(const whorld::Patch&)doc
{
	_doc = doc;
	_aqPatchChanged = true;	// automatic quality starts judging afresh
	if (_geometryMode && !_geometryMask.abMain[whorld::WhorldBase::MAIN_Hue]) {
		whorld::WhorldEngine	*pEngine = _engine.get();
		[self pushJob:[pEngine, doc] {
			pEngine->OnSetPatch(doc, true);	// keeping the running hue
		}];
	} else {
		[self pushPatch];
	}
}

+ (BOOL)geometryDefaultForTag:(NSString *)tag
{
	bool	bOn = false;
	whorld::Patch::GeometryMask::Default().Get(tag.UTF8String, bOn);
	return bOn;
}

- (void)setGeometryChangedTags:(NSArray<NSString *> *)tags
{
	whorld::Patch::GeometryMask	mask = whorld::Patch::GeometryMask::Default();
	for (NSString *tag in tags) {
		bool	bOn = false;
		if (mask.Get(tag.UTF8String, bOn))
			mask.Set(tag.UTF8String, !bOn);
	}
	_geometryMask = mask;
}

- (BOOL)geometryTakesOrigin
{
	return _geometryMask.abMain[whorld::WhorldBase::MAIN_Origin];
}

- (WHDocumentState *)documentState
{
	WHDocumentState	*s = [WHDocumentState new];
	s->doc = _doc;
	{	// the origin where it's drawn, as a save takes it
		std::lock_guard<std::mutex>	lock(_mutex);
		s->doc.m_main.dptOrigin = _liveOrigin;
	}
	s->loaded = _loaded;
	s->modified = _modified;
	s->path = _patchPath;
	return s;
}

- (void)restoreDocumentState:(WHDocumentState *)state
{
	[self sendDocument:state->doc];
	_loaded = state->loaded;
	_modified = state->modified;
	_patchPath = state->path;
}

- (void)revertPatch
{
	[self sendDocument:_loaded];
	_modified = NO;
}

// CWhorldDoc::OnNewDocument: default patch
- (void)newPatch
{
	whorld::Patch	patch;
	patch.SetDefaults();
	_patchPath = nil;
	[self applyPatch:patch];
}

- (BOOL)openPatchAtPath:(NSString *)path error:(NSError **)error
{
	whorld::Patch	patch;
	std::string	sErr;
	if (!patch.Read(path.fileSystemRepresentation, &sErr)) {
		if (error) {
			*error = [NSError errorWithDomain:@"Whorld" code:1 userInfo:@{
				NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Can't open \"%@\".", path.lastPathComponent],
				NSLocalizedRecoverySuggestionErrorKey: [NSString stringWithUTF8String:sErr.c_str()] }];
		}
		return NO;
	}
	_patchPath = [path copy];
	[self applyPatch:patch];	// CWhorldView::OnUpdate HINT_NONE
	return YES;
}

- (NSString *)patchPath
{
	return _patchPath;
}

- (NSString *)patchAuthor { return @(_doc.m_sAuthor.c_str()) ?: @""; }

- (void)setPatchAuthor:(NSString *)author
{
	std::string	s = whorld::Patch::AuthorForFile(author.UTF8String ?: "");
	if (s == _doc.m_sAuthor)
		return;
	_doc.m_sAuthor = s;	// the render thread's copy doesn't need it
	_modified = YES;
}

+ (NSString *)authorOfPatchAtPath:(NSString *)path
{
	whorld::Patch	patch;
	if (!patch.Read(path.fileSystemRepresentation))
		return nil;
	return @(patch.m_sAuthor.c_str()) ?: @"";
}

- (BOOL)modified { return _modified; }
- (void)setModified:(BOOL)modified { _modified = modified; }

// ported from WhorldDoc.cpp CWhorldDoc::OnSaveDocument
- (BOOL)savePatchToPath:(NSString *)path error:(NSError **)error
{
	{	// get fresh origin from render thread
		std::lock_guard<std::mutex>	lock(_mutex);
		_doc.m_main.dptOrigin = _liveOrigin;
	}
	whorld::Patch	doc = _doc;
	doc.SetOscBeatsTempo([WHBeatClock shared].tempo);	// for Windows Whorld, which has no beat (2026-12-28)
	std::string	sErr;
	if (!doc.Write(path.fileSystemRepresentation, &sErr)) {
		if (error) {
			*error = [NSError errorWithDomain:@"Whorld" code:2 userInfo:@{
				NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Can't save \"%@\".", path.lastPathComponent],
				NSLocalizedRecoverySuggestionErrorKey: ToNS(sErr) }];
		}
		return NO;
	}
	_doc = doc;
	_patchPath = [path copy];
	_modified = NO;
	_loaded = _doc;	// saved: the new reset point
	return YES;
}

#pragma mark - Parameters

- (double)paramValue:(NSInteger)iParam property:(WHParamProperty)prop
{
	WhorldBase::VARIANT_PROP	v;
	_doc.GetParamRC((int)iParam, (int)prop, v);
	return prop == WHParamPropertyWave ? v.intVal : v.dblVal;
}

// ported from WhorldDoc.cpp CWhorldDoc::SetParam and CWhorldView::OnUpdate HINT_PARAM
- (void)setParamValue:(double)value param:(NSInteger)iParam property:(WHParamProperty)prop
{
	WhorldBase::VARIANT_PROP	v;
	v.llVal = 0;
	if (prop == WHParamPropertyWave)
		v.intVal = (int)value;
	else
		v.dblVal = value;
	_doc.SetParamRC((int)iParam, (int)prop, v);
	_modified = YES;
	RenderCmd	cmd(WhorldBase::RC_SET_PARAM_FIRST + (uint32_t)prop, (uint32_t)iParam);
	cmd.m_prop = v;
	[self pushCommand:cmd];
}

// The patch as loaded (opened, played from the playlist, or new): what a
// two-finger tap with a key-map key held restores (Mac addition)
- (double)loadedParamValue:(NSInteger)iParam property:(WHParamProperty)prop
{
	WhorldBase::VARIANT_PROP	v;
	_loaded.GetParamRC((int)iParam, (int)prop, v);
	return prop == WHParamPropertyWave ? v.intVal : v.dblVal;
}

- (double)loadedMasterValue:(NSInteger)iProp { return _loaded.GetMasterProp((int)iProp); }
- (double)loadedHue { return _loaded.m_main.fHue; }
- (CGPoint)loadedOrigin { return CGPointMake(_loaded.m_main.dptOrigin.x, _loaded.m_main.dptOrigin.y); }

- (double)masterValue:(NSInteger)iProp
{
	return _doc.GetMasterProp((int)iProp);
}

// ported from WhorldDoc.cpp CWhorldDoc::SetMasterProp and HINT_MASTER
- (double)oscValue:(WHOscOwner)owner index:(NSInteger)index property:(WHParamProperty)prop
{
	if (!whorld::Patch::IsValidOsc((int)owner, (int)index) || prop < WHParamPropertyWave || prop > WHParamPropertyPW)
		return 0;
	return _doc.GetOscProp((int)owner, (int)index, (int)prop);
}

- (double)loadedOscValue:(WHOscOwner)owner index:(NSInteger)index property:(WHParamProperty)prop
{
	if (!whorld::Patch::IsValidOsc((int)owner, (int)index) || prop < WHParamPropertyWave || prop > WHParamPropertyPW)
		return 0;
	return _loaded.GetOscProp((int)owner, (int)index, (int)prop);
}

- (void)setOscValue:(double)value owner:(WHOscOwner)owner index:(NSInteger)index property:(WHParamProperty)prop
{
	if (!whorld::Patch::IsValidOsc((int)owner, (int)index) || prop < WHParamPropertyWave || prop > WHParamPropertyPW)
		return;
	_doc.SetOscProp((int)owner, (int)index, (int)prop, value);
	_modified = YES;
	whorld::WhorldEngine	*pEngine = _engine.get();
	int	nOwner = (int)owner, i = (int)index, iProp = (int)prop;
	[self pushJob:[pEngine, nOwner, i, iProp, value] { pEngine->OnSetOscProp(nOwner, i, iProp, value); }];
}

static_assert(WHOscOwnerParam == whorld::Patch::OSC_Param && WHOscOwnerHue == whorld::Patch::OSC_Hue, "WHOscOwner is Patch's OSC_ owner");

- (BOOL)oscOff:(WHOscOwner)owner index:(NSInteger)index
{
	return _doc.IsOscOff((int)owner, (int)index);
}

- (void)setOscOff:(BOOL)off owner:(WHOscOwner)owner index:(NSInteger)index
{
	if (!whorld::Patch::IsValidOscOff((int)owner, (int)index) || _doc.IsOscOff((int)owner, (int)index) == (bool)off)
		return;
	_doc.SetOscOff((int)owner, (int)index, off);
	_modified = YES;
	whorld::WhorldEngine	*pEngine = _engine.get();
	int	nOwner = (int)owner, i = (int)index;
	bool	b = off;
	[self pushJob:[pEngine, nOwner, i, b] { pEngine->OnSetOscOff(nOwner, i, b); }];
}

- (double)oscBeats:(WHOscOwner)owner index:(NSInteger)index { return _doc.GetOscBeats((int)owner, (int)index); }
- (double)loadedOscBeats:(WHOscOwner)owner index:(NSInteger)index { return _loaded.GetOscBeats((int)owner, (int)index); }

- (void)setOscBeats:(double)beats frequency:(double)frequency owner:(WHOscOwner)owner index:(NSInteger)index
{
	if (!whorld::Patch::IsValidOscOff((int)owner, (int)index))
		return;
	if (owner == WHOscOwnerParam) {
		WhorldBase::VARIANT_PROP	v;
		v.dblVal = frequency;
		_doc.SetParamRC((int)index, WhorldBase::PARAM_PROP_Freq, v);
	} else {
		_doc.SetOscProp((int)owner, (int)index, WhorldBase::PARAM_PROP_Freq, frequency);
	}
	_doc.SetOscBeats((int)owner, (int)index, beats);	// after: a frequency unlocks it
	_modified = YES;
	whorld::WhorldEngine	*pEngine = _engine.get();
	int	nOwner = (int)owner, i = (int)index;
	[self pushJob:[pEngine, nOwner, i, beats, frequency] { pEngine->OnSetOscBeats(nOwner, i, beats, frequency); }];
}

- (void)setMasterValue:(double)value prop:(NSInteger)iProp
{
	_doc.SetMasterProp((int)iProp, value);
	_modified = YES;
	[self pushCommand:RenderCmd(WhorldBase::RC_SET_MASTER, (uint32_t)iProp, value)];
}

- (CGPoint)origin
{
	return CGPointMake(_doc.m_main.dptOrigin.x, _doc.m_main.dptOrigin.y);
}

- (CGPoint)liveOrigin
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return CGPointMake(_liveOrigin.x, _liveOrigin.y);
}

- (void)setOrigin:(CGPoint)pt
{
	_doc.m_main.dptOrigin = whorld::DPoint(pt.x, pt.y);
	[self pushMainProp:WhorldBase::MAIN_Origin];	// OnMainPropChange: OnSetOrigin, no damping
}

- (double)hue { return _doc.m_main.fHue; }

- (void)setHue:(double)hue
{
	_doc.m_main.fHue = hue;
	[self pushMainProp:WhorldBase::MAIN_Hue];
}

- (void)rotateHue
{
	// V1's CWhorldView::RotateHue(90): new rings follow through Hue, which
	// offsets them; existing rings are rotated on the render thread
	_doc.m_main.fHue = std::fmod(_doc.m_main.fHue + 90, 360);
	[self pushMainProp:WhorldBase::MAIN_Hue];
	RenderCmd	cmd(WhorldBase::RC_ROTATE_HUE);
	cmd.m_prop.dblVal = 90;
	[self pushCommand:cmd];
	_modified = YES;
}

- (void)setModulationRows:(NSArray<WHModRow *> *)rows syncs:(NSArray<WHModSync *> *)syncs audioOn:(BOOL)audioOn tempoOn:(BOOL)tempoOn audioDepth:(double)audioDepth tempoDepth:(double)tempoDepth
{
	std::vector<whorld::ModRow>	a = ModRowsFrom(rows);
	std::vector<whorld::ModSync>	aSync = ModSyncsFrom(syncs);
	auto	aRowSync = whorld::ModRow::SyncsFromRows(a);	// the rows' Frequency targets
	aSync.insert(aSync.end(), aRowSync.begin(), aRowSync.end());
	std::lock_guard<std::mutex>	lock(_mutex);
	_modRows = std::move(a);
	_modSyncs = std::move(aSync);
	_modOn[whorld::Modulator::KIND_Audio] = audioOn;
	_modOn[whorld::Modulator::KIND_Tempo] = tempoOn;
	_modDepths[whorld::Modulator::KIND_Audio] = audioDepth;
	_modDepths[whorld::Modulator::KIND_Tempo] = tempoDepth;
	_modChanged = true;
	_frameRequested = true;
	_cv.notify_one();
}

- (void)bendTarget:(NSInteger)target prop:(NSInteger)prop by:(double)offset glideBeats:(double)glideBeats
{
	if (glideBeats < 0)
		glideBeats = whorld::Bender::kKeepGlide;	// WHBendKeepGlide
	std::lock_guard<std::mutex>	lock(_mutex);
	_bendChanges.push_back({(int)target, (int)prop, offset, glideBeats});
	_frameRequested = true;	// as modulation rows
	_cv.notify_one();
}

- (NSArray<NSNumber *> *)modulationLevels
{
	std::lock_guard<std::mutex>	lock(_mutex);
	NSMutableArray	*a = [NSMutableArray arrayWithCapacity:_modLevels.size()];
	for (double f : _modLevels)
		[a addObject:@(f)];
	return a;
}

// Render thread, once per frame before drawing: the latest audio analysis
// through the routing rows, as offsets for the engine; fired actions go to
// the main thread.
- (void)stepModulation
{
	// every frame, rows or none: the beat goes to the engine for Origin
	// Random (one Tempo, 2026-12-17)
	auto	now = std::chrono::steady_clock::now();
	double	dt = _modHasLast ? std::chrono::duration<double>(now - _modLast).count() : 0;
	dt = std::min(dt, 0.25);	// after a stall, don't jump
	_modLast = now;
	_modHasLast = true;
	whorld::ModSources	src;
	WHAudioInputRead(src);
	WHLinkRead(src);	// Ableton Link, while it's the source and has peers, drives the beat instead of the tracker
	WHBeatClockRead(src);	// and with neither, Tap Tempo's clock (2026-12-17)
	whorld::ModOutput	out;
	_modulator.SetBeatOffset(WHBeatClockOffset());	// Beat Offset: the rows and Origin Random
	{
		uint32_t	nJumps;
		double	fLive = WHBeatClockLiveOffset(nJumps);	// and Live Offset, added
		_modulator.SetLiveOffset(fLive, nJumps);
	}
	_modulator.Step(src, dt, out);
	{	// Bend, on top of the rows (2026-12-27)
		std::vector<BendChange>	aChange;
		{
			std::lock_guard<std::mutex>	lock(_mutex);
			aChange.swap(_bendChanges);
		}
		for (const BendChange& c : aChange)
			_bender.Set(c.iTarget, c.iProp, c.fOffset, c.fGlideBeats);
		_bender.Step(dt, src.fTempo, out);
	}
	_engine->SetModulation(out);
	_modulating = true;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_modLevels.resize(_modulator.GetRows().size());
		for (size_t i = 0; i < _modLevels.size(); i++)
			_modLevels[i] = _modulator.GetRowLevel(i);
	}
	if (out.nActions) {
		uint32_t	nActions = out.nActions;
		__weak WHEngine	*weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			WHEngine	*strong = weakSelf;
			if (strong.modulationActionHandler)
				strong.modulationActionHandler(nActions);
		});
	}
}

// Render thread, once per frame: the playlist's auto-advance (Mac
// addition); the next patch is played on the main thread.
- (void)stepAutoAdvance
{
	double	fLength;
	int		nUnit;
	bool	bRunning, bChanged, bRestart;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		fLength = _aaLength;
		nUnit = (int)_aaUnit;
		bRunning = _aaRunning;
		bChanged = _aaChanged;
		bRestart = _aaRestart;
		_aaChanged = _aaRestart = false;
	}
	if (bChanged) {
		_autoAdvance.SetLength(fLength, nUnit);
		if (bRunning && !_autoAdvance.IsRunning())
			_autoAdvance.Start();
		else if (!bRunning && _autoAdvance.IsRunning())
			_autoAdvance.Stop();
	}
	if (bRestart)
		_autoAdvance.Restart();
	auto	now = std::chrono::steady_clock::now();
	double	dt = _aaHasLast ? std::chrono::duration<double>(now - _aaLast).count() : 0;
	dt = std::min(dt, 0.25);	// after a stall, don't jump
	_aaLast = now;
	_aaHasLast = true;
	whorld::ModSources	src;	// the beat (its clock runs even while stopped)
	WHAudioInputRead(src);
	WHLinkRead(src);
	WHBeatClockRead(src);
	if (src.bBeat && src.fTempo > 0)	// Beat Offset (2026-12-18), as the rows
	{
		uint32_t	nJumps;
		src.fBeatPos -= WHBeatClockOffset() * src.fTempo / 60 + WHBeatClockLiveOffset(nJumps);	// and Live Offset
	}
	bool	bNext = _autoAdvance.Step(dt, _engine->IsPaused(), src);
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_aaStatus = _autoAdvance.GetStatus();
	}
	if (bNext) {
		__weak WHEngine	*weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			WHEngine	*strong = weakSelf;
			if (strong.autoAdvanceHandler)
				strong.autoAdvanceHandler();
		});
	}
}

- (double)autoAdvanceLength
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _aaLength;
}

- (void)setAutoAdvanceLength:(double)length
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_aaLength = whorld::AutoAdvance::ClampLength(length, (int)_aaUnit);
	_aaChanged = true;
}

- (NSInteger)autoAdvanceUnit
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _aaUnit;
}

- (void)setAutoAdvanceUnit:(NSInteger)unit
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_aaUnit = whorld::AutoAdvance::IsValidUnit((int)unit) ? unit : whorld::AutoAdvance::UNIT_Seconds;
	_aaLength = whorld::AutoAdvance::ClampLength(_aaLength, (int)_aaUnit);
	_aaChanged = true;
}

- (BOOL)autoAdvancing
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _aaRunning;
}

- (void)setAutoAdvancing:(BOOL)on
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_aaRunning = on;
	_aaChanged = true;
}

static std::atomic<double>	s_fBlackoutFade{1.0};	// the render thread reads it

+ (double)blackoutFadeSeconds { return s_fBlackoutFade; }
+ (void)setBlackoutFadeSeconds:(double)seconds { s_fBlackoutFade = std::max(seconds, 0.0); }

- (BOOL)blackout
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _blackout;
}

- (void)setBlackout:(BOOL)on
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_blackout = on;
}

// Render thread, once per frame: the blackout's level, toward black or back
- (void)stepBlackout
{
	bool	bOn;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		bOn = _blackout;
	}
	auto	now = std::chrono::steady_clock::now();
	double	dt = _blackHasLast ? std::chrono::duration<double>(now - _blackLast).count() : 0;
	dt = std::min(dt, 0.25);
	_blackLast = now;
	_blackHasLast = true;
	double	fFade = s_fBlackoutFade;
	double	fStep = fFade > 0 ? dt / fFade : 1;
	_blackLevel = bOn ? std::min(_blackLevel + fStep, 1.0) : std::max(_blackLevel - fStep, 0.0);
}

// Render thread: the blackout's layer over a frame drawn at fWidth x fHeight DIPs
- (void)drawBlackout:(whorld::IRenderer &)renderer width:(float)fWidth height:(float)fHeight
{
	if (_blackLevel <= 0)
		return;
	double	t = _blackLevel;
	float	fAlpha = float(t * t * (3 - 2 * t));	// eased at both ends
	renderer.FillRect(whorld::RectF{0, 0, fWidth, fHeight}, whorld::ColorF{0, 0, 0, fAlpha});
}

- (void)restartAutoAdvance
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_aaRestart = true;
}

- (double)autoAdvanceProgressFollowingBeat:(BOOL *)following tempo:(double *)tempo
{
	std::lock_guard<std::mutex>	lock(_mutex);
	if (following)
		*following = _aaStatus.bFollowingBeat;
	if (tempo)
		*tempo = _aaStatus.fTempo;
	return _aaStatus.fProgress;
}

- (void)setHueFromPatch:(BOOL)fromPatch
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_hueFromPatch = fromPatch;
	_hueFromPatchChanged = true;
	_frameRequested = true;
	_cv.notify_one();
}

- (BOOL)invertColor { return _doc.m_main.bInvertColor; }

- (void)setInvertColor:(BOOL)b
{
	[self setMainBool:WhorldBase::MAIN_InvertColor value:b];
}

- (uint32_t)drawMode { return _doc.m_main.nDrawMode; }

- (double)originBeats { return _doc.GetOriginBeats(); }

- (void)setOriginBeats:(double)beats
{
	_doc.m_fOriginBeats = beats;
	RenderCmd	cmd(WhorldBase::RC_SET_ORIGIN_BEATS);
	cmd.m_prop.dblVal = beats;
	[self pushCommand:cmd];
	_modified = YES;
}

// ported from WhorldDoc.cpp CWhorldDoc::SetZoom
- (void)setZoom:(double)zoom damping:(BOOL)damping
{
	RenderCmd	cmd(WhorldBase::RC_SET_ZOOM, damping ? 1 : 0, zoom);
	[self pushCommand:cmd];
	_doc.m_master.fZoom = zoom;
	_modified = YES;
}

- (void)setRingFadeEased:(BOOL)eased
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_ringFadeEased = eased;
	_ringFadeChanged = true;
	_frameRequested = true;	// show it now, even paused
	_cv.notify_one();
}

- (void)setOldestFirst:(BOOL)enable
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_oldestFirst = enable;
	_ringFadeChanged = true;
	_frameRequested = true;
	_cv.notify_one();
}

- (void)setSnapshotLetterbox:(BOOL)enable
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_letterbox = enable;
	_letterboxChanged = true;
}

#pragma mark - Image menu

- (BOOL)fill { return (_doc.m_main.nDrawMode & WhorldBase::DM_FILL) != 0; }
- (BOOL)outline { return (_doc.m_main.nDrawMode & WhorldBase::DM_OUTLINE) != 0; }
- (BOOL)xray { return (_doc.m_main.nDrawMode & WhorldBase::DM_XRAY) != 0; }
- (BOOL)mirror { return _doc.m_main.bMirror; }
- (BOOL)reverse { return _doc.m_main.bReverse; }
- (BOOL)convex { return _doc.m_main.bConvex; }
- (BOOL)loopHue { return _doc.m_main.bLoopHue; }
- (BOOL)zoomCenter { return _doc.m_main.bZoomCenter; }
- (BOOL)antialiasing { return _doc.m_main.bAntialiasing; }
- (WHOriginMotion)originMotion { return (WHOriginMotion)_doc.m_main.nOrgMotion; }

// CWhorldDoc::SetDrawMode
- (void)setDrawMode:(uint32_t)nDrawMode
{
	_doc.m_main.nDrawMode = nDrawMode;
	[self pushMainProp:WhorldBase::MAIN_DrawMode];
}

- (void)toggleFill { [self setDrawMode:_doc.m_main.nDrawMode ^ WhorldBase::DM_FILL]; }
- (void)toggleOutline { [self setDrawMode:_doc.m_main.nDrawMode ^ WhorldBase::DM_OUTLINE]; }
- (void)toggleMirror { [self setMainBool:WhorldBase::MAIN_Mirror value:!_doc.m_main.bMirror]; }
- (void)toggleReverse { [self setMainBool:WhorldBase::MAIN_Reverse value:!_doc.m_main.bReverse]; }
- (void)toggleConvex { [self setMainBool:WhorldBase::MAIN_Convex value:!_doc.m_main.bConvex]; }
- (void)toggleLoopHue { [self setMainBool:WhorldBase::MAIN_LoopHue value:!_doc.m_main.bLoopHue]; }
- (void)toggleZoomCenter { [self setMainBool:WhorldBase::MAIN_ZoomCenter value:!_doc.m_main.bZoomCenter]; }
- (void)toggleAntialiasing { [self setMainBool:WhorldBase::MAIN_Antialiasing value:!_doc.m_main.bAntialiasing]; }

// CWhorldDoc::SetOriginMotion
- (void)setOriginMotion:(WHOriginMotion)nMotion
{
	_doc.m_main.nOrgMotion = (int)nMotion;
	[self pushMainProp:WhorldBase::MAIN_OrgMotion];
}

// CWhorldDoc::OnImageOriginCenter
- (void)originCenter
{
	[self setOriginMotion:WHOriginMotionPark];
	RenderCmd	cmd(WhorldBase::RC_SET_ORIGIN, 0);	// center, no damping
	cmd.m_prop.fltPt = whorld::PointF{0.5f, 0.5f};
	[self pushCommand:cmd];
}

- (void)toggleOriginDrag
{
	[self setOriginMotion:_doc.m_main.nOrgMotion == WhorldBase::OM_DRAG ? WHOriginMotionPark : WHOriginMotionDrag];
}

- (void)toggleOriginRandom
{
	[self setOriginMotion:_doc.m_main.nOrgMotion == WhorldBase::OM_RANDOM ? WHOriginMotionPark : WHOriginMotionRandom];
}

- (void)randomPhase
{
	[self pushCommand:RenderCmd(WhorldBase::RC_RANDOM_PHASE)];
}

- (void)randomOrigin
{
	[self pushCommand:RenderCmd(WhorldBase::RC_RANDOM_ORIGIN)];
}

#pragma mark - Window menu

- (BOOL)paused { return _paused; }

// CMainFrame::OnWindowPause: pauses the movie if one is playing, else the app
- (void)togglePause
{
	WHMovieState	ms = self.movieState;
	if (ms.io == WHMovieIOReading) {
		[self pauseMovie:!ms.paused];
		return;
	}
	[self setPaused:!_paused];
}

// ported from Whorld.cpp CWhorldApp::SetPause
- (void)setPaused:(BOOL)bEnable
{
	if (bEnable == _paused)	// if already in requested state
		return;	// nothing to do
	[self pushCommand:RenderCmd(WhorldBase::RC_SET_PAUSE, bEnable ? 1 : 0)];
	_paused = bEnable;	// update our paused state
	if (!bEnable) {	// if we're unpausing
		[self setSnapshotMode:NO];	// exit snapshot mode
	}
}

// ported from Whorld.cpp CWhorldApp::SetSnapshotMode
- (void)setSnapshotMode:(BOOL)bEnable
{
	if (bEnable == _snapshotMode)	// if already in requested mode
		return;	// nothing to do
	_snapshotMode = bEnable;
	if (bEnable) {	// if entering snapshot mode
		[self setPaused:YES];	// pause render updates while showing snapshot
		if (!_preSnapshotPatch)	// if pre-snapshot mode backup unmade
			_preSnapshotPatch = std::make_unique<whorld::Patch>(_doc);
		// zoom is relative to the snapshot's zoom; the render thread resets
		// its zoom to 100% when it enters snapshot mode
		_doc.m_master.fZoom = 1;
	} else {	// exiting snapshot mode
		if (_preSnapshotPatch) {
			_doc = *_preSnapshotPatch;	// copy previously saved patch to document
			_preSnapshotPatch.reset();
			[self pushPatch];	// notify views of new patch
		}
	}
}

- (BOOL)snapshotMode { return _snapshotMode; }

#pragma mark - Snapshots

- (void)takeSnapshotToPath:(NSString *)path completion:(void (^)(NSString *))completion
{
	std::string	sPath = path.fileSystemRepresentation;
	whorld::WhorldEngine	*pEngine = _engine.get();
	[self pushJob:[pEngine, sPath, completion] {
		auto	pSnapshot = pEngine->OnCaptureSnapshot();	// CWhorldThread::OnCaptureSnapshot
		std::string	sErr;
		bool	bOk = whorld::Snapshot::Write(pSnapshot.get(), sPath, &sErr);	// CMainFrame::WriteSnapshot
		NSString	*msg = bOk ? nil : ToNS(sErr);
		auto	fn = completion;	// its own reference: the block mustn't capture the lambda's
		dispatch_async(dispatch_get_main_queue(), ^{ fn(msg); });
	}];
}

// ported from Whorld.cpp CWhorldApp::LoadSnapshot
- (BOOL)loadSnapshotAtPath:(NSString *)path error:(NSError **)error
{
	std::string	sErr;
	std::unique_ptr<whorld::Snapshot>	pSnapshot = whorld::Snapshot::Read(path.fileSystemRepresentation, &sErr,
		[self legacySnapshotSize]);
	if (!pSnapshot) {	// if read failed
		if (error) {
			*error = [NSError errorWithDomain:@"Whorld" code:5 userInfo:@{
				NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Can't open \"%@\".", path.lastPathComponent],
				NSLocalizedRecoverySuggestionErrorKey: ToNS(sErr) }];
		}
		return NO;
	}
	[self setSnapshotMode:YES];	// enter snapshot mode
	_doc.m_main.bMirror = pSnapshot->m_drawState.bMirror;
	RenderCmd	cmd(WhorldBase::RC_DISPLAY_SNAPSHOT);	// render thread takes ownership
	cmd.m_prop.byref = pSnapshot.release();
	[self pushCommand:cmd];
	return YES;
}

// COptions::GetLegacySnapshotSize, from the preference
- (whorld::IntSize)legacySnapshotSize
{
	static const whorld::IntSize	aSize[] = {{640, 480}, {800, 600}, {1024, 768}};	// LEGACYSIZEDEF
	NSInteger	i = [NSUserDefaults.standardUserDefaults integerForKey:@"Snapshot_iLegacySize"];
	if ([NSUserDefaults.standardUserDefaults objectForKey:@"Snapshot_iLegacySize"] == nil)
		i = 1;
	return aSize[std::min<NSInteger>(std::max<NSInteger>(i, 0), 2)];
}

// ported from MainFrm.cpp CMainFrame::OnSnapshotInfo
+ (NSString *)snapshotInfoAtPath:(NSString *)path
{
	auto	pSnapshot = whorld::Snapshot::Read(path.fileSystemRepresentation);
	if (!pSnapshot)
		return nil;
	const auto&	ds = pSnapshot->m_drawState;
	int	nVersion = !(ds.nFlags & whorld::Snapshot::SF_V1) + 1;
	return [NSString stringWithFormat:@"Name:\t%@\nSize:\t%g x %g\nZoom:\t%g\nRings:\t%d\nVersion:\t%d",
		path.lastPathComponent.stringByDeletingPathExtension, ds.szTarget.width, ds.szTarget.height,
		ds.fZoom, ds.nRings, nVersion];
}

#pragma mark - Export

- (CGSize)viewSize
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return CGSizeMake(_liveTarget.width, _liveTarget.height);
}

// Render thread: CWhorldDraw::CaptureBitmap and WriteCapturedBitmap. Drawn
// with Metal where this Mac can (exact every run; Core Graphics drawing on
// several threads isn't, PORT_PLAN Phase 8), else Core Graphics. The Metal
// renderer is kept for the next capture of the same size (image sequences).
// fScale: pixels per DIP (1 as on Windows).
static std::string CaptureToPNG(whorld::WhorldEngine& eng, uint32_t nFlags, whorld::IntSize sz, double fScale, const std::string& sPath)
{
	whorld::IntSize	szImage = eng.GetCaptureSize(nFlags, sz);
	szImage.cx = int(std::lround(szImage.cx * fScale));
	szImage.cy = int(std::lround(szImage.cy * fScale));
	if (szImage.cx <= 0 || szImage.cy <= 0)
		return "The image size is empty.";
	if (whorld::MetalRenderer::CanDrawCoverage(szImage.cx, szImage.cy)) {
		static std::unique_ptr<whorld::MetalRenderer>	s_pMetal;	// render thread only
		static double	s_fScale = 1;
		if (!s_pMetal || s_pMetal->GetPixelWidth() != szImage.cx || s_pMetal->GetPixelHeight() != szImage.cy || s_fScale != fScale)
			s_pMetal = std::make_unique<whorld::MetalRenderer>(szImage.cx, szImage.cy, fScale, 0);	// coverage mode
		s_fScale = fScale;
		if (s_pMetal->IsValid()) {
			s_pMetal->BeginFrame();
			eng.DrawCapture(*s_pMetal, nFlags, sz);
			s_pMetal->EndFrame();
			std::vector<uint8_t>	aPixel;
			size_t	nStride = 0;
			if (s_pMetal->ReadPixels(aPixel, nStride)) {
				// written by the Core Graphics bitmap's PNG writer, over these pixels
				whorld::CGBitmapRenderer	png(aPixel.data(), szImage.cx, szImage.cy, nStride, 1);
				std::string	sErr;
				if (!png.WritePNG(sPath, &sErr))
					return sErr;
				return std::string();
			}
		}
		s_pMetal.reset();	// Core Graphics, then
	}
	whorld::CGBitmapRenderer	renderer(szImage.cx, szImage.cy, fScale);
	if (!renderer.IsValid())
		return "Can't create the image.";
	renderer.SetDeferred(true);
	renderer.BeginFrame();
	eng.DrawCapture(renderer, nFlags, sz);
	renderer.EndFrame();
	std::string	sErr;
	if (!renderer.WritePNG(sPath, &sErr))
		return sErr;
	return std::string();
}

- (void)exportImageToPath:(NSString *)path flags:(WHExportFlags)flags width:(int)width height:(int)height
	scale:(double)scale completion:(void (^)(NSString *))completion
{
	std::string	sPath = path.fileSystemRepresentation;
	whorld::WhorldEngine	*pEngine = _engine.get();
	[self pushJob:[pEngine, sPath, flags, width, height, scale, completion] {
		std::string	sErr = CaptureToPNG(*pEngine, flags, whorld::IntSize{width, height}, scale, sPath);
		NSString	*msg = sErr.empty() ? nil : ToNS(sErr);
		auto	fn = completion;	// its own reference: the block mustn't capture the lambda's
		dispatch_async(dispatch_get_main_queue(), ^{ fn(msg); });
	}];
}

#pragma mark - Movies

// host time (mach_absolute_time) to seconds and back, for a recording's frames
static double HostSeconds(uint64_t nTicks)
{
	static mach_timebase_info_data_t	tb = [] { mach_timebase_info_data_t t; mach_timebase_info(&t); return t; }();
	return double(nTicks) * tb.numer / tb.denom * 1e-9;
}

static uint64_t SecondsToHost(double fSeconds)
{
	static mach_timebase_info_data_t	tb = [] { mach_timebase_info_data_t t; mach_timebase_info(&t); return t; }();
	return uint64_t(fSeconds * 1e9 * tb.denom / tb.numer);
}

- (void)recordMovieToPath:(NSString *)path
{
	if (!path)	// stops one waiting for its downbeat too
		[self pushJob:[self] { _pendingRecord = PendingRecord(); }];
	RenderCmd	cmd(WhorldBase::RC_MOVIE_RECORD);
	cmd.m_prop.byref = path ? new std::string(path.fileSystemRepresentation) : nullptr;
	[self pushCommand:cmd];
}

- (void)recordMovieToPath:(NSString *)path frames:(int64_t)frames seconds:(double)seconds
{
	std::string	sPath = path.fileSystemRepresentation;
	[self pushJob:[self, sPath, frames, seconds] {
		_pendingRecord = PendingRecord();
		_engine->OnMovieRecord(&sPath);	// as RC_MOVIE_RECORD
		uint32_t	nRate = _engine->GetFrameRate();	// the movie's (OnMovieRecord)
		_recordLimit = frames > 0 ? frames : seconds > 0 ? std::max<int64_t>(std::llround(seconds * nRate), 1) : 0;
		_recordTotal = _recordLimit;
		_recordSoundHost = 0;
		_recordSoundSeconds = 0;
		_recordLoopShown = 0;
		_recordLeadShown = 0;
		_recordPre = 0;
		_recordPreShown = 0;
		_recordLoopSeconds = 0;
		_recordTotalShown = _recordTotal;
	}];
}

- (void)setLoopPreRoll:(double)seconds { _preRollSeconds = std::max(seconds, 0.0); }
- (double)loopPreRoll { return _preRollSeconds; }
- (int64_t)recordPreRollFrames { return _recordPreShown; }
- (double)recordLoopSeconds { return _recordLoopSeconds; }

- (void)recordMovieToPath:(NSString *)path frames:(int64_t)frames seconds:(double)seconds
	beats:(double)beats leadBeats:(double)leadBeats startEvery:(int)everyBeats tempo:(double)tempo preRoll:(BOOL)preRoll
{
	PendingRecord	rec;
	rec.bActive = true;
	rec.sPath = path.fileSystemRepresentation;
	rec.nFrames = frames;
	rec.fSeconds = seconds;
	rec.fBeats = beats;
	rec.fLeadBeats = leadBeats;
	rec.nEvery = everyBeats;
	rec.fTempo = tempo > 0 ? tempo : 120;
	rec.bPreRoll = preRoll;
	[self pushJob:[self, rec] {
		_pendingRecord = rec;	// started by the frame nearest its downbeat
	}];
}

- (int64_t)recordLoopFrames { return _recordLoopShown; }
- (int64_t)recordLeadFrames { return _recordLeadShown; }
- (int64_t)recordTotalFrames { return _recordTotalShown; }

// Render thread, before Draw: a recording waiting for its downbeat starts
// on the frame nearest it, so that frame is its first; one in beats is
// that many frames at the tempo, and its sound exactly that long from the
// downbeat (the sound recorder keeps half a second from before it). A
// seamless loop's lead-in starts that many beats before the downbeat, the
// sound still from the downbeat (a start a moment ahead, which the
// recorder waits for).
- (void)startPendingRecord:(uint64_t)nDrawHost
{
	PendingRecord&	rec = _pendingRecord;
	whorld::ModSources	src;
	WHAudioInputRead(src);
	WHLinkRead(src);
	WHBeatClockRead(src);
	bool	bBeat = src.bBeat && src.fTempo > 0;
	double	fTempo = bBeat ? src.fTempo : rec.fTempo;
	double	fRate = std::max<double>(_engine->GetFrameRate(), 1);
	double	fLead = rec.fBeats > 0 ? std::max(rec.fLeadBeats, 0.0) : 0;	// beats before the downbeat
	double	fAhead = fLead * 60 / fTempo;	// seconds from this frame to the downbeat
	if (rec.nEvery > 0 && bBeat) {
		double	fPos = src.fBeatPos;
		double	fHalf = 0.5 * fTempo / 60 / fRate;	// half a frame, in beats
		if (rec.fTarget < 0)	// the first downbeat whose lead-in this frame or later could start
			rec.fTarget = std::ceil((fPos - fHalf + fLead) / rec.nEvery) * rec.nEvery;
		double	fStart = rec.fTarget - fLead;
		if (fPos < fStart - fHalf && fPos > fStart - 2.0 * rec.nEvery)	// not yet (a beat moved far back: now)
			return;
		fAhead = (rec.fTarget - fPos) * 60 / fTempo;	// (negative: just past)
	}
	int64_t	nSoundOffset = fAhead >= 0 ? int64_t(SecondsToHost(fAhead)) : -int64_t(SecondsToHost(-fAhead));
	std::string	sPath = rec.sPath;
	_engine->OnMovieRecord(&sPath);	// as RC_MOVIE_RECORD
	fRate = std::max<double>(_engine->GetFrameRate(), 1);	// the movie's
	// a seamless loop (2026-12-16): first the frames kept from before now,
	// its sound from as long before
	int64_t	nPre = 0;
	if (rec.bPreRoll && _engine->GetMovieState().nIOState == whorld::SnapMovie::IO_WRITE) {
		size_t	nWant = size_t(std::max<int64_t>(std::llround(_preRollSeconds * fRate), 0));
		for (size_t i = _preRoll.size() > nWant ? _preRoll.size() - nWant : 0; i < _preRoll.size(); i++) {
			if (!_engine->WriteMovieSnapshot(*_preRoll[i]))
				break;
			nPre++;
		}
		nSoundOffset -= int64_t(SecondsToHost(double(nPre) / fRate));
	}
	_preRoll.clear();
	int64_t	nLoop = 0, nLead = 0;
	if (rec.nFrames > 0)
		_recordLimit = rec.nFrames;
	else if (rec.fSeconds > 0)
		_recordLimit = std::max<int64_t>(std::llround(rec.fSeconds * fRate), 1);
	else if (rec.fBeats > 0) {
		nLead = std::max<int64_t>(std::llround(fAhead * fRate), 0);	// the frame nearest the downbeat
		nLoop = std::max<int64_t>(std::llround(rec.fBeats * 60 / fTempo * fRate), 1);
		_recordLimit = nLead + nLoop;
	} else
		_recordLimit = 0;
	if (_recordLimit > 0)
		_recordLimit += nPre;
	_recordPre = nPre;
	_recordTotal = _recordLimit;
	_recordSoundHost = uint64_t(int64_t(nDrawHost) + nSoundOffset);
	_recordSoundSeconds = rec.fBeats > 0 ? double(nPre) / fRate + rec.fBeats * 60 / fTempo : 0;
	_recordLoopShown = nLoop;
	_recordLeadShown = nLead + nPre;
	_recordPreShown = nPre;
	_recordLoopSeconds = rec.fBeats > 0 ? rec.fBeats * 60 / fTempo : 0;
	_recordTotalShown = _recordTotal;
	rec = PendingRecord();
}

// ported from MainFrm.cpp CMainFrame::PlayMovie
- (void)playMovieAtPath:(NSString *)path paused:(BOOL)paused
{
	RenderCmd	cmd(WhorldBase::RC_MOVIE_PLAY, paused ? 1 : 0);
	cmd.m_prop.byref = path ? new std::string(path.fileSystemRepresentation) : nullptr;
	[self pushCommand:cmd];
	if (path) {
		[self setSnapshotMode:YES];
	} else {
		[self setPaused:NO];	// exit snapshot mode and resume patch
	}
}

- (void)pauseMovie:(BOOL)pause
{
	[self pushCommand:RenderCmd(WhorldBase::RC_MOVIE_PAUSE, pause ? 1 : 0)];
	std::lock_guard<std::mutex>	lock(_mutex);
	_liveMovie.bPaused = pause;	// show it right away
}

- (void)seekMovie:(int64_t)frame
{
	RenderCmd	cmd(WhorldBase::RC_MOVIE_SEEK);
	cmd.m_prop.llVal = frame;
	[self pushCommand:cmd];
}

- (void)setMovieLoopFrom:(int64_t)inFrame to:(int64_t)outFrame
{
	_loopOut = outFrame;
	_loopIn = inFrame;
}

- (WHMovieState)movieState
{
	std::lock_guard<std::mutex>	lock(_mutex);
	const auto&	m = _liveMovie;
	return WHMovieState{(WHMovieIO)m.nIOState, m.nFrameCount, m.iFrame, m.fFrameRate,
		m.bPaused, CGSizeMake(m.szFrame.width, m.szFrame.height)};
}

// ported from WhorldThread.cpp CWhorldThread::OnMovieExport and MakeImageSequenceFileName
- (void)exportMovieToFolder:(NSString *)folder start:(int64_t)start end:(int64_t)end
	flags:(WHExportFlags)flags width:(int)width height:(int)height
	progress:(void (^)(int64_t))progress completion:(void (^)(NSString *))completion
{
	std::string	sFolder = folder.fileSystemRepresentation;
	progress = [progress copy];	// they outlive this call
	completion = [completion copy];
	whorld::WhorldEngine	*pEngine = _engine.get();
	std::atomic<bool>	*pCancel = &_cancelExport;
	_cancelExport = false;
	[self pushJob:[pEngine, sFolder, start, end, flags, width, height, progress, completion, pCancel] {
		std::string	sErr;
		// end frame is inclusive, hence the plus one
		int64_t	nFrames = end - start + 1;
		if (!pEngine->MovieExportStart(start)) {
			sErr = "Can't seek to the first frame.";
		} else {
			for (int64_t iFrame = 0; iFrame < nFrames; iFrame++) {
				if (*pCancel)	// if task canceled
					break;	// abort
				if (!pEngine->MovieExportStep()) {	// if can't read frame
					sErr = "Can't read frame " + std::to_string(start + iFrame) + ".";
					break;	// fail
				}
				char	szName[32];
				std::snprintf(szName, sizeof(szName), "/img%06lld.png", static_cast<long long>(iFrame));
				// each image fills its frame, as a video does (2026-12-16): no letterbox
				bool	bLetterbox = pEngine->GetSnapshotLetterbox();
				pEngine->SetSnapshotLetterbox(false);
				sErr = CaptureToPNG(*pEngine, flags, whorld::IntSize{width, height}, 1, sFolder + szName);
				pEngine->SetSnapshotLetterbox(bLetterbox);
				if (!sErr.empty())
					break;
				int64_t	nDone = iFrame + 1;
				auto	fn = progress;	// its own reference: the block mustn't capture the lambda's
				dispatch_async(dispatch_get_main_queue(), ^{ fn(nDone); });
			}
		}
		NSString	*msg = sErr.empty() ? nil : ToNS(sErr);
		auto	fn = completion;	// its own reference: the block mustn't capture the lambda's
		dispatch_async(dispatch_get_main_queue(), ^{ fn(msg); });
	}];
}

- (void)exportAudioVideoToPath:(NSString *)path audio:(NSString *)audioPath options:(WHAudioVideoOptions *)o
	progress:(void (^)(int64_t, int64_t))progress completion:(void (^)(NSString *))completion
{
	whorld::AudioVideoOptions	opts;
	opts.codec = static_cast<whorld::VideoWriter::Codec>(o.codec);
	opts.nWidth = o.width;
	opts.nHeight = o.height;
	opts.fFrameRate = o.frameRate;
	opts.fStart = o.start;
	opts.fDuration = o.duration;
	opts.fPreroll = o.preroll;
	opts.fTempo = o.tempo;
	opts.fDownbeat = o.downbeat;
	opts.analyzer.fGainDb = o.gainDb;
	opts.analyzer.fCeilDb = 0;
	opts.analyzer.fFloorDb = -std::max(o.rangeDb, 6.0);
	opts.analyzer.bAutoLevel = o.autoLevel;
	opts.analyzer.fHitThreshold = o.hitThreshold;
	opts.aRow = ModRowsFrom(o.rows);
	opts.aSync = ModSyncsFrom(o.syncs);
	auto	aRowSync = whorld::ModRow::SyncsFromRows(opts.aRow);	// the rows' Frequency targets
	opts.aSync.insert(opts.aSync.end(), aRowSync.begin(), aRowSync.end());
	opts.abOn[whorld::Modulator::KIND_Audio] = o.audioOn;
	opts.abOn[whorld::Modulator::KIND_Tempo] = o.tempoOn;
	opts.afDepth[whorld::Modulator::KIND_Audio] = o.audioDepth;
	opts.afDepth[whorld::Modulator::KIND_Tempo] = o.tempoDepth;
	opts.aPlaylist = _playlistPatches;
	opts.iPatch = static_cast<int>(o.playlistIndex);
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		opts.bRingFadeEased = _ringFadeEased;
		opts.bOldestFirst = _oldestFirst;
		opts.bHueFromPatch = _hueFromPatch;
	}
	// framed as the view shows it: the export is drawn at its own size, so
	// zoom by the size it fits into the view at (as Scale to Fit Both)
	whorld::Patch	patch = _doc;
	CGSize	view = self.viewSize;
	if (view.width > 0 && view.height > 0)
		patch.m_master.fZoom *= std::min(o.width / view.width, o.height / view.height);
	std::string	sPath = path.fileSystemRepresentation;
	std::string	sAudio = audioPath.fileSystemRepresentation;
	std::atomic<bool>	*pCancel = &_cancelExport;
	_cancelExport = false;
	// the blocks outlive this call: copy them off the caller's stack
	progress = [progress copy];
	completion = [completion copy];
	std::thread([patch, sAudio, sPath, opts, progress, completion, pCancel] {
		pthread_setname_np("Whorld audio-reactive export");
		std::string	sErr;
		auto	lastReport = std::chrono::steady_clock::now();
		bool	bOk = whorld::ExportAudioReactiveVideo(patch, sAudio, sPath, opts, [&](int64_t nDone, int64_t nTotal) {
			auto	now = std::chrono::steady_clock::now();
			if (nDone == nTotal || now - lastReport > std::chrono::milliseconds(100)) {
				lastReport = now;
				auto	fn = progress;	// its own reference: the block mustn't capture the lambda's
				dispatch_async(dispatch_get_main_queue(), ^{ fn(nDone, nTotal); });
			}
			return !*pCancel;
		}, &sErr);
		NSString	*msg = bOk ? nil : ToNS(sErr);
		auto	fn = completion;	// its own reference: the block mustn't capture the lambda's
		dispatch_async(dispatch_get_main_queue(), ^{ fn(msg); });
	}).detach();
}

// Phase 10.1: a movie file to video on an engine of its own, on a
// low-priority thread, as whorld-render does, so the movie needn't be
// playing and the live view goes on. Set up as playing it would be in the
// live engine: the document's patch (its Fade and Invert Color; zoom 1, as
// snapshot mode sets it), the view's size, letterbox, the ring fade curve.
- (void)exportMovieFile:(NSString *)moviePath toVideo:(NSString *)path sound:(NSString *)soundPath soundStart:(double)soundStart
	crossfade:(int64_t)crossfade duration:(double)duration pcm:(BOOL)pcm
	frameRate:(double)frameRate codec:(NSInteger)codec start:(int64_t)start end:(int64_t)end flags:(WHExportFlags)flags width:(int)width height:(int)height
	progress:(void (^)(int64_t done))progress completion:(void (^)(NSString * _Nullable error))completion
{
	progress = [progress copy];	// they outlive this call
	completion = [completion copy];
	std::string	sMovie = moviePath.fileSystemRepresentation;
	std::string	sPath = path.fileSystemRepresentation;
	std::string	sSound = soundPath ? soundPath.fileSystemRepresentation : "";
	whorld::Patch	patch = _preSnapshotPatch ? *_preSnapshotPatch : _doc;	// the document, not a snapshot's
	patch.m_master.fZoom = 1;
	CGSize	view = self.viewSize;
	bool	bFadeEased, bOldestFirst, bHueFromPatch;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		bFadeEased = _ringFadeEased;
		bOldestFirst = _oldestFirst;
		bHueFromPatch = _hueFromPatch;
	}
	std::atomic<bool>	*pCancel = &_cancelExport;
	std::atomic<double>	*pLastMiss = &_lastMissAt;
	_cancelExport = false;
	std::thread([=] {
		pthread_setname_np("Whorld video export");
		pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);	// the live view first
		std::string	sErr;
		bool	bOk = false;
		{
			whorld::WhorldEngine	eng;
			eng.OnResize(whorld::SizeF{float(view.width > 0 ? view.width : 1280), float(view.height > 0 ? view.height : 720)});
			eng.SetSnapshotLetterbox(false);	// a video fills its frame: the picture extended past the movie's edges (the user's choice, 2026-12-16)
			eng.SetRingFadeEased(bFadeEased);
			eng.SetOldestFirst(bOldestFirst);	// where Fade counts from
			eng.SetHueFromPatch(bHueFromPatch);
			eng.OnSetPatch(patch);
			eng.OnMoviePlay(&sMovie, true);	// paused; enters snapshot mode
			if (eng.GetMovieState().nIOState != whorld::SnapMovie::IO_READ) {
				whorld::SnapMovie	probe;	// the reason
				sErr = probe.Open(sMovie, false) ? "The movie can't be read." : probe.GetLastError();
			} else {
				whorld::VideoExportOptions	opts;
				opts.codec = static_cast<whorld::VideoWriter::Codec>(codec);
				opts.nFlags = flags;
				opts.szImage = whorld::IntSize{width, height};
				opts.nStartFrame = start;
				opts.nEndFrame = end;
				opts.sAudioPath = sSound;
				opts.fAudioStart = soundStart;
				opts.fFrameRate = frameRate;
				opts.nCrossfade = crossfade;
				opts.fDuration = duration;
				opts.bAudioPCM = pcm;
				auto	lastReport = std::chrono::steady_clock::now();
				bOk = whorld::ExportMovieVideo(eng, sPath, opts, [&](int64_t nDone, int64_t nTotal) {
					auto	now = std::chrono::steady_clock::now();
					if (nDone == nTotal || now - lastReport > std::chrono::milliseconds(100)) {
						lastReport = now;
						auto	fn = progress;	// its own reference: the block mustn't capture the lambda's
						dispatch_async(dispatch_get_main_queue(), ^{ fn(nDone); });
					}
					if (CACurrentMediaTime() - pLastMiss->load() < 0.5)	// the live view is struggling: give it room
						std::this_thread::sleep_for(std::chrono::milliseconds(10));
					return !*pCancel;
				}, &sErr);
			}
		}
		NSString	*msg = bOk ? nil : ToNS(sErr);
		auto	fn = completion;	// its own reference: the block mustn't capture the lambda's
		dispatch_async(dispatch_get_main_queue(), ^{ fn(msg); });
	}).detach();
}

+ (BOOL)movieInfoAtPath:(NSString *)path state:(WHMovieState *)state error:(NSString **)error
{
	whorld::SnapMovie	movie;
	if (!movie.Open(path.fileSystemRepresentation, false)) {
		if (error)
			*error = ToNS(movie.GetLastError());
		return NO;
	}
	if (state) {
		state->io = WHMovieIOClosed;
		state->frameCount = movie.GetFrameCount();
		state->frame = 0;
		state->frameRate = movie.GetFrameRate();
		state->frameSize = CGSizeMake(movie.GetTargetSize().width, movie.GetTargetSize().height);
		state->paused = YES;
	}
	movie.Close();
	return YES;
}

+ (CGImageRef)movieThumbnailAtPath:(NSString *)path frame:(int64_t)frame width:(int)width height:(int)height
{
	// as whorld-render's --frame, at the movie's own view size, scaled to fit
	std::string	sMovie = path.fileSystemRepresentation;
	whorld::SnapMovie	probe;
	if (!probe.Open(sMovie, false))
		return NULL;
	whorld::SizeF	szView = probe.GetTargetSize();
	int64_t	nFrames = probe.GetFrameCount();
	probe.Close();
	if (nFrames <= 0 || !(szView.width > 0) || !(szView.height > 0) || width <= 0 || height <= 0)
		return NULL;
	// drawn at up to 480 wide, then scaled down: drawn small, the lines'
	// smallest width fills the picture in black
	double	fScale = std::min(width / szView.width, height / szView.height);
	double	fDraw = std::max(fScale, std::min(480.0 / szView.width, 1.0));
	int	w = std::max(int(std::lround(szView.width * fDraw)), 1);
	int	h = std::max(int(std::lround(szView.height * fDraw)), 1);
	int	tw = std::max(int(std::lround(szView.width * fScale)), 1);
	int	th = std::max(int(std::lround(szView.height * fScale)), 1);
	whorld::WhorldEngine	eng;
	eng.OnResize(szView);
	eng.OnMoviePlay(&sMovie, true);	// paused; enters snapshot mode
	if (eng.GetMovieState().nIOState != whorld::SnapMovie::IO_READ)
		return NULL;
	int64_t	iFrame = std::min(std::max<int64_t>(frame, 0), nFrames - 1);
	if (!eng.MovieExportStart(iFrame) || !eng.MovieExportStep())
		return NULL;
	uint32_t	nFlags = whorld::WhorldBase::EF_SCALE_FIT_BOTH;
	whorld::IntSize	sz = eng.GetCaptureSize(nFlags, whorld::IntSize{w, h});
	whorld::CGBitmapRenderer	r(sz.cx, sz.cy, 1);
	r.BeginFrame();
	eng.DrawCapture(r, nFlags, whorld::IntSize{w, h});
	r.EndFrame();
	CGImageRef	drawn = CGBitmapContextCreateImage(r.GetContext());
	if (!drawn || (tw == w && th == h))
		return drawn;
	CGColorSpaceRef	cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef	ctx = CGBitmapContextCreate(NULL, tw, th, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
	CGColorSpaceRelease(cs);
	CGImageRef	thumb = NULL;
	if (ctx) {
		CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
		CGContextDrawImage(ctx, CGRectMake(0, 0, tw, th), drawn);
		thumb = CGBitmapContextCreateImage(ctx);
		CGContextRelease(ctx);
	}
	CGImageRelease(drawn);
	return thumb;
}

- (void)cancelMovieExport
{
	_cancelExport = true;
}

- (void)setPlaylistPatches:(NSArray<NSString *> *)paths
{
	_playlistPatches.clear();
	for (NSString *p in paths)
		_playlistPatches.push_back(p.UTF8String);
}

- (void)singleStep
{
	[self pushCommand:RenderCmd(WhorldBase::RC_SINGLE_STEP)];
}

- (void)clear
{
	[self pushCommand:RenderCmd(WhorldBase::RC_SET_EMPTY)];
}

#pragma mark - MIDI

// Replaces CMidiManager's WinMM input (MidiWrap, MidiDevices): a CoreMIDI
// client and input port. CoreMIDI delivers Universal MIDI Packets; MIDI 1.0
// channel voice packets (type 2) carry the original status and data bytes,
// which are repacked as a WinMM short message for CMidiManager::OnMidiEvent.
- (void)setUpMidi
{
	__weak WHEngine	*weakSelf = self;
	OSStatus	err = MIDIClientCreateWithBlock(CFSTR("Whorld"), &_midiClient, ^(const MIDINotification *note) {
		if (note->messageID == kMIDIMsgSetupChanged) {	// CMidiManager::OnDeviceChange
			dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf midiSetupChanged]; });
		}
	});
	if (err != noErr)
		return;
	whorld::MidiManager	*pMgr = _midiMgr.get();
	err = MIDIInputPortCreateWithProtocol(_midiClient, CFSTR("Whorld Input"), kMIDIProtocol_1_0, &_midiPort,
		^(const MIDIEventList *evtlist, void *srcConnRefCon) {
		(void)srcConnRefCon;
		const MIDIEventPacket	*packet = &evtlist->packet[0];
		for (UInt32 i = 0; i < evtlist->numPackets; i++) {
			for (UInt32 w = 0; w < packet->wordCount; w++) {
				UInt32	word = packet->words[w];
				if ((word >> 28) == kMIDIMessageTypeChannelVoice1) {	// MIDI 1.0 channel voice
					uint32_t	status = (word >> 16) & 0xff;
					uint32_t	d1 = (word >> 8) & 0x7f;
					uint32_t	d2 = word & 0x7f;
					pMgr->OnMidiEvent(status | (d1 << 8) | (d2 << 16));
				}
			}
			packet = MIDIEventPacketNext(packet);
		}
	});
	if (err != noErr)
		_midiPort = 0;
}

static NSString *SourceName(MIDIEndpointRef src)
{
	CFStringRef	name = nullptr;
	if (MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &name) != noErr || !name)
		MIDIObjectGetStringProperty(src, kMIDIPropertyName, &name);
	return name ? (__bridge_transfer NSString *)name : @"";
}

- (NSArray<NSString *> *)midiInputNames
{
	NSMutableArray	*names = [NSMutableArray array];
	ItemCount	n = MIDIGetNumberOfSources();
	for (ItemCount i = 0; i < n; i++)
		[names addObject:SourceName(MIDIGetSource(i))];
	return names;
}

- (NSString *)midiInputName { return _midiInputName; }

// CMidiManager::OpenInputDevice: connect the named source, by name so the
// choice survives reconnecting the device
- (void)setMidiInputName:(NSString *)name
{
	_midiInputName = [name copy];
	[self connectMidiInput];
}

- (void)connectMidiInput
{
	if (!_midiPort)
		return;
	if (_midiSource) {
		MIDIPortDisconnectSource(_midiPort, _midiSource);
		_midiSource = 0;
	}
	if (!_midiInputName.length)
		return;
	ItemCount	n = MIDIGetNumberOfSources();
	for (ItemCount i = 0; i < n; i++) {
		MIDIEndpointRef	src = MIDIGetSource(i);
		if ([SourceName(src) isEqualToString:_midiInputName]) {
			if (MIDIPortConnectSource(_midiPort, src, nullptr) == noErr)
				_midiSource = src;
			break;
		}
	}
}

- (void)midiSetupChanged
{
	[self connectMidiInput];	// reconnect if the device came back
	if (_midiHandler)
		_midiHandler(4, 0);
}

- (BOOL)midiLearn { return _midiMgr->IsLearnMode(); }
- (void)setMidiLearn:(BOOL)b { _midiMgr->SetLearnMode(b); }

- (NSInteger)mappingCount { return _midiMgr->m_midiMaps.GetCount(); }

- (WHMappingData)mappingAt:(NSInteger)index
{
	std::lock_guard<std::mutex>	lock(_midiMgr->m_midiMaps.GetMutex());
	return ToWHMapping(_midiMgr->m_midiMaps.GetAt((int)index));
}

- (void)setMappings:(const WHMappingData *)p count:(NSInteger)n
{
	whorld::MappingArray	arr;
	for (NSInteger i = 0; i < n; i++)
		arr.push_back(FromWHMapping(p[i]));
	_midiMgr->m_midiMaps.SetArray(arr);
}

// The main-thread side of a MIDI change (CMainFrame::OnParamChange,
// OnMasterPropChange, OnMainPropChange, OnSetDrawMode, OnPlayPatch, the
// pause command, and CMappingBar::OnMidiEvent): update the document with
// undo disabled. The render thread already has the change.
- (void)applyMidiPost:(const whorld::MidiManager::Post &)post
{
	using Post = whorld::MidiManager::Post;
	switch (post.type) {
	case Post::PARAM_CHANGE:
		{
			WhorldBase::VARIANT_PROP	v;
			v.llVal = 0;
			if (post.iProp == WhorldBase::PARAM_PROP_Wave)
				v.intVal = post.iVal;	// waveform is assumed to be integer
			else
				v.dblVal = post.fVal;	// all other properties are assumed to be float
			_doc.SetParamRC(post.iParam, post.iProp, v);
			_modified = YES;
		}
		if (_midiHandler)	// just that row, and the column (the stats strip's readout)
			_midiHandler(5, (uint32_t)post.iParam | (uint32_t)post.iProp << 8);
		return;
	case Post::MASTER_PROP_CHANGE:
		if (post.iProp == WhorldBase::MASTER_Tempo) {	// the app's Tempo, not the patch's (one Tempo, 2026-12-17)
			// the control's travel (MIDI's 0 to 127, OSC's 0 to 1) across
			// the Tempo's 20 to 300 BPM, to a tenth
			double	fNorm = std::clamp(whorld::Controls::MasterNorm01(WhorldBase::MASTER_Tempo, post.fVal), 0.0, 1.0);
			double	fBpm = std::round((WHBeatClock.minTempo + fNorm * (WHBeatClock.maxTempo - WHBeatClock.minTempo)) * 10) / 10;
			if (_modulationOscHandler)
				_modulationOscHandler(13, fBpm);
			return;
		}
		_doc.SetMasterProp(post.iProp, post.fVal);
		_modified = YES;
		if (_midiHandler)
			_midiHandler(6, (uint32_t)post.iProp);
		return;
	case Post::OSC_CHANGE:	// Mac addition: an extra oscillator's column
		if (whorld::Patch::IsValidOsc(post.iVal, post.iParam)) {
			_doc.SetOscProp(post.iVal, post.iParam, post.iProp, post.fVal);
			_modified = YES;
			if (_midiHandler)	// owner, index and column
				_midiHandler(15, (uint32_t)post.iVal << 16 | (uint32_t)post.iParam << 8 | (uint32_t)post.iProp);
		}
		return;
	case Post::OSC_SWITCH:	// Mac addition: an oscillator off or on
		if (whorld::Patch::IsValidOscOff(post.iVal, post.iParam)) {
			_doc.SetOscOff(post.iVal, post.iParam, post.fVal != 0);
			_modified = YES;
			if (_midiHandler)	// owner and index; bit 0: off
				_midiHandler(16, (uint32_t)post.iVal << 16 | (uint32_t)post.iParam << 8 | (post.fVal != 0 ? 1u : 0u));
		}
		return;
	case Post::MAIN_PROP_CHANGE:
		{
			WhorldBase::VARIANT_PROP	v;
			v.llVal = post.iVal;	// VARIANT_PROP prop = {lParam}
			if (post.iProp == WhorldBase::MAIN_Hue)	// Mac addition: Hue is a double
				v.dblVal = post.fVal;
			_doc.SetMainProp(post.iProp, v);
			_modified = YES;
		}
		break;
	case Post::SET_DRAW_MODE:
		// first clear any bits that are non-zero in the mask; then set
		// any bits that are non-zero in both the mask and the value
		_doc.m_main.nDrawMode = (_doc.m_main.nDrawMode & ~post.nMask) | (post.nValue & post.nMask);
		_modified = YES;
		break;
	case Post::PAUSE:
		[self togglePause];
		if (_midiHandler)
			_midiHandler(1, 0);
		return;
	case Post::PLAY_PATCH:
		if (_midiHandler)
			_midiHandler(2, (uint32_t)post.iVal);
		return;
	case Post::MIDI_EVENT:
		if (_midiHandler)
			_midiHandler(3, post.nMsg);
		return;
	case Post::ROTATE_HUE:	// Mac addition
		[self rotateHue];
		if (_midiHandler)	// the Properties' Rotate Hue flashes
			_midiHandler(11, 0);
		break;
	case Post::TOGGLE:	// Mac addition: a Toggle mapping pressed for a switch
		[self toggleTarget:post.iVal];
		return;
	case Post::CUE:	// Mac addition, cue then go: the app's (AppModel.cueCommand)
		if (_midiHandler)
			_midiHandler(13, (uint32_t)post.iVal);
		return;
	case Post::CLEAR:	// Mac addition: done on the render thread; the Properties' Clear flashes
		if (_midiHandler)
			_midiHandler(12, 0);
		return;
	case Post::MODULATION:	// Mac addition: the app's, as OSC's /w/mod/... (ModMap.osc)
		if (_modulationOscHandler)
			_modulationOscHandler(post.iVal, post.fVal);
		return;
	case Post::RANDOM_PHASE:	// Mac addition: done on the render thread; the app's readout
		if (_midiHandler)
			_midiHandler(10, 0);
		return;
	case Post::BLACKOUT:	// Mac addition: the app's
		if (_midiHandler)
			_midiHandler(9, (uint32_t)post.iVal);
		return;
	case Post::RECORD:	// Mac addition (Phase 10.4): the app records
		if (_midiHandler)
			_midiHandler(14, (uint32_t)post.iVal);
		return;
	case Post::AUTO_ADVANCE:	// Mac addition: the app starts and stops it
		if (_midiHandler)
			_midiHandler(8, (uint32_t)post.iVal);
		return;
	case Post::PATCH_MODE:	// Mac addition: V1's MIDI PatchMode
		_geometryMode = post.iVal != 0;
		if (_midiHandler)
			_midiHandler(7, (uint32_t)post.iVal);
		return;
	}
	if (_midiHandler) {	// the main property changed, plus 1 (the stats strip's readout)
		int	iMain = post.type == Post::SET_DRAW_MODE ? WhorldBase::MAIN_DrawMode
			: post.type == Post::ROTATE_HUE ? WhorldBase::MAIN_Hue : post.iProp;
		_midiHandler(0, (uint32_t)(iMain + 1));
	}
}

#pragma mark - OSC

// The address Whorld reports a target's value on: the input address (for a
// parameter, with its column), so a control and its feedback share one.
static const std::map<std::pair<int, int>, std::string>& OscPathByTarget()
{
	static const std::map<std::pair<int, int>, std::string>	m = [] {
		std::map<std::pair<int, int>, std::string>	r;
		for (const auto& a : whorld::OscRemote::Inputs())
			r[{a.iTarget, a.iProp}] = a.path;
		return r;
	}();
	return m;
}

static bool OscSame(const whorld::OscArg& a, const whorld::OscArg& b)
{
	if (a.IsNumber() && b.IsNumber())	// the round trip through float32 and back isn't exact
		return std::fabs(a.Number() - b.Number()) < 1e-6;
	return a.type == b.type && a.s == b.s;
}

// the app's Tempo, sent in place of the patch's (one Tempo, 2026-12-17):
// Master's Tempo control, 0 to 1 across 20 to 300 BPM, and in BPM
static const int	kOscTempoTarget = WhorldBase::PARAM_COUNT + WhorldBase::MASTER_Tempo;
static const std::string	kOscTempoBpm = std::string(whorld::OscRemote::PREFIX) + "/tempo/bpm";

+ (NSArray<NSString *> *)localIPv4Addresses
{
	NSMutableArray	*out = [NSMutableArray array];
	ifaddrs	*list = nullptr;
	if (getifaddrs(&list) != 0)
		return out;
	for (ifaddrs *p = list; p; p = p->ifa_next) {
		if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET || !(p->ifa_flags & IFF_UP)
			|| (p->ifa_flags & IFF_LOOPBACK))
			continue;
		char	s[INET_ADDRSTRLEN];
		inet_ntop(AF_INET, &reinterpret_cast<sockaddr_in*>(p->ifa_addr)->sin_addr, s, sizeof(s));
		NSString	*a = @(s);
		if (![a hasPrefix:@"169.254."] && ![out containsObject:a])	// not link-local
			[out addObject:a];
	}
	freeifaddrs(list);
	return out;
}

- (BOOL)startOSCOnPort:(NSInteger)inPort sendPort:(NSInteger)outPort host:(NSString *)host error:(NSError **)error
{
	[self stopOSC];
	auto	osc = std::make_unique<WHOscServer>();
	__weak WHEngine	*weakSelf = self;
	whorld::MidiManager	*pMgr = _midiMgr.get();
	WHOscServer	*pServer = osc.get();
	std::string	err;
	bool	ok = osc->Start((int)inPort, (int)outPort, host.UTF8String ?: "",
		[weakSelf, pMgr, pServer](const std::vector<whorld::OscMessage>& msgs, in_addr_t sender) {
		// the server's queue: requests that only push render commands and
		// post to the main thread are done here, as MIDI's are
		using R = whorld::OscRemote::Request;
		for (const whorld::OscMessage& msg : msgs) {
			// modulation (Mac addition): the app's, not a mapping target
			std::string	modOn = std::string(whorld::OscRemote::PREFIX) + "/mod/on";
			std::string	modDepth = std::string(whorld::OscRemote::PREFIX) + "/mod/depth";
			// the beat's actions, as the app's kinds (ModMap.osc): Reset to
			// 1.1, Reset Bar Count, Beat Back, Beat Forward, Bar Back, Bar
			// Forward, Half Beat
			static const char* const	kBeatPaths[] = {"downbeat", "bars", "beatback", "beatfwd", "barback", "barfwd", "halfbeat"};
			int	nKind = -1;
			for (int i = 0; i < 7; i++) {
				if (msg.path == std::string(whorld::OscRemote::PREFIX) + "/mod/" + kBeatPaths[i])
					nKind = 2 + i;
			}
			if (nKind >= 0) {
				bool	bPress = msg.args.empty() || !msg.args[0].IsNumber() || msg.args[0].Number() != 0;	// not on release
				if (bPress) {
					dispatch_async(dispatch_get_main_queue(), ^{
						WHEngine	*strong = weakSelf;
						if (strong.modulationOscHandler)
							strong.modulationOscHandler(nKind, 1);
					});
				}
				continue;
			}
			// the Tempo in BPM, exactly (2026-12-17; /w/m/tp is a control's 0 to 1)
			// and the beat's source, 0 Manual, 1 Beat Sync, 2 Link (2026-12-23)
			bool	bSource = msg.path == std::string(whorld::OscRemote::PREFIX) + "/tempo/source";
			if (bSource || msg.path == std::string(whorld::OscRemote::PREFIX) + "/tempo/bpm") {
				if (!msg.args.empty() && msg.args[0].IsNumber()) {
					double	fVal = msg.args[0].Number();
					dispatch_async(dispatch_get_main_queue(), ^{
						WHEngine	*strong = weakSelf;
						if (strong.modulationOscHandler)
							strong.modulationOscHandler(bSource ? 14 : 13, fVal);
						if (strong && strong->_osc && !bSource)	// not sent back, unless the Tempo is another
							strong->_oscSent[kOscTempoBpm] = whorld::OscArg::Float(fVal);
					});
				}
				continue;
			}
			if (msg.path == modOn || msg.path == modDepth) {
				bool	bDepth = msg.path == modDepth;
				bool	bHasArg = !msg.args.empty() && msg.args[0].IsNumber();
				double	fVal = bHasArg ? msg.args[0].Number() : -1;	// on with no argument toggles
				if (bDepth && !bHasArg)
					continue;
				dispatch_async(dispatch_get_main_queue(), ^{
					WHEngine	*strong = weakSelf;
					if (strong.modulationOscHandler)
						strong.modulationOscHandler(bDepth ? 1 : 0, bDepth ? fVal : (fVal < 0 ? -1 : fVal != 0));
				});
				continue;
			}
			R	req = whorld::OscRemote::Handle(msg, *pMgr);
			switch (req.type) {
			case R::NONE:
				break;
			case R::PING:
				{
					whorld::OscMessage	pong;
					pong.path = std::string(whorld::OscRemote::PREFIX) + "/pong";
					NSArray	*ips = [WHEngine localIPv4Addresses];
					pong.args.push_back(whorld::OscArg::String(ips.count ? [ips.firstObject UTF8String] : ""));
					pServer->SendTo(sender, pong);
				}
				break;
			case R::DISPATCHED:
				if (!msg.args.empty() && msg.args[0].IsNumber() && req.iTarget >= 0) {
					// what this device just set: don't send it back to it
					// (a fader being dragged would jump to an older value)
					int	iProp;
					whorld::OscRemote::Find(msg.path, iProp);
					whorld::OscArg	arg = msg.args[0];
					dispatch_async(dispatch_get_main_queue(), ^{
						WHEngine	*strong = weakSelf;
						auto	it = OscPathByTarget().find({req.iTarget, iProp});
						if (strong && strong->_osc && it != OscPathByTarget().end()) {
							whorld::OscArg	state;
							if (req.iTarget == kOscTempoTarget)	// the app's: as sent, so the Tempo goes back if it's another (Link's)
								strong->_oscSent[it->second] = arg;
							else if (whorld::OscRemote::StateValue(strong->_doc, req.iTarget, iProp, state))
								strong->_oscSent[it->second] = state;	// the value it now has
						}
					});
				}
				break;
			default:	// the app's: on the main thread
				dispatch_async(dispatch_get_main_queue(), ^{
					[weakSelf oscRequest:req.type target:req.iTarget value:req.iVal];
				});
			}
		}
	}, err);
	if (!ok) {
		if (error)
			*error = [NSError errorWithDomain:@"Whorld" code:10 userInfo:@{NSLocalizedDescriptionKey: @(err.c_str())}];
		return NO;
	}
	_osc = std::move(osc);
	_oscSent.clear();
	_oscLastClients = 0;
	return YES;
}

- (void)stopOSC
{
	if (_osc) {
		_osc->Stop();
		_osc.reset();
	}
	_oscSent.clear();
}

- (BOOL)oscRunning { return _osc && _osc->IsRunning(); }
- (NSInteger)oscClientCount { return _osc ? _osc->ClientCount() : 0; }

- (NSArray<NSString *> *)oscClients
{
	NSMutableArray	*a = [NSMutableArray array];
	if (_osc)
		for (const std::string& s : _osc->ClientNames())
			[a addObject:@(s.c_str())];
	return a;
}

// Main thread: a switch target the other way from now, for OSC's toggle
// (an address with no argument) and a Toggle mapping's press (Post::TOGGLE)
- (void)toggleTarget:(int)iTarget
{
	using MB = whorld::MappingBase;
	if (iTarget == MB::TARGET_Blackout) {	// the app's
		if (_midiHandler)
			_midiHandler(9, 2);
		return;
	}
	if (iTarget == MB::TARGET_RecordMovie) {	// the app's (Phase 10.4)
		if (_midiHandler)
			_midiHandler(14, 2);
		return;
	}
	if (iTarget == MB::TARGET_AutoAdvance) {	// the app's
		if (_midiHandler)
			_midiHandler(8, 2);
		return;
	}
	if (iTarget == MB::TARGET_Pause) {	// the engine's pause is canonical here
		[self togglePause];
		if (_midiHandler)
			_midiHandler(1, 0);
		return;
	}
	if (iTarget == MB::TARGET_ModOn) {	// the app's (ModMap.osc: a negative value flips it)
		if (_modulationOscHandler)
			_modulationOscHandler(0, -1);
		return;
	}
	if (iTarget == MB::TARGET_GeometryMode) {	// the playlist's patch mode
		_geometryMode = !_geometryMode;
		if (_midiHandler)
			_midiHandler(7, _geometryMode ? 1 : 0);
		return;
	}
	whorld::OscArg	cur;
	if (whorld::OscRemote::StateValue(_doc, iTarget, -1, cur))
		_midiMgr->DispatchTarget(iTarget, -1, cur.Number() != 0 ? 0 : 1);
}

// Main thread: what OscRemote leaves to the app.
- (void)oscRequest:(int)type target:(int)iTarget value:(int)iVal
{
	using R = whorld::OscRemote::Request;
	switch (type) {
	case R::TOGGLE:	// a switch with no argument: the other way from now
		[self toggleTarget:iTarget];
		break;
	case R::PAUSE:
		if (iVal < 0 || (iVal != 0) != (_paused != NO)) {
			[self togglePause];
			if (_midiHandler)
				_midiHandler(1, 0);
		}
		break;
	case R::PATCH:
		if (_midiHandler)
			_midiHandler(2, (uint32_t)std::max(iVal, 0));
		break;
	case R::SYNC:	// everything again
		_oscSent.clear();
		break;
	}
}

- (void)oscSend:(const std::string&)path arg:(const whorld::OscArg&)arg
{
	auto	it = _oscSent.find(path);
	if (it != _oscSent.end() && OscSame(it->second, arg))
		return;
	_oscSent[path] = arg;
	whorld::OscMessage	msg;
	msg.path = path;
	msg.args.push_back(arg);
	_osc->Send(msg);
}

// The Tempo, unless it's within `within` of what the devices have: a value
// set is rounded, and sending that back would move a fader being dragged
- (void)oscSendTempo:(const std::string&)path value:(double)value within:(double)within
{
	auto	it = _oscSent.find(path);
	if (it != _oscSent.end() && std::fabs(it->second.Number() - value) < within)
		return;
	[self oscSend:path arg:whorld::OscArg::Float(value)];
}

- (void)oscSendStateWithPatch:(NSInteger)playingPatch patchName:(NSString *)patchName
	playlistName:(NSString *)playlistName fullScreen:(BOOL)fullScreen
{
	if (!_osc)
		return;
	NSInteger	nClients = _osc->ClientCount();
	if (nClients == 0) {
		_oscLastClients = 0;
		return;	// nobody listening
	}
	if (nClients > _oscLastClients)
		_oscSent.clear();	// someone new: everything
	_oscLastClients = nClients;
	using whorld::OscArg;
	double	fTempo = [WHBeatClock shared].tempo;
	for (const auto& a : whorld::OscRemote::Inputs()) {
		OscArg	arg;
		if (a.iTarget == kOscTempoTarget) {	// set to a tenth of a BPM
			double	fRange = WHBeatClock.maxTempo - WHBeatClock.minTempo;
			[self oscSendTempo:a.path value:std::clamp((fTempo - WHBeatClock.minTempo) / fRange, 0.0, 1.0) within:0.055 / fRange];
			continue;
		}
		if (whorld::OscRemote::StateValue(_doc, a.iTarget, a.iProp, arg))
			[self oscSend:a.path arg:arg];
	}
	std::string	p = whorld::OscRemote::PREFIX;
	[self oscSend:p + "/pause" arg:OscArg::Float(_paused ? 1 : 0)];
	[self oscSend:p + "/patch" arg:OscArg::Int(playingPatch)];
	[self oscSend:p + "/patch/name" arg:OscArg::String(patchName.UTF8String ?: "")];
	[self oscSend:p + "/patch/author" arg:OscArg::String(_doc.m_sAuthor)];
	[self oscSend:p + "/playlist/name" arg:OscArg::String(playlistName.UTF8String ?: "")];
	[self oscSend:p + "/fs" arg:OscArg::Float(fullScreen ? 1 : 0)];
	[self oscSend:p + "/geometry" arg:OscArg::Float(_geometryMode ? 1 : 0)];
	[self oscSend:p + "/advance" arg:OscArg::Float(self.autoAdvancing ? 1 : 0)];
	[self oscSend:p + "/blackout" arg:OscArg::Float(self.blackout ? 1 : 0)];
	[self oscSend:p + "/movie/record" arg:OscArg::Float(self.movieState.io == WHMovieIOWriting ? 1 : 0)];	// Phase 10.4
	bool	abOn[2];
	double	afDepth[2];
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		std::copy(_modOn, _modOn + 2, abOn);
		std::copy(_modDepths, _modDepths + 2, afDepth);
	}
	[self oscSend:p + "/mod/on" arg:OscArg::Float(abOn[0] ? 1 : 0)];	// Audio Modulation
	[self oscSend:p + "/mod/depth" arg:OscArg::Float(afDepth[0])];
	[self oscSendTempo:kOscTempoBpm value:std::round(fTempo * 100) / 100 within:0.006];
	[self oscSend:p + "/tempo/modon" arg:OscArg::Float(abOn[1] ? 1 : 0)];	// Tempo Modulation (2026-12-17)
	[self oscSend:p + "/tempo/depth" arg:OscArg::Float(afDepth[1])];
	[self oscSend:p + "/tempo/follow" arg:OscArg::Float([WHBeatClock shared].source == WHBeatSourceSync ? 1 : 0)];
	[self oscSend:p + "/tempo/source" arg:OscArg::Float([WHBeatClock shared].source)];	// 0 Manual, 1 Beat Sync, 2 Link
}

- (BOOL)oscListening
{
	return _osc && _osc->ClientCount() > 0;
}

- (void)oscSendValues:(NSDictionary<NSString *, id> *)values
{
	if (!_osc || _osc->ClientCount() == 0)
		return;
	using whorld::OscArg;
	std::string	p = std::string(whorld::OscRemote::PREFIX) + "/";
	for (NSString *key in values) {
		id	v = values[key];
		std::string	path = p + (key.UTF8String ?: "");
		if ([v isKindOfClass:NSString.class]) {
			[self oscSend:path arg:OscArg::String(((NSString *)v).UTF8String ?: "")];
		} else if ([v isKindOfClass:NSNumber.class]) {
			NSNumber	*n = v;
			double	d = n.doubleValue;
			if (strcmp(n.objCType, @encode(double)) != 0 && strcmp(n.objCType, @encode(float)) != 0 && d == std::floor(d))
				[self oscSend:path arg:OscArg::Int((int)n.integerValue)];
			else
				[self oscSend:path arg:OscArg::Float(d)];
		}
	}
}

- (void)oscSendStats:(NSString *)text
{
	if (!_osc || _osc->ClientCount() == 0)
		return;
	using whorld::OscArg;
	std::string	p = std::string(whorld::OscRemote::PREFIX) + "/stat/";
	auto	send = [&](const char* name, OscArg arg) {
		whorld::OscMessage	msg;
		msg.path = p + name;
		msg.args.push_back(arg);
		_osc->Send(msg);
	};
	send("fps", OscArg::Float(self.framesPerSecond));
	send("draw", OscArg::Float(self.renderMilliseconds));
	send("gpu", OscArg::Float(self.gpuMilliseconds));
	send("hz", OscArg::Int(self.refreshRate));
	send("missed", OscArg::Int(self.missedFrames));
	send("rings", OscArg::Int(self.ringCount));
	send("renderer", OscArg::String(self.rendererName.UTF8String ?: ""));
	send("text", OscArg::String(text.UTF8String ?: ""));
}

#pragma mark - Playlist

- (void)newPlaylist
{
	_playlistPatches.clear();
	_midiMgr->m_midiMaps.RemoveAll();
	_playlistLayout = nil;
	_geometryMode = NO;	// V1's CMainFrame::SetDefaults: PM_FULL
	self.autoAdvancing = NO;	// a new playlist starts stopped, at 30 seconds
	self.autoAdvanceUnit = whorld::AutoAdvance::UNIT_Seconds;
	self.autoAdvanceLength = whorld::AutoAdvance::kDefaultLength;
}

// ported from Playlist.cpp CPlaylist::OnOpenDocument
- (BOOL)openPlaylistAtPath:(NSString *)path error:(NSError **)error
{
	whorld::Playlist	pl;
	std::string	sErr;
	bool	bNewer = false;
	if (!pl.Read(path.fileSystemRepresentation, &sErr, &bNewer)) {
		if (error) {
			*error = [NSError errorWithDomain:@"Whorld" code:3 userInfo:@{
				NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Can't open \"%@\".", path.lastPathComponent],
				NSLocalizedRecoverySuggestionErrorKey: ToNS(sErr) }];
		}
		return NO;
	}
	_playlistPatches = pl.m_arrPatch;
	_playlistLayout = pl.m_sLayout.empty() ? nil : ToNS(pl.m_sLayout);
	_geometryMode = pl.m_nPatchMode == whorld::Playlist::PM_GEOMETRY;
	self.autoAdvancing = NO;	// opens stopped
	self.autoAdvanceUnit = pl.m_nAdvanceUnit;
	self.autoAdvanceLength = pl.m_fAdvanceLength;
	_midiMgr->m_midiMaps.SetArray(pl.m_arrMapping);
	return YES;
}

// ported from Playlist.cpp CPlaylist::OnSaveDocument
- (BOOL)savePlaylistToPath:(NSString *)path error:(NSError **)error
{
	whorld::Playlist	pl;
	pl.m_arrPatch = _playlistPatches;
	pl.m_arrMapping = _midiMgr->m_midiMaps.GetArray();
	pl.m_sLayout = _playlistLayout.UTF8String ?: "";
	pl.m_nPatchMode = _geometryMode ? whorld::Playlist::PM_GEOMETRY : whorld::Playlist::PM_FULL;
	pl.m_fAdvanceLength = self.autoAdvanceLength;
	pl.m_nAdvanceUnit = (int)self.autoAdvanceUnit;
	std::string	sErr;
	if (!pl.Write(path.fileSystemRepresentation, &sErr)) {
		if (error) {
			*error = [NSError errorWithDomain:@"Whorld" code:4 userInfo:@{
				NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Can't save \"%@\".", path.lastPathComponent],
				NSLocalizedRecoverySuggestionErrorKey: ToNS(sErr) }];
		}
		return NO;
	}
	return YES;
}

- (NSArray<NSString *> *)playlistPatches
{
	NSMutableArray	*a = [NSMutableArray array];
	for (const std::string& s : _playlistPatches)
		[a addObject:ToNS(s)];
	return a;
}

// CPlaylistBar::Play then CWhorldDoc::SetPatch: the patch becomes an
// untitled, unmodified document
- (BOOL)playPatchAtPath:(NSString *)path
{
	whorld::Patch	patch;
	if (!patch.Read(path.fileSystemRepresentation))
		return NO;
	_patchPath = nil;
	[self applyPatch:patch];
	return YES;
}

#pragma mark - Rendering

- (void)attachLayer:(CALayer *)layer
{
	_layer = layer;
}

- (CALayer *)attachedLayer { return _layer; }

- (void)setCursorPosition:(CGPoint)normalized
{
	std::lock_guard<std::mutex>	lock(_mutex);
	_cursor = whorld::DPoint(normalized.x, normalized.y);
	_cursorChanged = true;
}

- (void)requestFrameWithPixelWidth:(int)width height:(int)height scale:(double)scale
	refreshRate:(int)refreshRate
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_reqWidth = width;
		_reqHeight = height;
		_reqScale = scale;
		if (refreshRate > 0)
			_reqRate = refreshRate;
		_frameRequested = true;
	}
	_cv.notify_one();
}

// Render thread: replaces CRenderThread::ThreadFunc. Each display refresh
// it drains the command queue, then draws one frame (RenderFrame).
- (void)renderLoop
{
	// The render thread drives the display: run it on performance cores.
	pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
	pthread_setname_np("Whorld render");
	for (;;) {
		std::vector<QueueItem>	cmds;
		int		w, h, rate;
		double	scale;
		bool	bCursor, bLetterbox, bLetterboxOn, bPreferMetal;
		bool	bRingFade, bRingFadeEased, bOldestFirst;
		bool	bHueFromPatchChanged, bHueFromPatch;
		bool	bModChanged;
		std::vector<whorld::ModRow>	modRows;
		std::vector<whorld::ModSync>	modSyncs;
		bool	abModOn[2];
		double	afModDepth[2];
		whorld::DPoint	cursor;
		{
			std::unique_lock<std::mutex>	lock(_mutex);
			_cv.wait(lock, [self] { return _quit || _frameRequested; });
			if (_quit)
				break;
			_frameRequested = false;
			cmds.swap(_queue);
			w = _reqWidth;
			h = _reqHeight;
			scale = _reqScale;
			rate = _reqRate;
			bCursor = _cursorChanged;
			cursor = _cursor;
			_cursorChanged = false;
			bLetterbox = _letterboxChanged;
			bLetterboxOn = _letterbox;
			_letterboxChanged = false;
			bRingFade = _ringFadeChanged;
			bRingFadeEased = _ringFadeEased;
			bOldestFirst = _oldestFirst;
			_ringFadeChanged = false;
			bHueFromPatchChanged = _hueFromPatchChanged;
			bHueFromPatch = _hueFromPatch;
			_hueFromPatchChanged = false;
			bPreferMetal = _preferMetal;
			bModChanged = _modChanged;
			if (bModChanged) {
				modRows = _modRows;
				modSyncs = _modSyncs;
				std::copy(_modOn, _modOn + 2, abModOn);
				std::copy(_modDepths, _modDepths + 2, afModDepth);
				_modChanged = false;
			}
		}
		for (QueueItem& item : cmds) {	// ProcessCommand
			if (item.job)
				item.job();
			else
				_engine->OnRenderCommand(item.cmd);
		}
		if (rate != _curRate) {	// display frequency changed
			_engine->SetFrameRate(rate);
			_curRate = rate;
		}
		if (bCursor)
			_engine->SetCursorPosition(cursor);
		if (bLetterbox)
			_engine->SetSnapshotLetterbox(bLetterboxOn);
		if (bRingFade) {
			_engine->SetRingFadeEased(bRingFadeEased);
			_engine->SetOldestFirst(bOldestFirst);
		}
		if (bHueFromPatchChanged)
			_engine->SetHueFromPatch(bHueFromPatch);
		if (bModChanged) {
			_modulator.SetRows(modRows);
			_modulator.SetSyncs(modSyncs);
			for (int k = 0; k < whorld::Modulator::KINDS; k++) {
				_modulator.SetKindOn(k, abModOn[k]);
				_modulator.SetKindDepth(k, afModDepth[k]);
			}
		}
		if (w <= 0 || h <= 0)
			continue;
		{	// Phase 10.4: loop; the last frame was the out point's, or the movie's
			// last, so the next, which Draw reads, is the in point's
			whorld::WhorldEngine::MovieState	ms = _engine->GetMovieState();
			int64_t	nIn = _loopIn;
			if (ms.nIOState == whorld::SnapMovie::IO_READ && !ms.bPaused
				&& nIn >= 0 && nIn < ms.nFrameCount
				&& (ms.iFrame > _loopOut || ms.iFrame >= ms.nFrameCount)) {
				_engine->OnMovieSeek(nIn);
			}
		}
		if (w != _surfWidth || h != _surfHeight || scale != _surfScale) {	// RC_RESIZE
			[self releaseSurfaces];
			// a new render scale keeps the renderer, only its textures new
			// (2026-12-08: a new renderer compiled its shaders, a hitch)
			// (measured in the app: 94 and 77 ms for the steps to 75% and 50%,
			// with a heavy patch; now an ordinary frame)
			if (!_metal || !_metal->Resize(w, h, scale))
				_metal.reset();
			_surfWidth = w;
			_surfHeight = h;
			_surfScale = scale;
			_engine->OnResize(whorld::SizeF{float(w / scale), float(h / scale)});
		}
		// Metal draws the live view unless the setting says Core Graphics,
		// this Mac can't run it, or a frame has failed on the GPU
		static const bool	bMetalOK = whorld::MetalRenderer::IsCoverageModeSupported();
		bool	bMetal = bPreferMetal && bMetalOK && !_handoff->metalFailed;
		if (bMetal != _usingMetal) {	// switch renderers: fresh surfaces
			[self releaseSurfaces];
			_metal.reset();
			_usingMetal = bMetal;
		}
		if (bMetal && !_metal) {
			_metal = std::make_unique<whorld::MetalRenderer>(w, h, scale, 0);	// coverage mode
			if (!_metal->IsValid()) {
				NSLog(@"Whorld: Metal renderer unavailable; using Core Graphics");
				_metal.reset();
				_handoff->metalFailed = true;
				continue;	// next frame switches
			}
		}
		// ring trimming (automatic quality), but none while recording: a
		// movie keeps every ring the patch makes, as recording needn't keep
		// up live (the user's call, 2026-12-15); the trimmed rings come back
		// as the patch makes new ones
		bool	bRecording = _engine->GetMovieState().nIOState == whorld::SnapMovie::IO_WRITE;
		_engine->SetRingCap(bRecording ? HUGE_VAL : double(_aqCapTarget), _aqCapRate);
		[self stepModulation];	// Mac addition: audio modulation, before drawing
		[self stepAutoAdvance];	// Mac addition: the playlist's next patch, when it's time
		[self stepBlackout];	// Mac addition: the Perform Bar's blackout
		Surface	*pSurf = [self freeSurface];
		if (!pSurf) {
			_handoff->nNoSurface++;
			continue;	// can't allocate; skip this frame
		}
		auto	t0 = std::chrono::steady_clock::now();
		uint64_t	nDrawHost = mach_absolute_time();	// Phase 10.3: a recording's frame times
		if (_pendingRecord.bActive)
			[self startPendingRecord:nDrawHost];
		if (_recordStartHost && _recordRate > 0) {
			// Recording, behind its clock (the live view missed refreshes):
			// the frames due before this one are the engine's own steps,
			// made and written without drawing, so each movie frame moves
			// on from the last, as when nothing is missed (the user's
			// request, 2026-12-15: frames were repeated, a stutter; a
			// recording needn't keep up live). At most a second of them a
			// frame; a longer stall is repeated below, keeping real time.
			whorld::WhorldEngine::MovieState	ms = _engine->GetMovieState();
			if (ms.nIOState == whorld::SnapMovie::IO_WRITE && !ms.bPaused) {
				int64_t	nDue = _recordPre + int64_t(std::floor(HostSeconds(nDrawHost - _recordStartHost) * _recordRate + 0.5)) + 1;
				int64_t	nCatch = nDue - ms.iFrame - 1;	// this frame's Draw writes one more
				if (_recordLimit > 0)
					nCatch = std::min(nCatch, _recordLimit - ms.iFrame - 1);
				nCatch = std::min<int64_t>(nCatch, std::llround(_recordRate));
				static WHNullRenderer	null;
				for (int64_t i = 0; i < nCatch; i++) {
					int64_t	nBefore = _engine->GetMovieState().iFrame;
					_engine->Draw(null);
					if (_engine->GetMovieState().iFrame == nBefore)
						break;	// paused, or the movie closed
				}
				_recordCaughtUp += std::max<int64_t>(nCatch, 0);
			}
		}
		double	fGpuWaitMs = 0;	// Metal: waiting for a buffer the GPU still reads, not CPU work
		IOSurfaceRef	image = pSurf->surface;
		IOSurfaceIncrementUseCount(image);	// claimed until replaced on the layer
		CFRetain(image);
		if (bMetal) {
			// The frame is handed over when the GPU finishes it; until then
			// the retain keeps the surface out of the pool.
			_metal->SetTargetSurface(image);
			_metal->SetTolerance([self effectiveCurveTolerance]);
			_metal->SetAntialiasingAllowed(!_aqAaOff);
			_metal->BeginFrame();
			_engine->Draw(*_metal);
			[self drawBlackout:*_metal width:float(w / scale) height:float(h / scale)];
			std::shared_ptr<WHHandoff>	handoff = _handoff;
			_metal->EndFrame([handoff, image, scale](bool bOk, double fGpuMs) {
				if (bOk) {
					{
						std::lock_guard<std::mutex>	lock(handoff->m);
						handoff->gpuSum += fGpuMs;
						handoff->gpuFrames++;
						handoff->aqGpuSum += fGpuMs;
						handoff->aqGpuFrames++;
					}
					handoff->Put(image, scale);
				} else {
					handoff->metalFailed = true;
					WHHandoff::Release(image);
				}
			});
			_metal->SetTargetSurface(nullptr);
			_handoff->metalActive = true;
			fGpuWaitMs = _metal->GetStats().fWaitMs;
		} else {
			if (!pSurf->renderer) {
				pSurf->renderer = std::make_unique<whorld::CGBitmapRenderer>(
					static_cast<uint8_t *>(IOSurfaceGetBaseAddress(image)), _surfWidth, _surfHeight,
					IOSurfaceGetBytesPerRow(image), _surfScale);
				pSurf->renderer->SetDeferred(true);	// parallel stroking and banded rasterizing
			}
			IOSurfaceLock(image, 0, nullptr);
			pSurf->renderer->SetTolerance([self effectiveCurveTolerance]);
			pSurf->renderer->SetAntialiasingAllowed(!_aqAaOff);
			pSurf->renderer->BeginFrame();
			_engine->Draw(*pSurf->renderer);
			[self drawBlackout:*pSurf->renderer width:float(w / scale) height:float(h / scale)];
			pSurf->renderer->EndFrame();
			IOSurfaceUnlock(image, 0, nullptr);
			_handoff->metalActive = false;
		}
		double	ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
		size_t	nRings = _engine->GetRingCount();
		_aqRings = int(nRings);	// for ring trimming
		_aqRingLimit = _engine->GetRingLimit();
		_aqAntialias = _engine->IsAntialiasing();
		_aqCapDrawn = _engine->GetRingCap();
		whorld::DPoint	ptOrigin = _engine->GetOrigin();
		bool	bModShown = _engine->IsModulationActive();
		double	aModParam[whorld::WhorldBase::PARAM_COUNT], aModGlobal[whorld::WhorldBase::PARAM_COUNT];
		double	aModMaster[whorld::WhorldBase::MASTER_COUNT], fModHue = 0;
		double	aModAmp[whorld::WhorldBase::PARAM_COUNT], aOscOut[whorld::WhorldBase::PARAM_COUNT];
		double	aOscFreq[whorld::WhorldBase::PARAM_COUNT];
		for (int i = 0; i < whorld::WhorldBase::PARAM_COUNT; i++) {	// for the panels' oscillator bands
			aOscOut[i] = _engine->GetOscillatorOutput(i);
			aOscFreq[i] = _engine->GetOscillatorFreq(i);
		}
		double	aXMasterOut[whorld::WhorldBase::MASTER_COUNT], aXMasterFreq[whorld::WhorldBase::MASTER_COUNT];
		double	aXGlobalOut[whorld::WhorldBase::PARAM_COUNT] = {}, aXGlobalFreq[whorld::WhorldBase::PARAM_COUNT] = {};
		double	aXMasterAmp[whorld::WhorldBase::MASTER_COUNT], aXGlobalAmp[whorld::WhorldBase::PARAM_COUNT] = {};
		for (int i = 0; i < whorld::WhorldBase::MASTER_COUNT; i++) {	// and the extra ones'
			aXMasterOut[i] = _engine->GetExtraOscOutput(whorld::Patch::OSC_Master, i);
			aXMasterFreq[i] = _engine->GetExtraOscFreq(whorld::Patch::OSC_Master, i);
			aXMasterAmp[i] = _engine->GetExtraOscAmp(whorld::Patch::OSC_Master, i);
		}
		for (int i = 0; i < whorld::WhorldBase::PARAM_COUNT; i++) {
			if (whorld::WhorldBase::MapParamToGlobal(i) >= 0) {
				aXGlobalOut[i] = _engine->GetExtraOscOutput(whorld::Patch::OSC_Global, i);
				aXGlobalFreq[i] = _engine->GetExtraOscFreq(whorld::Patch::OSC_Global, i);
				aXGlobalAmp[i] = _engine->GetExtraOscAmp(whorld::Patch::OSC_Global, i);
			}
		}
		double	fXHueOut = _engine->GetExtraOscOutput(whorld::Patch::OSC_Hue, 0);
		double	fXHueFreq = _engine->GetExtraOscFreq(whorld::Patch::OSC_Hue, 0);
		double	fXHueAmp = _engine->GetExtraOscAmp(whorld::Patch::OSC_Hue, 0);
		if (bModShown) {	// for the panels' markers
			for (int i = 0; i < whorld::WhorldBase::PARAM_COUNT; i++) {
				aModParam[i] = _engine->GetParamModulation(i);
				aModGlobal[i] = _engine->GetGlobalModulation(i);
				aModAmp[i] = _engine->GetAmpModulation(i);
			}
			for (int i = 0; i < whorld::WhorldBase::MASTER_COUNT; i++)
				aModMaster[i] = _engine->GetEffectiveMaster().a[i];
			fModHue = _engine->GetHueModulation();
		}
		whorld::WhorldEngine::MovieState	movieState = _engine->GetMovieState();
		if (double fPre = _preRollSeconds; fPre > 0 && movieState.nIOState == whorld::SnapMovie::IO_CLOSED
			&& !_engine->IsSnapshotMode()) {	// a seamless loop's frames before its start (2026-12-16)
			_preRoll.push_back(_engine->OnCaptureSnapshot());
			size_t	nKeep = size_t(std::llround(fPre * std::max<double>(_engine->GetFrameRate(), 1))) + 1;
			while (_preRoll.size() > nKeep)
				_preRoll.pop_front();
		} else if (!_preRoll.empty() && (fPre <= 0 || movieState.nIOState == whorld::SnapMovie::IO_READ || _engine->IsSnapshotMode())) {
			_preRoll.clear();	// not wanted, or not the patch
		}
		if (movieState.nIOState == whorld::SnapMovie::IO_WRITE) {	// Phase 10.3: real time
			if (!_recordStartHost) {	// its first frame, just written: the sound starts here
				_recordStartHost = nDrawHost;
				_recordCaughtUp = 0;
				_recordRepeated = 0;
				_recordRate = movieState.fFrameRate;
				WHAudioInputMovieStarted(_recordSoundHost ? _recordSoundHost : nDrawHost);
			} else if (_recordRate > 0) {
				// frames due by this one's time; missed ones are this frame
				// again, so the movie lasts as long as it was recorded
				int64_t	nDue = _recordPre + int64_t(std::floor(HostSeconds(nDrawHost - _recordStartHost) * _recordRate + 0.5)) + 1;
				int64_t	nBehind = nDue - movieState.iFrame;
				if (_recordLimit > 0)
					nBehind = std::min(nBehind, _recordLimit - movieState.iFrame);
				if (nBehind > 0 && nBehind < 1000000) {
					_recordRepeated += nBehind;
					_engine->RepeatMovieFrame(int(nBehind));
					movieState = _engine->GetMovieState();
				}
			}
			_recordFrames = movieState.iFrame;
		}
		if (_recordLimit > 0) {	// Phase 10.2: a recording's length; Draw wrote this frame
			if (movieState.nIOState != whorld::SnapMovie::IO_WRITE) {
				_recordLimit = 0;	// stopped, or failed to open
			} else if (movieState.iFrame >= _recordLimit) {
				_recordLimit = 0;
				_engine->OnMovieRecord(nullptr);	// stop recording
				movieState = _engine->GetMovieState();
			}
		}
		if (movieState.nIOState != whorld::SnapMovie::IO_WRITE && _recordStartHost) {	// it stopped: the sound too, at its last frame's end
			if (getenv("WHORLD_STATS"))
				fprintf(stderr, "Whorld: recording stopped: %lld frames, %lld caught up, %lld repeated\n",
					(long long)_recordFrames, (long long)_recordCaughtUp, (long long)_recordRepeated);
			if (_recordSoundSeconds > 0 && _recordTotal > 0 && _recordFrames >= _recordTotal)	// all its bars: exactly
				WHAudioInputMovieStopped(_recordSoundHost + SecondsToHost(_recordSoundSeconds));
			else if (_recordRate > 0)
				WHAudioInputMovieStopped((_recordSoundHost ? _recordSoundHost : _recordStartHost) + SecondsToHost(double(_recordFrames) / _recordRate));
			_recordStartHost = 0;
			_recordSoundHost = 0;
			_recordSoundSeconds = 0;
		}
		{
			std::lock_guard<std::mutex>	lock(_mutex);
			_liveOrigin = ptOrigin;
			_modShown = bModShown;
			if (bModShown) {
				std::copy(std::begin(aModParam), std::end(aModParam), _modParam);
				std::copy(std::begin(aModGlobal), std::end(aModGlobal), _modGlobal);
				std::copy(std::begin(aModMaster), std::end(aModMaster), _modMaster);
				std::copy(std::begin(aModAmp), std::end(aModAmp), _modAmp);
				_modHue = fModHue;
			}
			std::copy(std::begin(aOscOut), std::end(aOscOut), _oscOut);
			std::copy(std::begin(aOscFreq), std::end(aOscFreq), _oscFreq);
			std::copy(std::begin(aXMasterOut), std::end(aXMasterOut), _xMasterOut);
			std::copy(std::begin(aXMasterFreq), std::end(aXMasterFreq), _xMasterFreq);
			std::copy(std::begin(aXGlobalOut), std::end(aXGlobalOut), _xGlobalOut);
			std::copy(std::begin(aXGlobalFreq), std::end(aXGlobalFreq), _xGlobalFreq);
			_xHueOut = fXHueOut;
			_xHueFreq = fXHueFreq;
			std::copy(std::begin(aXMasterAmp), std::end(aXMasterAmp), _xMasterAmp);
			std::copy(std::begin(aXGlobalAmp), std::end(aXGlobalAmp), _xGlobalAmp);
			_xHueAmp = fXHueAmp;
			_liveMovie = movieState;
			_liveTarget = whorld::SizeF{float(w / scale), float(h / scale)};
			_statRenderSum += ms;
			_aqCpuSum += std::max(0.0, ms - fGpuWaitMs);
			_aqRenderFrames++;
			_statFrames++;
			_statRings = nRings;
		}
		if (movieState.nIOState != _lastMovieIO) {	// tell the main thread (the movie bar), once movieState shows it
			_lastMovieIO = movieState.nIOState;
			__weak WHEngine	*weakSelf = self;
			dispatch_async(dispatch_get_main_queue(), ^{
				WHEngine	*strong = weakSelf;
				if (strong.movieStateHandler)
					strong.movieStateHandler();
			});
		}
		// Core Graphics: hand the frame to the next refresh (presentFrame)
		if (!bMetal)
			_handoff->Put(image, scale);
		auto	tSyphon = std::chrono::steady_clock::now();
		double	fSyphonWaitMs = [self drawSyphonFrameForWidth:w height:h scale:scale metal:bMetal];
		double	fSyphonMs = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - tSyphon).count();
		{	// part of what a frame costs, for automatic quality
			std::lock_guard<std::mutex>	lock(_mutex);
			_aqCpuSum += std::max(0.0, fSyphonMs - fSyphonWaitMs);
		}
	}
}

// Any thread: the Syphon server, if on, and its fixed size (0: none)
- (WHSyphon *)syphonServerWidth:(int *)pWidth height:(int *)pHeight
{
	std::lock_guard<std::mutex>	lock(_syphonMutex);
	*pWidth = _syphonWidth;
	*pHeight = _syphonHeight;
	return _syphon;
}

- (void)releaseSyphonSurfaces
{
	for (Surface& s : _syphonSurfaces) {
		s.renderer.reset();
		CFRelease(s.surface);
	}
	_syphonSurfaces.clear();
}

// Render thread, after the live frame: Syphon's fixed size. The same frame
// again (DrawAtSize doesn't advance), into a pool of its own, drawn as if
// the view were the fixed size divided by a scale that fits the view's
// picture in it, much as a Retina display draws a window's DIPs. Returns
// the milliseconds spent waiting for the GPU, not working.
- (double)drawSyphonFrameForWidth:(int)w height:(int)h scale:(double)scale metal:(bool)bMetal
{
	int		fw, fh;
	WHSyphon	*syphon = [self syphonServerWidth:&fw height:&fh];
	if (!syphon || fw <= 0 || fh <= 0) {	// off, or the output's own size
		if (!_syphonSurfaces.empty() || _syphonMetal) {
			_syphonMetal.reset();
			[self releaseSyphonSurfaces];
		}
		return 0;
	}
	if (!syphon.hasClients)
		return 0;	// nobody receiving: don't draw
	double	fViewW = w / scale, fViewH = h / scale;	// the view in DIPs
	double	fScale = std::min(fw / fViewW, fh / fViewH);
	if (fw != _syphonSurfWidth || fh != _syphonSurfHeight || fScale != _syphonSurfScale
	|| bMetal != _syphonUsingMetal) {
		_syphonMetal.reset();
		[self releaseSyphonSurfaces];
		_syphonSurfWidth = fw;
		_syphonSurfHeight = fh;
		_syphonSurfScale = fScale;
		_syphonUsingMetal = bMetal;
	}
	if (bMetal && !_syphonMetal) {
		_syphonMetal = std::make_unique<whorld::MetalRenderer>(fw, fh, fScale, 0);	// coverage mode, as live
		if (!_syphonMetal->IsValid()) {
			_syphonMetal.reset();
			return 0;
		}
	}
	// drawing, and up to three waiting for Syphon's copy
	Surface	*pSurf = [self freeSurfaceIn:_syphonSurfaces width:fw height:fh max:4];
	if (!pSurf)
		return 0;
	IOSurfaceRef	image = pSurf->surface;
	IOSurfaceIncrementUseCount(image);	// claimed until published
	CFRetain(image);
	double	fWaitMs = 0;
	whorld::SizeF	szTarget{float(fw / fScale), float(fh / fScale)};
	if (bMetal) {
		_syphonMetal->SetTargetSurface(image);
		_syphonMetal->SetTolerance([self effectiveCurveTolerance]);
		_syphonMetal->SetAntialiasingAllowed(!_aqAaOff);
		_syphonMetal->BeginFrame();
		_engine->DrawAtSize(*_syphonMetal, szTarget);
		[self drawBlackout:*_syphonMetal width:szTarget.width height:szTarget.height];
		std::shared_ptr<WHHandoff>	handoff = _handoff;
		_syphonMetal->EndFrame([syphon, image, handoff](bool bOk, double fGpuMs) {
			{	// with the live frame's, for automatic quality
				std::lock_guard<std::mutex>	lock(handoff->m);
				handoff->aqGpuSum += fGpuMs;
			}
			if (bOk)
				[syphon publishSurface:image];	// claims it again for the copy
			WHHandoff::Release(image);
		});
		_syphonMetal->SetTargetSurface(nullptr);
		fWaitMs = _syphonMetal->GetStats().fWaitMs;
	} else {
		if (!pSurf->renderer) {
			pSurf->renderer = std::make_unique<whorld::CGBitmapRenderer>(
				static_cast<uint8_t *>(IOSurfaceGetBaseAddress(image)), fw, fh,
				IOSurfaceGetBytesPerRow(image), fScale);
			pSurf->renderer->SetDeferred(true);
		}
		IOSurfaceLock(image, 0, nullptr);
		pSurf->renderer->SetTolerance([self effectiveCurveTolerance]);
		pSurf->renderer->SetAntialiasingAllowed(!_aqAaOff);
		pSurf->renderer->BeginFrame();
		_engine->DrawAtSize(*pSurf->renderer, szTarget);
		[self drawBlackout:*pSurf->renderer width:szTarget.width height:szTarget.height];
		pSurf->renderer->EndFrame();
		IOSurfaceUnlock(image, 0, nullptr);
		[syphon publishSurface:image];
		WHHandoff::Release(image);
	}
	return fWaitMs;
}

// Main thread
- (void)setSyphonEnabled:(BOOL)enabled width:(NSInteger)width height:(NSInteger)height
{
	int		fw = 0, fh = 0;
	if (width > 0 && height > 0) {	// keep it to what Metal can draw into
		fw = int(std::clamp<NSInteger>(width, 16, 16384));
		fh = int(std::clamp<NSInteger>(height, 16, 16384));
	}
	WHSyphon	*made = nil, *old = nil;
	if (enabled && !self.syphonRunning) {
		made = [[WHSyphon alloc] initWithName:@""];	// clients list it by the app's name
		if (!made)
			NSLog(@"Whorld: can't start the Syphon server");
	}
	{
		std::lock_guard<std::mutex>	lock(_syphonMutex);
		if (!enabled) {
			old = _syphon;
			_syphon = nil;
		} else if (made) {
			_syphon = made;
		}
		_syphonWidth = fw;
		_syphonHeight = fh;
	}
	[old stop];
}

- (BOOL)syphonRunning
{
	std::lock_guard<std::mutex>	lock(_syphonMutex);
	return _syphon != nil;
}

- (BOOL)syphonHasClients
{
	int		fw, fh;
	WHSyphon	*syphon = [self syphonServerWidth:&fw height:&fh];
	return syphon.hasClients;
}

// Render thread: a surface of the current size nothing is using, creating
// one if needed (at most six).
- (Surface *)freeSurface
{
	// shown, two waiting, and up to three in flight
	return [self freeSurfaceIn:_surfaces width:_surfWidth height:_surfHeight max:6];
}

- (Surface *)freeSurfaceIn:(std::vector<Surface> &)pool width:(int)width height:(int)height max:(size_t)nMax
{
	for (Surface& s : pool) {
		if (!IOSurfaceIsInUse(s.surface))	// see WHHandoff
			return &s;
	}
	if (pool.size() >= nMax)
		return nullptr;
	NSDictionary	*props = @{
		(id)kIOSurfaceWidth: @(width),
		(id)kIOSurfaceHeight: @(height),
		(id)kIOSurfaceBytesPerElement: @4,
		(id)kIOSurfacePixelFormat: @((uint32_t)'BGRA'),
	};
	IOSurfaceRef	surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
	if (!surface)
		return nullptr;
	// tag the pixels as sRGB, matching the renderer's color space
	CGColorSpaceRef	space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CFDataRef	icc = CGColorSpaceCopyICCData(space);
	if (icc) {
		IOSurfaceSetValue(surface, kIOSurfaceColorSpace, icc);
		CFRelease(icc);
	}
	CGColorSpaceRelease(space);
	Surface	s;
	s.surface = surface;	// the Core Graphics renderer is made when first needed
	pool.push_back(std::move(s));
	return &pool.back();
}

- (void)releaseSurfaces
{
	for (Surface& s : _surfaces) {
		s.renderer.reset();
		CFRelease(s.surface);
	}
	_surfaces.clear();
}

// The thread display links run on (WHRenderView). Frames are shown from
// here, not the main thread: a SwiftUI update of the panels (every MIDI
// controller message, for one) can hold the main thread for 100 ms, and
// every refresh it held would have shown no new frame.
+ (NSRunLoop *)presenterRunLoop
{
	static NSRunLoop	*runLoop;
	static dispatch_once_t	once;
	dispatch_once(&once, ^{
		dispatch_semaphore_t	ready = dispatch_semaphore_create(0);
		NSThread	*thread = [[NSThread alloc] initWithBlock:^{
			runLoop = NSRunLoop.currentRunLoop;
			[runLoop addPort:[NSMachPort port] forMode:NSDefaultRunLoopMode];	// keeps it running
			dispatch_semaphore_signal(ready);
			for (;;) {
				@autoreleasepool {
					[runLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantFuture];
				}
			}
		}];
		thread.name = @"Whorld present";
		thread.qualityOfService = NSQualityOfServiceUserInteractive;
		[thread start];
		dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
	});
	return runLoop;
}

// Presenter thread (presenterRunLoop), once per refresh: shows the oldest
// finished frame, if any, and once a second posts the statistics to the
// main thread. The frame and statistics state here is this thread's alone.
- (void)presentFrame
{
	double	scale;
	IOSurfaceRef	image = _handoff->Take(scale);
	if (image) {
		CALayer	*layer = _layer;
		if (layer) {
			[CATransaction begin];
			[CATransaction setDisableActions:YES];
			layer.contents = (__bridge id)image;
			layer.contentsScale = scale;
			[CATransaction commit];
		}
		int		fw, fh;
		WHSyphon	*syphon = [self syphonServerWidth:&fw height:&fh];
		if (syphon && !fw && syphon.hasClients)	// Syphon at the output's own size: this frame
			[syphon publishSurface:image];
		if (_shownImage)	// replaced on the layer: free for reuse once the window server lets go
			WHHandoff::Release(_shownImage);
		_shownImage = image;
		_deliveredFrames++;
		_presented = YES;
	} else if (_presented) {
		_missed++;	// still drawing (not counted before the first frame)
		_lastMissAt = CACurrentMediaTime();
	}
	CFTimeInterval	now = CACurrentMediaTime();
	[self autoQualityRefresh:!image && _presented now:now];
	if (now - _statStart >= 1) {
		double	sum;
		int		n;
		size_t	rings;
		int		rate;
		{
			std::lock_guard<std::mutex>	lock(_mutex);
			sum = _statRenderSum;
			n = _statFrames;
			rings = _statRings;
			rate = _reqRate;
			_statRenderSum = 0;
			_statFrames = 0;
		}
		double	gpuSum;
		int		gpuN;
		{
			std::lock_guard<std::mutex>	lock(_handoff->m);
			gpuSum = _handoff->gpuSum;
			gpuN = _handoff->gpuFrames;
			_handoff->gpuSum = 0;
			_handoff->gpuFrames = 0;
		}
		// WHORLD_STATS=1: where frames went, for diagnosing missed refreshes
		static const bool	bLog = getenv("WHORLD_STATS") != nullptr;
		int	nDone = _handoff->nDone.exchange(0), nDropped = _handoff->nDropped.exchange(0);
		int	nNoSurface = _handoff->nNoSurface.exchange(0);
		double	gpuMs = gpuN ? gpuSum / gpuN : 0;
		double	fps = _deliveredFrames / (now - _statStart);
		double	renderMs = n ? sum / n : 0;
		NSInteger	missed = _missed, skipped = _skips.Take();
		bool	bMetal = _handoff->metalActive;
		_missed = 0;
		_deliveredFrames = 0;
		_statStart = now;
		__weak WHEngine	*weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			WHEngine	*strong = weakSelf;
			if (!strong)
				return;
			if (bLog)
				NSLog(@"frames finished %d, dropped unseen %d, skipped for want of a surface %d", nDone, nDropped, nNoSurface);
			strong->_gpuMs = gpuMs;
			strong->_rendererName = bMetal ? @"Metal" : @"Core Graphics";
			strong->_fps = fps;
			strong->_renderMs = renderMs;
			strong->_ringCount = (NSInteger)rings;
			strong->_refreshRate = rate;
			strong->_missedFrames = missed;
			strong->_skippedRefreshes = skipped;
			if (strong->_statsHandler)
				strong->_statsHandler();
		});
	}
}

- (double)framesPerSecond { return _fps; }
- (double)renderMilliseconds { return _renderMs; }
- (double)gpuMilliseconds { return _gpuMs; }
- (NSString *)rendererName { return _rendererName; }
+ (BOOL)metalAvailable { return whorld::MetalRenderer::IsCoverageModeSupported(); }

- (BOOL)preferMetal
{
	std::lock_guard<std::mutex>	lock(_mutex);
	return _preferMetal;
}

- (void)setPreferMetal:(BOOL)prefer
{
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		_preferMetal = prefer;
	}
	if (prefer)
		_handoff->metalFailed = false;	// choosing Metal again retries it
}
- (NSInteger)ringCount { return _ringCount; }

#pragma mark - Modulation markers

- (WHModState *)sliderState
{
	// the values copied under the lock, the objects made after it: the
	// render thread takes the lock each frame, and this runs 30 times a
	// second (the performance review, 2026-11-27)
	constexpr int	nParams = whorld::WhorldBase::PARAM_COUNT, nMaster = whorld::WhorldBase::MASTER_COUNT;
	double	aParam[nParams], aGlobal[nParams], aAmp[nParams], aOscOut[nParams], aOscFreq[nParams], aMaster[nMaster];
	double	aXMO[nMaster], aXMF[nMaster], aXGO[nParams], aXGF[nParams], fXHO, fXHF;
	double	aXMA[nMaster], aXGA[nParams], fXHA;
	double	fHue = 0;
	bool	bMod;
	{
		std::lock_guard<std::mutex>	lock(_mutex);
		std::copy(std::begin(_xMasterOut), std::end(_xMasterOut), aXMO);
		std::copy(std::begin(_xMasterFreq), std::end(_xMasterFreq), aXMF);
		std::copy(std::begin(_xGlobalOut), std::end(_xGlobalOut), aXGO);
		std::copy(std::begin(_xGlobalFreq), std::end(_xGlobalFreq), aXGF);
		fXHO = _xHueOut;
		fXHF = _xHueFreq;
		std::copy(std::begin(_xMasterAmp), std::end(_xMasterAmp), aXMA);
		std::copy(std::begin(_xGlobalAmp), std::end(_xGlobalAmp), aXGA);
		fXHA = _xHueAmp;
		bMod = _modShown;
		for (int i = 0; i < nParams; i++) {
			aParam[i] = bMod ? _modParam[i] : 0;
			aGlobal[i] = bMod ? _modGlobal[i] : 0;
			aAmp[i] = bMod ? _modAmp[i] : 0;
			aOscOut[i] = _oscOut[i];
			aOscFreq[i] = _oscFreq[i];
		}
		if (bMod) {
			for (int i = 0; i < nMaster; i++)
				aMaster[i] = _modMaster[i];
			fHue = _modHue;
		}
	}
	NSMutableArray<NSNumber *>	*param = [NSMutableArray arrayWithCapacity:nParams], *global = [NSMutableArray arrayWithCapacity:nParams];
	NSMutableArray<NSNumber *>	*master = [NSMutableArray arrayWithCapacity:nMaster], *amp = [NSMutableArray arrayWithCapacity:nParams];
	NSMutableArray<NSNumber *>	*oscOut = [NSMutableArray arrayWithCapacity:nParams], *oscFreq = [NSMutableArray arrayWithCapacity:nParams];
	for (int i = 0; i < nParams; i++) {
		[param addObject:@(aParam[i])];
		[global addObject:@(aGlobal[i])];
		[amp addObject:@(aAmp[i])];
		[oscOut addObject:@(aOscOut[i])];
		[oscFreq addObject:@(aOscFreq[i])];
	}
	if (bMod) {
		for (int i = 0; i < nMaster; i++)
			[master addObject:@(aMaster[i])];
	}
	WHModState	*state = [[WHModState alloc] init];
	state.modulating = bMod;
	state.ampOffsets = amp;
	state.oscOutputs = oscOut;
	state.oscFreqs = oscFreq;
	state.paramOffsets = param;
	state.globalOffsets = global;
	state.masterValues = master;
	state.hueOffset = fHue;
	NSMutableArray<NSNumber *>	*xmo = [NSMutableArray arrayWithCapacity:nMaster], *xmf = [NSMutableArray arrayWithCapacity:nMaster];
	NSMutableArray<NSNumber *>	*xgo = [NSMutableArray arrayWithCapacity:nParams], *xgf = [NSMutableArray arrayWithCapacity:nParams];
	for (int i = 0; i < nMaster; i++) {
		[xmo addObject:@(aXMO[i])];
		[xmf addObject:@(aXMF[i])];
	}
	for (int i = 0; i < nParams; i++) {
		[xgo addObject:@(aXGO[i])];
		[xgf addObject:@(aXGF[i])];
	}
	state.masterOscOutputs = xmo;
	state.masterOscFreqs = xmf;
	state.globalOscOutputs = xgo;
	state.globalOscFreqs = xgf;
	state.hueOscOutput = fXHO;
	state.hueOscFreq = fXHF;
	NSMutableArray<NSNumber *>	*xma = [NSMutableArray arrayWithCapacity:nMaster], *xga = [NSMutableArray arrayWithCapacity:nParams];
	for (int i = 0; i < nMaster; i++)
		[xma addObject:@(aXMA[i])];
	for (int i = 0; i < nParams; i++)
		[xga addObject:@(aXGA[i])];
	state.masterOscAmps = xma;
	state.globalOscAmps = xga;
	state.hueOscAmp = fXHA;
	return state;
}

#pragma mark - Automatic quality

- (double)autoScaleFactor { return _aqScale; }

// Render thread: the tolerance to draw with
- (float)effectiveCurveTolerance
{
	float	fTol = self.curveTolerance;
	return self.autoQuality ? std::max(fTol, _aqTolerance.load()) : fTol;
}

- (NSString *)autoQualityStatus
{
	if (!self.autoQuality)
		return @"";
	float	fTol = _aqTolerance;
	double	fScale = _aqScale;
	double	fCap = _aqCapDrawn;
	bool	bTrim = fCap < HUGE_VAL;
	bool	bAaOff = _aqAaOff && _aqAntialias;
	if (!(fTol > 0) && fScale >= 1 && !bAaOff && !bTrim)
		return @"auto: as set";
	NSString	*s = fTol > 0 ? [NSString stringWithFormat:@"auto: curves %.1f px", fTol] : @"auto:";
	if (fScale < 1)
		s = [s stringByAppendingFormat:@"%@ scale %.0f%%", fTol > 0 ? @"," : @"", self.userRenderScale * fScale * 100];
	if (bAaOff)
		s = [s stringByAppendingFormat:@"%@ antialiasing off", (fTol > 0 || fScale < 1) ? @"," : @""];
	if (bTrim) {	// ring trimming: how many of the limit (or of the rings there were)
		int		nLimit = _aqRingLimit;
		NSString	*sOf = nLimit != INT_MAX ? [NSString stringWithFormat:@" of %d", nLimit] : @"";
		s = [s stringByAppendingFormat:@"%@ rings %.0f%@", (fTol > 0 || fScale < 1 || bAaOff) ? @"," : @"",
			std::ceil(fCap), sOf];
	}
	return s;
}

// Presenter thread, each refresh: AutoQuality decides (the engine library's
// AutoQuality.h), a few times a second at most; this gathers what it judges
// by and passes on what it says.
- (void)autoQualityRefresh:(bool)bMissed now:(CFTimeInterval)now
{
	if (!self.autoQuality) {
		_aq.Reset(now);
	} else {
		if (_aqPatchChanged.exchange(false))
			_aq.OnPatchChange();
		if (!_aq.OnRefresh(bMissed, now))
			return;
		whorld::AutoQuality::Load	load;
		{
			std::lock_guard<std::mutex>	lock(_mutex);
			load.fCpuMs = _aqRenderFrames ? _aqCpuSum / _aqRenderFrames : 0;	// the CPU's own work
			_aqCpuSum = 0;
			_aqRenderFrames = 0;
			load.nRate = _reqRate;
		}
		{
			std::lock_guard<std::mutex>	lock(_handoff->m);
			load.fGpuMs = _handoff->aqGpuFrames ? _handoff->aqGpuSum / _handoff->aqGpuFrames : 0;
			_handoff->aqGpuSum = 0;
			_handoff->aqGpuFrames = 0;
		}
		load.nRings = _aqRings;
		load.nRingLimit = _aqRingLimit;
		whorld::AutoQuality::Settings	set;
		set.fCurveTol = self.curveTolerance;
		set.fRenderScale = self.userRenderScale;
		set.bAntialias = _aqAntialias;
		set.bTrim = self.trimRings;
		set.nTrimOrder = int(self.trimOrder);
		set.fMinFrameRate = double(self.minFrameRate);
		_aq.Judge(now, set, load);
	}
	_aqTolerance = _aq.GetTolerance();
	_aqScale = _aq.GetScale();
	_aqAaOff = _aq.GetAntialiasOff();
	_aqCapRate = _aq.GetCapRate();
	_aqCapTarget = _aq.GetCap();
}

- (int)refreshRate { return _refreshRate; }
- (NSInteger)missedFrames { return _missedFrames; }
- (NSInteger)skippedRefreshes { return _skippedRefreshes; }

// Presenter thread, around each refresh's work
- (void)refreshAt:(CFTimeInterval)timestamp link:(const void *)link { _skips.OnRefresh(timestamp, link); }
- (void)refreshDone { _skips.OnDone(CACurrentMediaTime()); }

@end

#pragma mark - WHRenderView

@implementation WHRenderView {
	CADisplayLink	*_displayLink;
	NSInteger	_linkMaxRate;	// the frame rate limit the display link was given (presenter thread)
	NSTrackingArea	*_tracking;
	// for the display link on the presenter thread, which mustn't touch
	// AppKit: the drawable's pixel size and scale, kept current on the main
	// thread, and the layer
	std::mutex	_sizeMutex;
	int		_pixelWidth, _pixelHeight;
	double	_pixelScale;
	CALayer	*_ownLayer;
	BOOL	_cursorHidden;	// fullScreenOutput: this view has hidden the cursor
}

- (instancetype)initWithFrame:(NSRect)frame
{
	if ((self = [super initWithFrame:frame])) {
		_renderScale = 1;
		_smoothUpscaling = YES;
		self.wantsLayer = YES;
		self.layer.backgroundColor = NSColor.blackColor.CGColor;
		self.layer.contentsGravity = kCAGravityResize;
		self.layer.magnificationFilter = kCAFilterLinear;
		self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
		_ownLayer = self.layer;
		_pixelWidth = _pixelHeight = 0;
		_pixelScale = 1;
	}
	return self;
}

// Main thread: the pixel size frames are drawn at.
- (void)updateDrawableSize
{
	if (self.window)	// for image exports at full resolution
		_engine.viewScale = self.window.backingScaleFactor;
	double	scale = (self.window.backingScaleFactor ?: 1) * _renderScale;
	NSSize	size = self.bounds.size;
	std::lock_guard<std::mutex>	lock(_sizeMutex);
	_pixelWidth = (int)std::lround(size.width * scale);
	_pixelHeight = (int)std::lround(size.height * scale);
	_pixelScale = scale;
}

- (void)setFrameSize:(NSSize)size
{
	[super setFrameSize:size];
	[self updateDrawableSize];
}

- (void)viewDidChangeBackingProperties
{
	[super viewDidChangeBackingProperties];
	[self updateDrawableSize];
}

- (void)setRenderScale:(double)renderScale
{
	_renderScale = std::clamp(renderScale > 0 ? renderScale : 1, 0.25, 1.0);
	[self updateDrawableSize];
}

- (void)setSmoothUpscaling:(BOOL)smoothUpscaling
{
	_smoothUpscaling = smoothUpscaling;
	_ownLayer.magnificationFilter = smoothUpscaling ? kCAFilterLinear : kCAFilterNearest;
}

- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (void)setEngine:(WHEngine *)engine
{
	_engine = engine;
	[engine attachLayer:self.layer];
}

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	[_displayLink invalidate];
	_displayLink = nil;
	[self updateDrawableSize];
	if (_fullScreenOutput)	// hidden if the pointer is already over it; shown again on leaving the window
		[self setCursorHidden:self.window != nil && [self mouseIsInside]];
	NSPointerArray	*shown = [WHRenderView viewsInWindows];
	for (NSUInteger i = shown.count; i-- > 0; ) {	// out of the list (and nil entries dropped)
		void	*v = [shown pointerAtIndex:i];
		if (!v || v == (__bridge void *)self)
			[shown removePointerAtIndex:i];
	}
	if (self.window) {
		// A view entering a window shows the output (the workspace's middle,
		// the detached window, the full-screen window): it's where the
		// output just moved to.
		[shown addPointer:(__bridge void *)self];
		if (_engine)
			[_engine attachLayer:self.layer];
		// paced by this view's display, run on the presenter thread
		_displayLink = [self displayLinkWithTarget:self selector:@selector(displayLinkFired:)];
		_linkMaxRate = 0;	// a new link runs at the display's rate until the first callback
		[_displayLink addToRunLoop:[WHEngine presenterRunLoop] forMode:NSRunLoopCommonModes];
	} else if (_engine && _engine.attachedLayer == _ownLayer) {
		// Leaving its window while it has the output: the output goes back
		// to the view that last entered a window. Detaching, SwiftUI can put
		// the workspace's old picture back in its window for a moment, after
		// the detached window's picture has taken the output; it took the
		// output back, and kept it on leaving, so the detached picture froze
		// (the user's report, 2026-11-22).
		for (NSUInteger i = shown.count; i-- > 0; ) {
			WHRenderView	*v = (__bridge WHRenderView *)[shown pointerAtIndex:i];
			if (v.window && v.engine == _engine) {
				[_engine attachLayer:v.layer];
				break;
			}
		}
	}
}

/// The render views in windows, in the order they entered them (main thread)
+ (NSPointerArray *)viewsInWindows
{
	static NSPointerArray	*views = [NSPointerArray weakObjectsPointerArray];
	return views;
}

// Presenter thread: no AppKit here.
- (void)displayLinkFired:(CADisplayLink *)link
{
	// Only the view the engine draws for drives it: while the full-screen
	// window shows the picture, the hidden main window's view stays idle.
	WHEngine	*engine = _engine;
	if (!engine || engine.attachedLayer != _ownLayer)
		return;
	NSInteger	maxRate = engine.maxFrameRate;
	if (maxRate != _linkMaxRate) {	// the frame rate setting changed: takes effect from the next refresh
		_linkMaxRate = maxRate;
		link.preferredFrameRateRange = maxRate > 0
			? CAFrameRateRangeMake(maxRate, maxRate, maxRate) : CAFrameRateRangeDefault;
	}
	int		w, h;
	double	scale;
	{
		std::lock_guard<std::mutex>	lock(_sizeMutex);
		w = _pixelWidth;
		h = _pixelHeight;
		scale = _pixelScale;
	}
	double	fAuto = engine.autoScaleFactor;	// automatic quality: fewer pixels, the same picture
	if (fAuto < 1 && w > 0 && h > 0) {
		w = std::max(1, (int)std::lround(w * fAuto));
		h = std::max(1, (int)std::lround(h * fAuto));
		scale *= fAuto;
	}
	CFTimeInterval	period = link.targetTimestamp - link.timestamp;
	int		rate = period > 0 ? (int)std::lround(1 / period) : 60;
	[engine refreshAt:link.timestamp link:(__bridge const void *)link];
	[engine presentFrame];
	[engine requestFrameWithPixelWidth:w height:h scale:scale refreshRate:rate];
	[engine refreshDone];
}

- (void)updateTrackingAreas
{
	[super updateTrackingAreas];
	if (_tracking)
		[self removeTrackingArea:_tracking];
	NSTrackingAreaOptions	opt = NSTrackingMouseMoved | NSTrackingInVisibleRect;
	if (_fullScreenOutput)
		opt |= NSTrackingActiveAlways | NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate;
	else
		opt |= NSTrackingActiveInKeyWindow;
	_tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:opt owner:self userInfo:nil];
	[self addTrackingArea:_tracking];
}

// fullScreenOutput: ported from RenderWnd.cpp CRenderWnd::OnSetCursor, which
// loads a null cursor over the full-screen render window
- (void)setCursorHidden:(BOOL)hide
{
	if (hide == _cursorHidden)
		return;
	_cursorHidden = hide;
	if (hide)
		[NSCursor hide];	// counted: each hide is matched by one unhide
	else
		[NSCursor unhide];
}

- (BOOL)mouseIsInside	// in screen coordinates, so it's right whichever display the pointer is on
{
	if (!self.window)
		return NO;
	NSRect	r = [self.window convertRectToScreen:[self convertRect:self.bounds toView:nil]];
	return NSMouseInRect(NSEvent.mouseLocation, r, NO);
}

- (void)mouseEntered:(NSEvent *)event
{
	if (_fullScreenOutput)
		[self setCursorHidden:YES];
}

- (void)mouseExited:(NSEvent *)event
{
	if (_fullScreenOutput)
		[self setCursorHidden:NO];
}

// cursor updates can also come as the pointer leaves: decide by where it is
- (void)cursorUpdate:(NSEvent *)event
{
	if (_fullScreenOutput)
		[self setCursorHidden:[self mouseIsInside]];
	else
		[super cursorUpdate:event];
}

- (void)reportMouse:(NSEvent *)event
{
	NSPoint	pt = [self convertPoint:event.locationInWindow fromView:nil];
	NSSize	size = self.bounds.size;
	if (size.width <= 0 || size.height <= 0)
		return;
	// view y points up; the engine's normalized y points down
	[_engine setCursorPosition:CGPointMake(pt.x / size.width, 1 - pt.y / size.height)];
}

- (void)scrollWheel:(NSEvent *)event
{
	if (!_wheelHandler)
		return;
	// a mouse wheel reports lines (about one per notch); a trackpad reports
	// points, so treat 10 points as a notch
	BOOL	shift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
	// macOS turns Shift + wheel into horizontal scrolling
	double	delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : (shift ? event.scrollingDeltaX : 0);
	double	notches = event.hasPreciseScrollingDeltas ? delta / 10 : delta;
	if (notches != 0)
		_wheelHandler(notches, shift, event.momentumPhase != NSEventPhaseNone, event.directionInvertedFromDevice, event.hasPreciseScrollingDeltas);
}

- (void)mouseMoved:(NSEvent *)event
{
	if (_fullScreenOutput)
		[self setCursorHidden:YES];	// moves come only while it's over the view
	[self reportMouse:event];
}
- (void)mouseDragged:(NSEvent *)event { [self reportMouse:event]; }

// Only the full-screen picture takes the first click (the panels are in
// use on another display); in a window, the first click only brings the
// window forward (the user's request, 2026-12-09)
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return _mouseButtonHandler != nil && _fullScreenOutput; }

- (void)mouseDown:(NSEvent *)event
{
	if (_doubleClickHandler && event.clickCount == 2) {
		_doubleClickHandler();
		return;
	}
	[self reportMouse:event];
	if (_mouseButtonHandler)
		_mouseButtonHandler(YES);
	else
		[super mouseDown:event];
}

- (void)rightMouseDown:(NSEvent *)event
{
	if (_secondaryClickHandler && _secondaryClickHandler())
		return;
	[super rightMouseDown:event];
}

- (void)mouseUp:(NSEvent *)event
{
	[self reportMouse:event];
	if (_mouseButtonHandler)
		_mouseButtonHandler(NO);
	else
		[super mouseUp:event];
}

@end
