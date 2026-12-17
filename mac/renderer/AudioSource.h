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
// being optional, and a seamless loop's crossfade (2026-12-16).

#pragma once

#import <AVFoundation/AVFoundation.h>

#include <algorithm>
#include <cmath>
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

	// A seamless loop's sound (2026-12-16): the last fFade seconds of the
	// fDuration opened fade (equal power) into the fFade seconds of the same
	// file from fLeadStart, the sound just before the loop's start, so its
	// end leads into its start. Call after Open; false if the lead can't
	// be read (the sound is then left as it is).
	bool SetCrossfade(NSURL *url, double fLeadStart, double fFade, double fDuration)
	{
		AudioSource	lead(false);
		if (fFade <= 0 || fLeadStart < 0 || !lead.Open(url, fLeadStart, fFade, nullptr))
			return false;
		std::vector<float>	a;
		while (CMSampleBufferRef buf = lead.Next()) {
			AudioBufferList	abl = {};
			CMBlockBufferRef	block = nullptr;
			if (CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(buf, nullptr, &abl, sizeof(abl), nullptr, nullptr,
				kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, &block) == noErr && abl.mNumberBuffers == 1) {
				const float	*p = static_cast<const float *>(abl.mBuffers[0].mData);
				a.insert(a.end(), p, p + abl.mBuffers[0].mDataByteSize / sizeof(float));
			}
			if (block)
				CFRelease(block);
			CFRelease(buf);
		}
		int64_t	nFade = std::llround(fFade * kAudioSourceRate);
		a.resize(size_t(2 * nFade), 0.0f);	// silence past the file's end
		m_aLead = std::move(a);
		m_nFadeFrom = std::llround(fDuration * kAudioSourceRate) - nFade;
		return nFade > 0;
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
		if (!m_aLead.empty() && m_nDecoded + nFrames > m_nFadeFrom)
			buf = Faded(buf, nFrames);	// a loop's end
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
	std::vector<float>	m_aLead;	// a loop's lead-in sound, stereo, its fade's length
	int64_t	m_nFadeFrom = 0;	// the sample its fade starts on

	// a copy of the buffer (released) with its samples in the fade mixed
	// with the lead-in's; the buffer itself if it can't be copied
	CMSampleBufferRef Faded(CMSampleBufferRef buf, CMItemCount nFrames)
	{
		AudioBufferList	abl = {};
		CMBlockBufferRef	block = nullptr;
		if (CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(buf, nullptr, &abl, sizeof(abl), nullptr, nullptr,
			kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, &block) != noErr || abl.mNumberBuffers != 1) {
			if (block)
				CFRelease(block);
			return buf;
		}
		size_t	n = std::min<size_t>(nFrames, abl.mBuffers[0].mDataByteSize / (2 * sizeof(float)));
		std::vector<float>	mix(static_cast<const float *>(abl.mBuffers[0].mData), static_cast<const float *>(abl.mBuffers[0].mData) + 2 * n);
		CFRelease(block);
		int64_t	nFade = int64_t(m_aLead.size() / 2);
		for (size_t i = 0; i < n; i++) {
			int64_t	j = m_nDecoded + int64_t(i) - m_nFadeFrom;	// into the fade
			if (j < 0)
				continue;
			float	fOut = 0, fIn = 1;
			const float	*pLead = &m_aLead[2 * size_t(std::min(j, nFade - 1))];
			if (j < nFade) {
				double	w = (double(j) + 0.5) / double(nFade) * M_PI / 2;
				fOut = float(std::cos(w));
				fIn = float(std::sin(w));
			}
			mix[2 * i] = mix[2 * i] * fOut + pLead[0] * fIn;
			mix[2 * i + 1] = mix[2 * i + 1] * fOut + pLead[1] * fIn;
		}
		CMBlockBufferRef	out = nullptr;
		size_t	nBytes = mix.size() * sizeof(float);
		CMSampleBufferRef	copy = nullptr;
		if (CMBlockBufferCreateWithMemoryBlock(nullptr, nullptr, nBytes, nullptr, nullptr, 0, nBytes, kCMBlockBufferAssureMemoryNowFlag, &out) == noErr
			&& CMBlockBufferReplaceDataBytes(mix.data(), out, 0, nBytes) == noErr
			&& CMAudioSampleBufferCreateReadyWithPacketDescriptions(nullptr, out, CMSampleBufferGetFormatDescription(buf),
				CMItemCount(n), CMSampleBufferGetPresentationTimeStamp(buf), nullptr, &copy) == noErr) {
			CFRelease(out);
			CFRelease(buf);
			return copy;
		}
		if (out)
			CFRelease(out);
		return buf;
	}

	static bool Fail(std::string* pError, const char* psz)
	{
		if (pError)
			*pError = psz;
		return false;
	}
};

} // namespace whorld
