// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#include "VideoWriter.h"
#include "AudioSource.h"
#include "HapEncoder.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <deque>
#include <thread>

namespace whorld {

struct VideoWriter::Impl {
	AVAssetWriter	*writer = nil;
	AVAssetWriterInput	*input = nil;
	AVAssetWriterInputPixelBufferAdaptor	*adaptor = nil;	// null for HAP
	CVPixelBufferPoolRef	hapPool = nullptr;	// HAP: the frames' pixel buffers (no adaptor)
	CMVideoFormatDescriptionRef	hapFormat = nullptr;
	HapEncoder::Format	hapCodec = HapEncoder::HAP;
	bool	bStraightAlpha = false;	// ProRes 4444: frames made straight before encoding
	HapEncoder	hap;
	std::vector<uint8_t>	hapFrame;
	NSURL	*url = nil;
	int		nWidth = 0;
	int		nHeight = 0;
	CMTimeScale	nTimeScale = 0;
	int64_t	nTicksPerFrame = 0;
	int64_t	iFrame = 0;
	CVPixelBufferRef	pixelBuffer = nullptr;	// frame being drawn
	bool	bFrameDone = false;	// its drawing finished (BeginBlend)
	CVPixelBufferRef	blendBuffer = nullptr;	// the picture BeginBlend draws, to mix over it
	std::unique_ptr<CGBitmapRenderer>	renderer;	// Core Graphics: one per frame, over its pixel buffer
	std::unique_ptr<MetalRenderer>	metal;	// Metal: one for the whole movie, drawing into each pixel buffer's IOSurface
	AVAssetWriterInput	*audioInput = nil;
	std::deque<CMSampleBufferRef>	audioQueue;	// retained, waiting for the encoder
	bool	bAudioEnding = false;	// no more audio coming: finish the track once the queue is written
	bool	bAudioFinished = false;

	// Writes queued audio while the encoder takes it, without waiting: the
	// writer interleaves, so it may want video first
	void PumpAudio()
	{
		while (!audioQueue.empty() && audioInput.readyForMoreMediaData
		&& writer.status == AVAssetWriterStatusWriting) {
			CMSampleBufferRef	buf = audioQueue.front();
			audioQueue.pop_front();
			[audioInput appendSampleBuffer:buf];
			CFRelease(buf);
		}
		// the encoder waits for sound to go with each frame until the track
		// is marked finished
		if (bAudioEnding && !bAudioFinished && audioQueue.empty() && writer.status == AVAssetWriterStatusWriting) {
			[audioInput markAsFinished];
			bAudioFinished = true;
		}
	}

	~Impl() { ClearAudio(); ReleaseHap(); }

	void ReleaseHap()
	{
		if (hapPool)
			CVPixelBufferPoolRelease(hapPool);
		hapPool = nullptr;
		if (hapFormat)
			CFRelease(hapFormat);
		hapFormat = nullptr;
	}

	CVPixelBufferPoolRef Pool() const { return adaptor ? adaptor.pixelBufferPool : hapPool; }

	// HAP: encodes the frame and appends it as is (the writer passes it through)
	BOOL AppendHap(CVPixelBufferRef buffer, CMTime t)
	{
		CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
		bool	bEncoded = hap.Encode(hapCodec, static_cast<const uint8_t *>(CVPixelBufferGetBaseAddress(buffer)),
			CVPixelBufferGetBytesPerRow(buffer), nWidth, nHeight, hapFrame);
		CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
		if (!bEncoded)
			return NO;
		CMBlockBufferRef	block = nullptr;
		if (CMBlockBufferCreateWithMemoryBlock(nullptr, nullptr, hapFrame.size(), nullptr, nullptr, 0,
			hapFrame.size(), kCMBlockBufferAssureMemoryNowFlag, &block) != kCMBlockBufferNoErr)
			return NO;
		CMBlockBufferReplaceDataBytes(hapFrame.data(), block, 0, hapFrame.size());
		CMSampleTimingInfo	timing = { CMTimeMake(nTicksPerFrame, nTimeScale), t, kCMTimeInvalid };
		size_t	nSize = hapFrame.size();
		CMSampleBufferRef	sample = nullptr;
		OSStatus	err = CMSampleBufferCreateReady(nullptr, block, hapFormat, 1, 1, &timing, 1, &nSize, &sample);
		CFRelease(block);
		if (err != noErr)
			return NO;
		BOOL	bOk = [input appendSampleBuffer:sample];
		CFRelease(sample);
		return bOk;
	}

