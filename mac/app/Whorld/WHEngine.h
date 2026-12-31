// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Objective-C interface to the C++ engine, for Swift. No C++ here.

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Origin motion types (WhorldBase OM_*)
typedef NS_ENUM(NSInteger, WHOriginMotion) {
	WHOriginMotionPark = 0,
	WHOriginMotionDrag = 1,
	WHOriginMotionRandom = 2,
};

// Parameter property columns (WhorldBase PARAM_PROP_*)
typedef NS_ENUM(NSInteger, WHParamProperty) {
	WHParamPropertyVal = 0,
	WHParamPropertyWave = 1,
	WHParamPropertyAmp = 2,
	WHParamPropertyFreq = 3,
	WHParamPropertyPW = 4,
	WHParamPropertyGlobal = 5,
	// the app's alone (2026-12-08): an oscillator's on/off as a control's
	// column in the menus (ControlCatalog); a switch target underneath
	WHParamPropertyOscOn = 100,
};

// Whose extra oscillator (Mac addition, 2026-12-08; whorld::Patch::OSC_*):
// a master property's (index: the property), a global's (index: its
// parameter) or Hue's (index 0)
typedef NS_ENUM(NSInteger, WHOscOwner) {
	WHOscOwnerMaster = 0,
	WHOscOwnerGlobal = 1,
	WHOscOwnerHue = 2,
	WHOscOwnerParam = 3,	// a parameter's own oscillator: only oscOff / setOscOff
};

// whorld::ControlInfo: how a pane row's slider and edit box behave.
typedef struct {
	int		rangeMin;		// slider position range
	int		rangeMax;
	int		defaultPos;		// slider default position
	int		pageSize;
	double	editScale;		// the edit box shows value / editScale
	int		editPrecision;	// digits after the point, or -1 for %g
	double	editMin;		// typed values are clamped to this range
	double	editMax;
	BOOL	editClamp;		// if YES
	double	spinDelta;		// stepper increment in value units (0: none)
} WHControlInfo;

/// Bend's glideBeats for a swipe while an arrow's push glides (bendTarget; whorld::Bender::kKeepGlide)
static const double WHBendKeepGlide = -1;

// The pane control math (whorld::Controls), for building the panels.
@interface WHControls : NSObject
@property (class, readonly) NSInteger paramCount;
@property (class, readonly) NSInteger masterCount;
@property (class, readonly) NSInteger globalCount;
@property (class, readonly) NSInteger waveformCount;
+ (NSString *)paramName:(NSInteger)iParam;
+ (NSString *)masterName:(NSInteger)iProp;
+ (NSString *)waveformName:(NSInteger)iWave;
+ (NSString *)mainName:(NSInteger)iProp;
+ (NSString *)paramPropertyName:(NSInteger)iProp;
// normalized 0..1 master slider math (CMasterRowDlg::Norm / Denorm)
+ (double)masterNorm01:(NSInteger)iProp value:(double)value;
+ (double)masterDenorm01:(NSInteger)iProp value:(double)value;
+ (NSInteger)paramForGlobal:(NSInteger)iGlobal;	// global row to parameter index
// column: 0 Val, 1 Amp, 2 Freq, 3 PW (Controls::COL_*)
+ (WHControlInfo)paramControl:(NSInteger)iParam column:(NSInteger)column;
+ (WHControlInfo)globalControl:(NSInteger)iParam;
+ (WHControlInfo)masterControl:(NSInteger)iProp;
+ (double)paramPosition:(NSInteger)iParam value:(double)value;
+ (double)paramValue:(NSInteger)iParam position:(double)position;
+ (double)globalPosition:(NSInteger)iParam value:(double)value;
+ (double)globalValue:(NSInteger)iParam position:(double)position;
+ (double)masterPosition:(NSInteger)iProp value:(double)value;
+ (double)masterValue:(NSInteger)iProp position:(double)position;
// a new patch's values (CPatch::SetDefaults): what right-clicking a control restores
+ (double)paramDefault:(NSInteger)iParam column:(NSInteger)column;	// column as paramControl:
+ (double)masterDefault:(NSInteger)iProp;
+ (NSString *)format:(double)value control:(WHControlInfo)control;
+ (double)parse:(NSString *)text control:(WHControlInfo)control;
+ (NSString *)formatMaster:(NSInteger)iProp value:(double)value;
+ (double)parseMaster:(NSInteger)iProp text:(NSString *)text;
// spin button: returns the new value, or the same value if clamped unchanged
+ (double)spin:(double)value control:(WHControlInfo)control direction:(NSInteger)direction;
+ (NSString *)upstreamBaseline;	// Windows Whorld version this port follows
@end

// Movie state for the movie bar (WhorldEngine::MovieState)
typedef NS_ENUM(NSInteger, WHMovieIO) {
	WHMovieIOClosed = -1,
	WHMovieIOReading = 0,
	WHMovieIOWriting = 1,
};
typedef struct {
	WHMovieIO	io;
	int64_t		frameCount;	// frames in the movie being played
	int64_t		frame;		// next frame to read, or frames written
	float		frameRate;
	BOOL		paused;		// playback paused
						// Here, not last: as in WHMappingData below, tail padding made
						// SwiftUI crash, comparing the Record button's closure at launch
						// (fixed by this order, 2026-12-31)
	CGSize		frameSize;	// the movie's frame size, in DIPs
} WHMovieState;

// Image export flags (WhorldBase EF_*)
typedef NS_OPTIONS(uint32_t, WHExportFlags) {
	WHExportUseViewSize = 0x01,
	WHExportFitWidth = 0x02,
	WHExportFitHeight = 0x04,
};

