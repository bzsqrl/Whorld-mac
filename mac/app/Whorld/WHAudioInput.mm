// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Audio input for modulation; see WHAudioInput.h and AUDIO_PLAN.md.
//
// Threads: the device's IO thread (InputProc) only mixes the chosen
// channels into a lock-free ring; an analysis thread drains it through the
// AudioAnalyzer and publishes the results in two lock-free triple buffers,
// one for the render thread (WHAudioInputRead) and one for the meter
// (reading). The main thread starts and stops the device. Nothing on the
// IO thread allocates, locks or calls Objective-C.
//
// Process taps (macOS 14.2; 9.8): a tap on an app's processes (or on all of
// them) goes into a private aggregate device of its own, which the same
// input unit then reads like any other device. The sound still plays as
// usual (unmuted).

#import "WHAudioInput.h"

#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>

#include "whorld/AudioAnalyzer.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <mutex>
#include <string>
#include <mach/mach_time.h>
#include <thread>
#include <vector>

namespace {

double SteadySeconds()
{
	return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

struct Published {
	whorld::ModSources	src;
	double	fTime = 0;	// when published (SteadySeconds), to carry the beat position on to now
	float	levelDb = -200;
	float	tempo = 0;
	bool	beatLocked = false;
	int		beatInBar = -1;
	int		barInPhrase = -1;
};

// One writer, one reader, lock-free: the writer fills Back() and
// publishes; the reader takes the newest published copy.
class TripleBuffer {
public:
	Published&	Back() { return m_buf[m_back]; }
	void	Publish() { m_back = m_mid.exchange(m_back | kFresh, std::memory_order_acq_rel) & 3; }
	const Published&	Read()
	{
		if (m_mid.load(std::memory_order_relaxed) & kFresh)
			m_front = m_mid.exchange(m_front, std::memory_order_acq_rel) & 3;
		return m_buf[m_front];
	}

private:
	static constexpr int	kFresh = 4;
	Published	m_buf[3];
	std::atomic<int>	m_mid{1};
	int		m_back = 0;
	int		m_front = 2;
};

// One producer (the IO thread), one consumer (the analysis thread), lock-free.
class SampleRing {
public:
	explicit SampleRing(size_t nSize) : m_buf(nSize), m_mask(nSize - 1) {}	// a power of two
	void	Push(const float* p, size_t n)
	{
		size_t	w = m_write.load(std::memory_order_relaxed);
		size_t	r = m_read.load(std::memory_order_acquire);
		n = std::min(n, m_buf.size() - (w - r));	// drop what doesn't fit
		for (size_t i = 0; i < n; i++)
			m_buf[(w + i) & m_mask] = p[i];
		m_write.store(w + n, std::memory_order_release);
	}
	size_t	Size() const
	{
		return m_write.load(std::memory_order_acquire) - m_read.load(std::memory_order_acquire);
	}
	size_t	Pop(float* p, size_t nMax)
	{
		size_t	w = m_write.load(std::memory_order_acquire);
		size_t	r = m_read.load(std::memory_order_relaxed);
		size_t	n = std::min(w - r, nMax);
		for (size_t i = 0; i < n; i++)
			p[i] = m_buf[(r + i) & m_mask];
		m_read.store(r + n, std::memory_order_release);
		return n;
	}

private:
	std::vector<float>	m_buf;
	size_t	m_mask;
	std::atomic<size_t>	m_write{0};
	std::atomic<size_t>	m_read{0};
};

// A movie's sound (PORT_PLAN Phase 10.3): the chosen channels as stereo
// (one channel on both sides), from the movie's first frame to its end,
// into a 24-bit WAV beside it. The IO thread pushes each buffer with its
// host time (lock-free); a writer thread drains it to the file; the render
// thread gives the movie's start and stop host times. Sample 0 of the file
// is the first frame's time: a gap (no sound yet, or a device restart) is
// written as silence, and the file ends at the stop time.
class SoundRecorder {
public:
	// IO thread
	bool	Armed() const { return m_bArmed.load(std::memory_order_acquire); }
	// a seamless loop's sound from before its start (2026-12-16): the
	// last so many seconds are kept while not recording
	bool	Listening() const { return m_fListen.load(std::memory_order_acquire) > 0; }
	void	Push(const float* pStereo, UInt32 nFrames, uint64_t nHost, double fRate)
	{
		if (fRate != m_fRate) {
			if (Armed())
				return;	// the device changed rate: no more
			m_fRate = fRate;	// listening: the device's
		}
		uint64_t	nIdx = m_nPushed.load(std::memory_order_relaxed);
		uint64_t	nAnchorHost = m_nAnchorHost.load(std::memory_order_relaxed);
		if (nHost && nAnchorHost) {	// a gap (buffers lost, the device restarted): silence, so what follows keeps its time
			uint64_t	nAnchorIdx = m_nAnchorIdx.load(std::memory_order_relaxed);
			double	fGap = (HostSeconds(int64_t(nHost) - int64_t(nAnchorHost)) - double(nIdx - nAnchorIdx) / fRate) * fRate;
			if (fGap > 64 && fGap < 10 * fRate) {
				static const float	kZero[2 * 256] = {};
				for (int64_t nLeft = std::llround(fGap); nLeft > 0; ) {
					size_t	n = size_t(std::min<int64_t>(nLeft, 256));
					m_ring.Push(kZero, 2 * n);
					nLeft -= int64_t(n);
					nIdx += n;
				}
			}
		}
		if (nHost) {	// anchor: the host time of sample nIdx (a seqlock: idx, then host)
			m_nAnchorSeq.fetch_add(1, std::memory_order_acq_rel);
			m_nAnchorIdx.store(nIdx, std::memory_order_relaxed);
			m_nAnchorHost.store(nHost, std::memory_order_relaxed);
			m_nAnchorSeq.fetch_add(1, std::memory_order_acq_rel);
		}
		m_ring.Push(pStereo, size_t(nFrames) * 2);
		m_nPushed.store(nIdx + nFrames, std::memory_order_release);
	}
	// any thread
	void	SetStart(uint64_t nHost) { if (Armed()) m_nStartHost.store(nHost, std::memory_order_release); }
	void	SetStop(uint64_t nHost) { if (Armed()) m_nStopHost.store(nHost, std::memory_order_release); }
	// main thread: keep the last fSeconds of sound while not recording (0:
	// none), so a recording's sound can start that much before its first
	// frame. A thread drops what's older while no recording takes it.
	void	SetListen(double fSeconds)
	{
		m_fListen.store(std::max(fSeconds, 0.0), std::memory_order_release);
		if (fSeconds <= 0 || m_bKeeper.exchange(true))
			return;
		std::thread([this] {
			pthread_setname_np("Whorld movie sound ahead");
			std::vector<float>	buf(2 * 8192);
			for (;;) {
				double	fKeep = m_fListen.load(std::memory_order_acquire);
				{
					std::lock_guard<std::mutex>	lock(m_popMutex);
					if (!Armed()) {	// a recording takes the ring while armed
						size_t	nKeep = fKeep > 0 ? size_t((fKeep + 0.6) * m_fRate) : 0;
						size_t	nAvail = m_ring.Size() / 2;
						while (nAvail > nKeep) {
							size_t	n = m_ring.Pop(buf.data(), std::min(nAvail - nKeep, buf.size() / 2) * 2) / 2;
							if (!n)
								break;
							m_nPopped += int64_t(n);
							nAvail -= n;
						}
						if (fKeep <= 0) {
							m_nAnchorHost.store(0, std::memory_order_release);
							m_bKeeper = false;
							return;
						}
					}
				}
				std::this_thread::sleep_for(std::chrono::milliseconds(20));
			}
		}).detach();
	}
	// main thread: creates the file and starts writing; false, with the
	// reason, if it can't
	bool	Arm(NSString *path, double fRate, std::string& sErr)
	{
		if (m_bBusy) {
			sErr = "A movie's sound is still being written.";
			return false;
		}
		AudioStreamBasicDescription	file = {};
		file.mSampleRate = fRate;
		file.mFormatID = kAudioFormatLinearPCM;
		file.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
		file.mChannelsPerFrame = 2;
		file.mBitsPerChannel = 24;
		file.mBytesPerFrame = file.mBytesPerPacket = 6;
		file.mFramesPerPacket = 1;
		ExtAudioFileRef	ref = nullptr;
		OSStatus	err = ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], kAudioFileWAVEType,
			&file, nullptr, kAudioFileFlags_EraseFile, &ref);
		if (err != noErr) {
			sErr = "The sound file couldn't be made (error " + std::to_string(int(err)) + ").";
			return false;
		}
		AudioStreamBasicDescription	client = {};
		client.mSampleRate = fRate;
		client.mFormatID = kAudioFormatLinearPCM;
		client.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
		client.mChannelsPerFrame = 2;
		client.mBitsPerChannel = 32;
		client.mBytesPerFrame = client.mBytesPerPacket = 8;
		client.mFramesPerPacket = 1;
		ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ClientDataFormat, sizeof(client), &client);
		m_file = ref;
		m_fRate = fRate;
		m_nStartHost = 0;
		m_nStopHost = 0;
		m_bBusy = true;
		m_done = nil;
		m_sError.clear();
		{
			std::lock_guard<std::mutex>	lock(m_popMutex);	// the keeper stops taking the ring
			m_bArmed.store(true, std::memory_order_release);
		}
		std::thread([this] {
			pthread_setname_np("Whorld movie sound");
			WriteLoop();
		}).detach();
		return true;
	}
	// main thread: calls the block (on the main thread) once the file is
	// finished, or now if there's none
	void	WhenDone(void (^block)(NSString *))
	{
		std::lock_guard<std::mutex>	lock(m_mutex);
		if (!m_bBusy) {	// finished already (its error, once), or none
			NSString	*err = m_sError.empty() ? nil : @(m_sError.c_str());
			m_sError.clear();
			dispatch_async(dispatch_get_main_queue(), ^{ block(err); });
			return;
		}
		m_done = [block copy];
	}
	void	Cancel() { m_bCancel = true; }
	bool	Busy() const { return m_bBusy; }