	void ClearAudio()
	{
		for (CMSampleBufferRef buf : audioQueue)
			CFRelease(buf);
		audioQueue.clear();
	}

	// the drawing into a pixel buffer done (Core Graphics unlocks it)
	void FinishDrawing(CVPixelBufferRef buffer)
	{
		if (renderer) {
			renderer->EndFrame();
			renderer.reset();
			CVPixelBufferUnlockBaseAddress(buffer, 0);
		} else if (metal) {
			metal->EndFrame();
			metal->WaitUntilDone();	// the frame is in the pixel buffer
			metal->SetTargetSurface(nullptr);
		}
	}

	// a renderer drawing into a pixel buffer, its frame begun
	IRenderer* StartDrawing(CVPixelBufferRef buffer)
	{
		if (metal) {	// the pixel buffers are IOSurface-backed BGRA (see Open)
			IOSurfaceRef	surface = CVPixelBufferGetIOSurface(buffer);
			if (surface && metal->SetTargetSurface(surface)) {
				metal->BeginFrame();
				return metal.get();
			}
			metal.reset();	// can't draw into it: Core Graphics from here on
		}
		CVPixelBufferLockBaseAddress(buffer, 0);
		renderer = std::make_unique<CGBitmapRenderer>(
			static_cast<uint8_t *>(CVPixelBufferGetBaseAddress(buffer)), nWidth, nHeight,
			CVPixelBufferGetBytesPerRow(buffer), 1);
		renderer->SetDeferred(true);
		renderer->BeginFrame();
		return renderer.get();
	}

	// Premultiplied BGRA to straight, in place, rows on all cores (as
	// HapEncoder does it)
	void MakeAlphaStraight(CVPixelBufferRef buffer)
	{
		CVPixelBufferLockBaseAddress(buffer, 0);
		uint8_t	*pBase = static_cast<uint8_t *>(CVPixelBufferGetBaseAddress(buffer));
		size_t	nStride = CVPixelBufferGetBytesPerRow(buffer);
		int	nW = nWidth;
		dispatch_apply(size_t(nHeight), DISPATCH_APPLY_AUTO, ^(size_t y) {
			uint8_t	*p = pBase + y * nStride;
			for (int x = 0; x < nW; x++, p += 4) {
				int	a = p[3];
				if (a < 255) {
					for (int c = 0; c < 3; c++)
						p[c] = a ? uint8_t(std::min(255, (p[c] * 255 + a / 2) / a)) : 0;
				}
			}
		});
		CVPixelBufferUnlockBaseAddress(buffer, 0);
	}