// One MIDI mapping (whorld::Mapping), for Swift.
typedef struct {
	int		event;		// channel voice message index (MappingBase EVENT_*)
	int		channel;	// 0..15
	int		control;	// note or controller number, 0..127
	int		target;		// MappingBase TARGET_*
	int		prop;		// parameter property, for parameter targets
	int		toggle;		// Mac addition: a switch flips on each press (else follows the input).
						// Here, not last (after the doubles, it left the struct 4 bytes of
						// tail padding, and SwiftUI crashed comparing the MIDI Mapping
						// panel's rows; reproduced and fixed by this order, 2026-11-26)
	double	start;		// range start, percent
	double	end;		// range end, percent
} WHMappingData;

// Mapping metadata (whorld::MappingBase).
@interface WHMappingInfo : NSObject
@property (class, readonly) NSInteger eventCount;
@property (class, readonly) NSInteger targetCount;
@property (class, readonly) NSInteger paramTargetCount;	// targets below this have a property
@property (class, readonly) NSInteger masterTargetCount;
+ (NSString *)eventName:(NSInteger)iEvent;
+ (NSString *)targetName:(NSInteger)iTarget;
+ (BOOL)targetHasProperty:(NSInteger)iTarget;
// a target's tag, as playlists store it (e.g. "RingSpacing", "Speed", "OriginX")
+ (NSString *)targetTag:(NSInteger)iTarget;
+ (NSInteger)targetForTag:(NSString *)tag;	// -1 if none
+ (BOOL)targetIsRange:(NSInteger)iTarget;	// a continuous or multiple-choice value (not a switch or action)
+ (BOOL)targetIsSwitch:(NSInteger)iTarget;	// on or off (a Toggle mapping can flip it)
// the extra oscillators' targets (Mac addition, 2026-12-08), last of all:
// from oscTargetFirst on, each with Wave, Amp, Freq and PW as its property
@property (class, readonly) NSInteger oscTargetFirst;
+ (NSInteger)oscTarget:(WHOscOwner)owner index:(NSInteger)index;	// -1 if none
// the oscillator a target moves: its owner (WHOscOwner), or -1; and index
+ (NSInteger)oscOwnerOfTarget:(NSInteger)target index:(NSInteger *)index;
// an oscillator's on/off switch target (2026-12-08; owner WHOscOwnerParam
// for a parameter's own), -1 if none; and the inverse, -1 if not one
+ (NSInteger)oscSwitchTarget:(WHOscOwner)owner index:(NSInteger)index;
+ (NSInteger)oscSwitchOwnerOfTarget:(NSInteger)target index:(NSInteger *)index;
// the Amplitude a full MIDI knob gives (half the control's slider travel)
+ (double)oscAmplitudeMax:(WHOscOwner)owner index:(NSInteger)index;
+ (WHMappingData)defaultMapping;
// MIDI learn: strip the data from an incoming message and set the mapping's
// event, channel and control from it (CMappingBar::OnMidiEvent). Returns NO
// if the message isn't a channel voice message.
+ (BOOL)learn:(uint32_t)message into:(WHMappingData *)mapping;
@end

// Owns the engine and its render thread. The main thread holds the document
// (the current patch) and sends changes to the render thread as commands,
// as CWhorldDoc does through CWhorldThread on Windows. Call from the main
// thread only.
/// A modulation routing row (whorld::ModRow; AUDIO_PLAN.md). Source and
/// action are tags (ModulationDef.h); target and prop as in WHMappingInfo.
@interface WHModRow : NSObject
@property (nonatomic) BOOL on;
@property (nonatomic, copy) NSString *source;
@property (nonatomic, copy, nullable) NSString *action;	// fires this instead of moving a control
@property (nonatomic) NSInteger target;
@property (nonatomic) NSInteger prop;
@property (nonatomic) double amount;	// -1 to 1, of the target's slider travel
@property (nonatomic) NSInteger curve;	// ModRow::CURVE_*
@property (nonatomic) BOOL centered;
@property (nonatomic) double attack;	// seconds
@property (nonatomic) double releaseTime;	// seconds
@property (nonatomic) double threshold;
@property (nonatomic) double offset;	// seconds, -0.3 to 0.3: beat-based sources early (-) or late; hits only late
@property (nonatomic) double lfoBeats;	// the Beat LFO: beats per cycle
@property (nonatomic) NSInteger lfoShape;	// ModRow::LFO_*
@property (nonatomic) double lfoPhase;	// 0 to 1: where in the cycle the one falls
// the sources and actions (ModulationDef.h), as tags, in menu order
@property (class, readonly) NSArray<NSString *> *sourceTags;
@property (class, readonly) NSArray<NSString *> *actionTags;
+ (NSString *)sourceName:(NSString *)tag;
+ (NSString *)actionName:(NSString *)tag;
+ (BOOL)isTriggerSource:(NSString *)tag;
/// Beat, Bar ... 32-Bar, the Beat LFO, Beats: Tempo Modulation's (2026-12-17)
+ (BOOL)isTempoSource:(NSString *)tag;
/// whether a modulation can move this mapping target and column
+ (BOOL)isModulatableTarget:(NSInteger)target prop:(NSInteger)prop;
@end