private:
	static double	HostSeconds(int64_t nTicks)
	{
		static mach_timebase_info_data_t	tb = [] { mach_timebase_info_data_t t; mach_timebase_info(&t); return t; }();
		return double(nTicks) * tb.numer / tb.denom * 1e-9;
	}
	// the sample index at a host time, from the latest anchor; false if none yet
	bool	IndexAt(uint64_t nHost, int64_t& nIdx) const
	{
		for (;;) {
			uint64_t	s0 = m_nAnchorSeq.load(std::memory_order_acquire);
			uint64_t	idx = m_nAnchorIdx.load(std::memory_order_relaxed);
			uint64_t	host = m_nAnchorHost.load(std::memory_order_relaxed);
			uint64_t	s1 = m_nAnchorSeq.load(std::memory_order_acquire);
			if (s0 != s1 || (s0 & 1))
				continue;
			if (!host)
				return false;
			nIdx = int64_t(idx) + std::llround(HostSeconds(int64_t(nHost) - int64_t(host)) * m_fRate);
			return true;
		}
	}
	void	Write(const float* p, size_t nFrames)
	{
		if (!nFrames || !m_sError.empty())
			return;
		AudioBufferList	abl = {1, {{2, UInt32(nFrames * 8), const_cast<float *>(p)}}};
		OSStatus	err = ExtAudioFileWrite(m_file, UInt32(nFrames), &abl);
		if (err != noErr)
			m_sError = "The sound file couldn't be written (error " + std::to_string(int(err)) + ").";
	}
	void	WriteSilence(int64_t nFrames)
	{
		std::vector<float>	zero(2 * 4096, 0.0f);
		while (nFrames > 0) {
			size_t	n = size_t(std::min<int64_t>(nFrames, 4096));
			Write(zero.data(), n);
			nFrames -= int64_t(n);
		}
	}
	void	WriteLoop()
	{
		std::vector<float>	buf(2 * 8192);
		int64_t	nPopped;	// index of the next sample in the ring
		{
			std::lock_guard<std::mutex>	lock(m_popMutex);
			nPopped = m_nPopped;
		}
		int64_t	nWritten = 0;	// samples in the file
		int64_t	nStartIdx = -1;	// the first frame's sample, once known
		int64_t	nLength = -1;	// the file's length, once the stop's known
		double	fIdle = 0;	// seconds with nothing new, after the stop
		while (!m_bCancel) {
			uint64_t	nStart = m_nStartHost.load(std::memory_order_acquire);
			uint64_t	nStop = m_nStopHost.load(std::memory_order_acquire);
			if (nStart && nStartIdx < 0) {
				int64_t	i;
				if (IndexAt(nStart, i))
					nStartIdx = i;
			}
			if (nStart && nStop && nLength < 0)
				nLength = std::max<int64_t>(std::llround(HostSeconds(int64_t(nStop) - int64_t(nStart)) * m_fRate), 0);
			size_t	nAvail = m_ring.Size() / 2;
			if (!nStart) {	// not started: keep half a second, for a start in the recent past (and a loop's sound before it)
				size_t	nKeep = size_t(m_fRate * std::max(0.5, m_fListen.load(std::memory_order_relaxed) + 0.6));
				while (nAvail > nKeep) {
					size_t	n = m_ring.Pop(buf.data(), std::min(nAvail - nKeep, buf.size() / 2) * 2) / 2;
					nPopped += int64_t(n);
					nAvail -= n;
				}
			} else if (nStartIdx >= 0 && nAvail > (nLength >= 0 ? 0 : size_t(m_fRate / 2))) {
				// until the stop's known, half a second stays in the ring, so
				// nothing past the stop is written
				size_t	nMay = nLength >= 0 ? nAvail : nAvail - size_t(m_fRate / 2);
				size_t	n = m_ring.Pop(buf.data(), std::min(nMay, buf.size() / 2) * 2) / 2;
				int64_t	a = nPopped, b = nPopped + int64_t(n);	// this chunk's samples
				nPopped = b;
				int64_t	nFrom = std::max(a, nStartIdx + nWritten);	// what's due next
				int64_t	nTo = nLength >= 0 ? std::min(b, nStartIdx + nLength) : b;
				if (nFrom < nTo) {
					WriteSilence(nFrom - (nStartIdx + nWritten));	// a gap before it
					nWritten = nFrom - nStartIdx;
					Write(buf.data() + 2 * (nFrom - a), size_t(nTo - nFrom));
					nWritten += nTo - nFrom;
				}
				fIdle = 0;
			}
			if (nLength >= 0 && nWritten >= nLength)
				break;	// all of it
			if (nStop) {
				if (!nAvail) {
					fIdle += 0.01;
					if (fIdle > 1)	// no sound coming (the device stopped): silence to the end
						break;
				}
			}
			if (!nAvail || (nLength < 0 && nAvail <= size_t(m_fRate / 2)))
				std::this_thread::sleep_for(std::chrono::milliseconds(10));
		}
		{
			std::lock_guard<std::mutex>	lock(m_popMutex);
			if (!Listening()) {	// what's left, for next time; listening, the keeper's
				m_bArmed.store(false, std::memory_order_release);
				while (size_t n = m_ring.Pop(buf.data(), buf.size()) / 2)
					nPopped += int64_t(n);
				m_nAnchorHost.store(0, std::memory_order_release);
			}
			m_nPopped = nPopped;
			m_bArmed.store(false, std::memory_order_release);
		}
		if (!m_bCancel && nLength > nWritten)
			WriteSilence(nLength - nWritten);
		ExtAudioFileDispose(m_file);
		m_file = nullptr;
		if (m_bCancel)
			m_sError = "Canceled.";
		m_bCancel = false;
		void	(^done)(NSString *) = nil;
		NSString	*err = m_sError.empty() ? nil : @(m_sError.c_str());
		{
			std::lock_guard<std::mutex>	lock(m_mutex);
			m_bBusy = false;
			done = m_done;
			m_done = nil;
			if (done)
				m_sError.clear();	// reported below
		}
		if (done)
			dispatch_async(dispatch_get_main_queue(), ^{ done(err); });
	}

	SampleRing	m_ring{size_t(1) << 21};	// interleaved stereo, about 21 s at 48 kHz (a loop's sound ahead, 2026-12-16)
	std::atomic<bool>	m_bArmed{false};
	std::atomic<double>	m_fListen{0};	// seconds kept while not recording
	std::atomic<bool>	m_bKeeper{false};	// its thread runs
	std::mutex	m_popMutex;	// who takes the ring: the keeper, or a recording
	int64_t	m_nPopped = 0;	// samples taken from the ring, all told
	std::atomic<bool>	m_bBusy{false};
	std::atomic<bool>	m_bCancel{false};
	std::atomic<uint64_t>	m_nPushed{0};
	std::atomic<uint64_t>	m_nAnchorSeq{0};
	std::atomic<uint64_t>	m_nAnchorIdx{0};
	std::atomic<uint64_t>	m_nAnchorHost{0};
	std::atomic<uint64_t>	m_nStartHost{0};
	std::atomic<uint64_t>	m_nStopHost{0};
	std::atomic<double>	m_fRate{0};
	ExtAudioFileRef	m_file = nullptr;
	std::mutex	m_mutex;
	void	(^m_done)(NSString *) = nil;
	std::string	m_sError;
};