	static bool Fail(std::string* pError, NSString *msg)
	{
		if (pError)
			*pError = msg.UTF8String;
		return false;
	}
};

VideoWriter::VideoWriter() : m_pImpl(new Impl)
{
}

VideoWriter::~VideoWriter()
{
	if (m_pImpl->writer && m_pImpl->writer.status == AVAssetWriterStatusWriting)
		Cancel();
}

const char* VideoWriter::CodecName(Codec codec)
{
	switch (codec) {
	case CODEC_HEVC: return "HEVC";
	case CODEC_PRORES_422: return "ProRes 422";
	case CODEC_PRORES_4444: return "ProRes 4444";
	case CODEC_HAP: return "Hap";
	case CODEC_HAP_ALPHA: return "Hap Alpha";
	case CODEC_HAP_Q: return "Hap Q";
	case CODEC_HAP_R: return "Hap R";
	default: return "H.264";
	}
}

int VideoWriter::GetWidth() const { return m_pImpl->nWidth; }
int VideoWriter::GetHeight() const { return m_pImpl->nHeight; }

bool VideoWriter::Open(const std::string& sPath, int nWidth, int nHeight, double fFrameRate, Codec codec,
	std::string* pError, double fAudioRate, bool bAllowMetal, bool bAudioPCM)
{
	Impl&	d = *m_pImpl;
	d.nWidth = nWidth & ~1;
	d.nHeight = nHeight & ~1;
	if (d.nWidth < 2 || d.nHeight < 2)
		return Impl::Fail(pError, @"The video size is too small.");
	if (!(fFrameRate > 0))
		return Impl::Fail(pError, @"The frame rate isn't set.");
	// exact timing for fractional rates: 1000 ticks per second per fps
	d.nTimeScale = static_cast<CMTimeScale>(std::lround(fFrameRate * 1000));
	d.nTicksPerFrame = 1000;
	d.url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:sPath.c_str()]];
	[NSFileManager.defaultManager removeItemAtURL:d.url error:nil];
	NSError	*err = nil;
	d.writer = [AVAssetWriter assetWriterWithURL:d.url fileType:AVFileTypeQuickTimeMovie error:&err];
	if (!d.writer)
		return Impl::Fail(pError, err.localizedDescription ?: @"Can't create the video file.");
	// same layout as the renderer's bitmap: BGRA, premultiplied
	NSDictionary	*pixelAttributes = @{
		(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
		(id)kCVPixelBufferWidthKey: @(d.nWidth),
		(id)kCVPixelBufferHeightKey: @(d.nHeight),
		(id)kCVPixelBufferIOSurfacePropertiesKey: @{},
	};
	d.adaptor = nil;
	d.ReleaseHap();
	d.bStraightAlpha = codec == CODEC_PRORES_4444;
	if (IsHap(codec)) {
		// HAP frames are made here and passed through: the movie's track
		// is described by its four-character code (Vidvox's HAP spec),
		// 24 bits deep, or 32 with alpha
		d.hapCodec = HapEncoder::Format(codec - CODEC_HAP);
		NSDictionary	*extensions = @{
			(__bridge NSString *)kCMFormatDescriptionExtension_FormatName:
				[NSString stringWithUTF8String:HapEncoder::Name(d.hapCodec)],
			(__bridge NSString *)kCMFormatDescriptionExtension_Depth: @(HapEncoder::HasAlpha(d.hapCodec) ? 32 : 24),
		};
		if (CMVideoFormatDescriptionCreate(nullptr, HapEncoder::CodecType(d.hapCodec), d.nWidth, d.nHeight,
			(__bridge CFDictionaryRef)extensions, &d.hapFormat) != noErr)
			return Impl::Fail(pError, @"Can't describe the HAP video.");
		if (CVPixelBufferPoolCreate(nullptr, nullptr, (__bridge CFDictionaryRef)pixelAttributes, &d.hapPool) != kCVReturnSuccess)
			return Impl::Fail(pError, @"Can't make the video's frames.");
		d.input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:nil
			sourceFormatHint:d.hapFormat];
		d.input.expectsMediaDataInRealTime = NO;
	} else {
		NSString	*codecType = AVVideoCodecTypeH264;
		if (codec == CODEC_HEVC)
			codecType = AVVideoCodecTypeHEVC;
		else if (codec == CODEC_PRORES_422)
			codecType = AVVideoCodecTypeAppleProRes422;
		else if (codec == CODEC_PRORES_4444)
			codecType = AVVideoCodecTypeAppleProRes4444;
		NSMutableDictionary	*settings = [@{
			AVVideoCodecKey: codecType,
			AVVideoWidthKey: @(d.nWidth),
			AVVideoHeightKey: @(d.nHeight),
			// Whorld draws sRGB values. sRGB shares Rec. 709's primaries; tag the
			// sRGB transfer curve so color-managed players show the same colors
			// (tagging the 709 curve brightens everything by a couple of levels)
			AVVideoColorPropertiesKey: @{
				AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
				AVVideoTransferFunctionKey: (__bridge NSString *)kCVImageBufferTransferFunction_sRGB,
				AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
			},
		} mutableCopy];
		if (codec == CODEC_H264 || codec == CODEC_HEVC) {
			// Rings are fine detail with hard edges, so use a generous bit rate:
			// a quarter of a bit per pixel per frame (HEVC needs as much here)
			double	fBitsPerPixel = 0.25;
			double	fBitRate = d.nWidth * double(d.nHeight) * fFrameRate * fBitsPerPixel;
			settings[AVVideoCompressionPropertiesKey] = @{
				AVVideoAverageBitRateKey: @(std::min(fBitRate, 400e6)),
				AVVideoExpectedSourceFrameRateKey: @(fFrameRate),
			};
		}
		d.input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
		d.input.expectsMediaDataInRealTime = NO;
		d.adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:d.input
			sourcePixelBufferAttributes:pixelAttributes];
	}
	if (![d.writer canAddInput:d.input])
		return Impl::Fail(pError, @"This video format isn't supported.");
	[d.writer addInput:d.input];
	if (fAudioRate > 0) {
		AudioChannelLayout	layout = {};
		layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo;
		NSDictionary	*audio = bAudioPCM ? @{	// uncompressed: sample-exact ends
			AVFormatIDKey: @(kAudioFormatLinearPCM),
			AVSampleRateKey: @(fAudioRate),
			AVNumberOfChannelsKey: @2,
			AVChannelLayoutKey: [NSData dataWithBytes:&layout length:sizeof(layout)],
			AVLinearPCMBitDepthKey: @24,
			AVLinearPCMIsFloatKey: @NO,
			AVLinearPCMIsBigEndianKey: @NO,
			AVLinearPCMIsNonInterleaved: @NO,
		} : @{
			AVFormatIDKey: @(kAudioFormatMPEG4AAC),
			AVSampleRateKey: @(fAudioRate),
			AVNumberOfChannelsKey: @2,
			AVChannelLayoutKey: [NSData dataWithBytes:&layout length:sizeof(layout)],
			AVEncoderBitRateKey: @256000,
		};
		d.audioInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:audio];
		d.audioInput.expectsMediaDataInRealTime = NO;
		if (![d.writer canAddInput:d.audioInput])
			return Impl::Fail(pError, @"Can't add the audio track.");
		[d.writer addInput:d.audioInput];
	}
	if (![d.writer startWriting])
		return Impl::Fail(pError, d.writer.error.localizedDescription ?: @"Can't start writing the video.");
	[d.writer startSessionAtSourceTime:kCMTimeZero];
	d.iFrame = 0;
	d.metal.reset();
	if (bAllowMetal && MetalRenderer::CanDrawCoverage(d.nWidth, d.nHeight)) {
		d.metal = std::make_unique<MetalRenderer>(d.nWidth, d.nHeight, 1, 0);	// coverage mode, as the live view
		if (!d.metal->IsValid())
			d.metal.reset();	// Core Graphics, then
	}
	return true;
}