/// What audio modulation and the oscillators do to the controls this frame
/// (WHEngine sliderState)
@interface WHModState : NSObject
@property (nonatomic) BOOL modulating;	// some modulation row moves a control (the offsets are all 0 otherwise)
@property (nonatomic, copy) NSArray<NSNumber *> *paramOffsets;	// per parameter, the Val column
@property (nonatomic, copy) NSArray<NSNumber *> *ampOffsets;	// per parameter, added to Amplitude (value units)
@property (nonatomic, copy) NSArray<NSNumber *> *oscOutputs;	// per parameter, the oscillator's output, -1 to 1
@property (nonatomic, copy) NSArray<NSNumber *> *oscFreqs;	// per parameter, the oscillator's frequency in Hz
@property (nonatomic, copy) NSArray<NSNumber *> *globalOffsets;	// per parameter, the Global column
@property (nonatomic, copy) NSArray<NSNumber *> *masterValues;	// per master property, effective
@property (nonatomic) double hueOffset;	// degrees
// the extra oscillators (2026-12-08): outputs (-1 to 1) and frequencies
@property (nonatomic, copy) NSArray<NSNumber *> *masterOscOutputs;	// per master property
@property (nonatomic, copy) NSArray<NSNumber *> *masterOscFreqs;
@property (nonatomic, copy) NSArray<NSNumber *> *globalOscOutputs;	// per parameter (globals' only)
@property (nonatomic, copy) NSArray<NSNumber *> *globalOscFreqs;
@property (nonatomic) double hueOscOutput;
@property (nonatomic) double hueOscFreq;
// their amplitudes as they swing: the patch's plus modulation's
@property (nonatomic, copy) NSArray<NSNumber *> *masterOscAmps;
@property (nonatomic, copy) NSArray<NSNumber *> *globalOscAmps;
@property (nonatomic) double hueOscAmp;
@end

/// A parameter's oscillator locked to the beat (whorld::ModSync)
@interface WHModSync : NSObject
@property (nonatomic) BOOL on;
@property (nonatomic) NSInteger param;	// a parameter index
@property (nonatomic) double beats;		// beats per cycle
@property (nonatomic) double phase;		// 0 to 1: where in the cycle the one falls
@property (nonatomic) double offset;	// seconds, -0.3 to 0.3: early (-) or late
@end

/// Audio-reactive video export settings (whorld::AudioVideoOptions; 9.9)
@interface WHAudioVideoOptions : NSObject
@property (nonatomic) NSInteger codec;	// VideoWriter::Codec
@property (nonatomic) int width;		// pixels
@property (nonatomic) int height;
@property (nonatomic) double frameRate;
@property (nonatomic) double start;		// seconds into the audio
@property (nonatomic) double duration;	// seconds; -1: to the end
@property (nonatomic) double preroll;	// seconds the patch runs before the video starts
@property (nonatomic) double tempo;		// BPM; 0: the beat tracker's
@property (nonatomic) double downbeat;	// seconds into the audio, the one; -1: none
// the analysis, as the audio input's
@property (nonatomic) double gainDb;
@property (nonatomic) double rangeDb;
@property (nonatomic) BOOL autoLevel;
@property (nonatomic) double hitThreshold;
// modulation
@property (nonatomic, copy) NSArray<WHModRow *> *rows;
@property (nonatomic, copy) NSArray<WHModSync *> *syncs;
@property (nonatomic) BOOL audioOn;		// Audio and Tempo Modulation (2026-12-17)
@property (nonatomic) BOOL tempoOn;
@property (nonatomic) double audioDepth;
@property (nonatomic) double tempoDepth;
@property (nonatomic) NSInteger playlistIndex;	// where Next and Previous Patch start; -1: none
@end

// The document as it stood (Mac addition, for Undo Play Patch): the patch,
// its reset point, its file and whether it was edited. Opaque.
@interface WHDocumentState : NSObject
@end

@interface WHEngine : NSObject

// Document
- (void)newPatch;
- (BOOL)openPatchAtPath:(NSString *)path error:(NSError **)error;
@property (nonatomic, readonly, nullable) NSString *patchPath;
// The patch's author (Mac addition: the patch file's Author line), "" if not
// known. Setting it makes it one line and marks the patch edited.
@property (nonatomic, copy) NSString *patchAuthor;
// A patch file's author without opening it (the playlist's Author column):
// "" if it has none, nil if the file can't be read
+ (nullable NSString *)authorOfPatchAtPath:(NSString *)path;
// Writes the document, with the live origin from the render thread, as
// CWhorldDoc::OnSaveDocument does. Clears `modified` on success.
- (BOOL)savePatchToPath:(NSString *)path error:(NSError **)error;
// YES after any change since the last new, open or save.
@property (nonatomic) BOOL modified;
// The document as it stands, with the live origin (as a save takes it),
// and back (Mac additions: Undo Play Patch). Restoring sends the patch to
// the render thread as playing one does.
- (WHDocumentState *)documentState;
- (void)restoreDocumentState:(WHDocumentState *)state;
// File > Revert to Saved (Mac addition): the document goes back to the
// patch as it was loaded or last saved (what loadedParamValue reads), whole,
// and is no longer edited. The file isn't read again.
- (void)revertPatch;