SoundRecorder	gSoundRecorder;	// one, for the app's one input

// What the IO callback needs; set up before the unit starts, torn down
// after it stops.
struct Capture {
	AudioUnit	unit = nullptr;
	AudioBufferList	*abl = nullptr;
	std::vector<float>	data;	// abl's buffers
	std::vector<float>	mix;
	UInt32	nMaxFrames = 0;
	UInt32	nChannels = 0;
	UInt32	iFirst = 0;		// channels mixed
	UInt32	nCount = 0;
	SampleRing	*ring = nullptr;
	dispatch_semaphore_t	sem = nullptr;
	std::vector<float>	stereo;	// the movie's sound (Phase 10.3), interleaved
	double	fRate = 0;
};

OSStatus InputProc(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts,
	UInt32 bus, UInt32 nFrames, AudioBufferList *)
{
	Capture	*c = static_cast<Capture *>(ref);
	if (nFrames > c->nMaxFrames)
		return noErr;
	for (UInt32 i = 0; i < c->nChannels; i++) {
		c->abl->mBuffers[i].mDataByteSize = nFrames * sizeof(float);
		c->abl->mBuffers[i].mData = c->data.data() + size_t(i) * c->nMaxFrames;
	}
	OSStatus	err = AudioUnitRender(c->unit, flags, ts, bus, nFrames, c->abl);
	if (err != noErr)
		return err;
	float	*mix = c->mix.data();
	const float	*first = static_cast<const float *>(c->abl->mBuffers[c->iFirst].mData);
	std::copy(first, first + nFrames, mix);
	for (UInt32 ch = c->iFirst + 1; ch < c->iFirst + c->nCount; ch++) {
		const float	*p = static_cast<const float *>(c->abl->mBuffers[ch].mData);
		for (UInt32 i = 0; i < nFrames; i++)
			mix[i] += p[i];
	}
	if (c->nCount > 1) {
		float	fScale = 1.0f / static_cast<float>(c->nCount);
		for (UInt32 i = 0; i < nFrames; i++)
			mix[i] *= fScale;
	}
	c->ring->Push(mix, nFrames);
	if (gSoundRecorder.Armed() || gSoundRecorder.Listening()) {	// a movie's sound: the first two chosen channels
		const float	*l = first;
		const float	*r = c->nCount > 1 ? static_cast<const float *>(c->abl->mBuffers[c->iFirst + 1].mData) : first;
		float	*st = c->stereo.data();
		for (UInt32 i = 0; i < nFrames; i++) {
			st[2 * i] = l[i];
			st[2 * i + 1] = r[i];
		}
		uint64_t	nHost = (ts->mFlags & kAudioTimeStampHostTimeValid) ? ts->mHostTime : 0;
		gSoundRecorder.Push(st, nFrames, nHost, c->fRate);
	}
	dispatch_semaphore_signal(c->sem);
	return noErr;
}

// Core Audio property helpers

template <typename T>
bool GetProp(AudioObjectID obj, AudioObjectPropertySelector sel, T& value,
	AudioObjectPropertyScope scope = kAudioObjectPropertyScopeGlobal)
{
	AudioObjectPropertyAddress	addr = {sel, scope, kAudioObjectPropertyElementMain};
	UInt32	size = sizeof(T);
	return AudioObjectGetPropertyData(obj, &addr, 0, nullptr, &size, &value) == noErr;
}

NSString *StringProp(AudioObjectID obj, AudioObjectPropertySelector sel)
{
	CFStringRef	s = nullptr;
	if (!GetProp(obj, sel, s) || !s)
		return @"";
	return CFBridgingRelease(s);
}