bool VideoWriter::UsesMetal() const { return m_pImpl->metal != nullptr; }

IRenderer* VideoWriter::BeginFrame()
{
	Impl&	d = *m_pImpl;
	if (!d.writer || d.pixelBuffer)
		return nullptr;
	CVPixelBufferPoolRef	pool = d.Pool();
	if (!pool || CVPixelBufferPoolCreatePixelBuffer(nullptr, pool, &d.pixelBuffer) != kCVReturnSuccess)
		return nullptr;
	d.bFrameDone = false;
	return d.StartDrawing(d.pixelBuffer);
}

IRenderer* VideoWriter::BeginBlend()
{
	Impl&	d = *m_pImpl;
	if (!d.pixelBuffer || d.bFrameDone || d.blendBuffer)
		return nullptr;
	d.FinishDrawing(d.pixelBuffer);
	d.bFrameDone = true;
	CVPixelBufferPoolRef	pool = d.Pool();
	if (!pool || CVPixelBufferPoolCreatePixelBuffer(nullptr, pool, &d.blendBuffer) != kCVReturnSuccess) {
		d.blendBuffer = nullptr;
		return nullptr;
	}
	return d.StartDrawing(d.blendBuffer);
}

bool VideoWriter::EndBlend(double fWeight, std::string* pError)
{
	Impl&	d = *m_pImpl;
	if (!d.blendBuffer)
		return Impl::Fail(pError, @"No blend was begun.");
	d.FinishDrawing(d.blendBuffer);
	// frame = frame + (blend - frame) * weight, per byte (premultiplied BGRA)
	int	nWeight = int(std::lround(std::min(std::max(fWeight, 0.0), 1.0) * 256));
	CVPixelBufferLockBaseAddress(d.pixelBuffer, 0);
	CVPixelBufferLockBaseAddress(d.blendBuffer, kCVPixelBufferLock_ReadOnly);
	uint8_t	*pDst = static_cast<uint8_t *>(CVPixelBufferGetBaseAddress(d.pixelBuffer));
	const uint8_t	*pSrc = static_cast<const uint8_t *>(CVPixelBufferGetBaseAddress(d.blendBuffer));
	size_t	nDstStride = CVPixelBufferGetBytesPerRow(d.pixelBuffer);
	size_t	nSrcStride = CVPixelBufferGetBytesPerRow(d.blendBuffer);
	for (int y = 0; y < d.nHeight; y++) {
		uint8_t	*pD = pDst + y * nDstStride;
		const uint8_t	*pS = pSrc + y * nSrcStride;
		for (int x = 0; x < d.nWidth * 4; x++)
			pD[x] = uint8_t(pD[x] + (((int(pS[x]) - int(pD[x])) * nWeight + 128) >> 8));
	}
	CVPixelBufferUnlockBaseAddress(d.blendBuffer, kCVPixelBufferLock_ReadOnly);
	CVPixelBufferUnlockBaseAddress(d.pixelBuffer, 0);
	CVPixelBufferRelease(d.blendBuffer);
	d.blendBuffer = nullptr;
	return true;
}

