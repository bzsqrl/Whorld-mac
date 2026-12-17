// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#pragma once

// Video export (new in the Mac port; Windows Whorld exports image
// sequences only). Encodes frames into a QuickTime movie with AVFoundation.
// Frames are drawn straight into the encoder's pixel buffers, so there's no
// extra copy: by the Metal renderer in coverage mode where this Mac can
// (exact every run), else by Core Graphics.

#include "CGRenderer.h"
#include "MetalRenderer.h"
#include "whorld/WhorldEngine.h"

#include <CoreMedia/CoreMedia.h>

#include <functional>
#include <memory>
#include <string>

namespace whorld {

class VideoWriter {
public:
	enum Codec {
		CODEC_H264,
		CODEC_HEVC,
		CODEC_PRORES_422,
		CODEC_PRORES_4444,	// full chroma resolution: best for Whorld's hard edges
		// HAP (2026-11-29): GPU-decoded, for VJ software; encoded by
		// HapEncoder, as macOS has no HAP encoder
		CODEC_HAP,
		CODEC_HAP_ALPHA,
		CODEC_HAP_Q,
		CODEC_HAP_R,
	};
	static bool	IsHap(Codec codec) { return codec >= CODEC_HAP && codec <= CODEC_HAP_R; }

	VideoWriter();
	~VideoWriter();
	VideoWriter(const VideoWriter&) = delete;
	VideoWriter& operator=(const VideoWriter&) = delete;

	// Width and height are made even (H.264 and HEVC need even sizes).
	// With an audio sample rate (Mac port, 9.9), the movie gets a stereo
	// AAC track, fed by AppendAudio; bAudioPCM makes it uncompressed
	// 24-bit instead (2026-11-29: AAC pads its ends, a gap where a player
	// loops it). bAllowMetal false draws with Core Graphics even where
	// Metal could.
	bool	Open(const std::string& sPath, int nWidth, int nHeight, double fFrameRate, Codec codec,
		std::string* pError = nullptr, double fAudioRate = 0, bool bAllowMetal = true, bool bAudioPCM = false);
	int		GetWidth() const;
	int		GetHeight() const;
	// Returns a renderer that draws into the next frame's pixel buffer
	// (DIP size = pixel size), its frame begun, or null on error. Draw, then
	// call EndFrame, which finishes the drawing and appends the frame.
	IRenderer*	BeginFrame();
	// Seamless loops (2026-11-29): after drawing a frame, BeginBlend gives
	// a renderer for a second picture, and EndBlend mixes it over the
	// frame, fWeight of it (0 to 1); then EndFrame as usual
	IRenderer*	BeginBlend();
	bool	EndBlend(double fWeight, std::string* pError = nullptr);
	bool	EndFrame(std::string* pError = nullptr);
	bool	UsesMetal() const;
	// Queues decoded audio (LPCM, presentation times from 0 like the
	// frames'); it's written as the encoder interleaves it with the video.
	void	AppendAudio(CMSampleBufferRef buffer);
	void	EndAudio();	// no more audio: frames after it go on without sound
	// finishes the file; fEndSeconds > 0 ends it exactly then (the last
	// frame held, or cut short, to it), else after the last frame
	bool	Close(std::string* pError = nullptr, double fEndSeconds = 0);
	void	Cancel();	// stops and deletes the partial file

	static const char*	CodecName(Codec codec);

private:
	struct Impl;
	std::unique_ptr<Impl>	m_pImpl;
};

struct VideoExportOptions {
	VideoWriter::Codec	codec = VideoWriter::CODEC_H264;
	bool	bMetal = true;		// draw with Metal where this Mac can
	uint32_t	nFlags = 0;		// WhorldBase::EF_* export flags
	IntSize	szImage = {0, 0};	// frame size, unless EF_USE_VIEW_SIZE
	int64_t	nStartFrame = 0;	// inclusive range of movie frames
	int64_t	nEndFrame = -1;		// -1: to the end
	std::string	sAudioPath;	// Phase 10.3: the movie's recorded sound (a WAV beside it), as the video's sound; empty for none
	double	fAudioStart = -1;	// Phase 10.4: where in the sound file the first frame is, in seconds; -1: the first frame's time in the movie (its own sound)
	double	fFrameRate = 0;	// Phase 10.4: the video's frame rate, below the movie's (each frame the nearest movie frame); 0: the movie's
	// Seamless loops (2026-11-29): the range's first nCrossfade frames are
	// a lead-in before the loop's downbeat; the video is the rest, and its
	// last nCrossfade frames fade into the lead-in (the last mostly the
	// lead-in's last, which leads to the video's first). fDuration > 0 is
	// its exact length (the loop's sound's), its sound that long too, from
	// fAudioStart (or the range's start's time: a loop's sound starts at its
	// downbeat).
	// Its sound fades too (2026-12-16) when the file has the lead-in's
	// sound: fAudioStart at least the lead-in's length.
	int64_t	nCrossfade = 0;
	double	fDuration = 0;
	bool	bAudioPCM = false;	// uncompressed sound (no AAC padding)
};

// Exports frames of the movie the engine is playing (OnMoviePlay) to a
// video, like CWhorldThread::OnMovieExport but encoding instead of writing
// PNGs. The frame rate is the movie's, or a lower one (fFrameRate), each
// video frame being the movie frame nearest its time. With sAudioPath, the
// sound from the range's first frame's time (or fAudioStart) goes with it,
// as long as the frames. Progress is called after each frame
// with the number done; returning false from it cancels. Runs on the
// caller's thread (the render thread in the app).
bool ExportMovieVideo(WhorldEngine& eng, const std::string& sPath, const VideoExportOptions& opts,
	const std::function<bool(int64_t nDone, int64_t nTotal)>& progress, std::string* pError = nullptr);

} // namespace whorld