NSInteger InputChannels(AudioObjectID dev)
{
	AudioObjectPropertyAddress	addr = {kAudioDevicePropertyStreamConfiguration,
		kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain};
	UInt32	size = 0;
	if (AudioObjectGetPropertyDataSize(dev, &addr, 0, nullptr, &size) != noErr || !size)
		return 0;
	std::vector<uint8_t>	buf(size);
	auto	*list = reinterpret_cast<AudioBufferList *>(buf.data());
	if (AudioObjectGetPropertyData(dev, &addr, 0, nullptr, &size, list) != noErr)
		return 0;
	NSInteger	n = 0;
	for (UInt32 i = 0; i < list->mNumberBuffers; i++)
		n += list->mBuffers[i].mNumberChannels;
	return n;
}

std::vector<AudioObjectID> AllDevices()
{
	AudioObjectPropertyAddress	addr = {kAudioHardwarePropertyDevices,
		kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	UInt32	size = 0;
	if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &size) != noErr)
		return {};
	std::vector<AudioObjectID>	ids(size / sizeof(AudioObjectID));
	if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size, ids.data()) != noErr)
		return {};
	return ids;
}

AudioObjectID DefaultInputDevice()
{
	AudioObjectID	dev = kAudioObjectUnknown;
	GetProp(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultInputDevice, dev);
	return dev;
}

// Process objects: every process that has used Core Audio (macOS 14.2)
std::vector<AudioObjectID> ProcessObjects()
{
	AudioObjectPropertyAddress	addr = {kAudioHardwarePropertyProcessObjectList,
		kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	UInt32	size = 0;
	if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &size) != noErr)
		return {};
	std::vector<AudioObjectID>	ids(size / sizeof(AudioObjectID));
	if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size, ids.data()) != noErr)
		return {};
	ids.resize(size / sizeof(AudioObjectID));
	return ids;
}

// The app a process belongs to: itself if it's a regular app, else the
// regular app whose bundle ID starts its own (a browser's helpers), or nil
NSRunningApplication *OwningApp(AudioObjectID proc, NSArray<NSRunningApplication *> *regular)
{
	pid_t	pid = 0;
	if (!GetProp(proc, kAudioProcessPropertyPID, pid) || pid <= 0 || pid == getpid())
		return nil;
	NSRunningApplication	*a = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
	if (a && a.activationPolicy == NSApplicationActivationPolicyRegular && a.bundleIdentifier.length)
		return a;
	NSString	*bundle = StringProp(proc, kAudioProcessPropertyBundleID);
	if (!bundle.length)
		return nil;
	for (NSRunningApplication *r in regular) {
		NSString	*rb = r.bundleIdentifier;
		if (rb.length && r.processIdentifier != getpid() && [bundle hasPrefix:[rb stringByAppendingString:@"."]])
			return r;
	}
	return nil;
}

NSArray<NSRunningApplication *> *RegularApps()
{
	NSMutableArray	*a = [NSMutableArray array];
	for (NSRunningApplication *r in NSWorkspace.sharedWorkspace.runningApplications) {
		if (r.activationPolicy == NSApplicationActivationPolicyRegular)
			[a addObject:r];
	}
	return a;
}

// An app's process objects, sorted, so a change shows
std::vector<AudioObjectID> AppProcessObjects(NSString *bundleID)
{
	NSArray	*regular = RegularApps();
	std::vector<AudioObjectID>	ids;
	for (AudioObjectID proc : ProcessObjects()) {
		if ([OwningApp(proc, regular).bundleIdentifier isEqualToString:bundleID])
			ids.push_back(proc);
	}
	std::sort(ids.begin(), ids.end());
	return ids;
}

NSString *const kTapPrefix = @"tap:";
std::atomic<AudioObjectID>	g_tapDevice{kAudioObjectUnknown};	// our tap's private device: not listed as an input
NSString *const kTapAll = @"tap:all";
NSString *const kTapAppPrefix = @"tap:app:";

NSString *RateText(double fRate)
{
	double	k = fRate / 1000;
	return std::fabs(k - std::round(k)) < 1e-6 ? [NSString stringWithFormat:@"%.0f kHz", k]
		: [NSString stringWithFormat:@"%.1f kHz", k];
}

} // namespace

@interface WHAudioDevice ()
- (instancetype)initWithID:(AudioObjectID)dev;
@property (readonly) AudioObjectID deviceID;
@end

@implementation WHAudioDevice
- (instancetype)initWithID:(AudioObjectID)dev
{
	if ((self = [super init])) {
		_deviceID = dev;
		_uid = StringProp(dev, kAudioDevicePropertyDeviceUID);
		_name = StringProp(dev, kAudioObjectPropertyName);
		_channels = InputChannels(dev);
	}
	return self;
}
@end

@interface WHAudioApp ()
- (instancetype)initWithBundleID:(NSString *)bundleID name:(NSString *)name;
@property (readwrite) BOOL playing;
@end

@implementation WHAudioApp
- (instancetype)initWithBundleID:(NSString *)bundleID name:(NSString *)name
{
	if ((self = [super init])) {
		_bundleID = [bundleID copy];
		_name = [name copy];
	}
	return self;
}
@end

@implementation WHAudioInput {
	SampleRing	*_ring;
	Capture	_capture;
	dispatch_semaphore_t	_sem;
	std::thread	_thread;
	std::atomic<bool>	_quit;
	// main thread → analysis thread
	std::mutex	_setMutex;
	whorld::AudioAnalyzer::Settings	_settings;
	bool	_settingsChanged;
	double	_resetRate;		// 0: silent
	bool	_resetPending;
	std::atomic<bool>	_markDownbeat;
	std::atomic<bool>	_resetBars;
	std::atomic<int>	_nudgeBeats;	// beats to nudge, added up
	std::atomic<int64_t>	_alignBeats;	// beats to align the count by, added up (WHBeatClock)
	std::atomic<int>	_halfBeats;		// half-beat shifts asked for (toggles)
	std::atomic<int>	_scaleTempo;	// octaves the beat heard is to be taken up or down
	std::atomic<int>	_halfSteps;		// half beats back (-) or forward (+) asked for
	// analysis thread → readers
	TripleBuffer	_forRender;
	TripleBuffer	_forMeter;
	// main thread state
	NSString	*_selectedUID;
	NSInteger	_channelFirst;
	NSInteger	_channelCount;
	AudioObjectID	_runningDevice;
	NSInteger	_runningChannels;
	NSString	*_statusText;
	WHAudioState	_state;
	AudioObjectPropertyListenerBlock	_aliveListener;
	AudioObjectPropertyListenerBlock	_rateListener;
	uint64_t	_generation;	// permission replies for an earlier choice are ignored
	// process taps (macOS 14.2)
	AudioObjectID	_tapID;
	AudioObjectID	_aggregateID;	// the tap's private device
	std::vector<AudioObjectID>	_tapProcesses;	// an app's processes tapped (to notice it restart)
	NSTimer	*_silenceTimer;	// a running tap hearing nothing: maybe no permission
	int		_silentSeconds;
	NSString	*_runningText;	// the status while running, without the silence hint
}