bool VideoWriter::EndFrame(std::string* pError)
{
	Impl&	d = *m_pImpl;
	if (!d.pixelBuffer)
		return Impl::Fail(pError, @"No frame was begun.");
	if (!d.bFrameDone)
		d.FinishDrawing(d.pixelBuffer);
	d.bFrameDone = false;
	// offline encoding: wait until the encoder can take another frame
	d.PumpAudio();
	while (!d.input.readyForMoreMediaData && d.writer.status == AVAssetWriterStatusWriting) {
		std::this_thread::sleep_for(std::chrono::milliseconds(1));
		d.PumpAudio();
	}
	CMTime	t = CMTimeMake(d.iFrame * d.nTicksPerFrame, d.nTimeScale);
	// The frames are premultiplied (see Open). ProRes 4444 keeps alpha,
	// and players take it as straight whatever the file says, so make it
	// straight and say so; else anything see-through comes out too dark
	// where it's layered (HAP's encoder makes alpha straight itself)
	if (d.bStraightAlpha) {
		d.MakeAlphaStraight(d.pixelBuffer);
		CVBufferSetAttachment(d.pixelBuffer, kCVImageBufferAlphaChannelModeKey,
			kCVImageBufferAlphaChannelMode_StraightAlpha, kCVAttachmentMode_ShouldPropagate);
	}
	BOOL	bOk = d.writer.status == AVAssetWriterStatusWriting
		&& (d.adaptor ? [d.adaptor appendPixelBuffer:d.pixelBuffer withPresentationTime:t] : d.AppendHap(d.pixelBuffer, t));
	CVPixelBufferRelease(d.pixelBuffer);
	d.pixelBuffer = nullptr;
	if (!bOk)
		return Impl::Fail(pError, d.writer.error.localizedDescription ?: @"Can't encode the frame.");
	d.iFrame++;
	return true;
}

void VideoWriter::AppendAudio(CMSampleBufferRef buffer)
{
	Impl&	d = *m_pImpl;
	if (!d.audioInput || !buffer)
		return;
	CFRetain(buffer);
	d.audioQueue.push_back(buffer);
	d.PumpAudio();
}

void VideoWriter::EndAudio()
{
	Impl&	d = *m_pImpl;
	d.bAudioEnding = true;
	d.PumpAudio();
}