// Parameters, master and main properties of the document. Setters update
// the document and send the change to the render thread.
- (double)paramValue:(NSInteger)iParam property:(WHParamProperty)property;
// the patch as it was loaded (opened, played from the playlist, or new) or
// last saved; other edits don't change it (Mac addition: what right-clicking
// a control, or a two-finger tap with a key-map key held, restores)
- (double)loadedParamValue:(NSInteger)iParam property:(WHParamProperty)property;
- (double)loadedMasterValue:(NSInteger)iProp;
@property (nonatomic, readonly) double loadedHue;
@property (nonatomic, readonly) CGPoint loadedOrigin;
- (void)setParamValue:(double)value param:(NSInteger)iParam property:(WHParamProperty)property;
- (double)masterValue:(NSInteger)iProp;
- (void)setMasterValue:(double)value prop:(NSInteger)iProp;
// The master properties', globals' and Hue's oscillators (Mac addition,
// 2026-12-08): property Wave, Amp, Freq or PW, as a parameter's
- (double)oscValue:(WHOscOwner)owner index:(NSInteger)index property:(WHParamProperty)property;
- (double)loadedOscValue:(WHOscOwner)owner index:(NSInteger)index property:(WHParamProperty)property;
- (void)setOscValue:(double)value owner:(WHOscOwner)owner index:(NSInteger)index property:(WHParamProperty)property;
// an oscillator switched off (the click on its row's wave, 2026-12-08): it
// keeps running but moves nothing, its settings kept; saved in the patch
- (BOOL)oscOff:(WHOscOwner)owner index:(NSInteger)index;
- (void)setOscOff:(BOOL)off owner:(WHOscOwner)owner index:(NSInteger)index;
// an oscillator locked to the beat (2026-12-28; Patch::GetOscBeats): beats a
// cycle, 0 if it isn't. Setting takes the frequency too, what it runs at
// unlocked; setting a frequency by itself (above) unlocks it
- (double)oscBeats:(WHOscOwner)owner index:(NSInteger)index;
- (double)loadedOscBeats:(WHOscOwner)owner index:(NSInteger)index;
- (void)setOscBeats:(double)beats frequency:(double)frequency owner:(WHOscOwner)owner index:(NSInteger)index;
@property (nonatomic) CGPoint origin;	// normalized; setting it moves the origin without damping
// The origin as the render thread last drew it: where Drag or Random have
// moved it, which `origin` (the document's) doesn't follow.
@property (nonatomic, readonly) CGPoint liveOrigin;
@property (nonatomic) double hue;
@property (nonatomic) BOOL invertColor;
- (void)setOriginMotion:(WHOriginMotion)motion;
/// Origin Random's beats (Mac, 2026-12-17: Patch::GetOriginBeats): a jump
/// every so many beats of the app's Tempo; the patch's own, or its Tempo's
@property (nonatomic) double originBeats;
// CWhorldDoc::SetZoom: sets the master zoom and zooms, optionally damped
- (void)setZoom:(double)zoom damping:(BOOL)damping;
// snapshot letterbox option (COptions m_Snapshot_bLetterbox)
- (void)setSnapshotLetterbox:(BOOL)enable;
// Ring fade curve (Settings > Display; WhorldEngine::SetRingFadeEased): the
// Fade master property's fade follows an S-curve if YES, else a line.
- (void)setRingFadeEased:(BOOL)eased;
// Settings > Picture > Remove rings (Mac addition, 2026-12-22;
// WhorldEngine::SetOldestFirst): strictly by age, or as each leaves the
// canvas, as on Windows.
- (void)setOldestFirst:(BOOL)enable;
// Settings > Display > Patch colors on load (Mac addition): a loaded patch
// starts the hue from its own Hue, or carries on from the previous patch
- (void)setHueFromPatch:(BOOL)fromPatch;
// Modulation (Mac addition, AUDIO_PLAN.md): the routing rows, stepped on the
// render thread each frame with the audio input's analysis (WHAudioInput),
// as render-only offsets that never change the patch. No rows: none.
// Syncs lock parameters' oscillators to the beat (the tracker's or Link's).
// Audio Modulation (rows on Sound and Hits) and Tempo Modulation (rows on
// Beat, Bars and the Beat LFO; the locks) each on or off, with its depth
// (the user's request, 2026-12-17)
- (void)setModulationRows:(NSArray<WHModRow *> *)rows syncs:(NSArray<WHModSync *> *)syncs audioOn:(BOOL)audioOn tempoOn:(BOOL)tempoOn audioDepth:(double)audioDepth tempoDepth:(double)tempoDepth;
/// Bend (whorld::Bender, 2026-12-27): a mapping target's column pushed away
/// from its value, in slider travel, on top of the patch, which doesn't
/// change; 0 is its own value. Over glideBeats at the Tempo, or 0: at once,
/// or WHBendKeepGlide: a glide under way ends there instead.
- (void)bendTarget:(NSInteger)target prop:(NSInteger)prop by:(double)offset glideBeats:(double)glideBeats;
/// each row's level after its curve, 0 to 1, as of the last frame (meters)
@property (nonatomic, readonly) NSArray<NSNumber *> *modulationLevels;
/// actions the rows fired (bits, 1 << whorld::ModActions::ACT_*), on the main thread
@property (nonatomic, copy, nullable) void (^modulationActionHandler)(uint32_t actions);
/// OSC /w/mod/on (kind 0: value 1 on, 0 off, -1 toggle), /w/mod/depth
/// (kind 1: 0 to 1) and /w/mod/downbeat (kind 2), on the main thread
@property (nonatomic, copy, nullable) void (^modulationOscHandler)(NSInteger kind, double value);
// Image > Rotate Hue (V1's, Mac addition): existing rings' hues turn 90
// degrees, and Hue goes up 90 (wrapping at 360) so new rings follow
- (void)rotateHue;
- (void)setDrawMode:(uint32_t)drawMode;
@property (nonatomic, readonly) uint32_t drawMode;