+ (WHAudioInput *)shared
{
	static WHAudioInput	*s;
	static dispatch_once_t	once;
	dispatch_once(&once, ^{ s = [[WHAudioInput alloc] init]; });
	return s;
}

+ (NSArray<WHAudioDevice *> *)devices
{
	NSMutableArray	*a = [NSMutableArray array];
	for (AudioObjectID dev : AllDevices()) {
		WHAudioDevice	*d = [[WHAudioDevice alloc] initWithID:dev];
		if (d.channels > 0 && d.uid.length && dev != g_tapDevice)
			[a addObject:d];
	}
	[a sortUsingComparator:^(WHAudioDevice *x, WHAudioDevice *y) { return [x.name localizedStandardCompare:y.name]; }];
	return a;
}

+ (WHAudioDevice *)defaultDevice
{
	AudioObjectID	dev = DefaultInputDevice();
	if (dev == kAudioObjectUnknown)
		return nil;
	WHAudioDevice	*d = [[WHAudioDevice alloc] initWithID:dev];
	return d.channels > 0 ? d : nil;
}

+ (BOOL)tapsAvailable
{
	if (@available(macOS 14.2, *))
		return YES;
	return NO;
}

+ (NSArray<WHAudioApp *> *)apps
{
	if (!self.tapsAvailable)
		return @[];
	NSArray	*regular = RegularApps();
	NSMutableDictionary<NSString *, WHAudioApp *>	*byID = [NSMutableDictionary dictionary];
	for (AudioObjectID proc : ProcessObjects()) {
		NSRunningApplication	*r = OwningApp(proc, regular);
		if (!r)
			continue;
		WHAudioApp	*app = byID[r.bundleIdentifier];
		if (!app) {
			app = [[WHAudioApp alloc] initWithBundleID:r.bundleIdentifier name:r.localizedName ?: r.bundleIdentifier];
			byID[r.bundleIdentifier] = app;
		}
		UInt32	running = 0;
		if (GetProp(proc, kAudioProcessPropertyIsRunningOutput, running) && running)
			app.playing = YES;
	}
	return [byID.allValues sortedArrayUsingComparator:^(WHAudioApp *x, WHAudioApp *y) {
		if (x.playing != y.playing)
			return x.playing ? NSOrderedAscending : NSOrderedDescending;
		return [x.name localizedStandardCompare:y.name];
	}];
}

+ (NSString *)appName:(NSString *)bundleID
{
	for (NSRunningApplication *r in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
		if (r.localizedName.length)
			return r.localizedName;
	}
	NSURL	*url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundleID];
	if (url)
		return [NSFileManager.defaultManager displayNameAtPath:url.path].stringByDeletingPathExtension;
	return bundleID;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_ring = new SampleRing(1 << 16);	// about 1.4 s at 48 kHz
		_sem = dispatch_semaphore_create(0);
		_quit = false;
		_markDownbeat = false;
		_resetBars = false;
		_nudgeBeats = 0;
		_alignBeats = 0;
		_scaleTempo = 0;
		_halfBeats = 0;
		_halfSteps = 0;
		_settingsChanged = true;
		_resetRate = 0;
		_resetPending = true;
		_selectedUID = @"";
		_statusText = @"Off";
		_state = WHAudioStateOff;
		_runningDevice = kAudioObjectUnknown;
		_gainDb = _settings.fGainDb;
		_rangeDb = _settings.fCeilDb - _settings.fFloorDb;
		_autoLevel = _settings.bAutoLevel;
		_hitThreshold = _settings.fHitThreshold;
		__weak WHAudioInput	*weakSelf = self;
		_thread = std::thread([weakSelf] {
			pthread_setname_np("Whorld audio analysis");
			WHAudioInput	*strong = weakSelf;
			if (strong)
				[strong analysisLoop];
		});
		// the device list and the default input
		AudioObjectPropertyAddress	devs = {kAudioHardwarePropertyDevices,
			kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
		AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &devs, dispatch_get_main_queue(),
			^(UInt32, const AudioObjectPropertyAddress *) { [weakSelf devicesChanged]; });
		AudioObjectPropertyAddress	def = {kAudioHardwarePropertyDefaultInputDevice,
			kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
		AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &def, dispatch_get_main_queue(),
			^(UInt32, const AudioObjectPropertyAddress *) { [weakSelf defaultChanged]; });
		_tapID = kAudioObjectUnknown;
		_aggregateID = kAudioObjectUnknown;
		if (@available(macOS 14.2, *)) {	// apps starting, quitting, starting to use sound
			AudioObjectPropertyAddress	procs = {kAudioHardwarePropertyProcessObjectList,
				kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
			AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &procs, dispatch_get_main_queue(),
				^(UInt32, const AudioObjectPropertyAddress *) { [weakSelf processesChanged]; });
		}
	}
	return self;
}

// The shared instance lives as long as the app; no dealloc teardown.

// MARK: Analysis thread

- (void)analysisLoop
{
	whorld::AudioAnalyzer	analyzer;
	uint32_t	aBase[whorld::ModSources::SOURCES] = {};	// counts from earlier devices
	bool	bRunning = false;
	std::vector<float>	chunk(1024);
	auto	publish = [&] {
		for (TripleBuffer *tb : {&_forRender, &_forMeter}) {
			Published&	p = tb->Back();
			if (bRunning) {
				p.src = analyzer.GetSources();
				p.levelDb = static_cast<float>(analyzer.GetLevelDb());
				p.tempo = static_cast<float>(analyzer.GetBeatTracker().GetTempo());
				p.beatLocked = analyzer.GetBeatTracker().IsLocked();
				p.beatInBar = analyzer.GetBeatTracker().GetBeatInBar();
				p.barInPhrase = analyzer.GetBeatTracker().GetBarInPhrase();
			} else {
				p.beatInBar = -1;
				p.barInPhrase = -1;
				p.src = whorld::ModSources();
				p.levelDb = -200;
				p.tempo = 0;
				p.beatLocked = false;
			}
			for (int i = 0; i < whorld::ModSources::SOURCES; i++)
				p.src.aCount[i] = aBase[i] + (bRunning ? analyzer.GetSources().aCount[i] : 0);
			p.fTime = SteadySeconds();
			tb->Publish();
		}
	};
	publish();
	while (!_quit.load()) {
		dispatch_semaphore_wait(_sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC));
		bool	bReset = false;
		double	fRate = 0;
		{
			std::lock_guard<std::mutex>	lock(_setMutex);
			if (_settingsChanged) {
				analyzer.SetSettings(_settings);
				_settingsChanged = false;
			}
			if (_resetPending) {
				bReset = true;
				fRate = _resetRate;
				_resetPending = false;
			}
		}
		if (bReset) {	// a new device (or none): keep the counts going up
			while (_ring->Pop(chunk.data(), chunk.size()))
				;	// the old device's samples
			if (bRunning) {
				for (int i = 0; i < whorld::ModSources::SOURCES; i++)
					aBase[i] += analyzer.GetSources().aCount[i];
			}
			bRunning = fRate > 0;
			if (bRunning)
				analyzer.Reset(fRate);
			publish();
		}
		if (!bRunning)
			continue;
		if (_markDownbeat.exchange(false))
			analyzer.MarkDownbeat();
		if (_resetBars.exchange(false))
			analyzer.ResetBars();
		if (int n = _nudgeBeats.exchange(0))
			analyzer.NudgeBeats(n);
		if (int64_t n = _alignBeats.exchange(0))
			analyzer.AlignBeats(n);
		for (int n = _halfBeats.exchange(0); n > 0; n--)
			analyzer.ShiftHalfBeat();
		if (int n = _halfSteps.exchange(0))
			analyzer.ShiftHalfBeats(n);
		if (int n = _scaleTempo.exchange(0))
			analyzer.ScaleTempo(n);
		uint64_t	nBefore = analyzer.GetAnalysisCount();
		size_t	n;
		while ((n = _ring->Pop(chunk.data(), chunk.size())) > 0)
			analyzer.Process(chunk.data(), n);
		if (analyzer.GetAnalysisCount() != nBefore)
			publish();
	}
}