bool VideoWriter::Close(std::string* pError, double fEndSeconds)
{
	Impl&	d = *m_pImpl;
	if (!d.writer)
		return true;
	[d.input markAsFinished];
	if (d.audioInput) {	// the rest of the audio, now that the video is done
		while (!d.audioQueue.empty() && d.writer.status == AVAssetWriterStatusWriting) {
			d.PumpAudio();
			if (!d.audioQueue.empty())
				std::this_thread::sleep_for(std::chrono::milliseconds(1));
		}
		d.ClearAudio();
		if (!d.bAudioFinished)
			[d.audioInput markAsFinished];
	}
	if (fEndSeconds > 0 && d.writer.status == AVAssetWriterStatusWriting)	// exactly this long (a loop)
		[d.writer endSessionAtSourceTime:CMTimeMakeWithSeconds(fEndSeconds, 48000 * 1000)];
	dispatch_semaphore_t	done = dispatch_semaphore_create(0);
	[d.writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	bool	bOk = d.writer.status == AVAssetWriterStatusCompleted;
	NSString	*msg = d.writer.error.localizedDescription;
	d.writer = nil;
	d.input = nil;
	d.adaptor = nil;
	d.audioInput = nil;
	d.ReleaseHap();
	return bOk ? true : Impl::Fail(pError, msg ?: @"Can't finish the video file.");
}

void VideoWriter::Cancel()
{
	Impl&	d = *m_pImpl;
	if (d.blendBuffer) {	// drawing the blend's picture: its renderer's
		if (d.renderer) {
			d.renderer.reset();
			CVPixelBufferUnlockBaseAddress(d.blendBuffer, 0);
		} else if (d.metal) {
			d.metal->EndFrame();
			d.metal->WaitUntilDone();
			d.metal->SetTargetSurface(nullptr);
		}
		CVPixelBufferRelease(d.blendBuffer);
		d.blendBuffer = nullptr;
	}
	if (d.pixelBuffer) {
		if (d.bFrameDone) {
			// its drawing's finished
		} else if (d.renderer) {
			d.renderer.reset();
			CVPixelBufferUnlockBaseAddress(d.pixelBuffer, 0);
		} else if (d.metal) {
			d.metal->EndFrame();
			d.metal->WaitUntilDone();
			d.metal->SetTargetSurface(nullptr);
		}
		CVPixelBufferRelease(d.pixelBuffer);
		d.pixelBuffer = nullptr;
		d.bFrameDone = false;
	}
	d.ClearAudio();
	if (d.writer) {
		[d.writer cancelWriting];
		d.writer = nil;
		d.input = nil;
		d.adaptor = nil;
		d.audioInput = nil;
	}
	d.ReleaseHap();
	if (d.url)
		[NSFileManager.defaultManager removeItemAtURL:d.url error:nil];
}

bool ExportMovieVideo(WhorldEngine& eng, const std::string& sPath, const VideoExportOptions& opts,
	const std::function<bool(int64_t, int64_t)>& progress, std::string* pError)
{
	WhorldEngine::MovieState	ms = eng.GetMovieState();
	if (ms.nIOState != SnapMovie::IO_READ || ms.nFrameCount <= 0) {
		if (pError)
			*pError = "No movie is playing.";
		return false;
	}
	int64_t	nStart = std::min(std::max<int64_t>(opts.nStartFrame, 0), ms.nFrameCount - 1);
	int64_t	nEnd = opts.nEndFrame < 0 ? ms.nFrameCount - 1 : std::min(opts.nEndFrame, ms.nFrameCount - 1);
	if (nEnd < nStart) {
		if (pError)
			*pError = "The frame range is empty.";
		return false;
	}
	// frame size: as for image export, then rounded down to even; the
	// rounded size is passed as the image size so scaling uses it
	IntSize	sz = eng.GetCaptureSize(opts.nFlags, opts.szImage);
	sz.cx &= ~1;
	sz.cy &= ~1;
	uint32_t	nFlags = opts.nFlags & ~uint32_t(WhorldBase::EF_USE_VIEW_SIZE);
	int64_t	nFrames = nEnd - nStart + 1;	// movie frames
	// a seamless loop (2026-11-29): the first nCrossfade are its lead-in,
	// which its last frames fade into; the video is the rest, from the
	// downbeat
	int64_t	nFade = std::min(std::max<int64_t>(opts.nCrossfade, 0), nFrames - 1);
	int64_t	nLoop = nFrames - nFade;	// movie frames the video shows
	int64_t	nFirst = nStart + nFade;	// its first
	// Phase 10.4: a lower frame rate takes the movie frame nearest each
	// video frame's time (120 to 60 or 30: every second or fourth)
	double	fRate = opts.fFrameRate > 0 && opts.fFrameRate < ms.fFrameRate ? opts.fFrameRate : ms.fFrameRate;
	double	fStep = ms.fFrameRate > 0 ? ms.fFrameRate / fRate : 1;	// movie frames per video frame
	int64_t	nTotal = std::max<int64_t>(int64_t(std::floor(double(nLoop) / fStep + 1e-9)), 1);	// video frames
	double	fDuration = opts.fDuration > 0 ? opts.fDuration : 0;	// exact (a loop's sound's length)
	if (fDuration > 0) {	// the frames that start before it, as far as the movie goes
		int64_t	nFit = std::max<int64_t>(int64_t(std::ceil(fDuration * fRate - 1e-9)), 1);
		int64_t	nHave = int64_t(std::floor(double(nLoop - 1) / fStep + 1e-9)) + 1;
		nTotal = std::min(nFit, nHave);
	}
	// Phase 10.3: the recorded sound, from the first frame's time, as long
	// as the frames; decoded ahead of them as the encoder wants
	std::unique_ptr<AudioSource>	pAudio;
	if (!opts.sAudioPath.empty() && ms.fFrameRate > 0) {
		pAudio = std::make_unique<AudioSource>(false);
		NSURL	*url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:opts.sAudioPath.c_str()]];
		// the movie's own sound starts at its first frame, a loop's at its
		// downbeat, after the lead-in: either way, the range's start
		double	fAudioStart = opts.fAudioStart >= 0 ? opts.fAudioStart : double(nStart) / ms.fFrameRate;
		double	fLength = fDuration > 0 ? fDuration : double(nTotal) / fRate;
		if (!pAudio->Open(url, fAudioStart, fLength, pError))
			return false;
		double	fFade = double(nFade) / ms.fFrameRate;	// a loop's end into the sound before its start (2026-12-16)
		if (nFade > 0 && fAudioStart >= fFade - 1e-6)
			pAudio->SetCrossfade(url, std::max(fAudioStart - fFade, 0.0), fFade, fLength);
	}
	VideoWriter	writer;
	if (!writer.Open(sPath, sz.cx, sz.cy, fRate, opts.codec, pError, pAudio ? kAudioSourceRate : 0, opts.bMetal, opts.bAudioPCM))
		return false;
	auto	decodeTo = [&](int64_t nUntil) {	// as ExportAudioReactiveVideo
		while (pAudio && pAudio->Decoded() < nUntil && !pAudio->AtEnd()) {
			if (CMSampleBufferRef buf = pAudio->Next()) {
				writer.AppendAudio(buf);
				CFRelease(buf);
			} else {
				writer.EndAudio();
			}
		}
	};
	if (!eng.MovieExportStart(nFirst)) {	// pauses playback and seeks
		writer.Cancel();
		if (pError)
			*pError = "Can't seek to the first frame.";
		return false;
	}
	for (int64_t i = 0; i < nTotal; i++) {
		// the encoder interleaves sound and picture and waits for sound
		// ahead of the frames: keep it two seconds ahead
		decodeTo(static_cast<int64_t>((double(i) / fRate + 2) * kAudioSourceRate));
		int64_t	iFrame = std::min(nFirst + (fStep != 1 ? std::llround(double(i) * fStep) : i), nEnd);
		if (fStep != 1 || nFade > 0) {	// a lower rate: to the nearest movie frame; a loop's lead-in moved it
			if (!eng.MovieExportStart(iFrame)) {
				writer.Cancel();
				if (pError)
					*pError = "Can't seek to frame " + std::to_string(iFrame) + ".";
				return false;
			}
		}
		if (!eng.MovieExportStep()) {	// read exactly one frame
			writer.Cancel();
			if (pError)
				*pError = "Can't read frame " + std::to_string(iFrame) + ".";
			return false;
		}
		IRenderer	*pRenderer = writer.BeginFrame();
		if (!pRenderer) {
			writer.Cancel();
			if (pError)
				*pError = "Can't get a video frame buffer.";
			return false;
		}
		eng.DrawCapture(*pRenderer, nFlags, sz);
		int64_t	iInFade = iFrame - nFirst - (nLoop - nFade);	// how far into the loop's last nFade frames
		if (nFade > 0 && iInFade >= 0) {	// the loop's end: fading into the lead-in, which leads to its first frame
			int64_t	iTail = nStart + iInFade;
			double	fTail = (double(iInFade) + 0.5) / double(nFade);
			IRenderer	*pBlend = nullptr;
			if (!eng.MovieExportStart(iTail) || !eng.MovieExportStep() || !(pBlend = writer.BeginBlend())) {
				writer.Cancel();
				if (pError)
					*pError = "Can't read frame " + std::to_string(iTail) + ".";
				return false;
			}
			eng.DrawCapture(*pBlend, nFlags, sz);
			if (!writer.EndBlend(fTail, pError)) {
				writer.Cancel();
				return false;
			}
		}
		if (!writer.EndFrame(pError)) {
			writer.Cancel();
			return false;
		}
		if (progress && !progress(i + 1, nTotal)) {	// canceled
			writer.Cancel();
			if (pError)
				*pError = "Canceled.";
			return false;
		}
	}
	if (pAudio) {	// the rest of the range's sound, then no more
		decodeTo(INT64_MAX);
		writer.EndAudio();
	}
	return writer.Close(pError, fDuration);
}

} // namespace whorld