// Image menu (CWhorldDoc::OnImage*)
@property (nonatomic, readonly) BOOL fill;
@property (nonatomic, readonly) BOOL outline;
@property (nonatomic, readonly) BOOL xray;	// DM_XRAY: XOR mode (Whorld V1's X-Ray)
@property (nonatomic, readonly) BOOL mirror;
@property (nonatomic, readonly) BOOL reverse;
@property (nonatomic, readonly) BOOL convex;
@property (nonatomic, readonly) BOOL loopHue;
@property (nonatomic, readonly) BOOL zoomCenter;
@property (nonatomic, readonly) BOOL antialiasing;
@property (nonatomic, readonly) WHOriginMotion originMotion;
- (void)toggleFill;
- (void)toggleOutline;
- (void)toggleMirror;
- (void)toggleReverse;
- (void)toggleConvex;
- (void)toggleLoopHue;
- (void)toggleZoomCenter;
- (void)toggleAntialiasing;
- (void)originCenter;
- (void)toggleOriginDrag;
- (void)toggleOriginRandom;
- (void)randomPhase;
- (void)randomOrigin;	// RC_RANDOM_ORIGIN (MIDI's Random Origin target; a modulation action)

// Window menu (CMainFrame::OnWindow*)
@property (nonatomic, readonly) BOOL paused;
- (void)togglePause;
- (void)singleStep;
- (void)clear;

// Rendering, driven by WHRenderView's display link, which runs on a thread
// of its own (presenterRunLoop), so main-thread work can't delay frames.
// Each refresh the view calls presentFrame, which shows the frame finished
// since the last refresh,
// then requests the next frame of the given pixel size and scale (pixels per
// DIP) at the display's refresh rate. Frames are pipelined one refresh deep,
// as with a vsync'd swap chain: a frame has a whole refresh period to draw,
// and is shown at the start of a refresh, well before the compositor's
// deadline. Requests made while a frame is being drawn are coalesced.
- (void)attachLayer:(nullable CALayer *)layer;
// The layer frames go to; only the view showing it drives the engine.
@property (nonatomic, readonly, weak, nullable) CALayer *attachedLayer;
- (void)presentFrame;	// presenter thread
@property (class, nonatomic, readonly) NSRunLoop *presenterRunLoop;
- (void)requestFrameWithPixelWidth:(int)width height:(int)height scale:(double)scale
	refreshRate:(int)refreshRate;
// Cursor position for origin drag, normalized: (0, 0) top left, (1, 1) bottom right.
- (void)setCursorPosition:(CGPoint)normalized;

// MIDI input (CoreMIDI) and mappings (CMidiManager). Mappings belong to the
// playlist, as on Windows.
@property (nonatomic, readonly) NSArray<NSString *> *midiInputNames;	// current sources
@property (nonatomic, copy, nullable) NSString *midiInputName;	// selected source, or nil
@property (nonatomic) BOOL midiLearn;
- (NSInteger)mappingCount;
- (WHMappingData)mappingAt:(NSInteger)index;
- (void)setMappings:(const WHMappingData * _Nullable)mappings count:(NSInteger)count;
// Called on the main thread after the engine applied a MIDI change to the
// document (kind: 0 main properties or draw mode changed, 1 pause toggled,
// 2 play patch `value`, 3 learn message `value`, 5 parameter row
// `value & 0xff` changed, in column `value >> 8` (WHParamProperty), 6 master
// property `value` changed; kind 0's `value` is the main property plus 1), and when the MIDI sources
// change (kind 4); kind 7: the Geometry Mode target set geometryMode; kind
// 8: the Auto Advance target (value 0 stop, 1 start, 2 toggle); kind 9: the
// Blackout target (0 back, 1 to black, 2 toggle). The
// modulation targets go to modulationOscHandler.
@property (nonatomic, copy, nullable) void (^midiHandler)(NSInteger kind, uint32_t value);

// OSC remote control (new in the Mac port; WHOscServer, whorld::OscRemote):
// every MIDI mapping target has an address (/w/...), taking the values a
// mapping sends it. Incoming changes reach the document and the panels the
// way MIDI's do (midiHandler kinds 0, 1, 2, 5, 6). Whorld sends the same
// addresses back with their values as they change, and monitoring.
- (BOOL)startOSCOnPort:(NSInteger)inPort sendPort:(NSInteger)outPort host:(NSString *)host
	error:(NSError * _Nullable * _Nullable)error;
- (void)stopOSC;
@property (nonatomic, readonly) BOOL oscRunning;
@property (nonatomic, readonly) NSInteger oscClientCount;	// devices heard from lately (and the fixed host)
@property (nonatomic, readonly) NSArray<NSString *> *oscClients;
@property (class, nonatomic, readonly) NSArray<NSString *> *localIPv4Addresses;	// this Mac's, for "send to"
// Main thread, about 10 times a second: sends whatever changed (the
// patch's controls, pause, the playing patch, names, full screen).
- (void)oscSendStateWithPatch:(NSInteger)playingPatch patchName:(NSString *)patchName
	playlistName:(NSString *)playlistName fullScreen:(BOOL)fullScreen;
// With it (Mac addition, the TouchOSC layout's PERFORM page, 2026-11-27):
// more values the app knows, by address after /w ("cue/name"): an NSNumber
// is sent as a float (an integer one as an int), an NSString as a string;
// only what changed, and only while some device is listening.
- (void)oscSendValues:(NSDictionary<NSString *, id> *)values;
@property (nonatomic, readonly) BOOL oscListening;	// some device is (state is worth working out)
// Main thread, once a second: the frame statistics (View > Show Stats'), as
// numbers and as that line of text.
- (void)oscSendStats:(NSString *)text;