- (void)requestResetAtRate:(double)fRate
{
	{
		std::lock_guard<std::mutex>	lock(_setMutex);
		_resetRate = fRate;
		_resetPending = true;
	}
	dispatch_semaphore_signal(_sem);
}

// MARK: Readers

- (WHAudioReading)reading
{
	const Published&	p = _forMeter.Read();
	using S = whorld::ModSources;
	WHAudioReading	r = {};
	r.level = p.src.aValue[S::SRC_Level];
	r.bass = p.src.aValue[S::SRC_Bass];
	r.lowMid = p.src.aValue[S::SRC_LowMid];
	r.highMid = p.src.aValue[S::SRC_HighMid];
	r.treble = p.src.aValue[S::SRC_Treble];
	r.brightness = p.src.aValue[S::SRC_Brightness];
	r.levelDb = p.levelDb;
	r.hits = p.src.aCount[S::SRC_Hit];
	r.kicks = p.src.aCount[S::SRC_Kick];
	r.hats = p.src.aCount[S::SRC_Hats];
	r.beats = p.src.aCount[S::SRC_Beat];
	r.tempo = p.tempo;
	r.beatLocked = p.beatLocked;
	r.beatInBar = p.beatInBar;
	r.barInPhrase = p.barInPhrase;
	r.beatPos = p.src.fBeatPos;	// as of now (as readSources)
	if (p.src.bBeat && p.src.fTempo > 0)
		r.beatPos += std::max(0.0, SteadySeconds() - p.fTime) * p.src.fTempo / 60;
	return r;
}

- (void)markDownbeat
{
	_markDownbeat = true;
	dispatch_semaphore_signal(_sem);
}

- (void)resetBars
{
	_resetBars = true;
	dispatch_semaphore_signal(_sem);
}

- (void)nudgeBeats:(NSInteger)beats
{
	_nudgeBeats += static_cast<int>(beats);
	dispatch_semaphore_signal(_sem);
}

- (void)alignBeats:(int64_t)beats
{
	_alignBeats += beats;
	dispatch_semaphore_signal(_sem);
}

- (void)shiftHalfBeats:(NSInteger)halves
{
	_halfSteps += static_cast<int>(halves);
	dispatch_semaphore_signal(_sem);
}

- (void)scaleTempo:(NSInteger)octave
{
	_scaleTempo += static_cast<int>(octave);
	dispatch_semaphore_signal(_sem);
}

+ (BOOL)canScaleTempo:(double)tempo octave:(NSInteger)octave
{
	return whorld::BeatTracker::CanScaleTempo(tempo, static_cast<int>(octave));
}

- (void)shiftHalfBeat
{
	_halfBeats++;
	dispatch_semaphore_signal(_sem);
}

- (void)readSources:(whorld::ModSources&)sources
{
	const Published&	p = _forRender.Read();
	sources = p.src;
	// the beat position as of now: analyses come every 10.7 ms or so, frames
	// in between, and beat-based rows fire on it to the frame
	if (sources.bBeat && sources.fTempo > 0)
		sources.fBeatPos += std::max(0.0, SteadySeconds() - p.fTime) * sources.fTempo / 60;
}

// MARK: Settings

- (void)updateSettings
{
	{
		std::lock_guard<std::mutex>	lock(_setMutex);
		_settings.fGainDb = _gainDb;
		_settings.fCeilDb = 0;
		_settings.fFloorDb = -std::max(_rangeDb, 6.0);
		_settings.bAutoLevel = _autoLevel;
		_settings.fHitThreshold = _hitThreshold;
		_settingsChanged = true;
	}
	dispatch_semaphore_signal(_sem);
}

- (void)setGainDb:(double)gainDb { _gainDb = gainDb; [self updateSettings]; }
- (void)setRangeDb:(double)rangeDb { _rangeDb = rangeDb; [self updateSettings]; }
- (void)setAutoLevel:(BOOL)autoLevel { _autoLevel = autoLevel; [self updateSettings]; }
- (void)setHitThreshold:(double)hitThreshold { _hitThreshold = hitThreshold; [self updateSettings]; }

// MARK: Device

- (NSString *)selectedUID { return _selectedUID; }
- (WHAudioState)state { return _state; }
- (NSString *)statusText { return _statusText; }
- (NSInteger)runningChannels { return _runningChannels; }

- (void)notify
{
	if (_changeHandler)
		_changeHandler();
}

- (void)setState:(WHAudioState)state text:(NSString *)text
{
	_state = state;
	_statusText = text;
	[self notify];
}

- (void)selectDevice:(NSString *)uid channelFirst:(NSInteger)first count:(NSInteger)count
{
	_selectedUID = [uid copy];
	_channelFirst = std::max<NSInteger>(first, 0);
	_channelCount = std::max<NSInteger>(count, 0);
	_generation++;
	[self stopDevice];
	if (!uid.length) {
		[self setState:WHAudioStateOff text:@"Off"];
		return;
	}
	if ([uid hasPrefix:kTapPrefix]) {	// not the microphone: System Audio Recording, asked for when the tap starts
		[self startDevice];
		return;
	}
	switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]) {
	case AVAuthorizationStatusAuthorized:
		[self startDevice];
		break;
	case AVAuthorizationStatusNotDetermined: {
		[self setState:WHAudioStateWaitingForPermission text:@"Waiting for permission to use audio input…"];
		uint64_t	gen = _generation;
		__weak WHAudioInput	*weakSelf = self;
		[AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
			dispatch_async(dispatch_get_main_queue(), ^{
				WHAudioInput	*strong = weakSelf;
				if (!strong || strong->_generation != gen)
					return;	// chosen again since
				if (granted)
					[strong startDevice];
				else
					[strong setDenied];
			});
		}];
		break;
	}
	default:
		[self setDenied];
		break;
	}
}

- (void)setDenied
{
	[self setState:WHAudioStateDenied text:@"Audio input is off for Whorld: turn it on in System Settings > Privacy & Security > Microphone."];
}

