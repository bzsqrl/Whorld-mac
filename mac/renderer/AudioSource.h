// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// An audio file decoded for a video's sound track (AVAssetReader, resampled
// to 48 kHz stereo float), a buffer at a time: the audio-reactive export
// (9.9) and a movie's recorded sound (Phase 10.3). Objective-C++ only.
// Moved here from AudioVideoExport.mm, unchanged but for the mono copy
// being optional.

#pragma once

#import <AVFoundation/AVFoundation.h>

#include <algorithm>
#include <cstdint>
#include <string>
#include <vector>

namespace whorld {

const double kAudioSourceRate = 48000;

// The audio file, decoded a buffer at a time
class AudioSource {
public:
	explicit AudioSource(bool bMono = true) : m_bMono(bMono) {}	// bMono: keep a mono copy for analysis (Pending)
	~AudioSource() { [m_reader cancelReading]; }

	// the file's length in seconds, or a negative number if it can't be read
	static double Length(NSURL *url)
	{
		NSError	*err = nil;
		AVAudioFile	*file = [[AVAudioFile alloc] initForReading:url error:&err];
		if (!file || file.processingFormat.sampleRate <= 0)
			return -1;
		return static_cast<double>(file.length) / file.processingFormat.sampleRate;
	}

	bool Open(NSURL *url, double fStart, double fDuration, std::string* pError)
	{
		AVURLAsset	*asset = [AVURLAsset URLAssetWithURL:url options:nil];
		__block NSArray<AVAssetTrack *>	*tracks = nil;
		dispatch_semaphore_t	done = dispatch_semaphore_create(0);
		[asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *a, NSError *) {
			tracks = a;
			dispatch_semaphore_signal(done);
		}];
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
		if (!tracks.count)
			return Fail(pError, "The audio file has no sound in it.");
		NSError	*err = nil;
		m_reader = [AVAssetReader assetReaderWithAsset:asset error:&err];
		if (!m_reader)
			return Fail(pError, err.localizedDescription.UTF8String ?: "Can't read the audio file.");
		m_output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tracks.firstObject outputSettings:@{
			AVFormatIDKey: @(kAudioFormatLinearPCM),
			AVSampleRateKey: @(kAudioSourceRate),
			AVNumberOfChannelsKey: @2,
			AVLinearPCMBitDepthKey: @32,
			AVLinearPCMIsFloatKey: @YES,
			AVLinearPCMIsNonInterleaved: @NO,
			AVLinearPCMIsBigEndianKey: @NO,
		}];
		m_output.alwaysCopiesSampleData = NO;
		if (![m_reader canAddOutput:m_output])
			return Fail(pError, "Can't decode the audio file.");
		[m_reader addOutput:m_output];
		m_reader.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(fStart, 48000), CMTimeMakeWithSeconds(fDuration, 48000));
		if (![m_reader startReading])
			return Fail(pError, m_reader.error.localizedDescription.UTF8String ?: "Can't decode the audio file.");
		return true;
	}

	// Decodes the next buffer: its mono samples are added to the pending
	// ones, and the buffer, retimed from 0, is returned for the sound track
	// (the caller releases it). Null at the end.
	CMSampleBufferRef Next()
	{
		if (m_bEnd)
			return nullptr;
		CMSampleBufferRef	buf = [m_output copyNextSampleBuffer];
		if (!buf) {
			m_bEnd = true;
			return nullptr;
		}
		CMItemCount	nFrames = CMSampleBufferGetNumSamples(buf);
		AudioBufferList	abl = {};
		CMBlockBufferRef	block = nullptr;
		if (CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(buf, nullptr, &abl, sizeof(abl), nullptr, nullptr,
			kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, &block) == noErr && abl.mNumberBuffers == 1) {
			const float	*p = static_cast<const float *>(abl.mBuffers[0].mData);
			if (m_bMono) {
			size_t	n = std::min<size_t>(nFrames, abl.mBuffers[0].mDataByteSize / (2 * sizeof(float)));
				for (size_t i = 0; i < n; i++)
					m_aMono.push_back(0.5f * (p[2 * i] + p[2 * i + 1]));
			}
		}
		if (block)
			CFRelease(block);
		// contiguous times from 0, at the decoded sample count
		CMSampleTimingInfo	timing = {CMTimeMake(1, static_cast<int32_t>(kAudioSourceRate)),
			CMTimeMake(m_nDecoded, static_cast<int32_t>(kAudioSourceRate)), kCMTimeInvalid};
		CMSampleBufferRef	retimed = nullptr;
		CMSampleBufferCreateCopyWithNewTiming(nullptr, buf, 1, &timing, &retimed);
		CFRelease(buf);
		m_nDecoded += nFrames;
		return retimed;
	}

	int64_t	Decoded() const { return m_nDecoded; }
	bool	AtEnd() const { return m_bEnd; }
	// samples decoded but not yet analyzed, from sample Analyzed()
	std::vector<float>&	Pending() { return m_aMono; }

private:
	AVAssetReader	*m_reader = nil;
	AVAssetReaderTrackOutput	*m_output = nil;
	std::vector<float>	m_aMono;
	bool	m_bMono;
	int64_t	m_nDecoded = 0;
	bool	m_bEnd = false;

	static bool Fail(std::string* pError, const char* psz)
	{
		if (pError)
			*pError = psz;
		return false;
	}
};

} // namespace whorld