// Playlist (.whl): patch paths as stored, and mappings
- (void)newPlaylist;
- (BOOL)openPlaylistAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)savePlaylistToPath:(NSString *)path error:(NSError **)error;
@property (nonatomic, readonly) NSArray<NSString *> *playlistPatches;
// The panel layout saved with the playlist (Mac addition: its [Layout]
// section, the app's one-line JSON), or nil
@property (nonatomic, copy, nullable) NSString *playlistLayout;
// V1's patch mode (Mac addition), saved with the playlist: NO, Full (a
// patch changes everything, as on Windows V2); YES, Geometry (a patch
// changes only what setGeometryChangedTags: chooses, whorld::Patch::
// MergeGeometry: by default the shape and motion parameters, keeping
// colors, Hue, master and main properties and the Global column). Applies to New, Open and playing a patch. Changed by
// the MIDI and OSC Geometry Mode target too (midiHandler kind 7).
@property (nonatomic) BOOL geometryMode;
// What Geometry mode takes (Settings > Picture > Geometry mode, the user's
// request, 2026-12-09; whorld::Patch::GeometryMask): items by tag, a
// parameter's, master or main property's (RingGrowth, Zoom, Mirror), Fill,
// Outline, XRay, Globals, Oscillators. Set as the tags that differ from the
// default (the shape and motion rows, their oscillators too); unknown tags
// are ignored. The origin taken, a loaded patch's origin is its own.
+ (BOOL)geometryDefaultForTag:(NSString *)tag;
- (void)setGeometryChangedTags:(NSArray<NSString *> *)tags;
@property (nonatomic, readonly) BOOL geometryTakesOrigin;
// Playlist auto-advance (Mac addition, whorld::AutoAdvance, stepped on the
// render thread): every autoAdvanceLength seconds, beats or bars (unit 0, 1,
// 2; saved with the playlist), while autoAdvancing, autoAdvanceHandler is
// called on the main thread to play the next patch. restartAutoAdvance:
// a patch was played otherwise, count from now.
@property (nonatomic) double autoAdvanceLength;
@property (nonatomic) NSInteger autoAdvanceUnit;
@property (nonatomic) BOOL autoAdvancing;
- (void)restartAutoAdvance;
@property (nonatomic, copy, nullable) void (^autoAdvanceHandler)(void);
// how far toward the next patch (0 to 1), and for beats and bars, whether
// it's following the beat, and the tempo it counts at (BPM)
- (double)autoAdvanceProgressFollowingBeat:(BOOL *)following tempo:(double *)tempo;
// Blackout (Mac addition, the Perform Bar): the picture fades to black
// over blackoutFadeSeconds, and back; on screen and in Syphon's frames, not
// in exports. A black layer drawn over each frame, which goes on running.
@property (nonatomic) BOOL blackout;
@property (class) double blackoutFadeSeconds;	// 1 at first; 0: at once
// Loads a patch as an untitled document (CWhorldDoc::SetPatch, from
// CPlaylistBar::Play). Returns NO if it can't be read.
- (BOOL)playPatchAtPath:(NSString *)path;

// Snapshots (CWhorldApp::LoadSnapshot, SetSnapshotMode)
@property (nonatomic, readonly) BOOL snapshotMode;
// Captures the current frame's rings and writes a .whs file. The completion
// runs on the main thread with nil or an error message.
- (void)takeSnapshotToPath:(NSString *)path completion:(void (^)(NSString * _Nullable error))completion;
// Enters snapshot mode (paused, document backed up) and shows the snapshot.
- (BOOL)loadSnapshotAtPath:(NSString *)path error:(NSError **)error;
+ (nullable NSString *)snapshotInfoAtPath:(NSString *)path;	// CMainFrame::OnSnapshotInfo

// Image export (CaptureBitmap + WriteCapturedBitmap): renders the current
// frame offscreen and writes a PNG. Queued behind earlier commands.
// scale: the image's pixels for each of the size's (Mac addition: the
// display's, for the view at full resolution, its lines as thick as on screen)
- (void)exportImageToPath:(NSString *)path flags:(WHExportFlags)flags width:(int)width height:(int)height
	scale:(double)scale completion:(void (^)(NSString * _Nullable error))completion;
@property (nonatomic, readonly) CGSize viewSize;	// render target size in DIPs
@property (nonatomic) double viewScale;	// the display's pixels per DIP where the view is (main thread; WHRenderView sets it)

// Movies (CMainFrame::RecordMovie, PlayMovie, PauseMovie; MovieBar)
- (void)recordMovieToPath:(nullable NSString *)path;	// nil stops recording
// Records a movie that stops by itself after `frames` frames, or after
// `seconds` at the movie's frame rate (the display's); 0 for both records
// until stopped (Phase 10.2). It stops on exactly that frame.
- (void)recordMovieToPath:(NSString *)path frames:(int64_t)frames seconds:(double)seconds;
// Seamless loops (2026-11-29): records starting on the frame nearest the
// next beat (everyBeats 1) or bar (4), or now (0, or no beat), timed on the
// render thread. Its length: frames, seconds, or beats at the beat's tempo
// (or `tempo` without one); a recording in beats can start leadBeats
// before the downbeat (a seamless loop's lead-in, which its end fades
// into), and has sound exactly the beats long from the downbeat.
// recordMovieToPath:nil calls off one still waiting.
// preRoll (seamless loops, 2026-12-16): it begins with the frames kept
// from before its start (loopPreRoll), its sound from as long before; the
// frame count and length don't count them.
- (void)recordMovieToPath:(NSString *)path frames:(int64_t)frames seconds:(double)seconds
	beats:(double)beats leadBeats:(double)leadBeats startEvery:(int)everyBeats tempo:(double)tempo preRoll:(BOOL)preRoll;