- (AudioObjectID)deviceForSelection
{
	if ([_selectedUID isEqualToString:@"default"])
		return DefaultInputDevice();
	for (AudioObjectID dev : AllDevices()) {
		if ([StringProp(dev, kAudioDevicePropertyDeviceUID) isEqualToString:_selectedUID])
			return dev;
	}
	return kAudioObjectUnknown;
}

- (void)startDevice
{
	[self stopDevice];
	if ([_selectedUID hasPrefix:kTapPrefix]) {
		if (@available(macOS 14.2, *))
			[self startTap];
		else
			[self setState:WHAudioStateUnavailable text:@"Hearing apps directly needs macOS 14.2 or later."];
		return;
	}
	AudioObjectID	dev = [self deviceForSelection];
	if (dev == kAudioObjectUnknown || InputChannels(dev) <= 0) {
		[self setState:WHAudioStateUnavailable text:@"The audio input isn't connected."];
		return;
	}
	[self startUnit:dev name:StringProp(dev, kAudioObjectPropertyName) allChannels:NO];
}

// A process tap in a private aggregate device, read like any input
- (void)startTap API_AVAILABLE(macos(14.2))
{
	CATapDescription	*desc;
	NSString	*name;
	std::vector<AudioObjectID>	procs;
	if ([_selectedUID isEqualToString:kTapAll]) {
		name = @"Everything the Mac plays";
		desc = [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[]];
	} else {
		NSString	*bundleID = [_selectedUID substringFromIndex:kTapAppPrefix.length];
		name = [WHAudioInput appName:bundleID];
		procs = AppProcessObjects(bundleID);
		_tapProcesses = procs;
		if (procs.empty()) {
			BOOL	bRunning = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID].count > 0;
			[self setState:WHAudioStateUnavailable text:[NSString stringWithFormat:bRunning
				? @"%@ hasn't played any sound yet." : @"%@ isn't running.", name]];
			return;
		}
		NSMutableArray<NSNumber *>	*ids = [NSMutableArray array];
		for (AudioObjectID proc : procs)
			[ids addObject:@(proc)];
		desc = [[CATapDescription alloc] initStereoMixdownOfProcesses:ids];
	}
	desc.name = @"Whorld";
	desc.privateTap = YES;
	desc.muteBehavior = CATapUnmuted;	// it still plays as usual
	AudioObjectID	tap = kAudioObjectUnknown;
	OSStatus	err = AudioHardwareCreateProcessTap(desc, &tap);
	if (err != noErr) {
		[self setState:WHAudioStateUnavailable text:[NSString stringWithFormat:@"Can't hear %@ (tap, error %d).", name, (int)err]];
		return;
	}
	_tapID = tap;
	NSDictionary	*agg = @{
		@kAudioAggregateDeviceNameKey: @"Whorld audio tap",
		@kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
		@kAudioAggregateDeviceIsPrivateKey: @YES,
		@kAudioAggregateDeviceTapAutoStartKey: @YES,
		@kAudioAggregateDeviceTapListKey: @[@{
			@kAudioSubTapUIDKey: desc.UUID.UUIDString,
			@kAudioSubTapDriftCompensationKey: @YES,
		}],
	};
	AudioObjectID	dev = kAudioObjectUnknown;
	err = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)agg, &dev);
	if (err != noErr) {
		[self destroyTap];
		[self setState:WHAudioStateUnavailable text:[NSString stringWithFormat:@"Can't hear %@ (device, error %d).", name, (int)err]];
		return;
	}
	_aggregateID = dev;
	g_tapDevice = dev;
	[self startUnit:dev name:name allChannels:YES];
	if (_state == WHAudioStateRunning)
		[self watchSilence];
	else
		[self destroyTap];
}

- (void)destroyTap
{
	if (@available(macOS 14.2, *)) {
		if (_aggregateID != kAudioObjectUnknown)
			AudioHardwareDestroyAggregateDevice(_aggregateID);
		if (_tapID != kAudioObjectUnknown)
			AudioHardwareDestroyProcessTap(_tapID);
	}
	_aggregateID = kAudioObjectUnknown;
	g_tapDevice = kAudioObjectUnknown;
	_tapID = kAudioObjectUnknown;
	[_silenceTimer invalidate];
	_silenceTimer = nil;
}

// A tap without permission (System Audio Recording) hears pure silence, and
// there's no public way to ask; after a few seconds of it, say so
- (void)watchSilence
{
	_silentSeconds = 0;
	_runningText = _statusText;
	__weak WHAudioInput	*weakSelf = self;
	_silenceTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *) {
		[weakSelf checkSilence];
	}];
}

- (void)checkSilence
{
	bool	bSilent = [self reading].levelDb <= -199;	// digital silence (AudioAnalyzer's floor)
	_silentSeconds = bSilent ? _silentSeconds + 1 : 0;
	NSString	*text = _silentSeconds >= 3
		? [_runningText stringByAppendingString:@" · Hearing silence. If sound is playing, allow Whorld in System Settings > Privacy & Security > Screen & System Audio Recording (System Audio Recording Only)."]
		: _runningText;
	if (![text isEqualToString:_statusText])
		[self setState:WHAudioStateRunning text:text];
}

// An app tapped restarting, or starting to use sound: tap it afresh
- (void)processesChanged
{
	if ([_selectedUID hasPrefix:kTapAppPrefix] && _state != WHAudioStateOff) {
		if (AppProcessObjects([_selectedUID substringFromIndex:kTapAppPrefix.length]) != _tapProcesses)
			[self startDevice];
	}
	[self notify];	// the app list
}