// seconds of frames kept while not recording, for a loop's lead-in (0: none)
@property double loopPreRoll;
// the recording's frames from before its start (preRoll)
@property (readonly) int64_t recordPreRollFrames;
// its exact length after them, if in beats (0: its frames')
@property (readonly) double recordLoopSeconds;
// the recording's frames: the loop's (0 if not in beats), its lead-in's,
// and in all (0: until stopped)
@property (readonly) int64_t recordLoopFrames;
@property (readonly) int64_t recordLeadFrames;
@property (readonly) int64_t recordTotalFrames;
- (void)playMovieAtPath:(nullable NSString *)path paused:(BOOL)paused;	// nil stops playback
- (void)pauseMovie:(BOOL)pause;
- (void)seekMovie:(int64_t)frame;
/// Phase 10.4: while the movie plays, after frame `outFrame` (or its last)
/// it goes back to `inFrame`; a negative inFrame stops looping
- (void)setMovieLoopFrom:(int64_t)inFrame to:(int64_t)outFrame;
@property (nonatomic, readonly) WHMovieState movieState;	// as of the last frame
// Exports frames start..end (inclusive) as img000000.png... in a folder.
// Progress and completion run on the main thread; set cancel to stop.
- (void)exportMovieToFolder:(NSString *)folder start:(int64_t)start end:(int64_t)end
	flags:(WHExportFlags)flags width:(int)width height:(int)height
	progress:(void (^)(int64_t done))progress completion:(void (^)(NSString * _Nullable error))completion;
- (void)cancelMovieExport;
// Video export (new in the Mac port): encodes a movie's frames
// start..end to a QuickTime movie at the movie's frame rate.
// codec: 0 H.264, 1 HEVC, 2 ProRes 422, 3 ProRes 4444, 4 Hap, 5 Hap Alpha,
// 6 Hap Q, 7 Hap R. Cancel with
// cancelMovieExport; a canceled export deletes the partial file.
/// The document's patch, moved by the audio file through the given rows,
/// rendered to a movie with the audio as its sound (9.9). Framed as the
/// view shows it. Runs on a thread of its own (the live view goes on);
/// cancelMovieExport cancels it. Completion's message is nil on success.
- (void)exportAudioVideoToPath:(NSString *)path audio:(NSString *)audioPath options:(WHAudioVideoOptions *)options
	progress:(void (^)(int64_t done, int64_t total))progress completion:(void (^)(NSString * _Nullable error))completion;
// It reads the movie file on an engine of its own, on a low-priority
// thread, so it needn't be playing and the live view goes on (Phase 10.1);
// the frames are drawn with the document's Fade and Invert Color, at the
// movie's own zoom, as playing it shows them. It slows down while the live
// view misses refreshes.
// soundPath (Phase 10.3): the movie's recorded sound, or a music file, as
// the video's; nil for none. soundStart (Phase 10.4): where in it the first
// frame is, in seconds (-1: the frame's time in the movie, for its own).
// frameRate: the video's, below the movie's (0: the movie's).
// crossfade, duration, pcm (seamless loops, 2026-11-29): the range's last
// `crossfade` frames faded over its first, the video exactly `duration`
// seconds (0: its frames'), the sound uncompressed.
- (void)exportMovieFile:(NSString *)moviePath toVideo:(NSString *)path sound:(nullable NSString *)soundPath soundStart:(double)soundStart
	crossfade:(int64_t)crossfade duration:(double)duration pcm:(BOOL)pcm
	frameRate:(double)frameRate codec:(NSInteger)codec start:(int64_t)start end:(int64_t)end flags:(WHExportFlags)flags width:(int)width height:(int)height
	progress:(void (^)(int64_t done))progress completion:(void (^)(NSString * _Nullable error))completion;
// A movie file's frame count, rate and size, from its header, without
// playing it. NO, with the reason, if it can't be read.
+ (BOOL)movieInfoAtPath:(NSString *)path state:(WHMovieState *)state error:(NSString * _Nullable * _Nullable)error;
// The Movies panel (2026-11-29): one frame of a movie file drawn to fit
// within width x height, keeping the movie's shape; NULL if it can't be read.
// Slow (opens the movie and draws a frame): call it off the main thread,
// one at a time.
+ (nullable CGImageRef)movieThumbnailAtPath:(NSString *)path frame:(int64_t)frame
	width:(int)width height:(int)height CF_RETURNS_RETAINED;
// Movie errors from the render thread (OnMovieError), on the main thread.
@property (nonatomic, copy, nullable) void (^movieErrorHandler)(NSString *message);
// The movie opened, closed, or changed between playing and recording (it
// changes on the render thread, after the command), on the main thread.
@property (nonatomic, copy, nullable) void (^movieStateHandler)(void);

// Renderer for the live view: YES for Metal (the default), NO for Core
// Graphics. Metal falls back to Core Graphics on its own if this Mac can't
// run it (it needs an Apple GPU) or a frame fails; setting YES retries it.
// Exports use Metal wherever it can, whatever this says.
@property (nonatomic) BOOL preferMetal;
// Settings > Display > Curve quality (Mac addition): how far, in pixels,
// the live view's flattened curves may stray (0.1, High, to 1, Low).
// Exports always draw at High.
@property (atomic) float curveTolerance;
// Settings > Display > Automatic quality (Mac addition): when the live
// view misses refreshes it steps down, curve quality toward Low first, then
// render scale toward 50%, then (2026-12-22) antialiasing off, at the
// highest render scale that then keeps up; with headroom it steps back up, never past the
// settings (curveTolerance, userRenderScale). The view multiplies its pixel
// size by autoScaleFactor; autoQualityStatus says where it stands ("" at
// the settings), for the frame rate line.
@property (atomic) BOOL autoQuality;
// Ring trimming and the minimum frame rate (Mac addition, 2026-12-08): with
// automatic quality on, a patch still too heavy has its rings capped below
// its Rings limit (WhorldEngine::SetRingCap: the outer rings fade out; never
// saved), placed among the steps by trimOrder (0 before lowering render
// scale, 1 between 75% and 50%, 2 after every other step). Below minFrameRate frames a
// second, it acts at once: the steps that should be needed, and the cap as
// low as needed.
@property (atomic) BOOL trimRings;
@property (atomic) NSInteger trimOrder;
@property (atomic) NSInteger minFrameRate;
// Audio modulation and the oscillators as the last frame applied them, for
// the panels' markers and oscillator bands (Mac addition). Offsets in value
// units, clamped to the sliders; masterValues are the effective values.
- (WHModState *)sliderState;
@property (atomic) double userRenderScale;
@property (atomic, readonly) double autoScaleFactor;
@property (nonatomic, readonly) NSString *autoQualityStatus;
@property (class, nonatomic, readonly) BOOL metalAvailable;

// Syphon output (new in the Mac port; WHSyphon): a Syphon server other apps
// list as "Whorld". With width and height 0 it publishes the output's own
// frames as shown; otherwise each frame is drawn a second time at that size
// in pixels: the view's picture scaled to fit, with more of the pattern on
// the longer side. A fixed-size frame is drawn only while a client is
// receiving.
- (void)setSyphonEnabled:(BOOL)enabled width:(NSInteger)width height:(NSInteger)height;
@property (nonatomic, readonly) BOOL syphonRunning;
@property (nonatomic, readonly) BOOL syphonHasClients;
// The most frames per second the live view draws, or 0 for one per display
// refresh (up to 120 on a ProMotion display). Ring motion is per frame, as
// on Windows, so 60 also keeps patches at the speed of a 60 Hz monitor.
@property (atomic) NSInteger maxFrameRate;

// Playlist patch list editing
- (void)setPlaylistPatches:(NSArray<NSString *> *)paths;

// Statistics, updated about once a second on the main thread.
@property (nonatomic, readonly) double framesPerSecond;	// frames delivered
@property (nonatomic, readonly) double renderMilliseconds;	// mean draw time (CPU)
@property (nonatomic, readonly) double gpuMilliseconds;	// mean GPU time (Metal), else 0
@property (nonatomic, readonly) NSString *rendererName;	// "Metal" or "Core Graphics"
@property (nonatomic, readonly) NSInteger ringCount;
@property (nonatomic, readonly) int refreshRate;
@property (nonatomic, readonly) NSInteger missedFrames;	// refreshes without a new frame
@property (nonatomic, readonly) NSInteger skippedRefreshes;	// refreshes macOS skipped, whatever Whorld drew (SkipCounter.h)
@property (nonatomic, copy, nullable) void (^statsHandler)(void);

@end

// The view that displays the engine's frames. Its display link asks the
// engine for one frame per display refresh.
@interface WHRenderView : NSView
@property (nonatomic, strong, nullable) WHEngine *engine;
// Settings > Display > Render quality (Mac addition): frames are drawn at
// this fraction of the display's pixels (1: full resolution; 0.25 to 1) and
// the layer scales them up to the view, smoothly or as sharp pixels
@property (nonatomic) double renderScale;
@property (nonatomic) BOOL smoothUpscaling;
// The full-screen output (FullScreen.swift): the cursor is hidden while it's
// over the view (CRenderWnd::OnSetCursor), and the mouse is followed even
// when another window has the keyboard (Origin Drag with the panels in use
// on another display). Set before the view goes into its window.
@property (nonatomic) BOOL fullScreenOutput;
// Scroll wheel over the view (CRenderWnd::OnMouseWheel): delta in wheel
// notches, positive away from the user; shift if the Shift key is down.
// momentum: the scroll is coasting after the fingers lifted; inverted: the
// deltas follow the fingers (natural scrolling)
@property (nonatomic, copy, nullable) void (^wheelHandler)(double notches, BOOL shift, BOOL momentum, BOOL inverted, BOOL trackpad);	// trackpad: a two-finger swipe (10 points a notch), not a mouse wheel
// The left mouse button went down (YES) or up (NO) over the view; the
// cursor position has already been reported. With a handler and
// fullScreenOutput, the first click on the view's window counts too.
@property (nonatomic, copy, nullable) void (^mouseButtonHandler)(BOOL down);
// A secondary click (right click, or a two-finger tap or click on a
// trackpad) over the view: return YES if handled, NO to pass it on
@property (nonatomic, copy, nullable) BOOL (^secondaryClickHandler)(void);
// A double-click over the view (Mac addition: docking or detaching the
// output); the full-screen view has none
@property (nonatomic, copy, nullable) void (^doubleClickHandler)(void);
@end

NS_ASSUME_NONNULL_END