- (void)startUnit:(AudioObjectID)dev name:(NSString *)name allChannels:(BOOL)bAll
{
	auto	fail = [&](NSString *what, OSStatus err) {
		[self disposeUnit];
		[self setState:WHAudioStateUnavailable
			text:[NSString stringWithFormat:@"%@ wouldn't start (%@, error %d).", name, what, (int)err]];
	};
	AudioComponentDescription	desc = {kAudioUnitType_Output, kAudioUnitSubType_HALOutput,
		kAudioUnitManufacturer_Apple, 0, 0};
	AudioComponent	comp = AudioComponentFindNext(nullptr, &desc);
	OSStatus	err = comp ? AudioComponentInstanceNew(comp, &_capture.unit) : -1;
	if (err != noErr)
		return fail(@"no input unit", err);
	AudioUnit	unit = _capture.unit;
	UInt32	one = 1, zero = 0;
	if ((err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, sizeof(one))) != noErr
	|| (err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &zero, sizeof(zero))) != noErr)
		return fail(@"input", err);
	if ((err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, sizeof(dev))) != noErr)
		return fail(@"device", err);
	AudioStreamBasicDescription	hw = {};
	UInt32	size = sizeof(hw);
	if ((err = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hw, &size)) != noErr
	|| hw.mChannelsPerFrame == 0 || hw.mSampleRate <= 0)
		return fail(@"format", err);
	UInt32	nCh = hw.mChannelsPerFrame;
	AudioStreamBasicDescription	client = {};
	client.mSampleRate = hw.mSampleRate;
	client.mFormatID = kAudioFormatLinearPCM;
	client.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
	client.mBytesPerPacket = sizeof(float);
	client.mFramesPerPacket = 1;
	client.mBytesPerFrame = sizeof(float);
	client.mChannelsPerFrame = nCh;
	client.mBitsPerChannel = 32;
	if ((err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, sizeof(client))) != noErr)
		return fail(@"format", err);
	UInt32	nMax = 0;
	size = sizeof(nMax);
	AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &nMax, &size);
	nMax = std::max<UInt32>(nMax, 4096);
	_capture.nMaxFrames = nMax;
	_capture.nChannels = nCh;
	// the chosen channels, within what the device has
	UInt32	iFirst = static_cast<UInt32>(std::min<NSInteger>(_channelFirst, nCh - 1));
	UInt32	nCount = _channelCount ? static_cast<UInt32>(std::min<NSInteger>(_channelCount, nCh - iFirst)) : nCh - iFirst;
	if (!_channelCount || bAll)
		iFirst = 0, nCount = nCh;
	_capture.iFirst = iFirst;
	_capture.nCount = nCount;
	_capture.data.assign(size_t(nCh) * nMax, 0);
	_capture.mix.assign(nMax, 0);
	_capture.stereo.assign(size_t(2) * nMax, 0);
	_capture.fRate = hw.mSampleRate;
	_capture.abl = static_cast<AudioBufferList *>(std::calloc(1, offsetof(AudioBufferList, mBuffers) + sizeof(AudioBuffer) * nCh));
	_capture.abl->mNumberBuffers = nCh;
	for (UInt32 i = 0; i < nCh; i++) {
		_capture.abl->mBuffers[i].mNumberChannels = 1;
		_capture.abl->mBuffers[i].mDataByteSize = nMax * sizeof(float);
		_capture.abl->mBuffers[i].mData = _capture.data.data() + size_t(i) * nMax;
	}
	_capture.ring = _ring;
	_capture.sem = _sem;
	AURenderCallbackStruct	cb = {InputProc, &_capture};
	if ((err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb, sizeof(cb))) != noErr)
		return fail(@"callback", err);
	if ((err = AudioUnitInitialize(unit)) != noErr)
		return fail(@"initialize", err);
	[self requestResetAtRate:hw.mSampleRate];
	if ((err = AudioOutputUnitStart(unit)) != noErr)
		return fail(@"start", err);
	_runningDevice = dev;
	_runningChannels = nCh;
	[self watchDevice:dev];
	NSString	*channels = nCount == nCh
		? (nCh == 1 ? @"1 channel" : [NSString stringWithFormat:@"%u channels mixed", nCh])
		: nCount == 1 ? [NSString stringWithFormat:@"channel %u", iFirst + 1]
		: [NSString stringWithFormat:@"channels %u–%u mixed", iFirst + 1, iFirst + nCount];
	[self setState:WHAudioStateRunning
		text:[NSString stringWithFormat:@"%@ · %@ · %@", name, channels, RateText(hw.mSampleRate)]];
}

- (void)disposeUnit
{
	if (_capture.unit) {
		AudioOutputUnitStop(_capture.unit);
		AudioUnitUninitialize(_capture.unit);
		AudioComponentInstanceDispose(_capture.unit);	// the IO callback has finished
		_capture.unit = nullptr;
	}
	std::free(_capture.abl);
	_capture.abl = nullptr;
}

- (void)stopDevice
{
	[self unwatchDevice];
	bool	bWasRunning = _capture.unit != nullptr;
	[self disposeUnit];
	[self destroyTap];
	_runningDevice = kAudioObjectUnknown;
	_runningChannels = 0;
	if (bWasRunning)
		[self requestResetAtRate:0];	// silence for the meter and the render thread
}

// The running device going away or changing rate
- (void)watchDevice:(AudioObjectID)dev
{
	__weak WHAudioInput	*weakSelf = self;
	_aliveListener = ^(UInt32, const AudioObjectPropertyAddress *) { [weakSelf runningDeviceChanged]; };
	_rateListener = _aliveListener;
	AudioObjectPropertyAddress	alive = {kAudioDevicePropertyDeviceIsAlive,
		kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	AudioObjectAddPropertyListenerBlock(dev, &alive, dispatch_get_main_queue(), _aliveListener);
	AudioObjectPropertyAddress	rate = {kAudioDevicePropertyNominalSampleRate,
		kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	AudioObjectAddPropertyListenerBlock(dev, &rate, dispatch_get_main_queue(), _rateListener);
}

- (void)unwatchDevice
{
	if (_runningDevice == kAudioObjectUnknown || !_aliveListener)
		return;
	AudioObjectPropertyAddress	alive = {kAudioDevicePropertyDeviceIsAlive,
		kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	AudioObjectRemovePropertyListenerBlock(_runningDevice, &alive, dispatch_get_main_queue(), _aliveListener);
	AudioObjectPropertyAddress	rate = {kAudioDevicePropertyNominalSampleRate,
		kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	AudioObjectRemovePropertyListenerBlock(_runningDevice, &rate, dispatch_get_main_queue(), _rateListener);
	_aliveListener = nil;
	_rateListener = nil;
}

- (void)runningDeviceChanged
{
	if (_runningDevice == kAudioObjectUnknown)
		return;
	UInt32	alive = 1;
	GetProp(_runningDevice, kAudioDevicePropertyDeviceIsAlive, alive);
	if (!alive) {
		[self stopDevice];
		[self setState:WHAudioStateUnavailable text:@"The audio input was disconnected."];
		return;
	}
	[self startDevice];	// the sample rate changed: start again at the new one
}

- (void)devicesChanged
{
	// a chosen device that was missing may have come back
	if (_state == WHAudioStateUnavailable && _selectedUID.length)
		[self startDevice];
	[self notify];
}

- (void)defaultChanged
{
	if ([_selectedUID isEqualToString:@"default"] && _state != WHAudioStateDenied
	&& _state != WHAudioStateWaitingForPermission)
		[self startDevice];
	else
		[self notify];
}

// MARK: A movie's sound (Phase 10.3)

- (BOOL)canRecordSound
{
	return _state == WHAudioStateRunning && _capture.unit && _capture.fRate > 0;
}

- (NSString *)startSoundRecordingToPath:(NSString *)path
{
	if (![self canRecordSound])
		return @"Window > Modulation's input isn't running.";
	std::string	sErr;
	if (!gSoundRecorder.Arm(path, _capture.fRate, sErr))
		return @(sErr.c_str());
	return nil;
}

- (void)whenSoundRecordingEnds:(void (^)(NSString *))block
{
	gSoundRecorder.WhenDone(block);
}

- (void)setSoundAhead:(double)seconds
{
	gSoundRecorder.SetListen(seconds);
}

- (void)cancelSoundRecording
{
	gSoundRecorder.Cancel();
}

@end

void WHAudioInputMovieStarted(uint64_t nHostTime)
{
	gSoundRecorder.SetStart(nHostTime);
}

void WHAudioInputMovieStopped(uint64_t nHostTime)
{
	gSoundRecorder.SetStop(nHostTime);
}

void WHAudioInputRead(whorld::ModSources& sources)
{
	[[WHAudioInput shared] readSources:sources];
}
