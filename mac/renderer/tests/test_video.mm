// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

// Tests for video export: encode part of the sample movie, read it back
// with AVFoundation, and compare a decoded frame with the same movie frame
// rendered directly.

#include "ImageCompare.h"
#include "TestHarness.h"
#include "AudioVideoExport.h"
#include "HapEncoder.h"
#include "MetalRenderer.h"
#include "VideoWriter.h"

#import <AVFoundation/AVFoundation.h>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <string>

using namespace whorld;
namespace fs = std::filesystem;

namespace {

fs::path SampleMovie()
{
	return fs::path(WHORLD_TESTDATA_DIR) / "movies" / "kaleid_cvx.whm";
}

struct VideoInfo {
	int		nWidth = 0;
	int		nHeight = 0;
	int		nFrames = 0;
	double	fFrameRate = 0;
	double	fDuration = 0;
	ImageRGBA	frame;	// decoded frame at the requested index
};

// Reads every frame of a video, keeping one as RGBA.
bool ReadVideo(const fs::path& path, int iKeep, VideoInfo& info)
{
	AVURLAsset	*asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(path.c_str())] options:nil];
	NSArray	*tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
	if (tracks.count != 1)
		return false;
	AVAssetTrack	*track = tracks[0];
	info.nWidth = (int)track.naturalSize.width;
	info.nHeight = (int)track.naturalSize.height;
	info.fFrameRate = track.nominalFrameRate;
	info.fDuration = CMTimeGetSeconds(asset.duration);
	NSError	*err = nil;
	AVAssetReader	*reader = [AVAssetReader assetReaderWithAsset:asset error:&err];
	AVAssetReaderTrackOutput	*out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
		outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)}];
	[reader addOutput:out];
	if (![reader startReading])
		return false;
	while (CMSampleBufferRef sample = [out copyNextSampleBuffer]) {
		if (info.nFrames == iKeep) {
			CVPixelBufferRef	pb = CMSampleBufferGetImageBuffer(sample);
			CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
			info.frame = FromBGRA(static_cast<const uint8_t *>(CVPixelBufferGetBaseAddress(pb)),
				(int)CVPixelBufferGetWidth(pb), (int)CVPixelBufferGetHeight(pb), CVPixelBufferGetBytesPerRow(pb));
			CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
		}
		info.nFrames++;
		CFRelease(sample);
	}
	return reader.status == AVAssetReaderStatusCompleted;
}

// Mean absolute RGB difference over flat areas: pixels whose 3x3
// neighborhood in the reference is one color. Away from edges, chroma
// subsampling doesn't apply, so this measures the color conversion itself.
double FlatAreaError(const ImageRGBA& ref, const ImageRGBA& img, int& nFlat)
{
	double	fSum = 0;
	nFlat = 0;
	auto	At = [&ref](int x, int y) { return &ref.aPixel[(size_t(y) * ref.nWidth + x) * 4]; };
	for (int y = 1; y < ref.nHeight - 1; y++) {
		for (int x = 1; x < ref.nWidth - 1; x++) {
			const uint8_t	*c = At(x, y);
			bool	bFlat = true;
			for (int dy = -1; dy <= 1 && bFlat; dy++)
				for (int dx = -1; dx <= 1 && bFlat; dx++)
					bFlat = std::memcmp(At(x + dx, y + dy), c, 3) == 0;
			if (!bFlat)
				continue;
			const uint8_t	*d = &img.aPixel[(size_t(y) * img.nWidth + x) * 4];
			fSum += (std::abs(int(c[0]) - d[0]) + std::abs(int(c[1]) - d[1]) + std::abs(int(c[2]) - d[2])) / 3.0;
			nFlat++;
		}
	}
	return nFlat ? fSum / nFlat : 0;
}

// Renders one movie frame the same way the exporter does, with Metal or
// Core Graphics.
ImageRGBA RenderMovieFrame(int64_t iFrame, IntSize sz, uint32_t nFlags, bool bMetal)
{
	WhorldEngine	eng;
	eng.OnResize(SizeF{float(sz.cx), float(sz.cy)});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	eng.MovieExportStart(iFrame);
	eng.MovieExportStep();
	if (bMetal) {
		MetalRenderer	mr(sz.cx, sz.cy, 1, 0);
		mr.BeginFrame();
		eng.DrawCapture(mr, nFlags, sz);
		mr.EndFrame();
		std::vector<uint8_t>	px;
		size_t	nStride = 0;
		mr.ReadPixels(px, nStride);
		return FromBGRA(px.data(), sz.cx, sz.cy, nStride);
	}
	CGBitmapRenderer	r(sz.cx, sz.cy, 1);
	r.SetDeferred(true);
	r.BeginFrame();
	eng.DrawCapture(r, nFlags, sz);
	r.EndFrame();
	return FromBGRA(r.GetPixels(), sz.cx, sz.cy, r.GetStride());
}

// Metal where this Mac can draw it (as the app exports), else Core Graphics
bool CanUseMetal() { return MetalRenderer::CanDrawCoverage(512, 384); }

void ExportAndCheck(VideoWriter::Codec codec, double fMaxMean, double fMaxFlat, bool bMetal = CanUseMetal())
{
	fs::path	out = fs::temp_directory_path() / (std::string("whorld_test_") + VideoWriter::CodecName(codec) + ".mov");
	WhorldEngine	eng;
	eng.OnResize(SizeF{512, 384});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.codec = codec;
	opts.bMetal = bMetal;
	opts.nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	opts.szImage = IntSize{512, 384};
	opts.nStartFrame = 100;
	opts.nEndFrame = 159;
	int64_t	nLast = 0;
	std::string	err;
	bool	bOk = ExportMovieVideo(eng, out.string(), opts, [&](int64_t n, int64_t) { nLast = n; return true; }, &err);
	if (!bOk)
		std::fprintf(stderr, "  %s: %s\n", VideoWriter::CodecName(codec), err.c_str());
	CHECK(bOk);
	CHECK_EQ(nLast, int64_t(60));
	VideoInfo	info;
	CHECK(ReadVideo(out, 30, info));
	CHECK_EQ(info.nFrames, 60);
	CHECK_EQ(info.nWidth, 512);
	CHECK_EQ(info.nHeight, 384);
	CHECK_NEAR(info.fFrameRate, 144, 0.5);	// the movie's rate
	CHECK_NEAR(info.fDuration, 60 / 144.0, 1e-3);
	ImageRGBA	ref = RenderMovieFrame(130, IntSize{512, 384}, WhorldBase::EF_SCALE_FIT_BOTH, bMetal);
	ImageDiff	d = CompareImages(ref, info.frame, 32);
	int	nFlat = 0;
	double	fFlat = d.bSameSize ? FlatAreaError(ref, info.frame, nFlat) : 99;
	std::printf("  %s (%s): 60 frames, 512x384, %.0f fps; frame 130 vs direct render: mean %.2f, "
		"%.2f%% over 32; flat areas %.2f (%d px)\n",
		VideoWriter::CodecName(codec), bMetal ? "Metal" : "Core Graphics", info.fFrameRate, d.fMeanAbs, d.fFracOver * 100, fFlat, nFlat);
	CHECK(d.bSameSize);
	// Colors must be right away from edges: this checks our color tagging
	// and pixel format, which we control. Overall error also depends on the
	// encoder, which differs between machines (hardware on a Mac, software
	// on CI runners: H.264 measured mean 5.4 on an M1 Max, 8.0 on CI), so
	// lossy formats only get a loose bound; ProRes 4444 a tight one.
	CHECK(fFlat <= fMaxFlat);
	CHECK(d.fMeanAbs <= fMaxMean);
	fs::remove(out);
}

} // namespace

TEST(H264Export) {
	if (!fs::exists(SampleMovie()))
		return;
	ExportAndCheck(VideoWriter::CODEC_H264, 12, 2);
}

TEST(ProResExport) {
	if (!fs::exists(SampleMovie()))
		return;
	ExportAndCheck(VideoWriter::CODEC_PRORES_422, 12, 1.5);
}

TEST(ProRes4444Export) {
	if (!fs::exists(SampleMovie()))
		return;
	ExportAndCheck(VideoWriter::CODEC_PRORES_4444, 2, 1);
}

TEST(ProRes4444ExportCoreGraphics) {	// where Metal isn't used
	if (!fs::exists(SampleMovie()))
		return;
	ExportAndCheck(VideoWriter::CODEC_PRORES_4444, 2, 1, false);
}

// ProRes 4444 keeps alpha straight, and says so: half-transparent white
// comes back white at half alpha, with each renderer
TEST(ProRes4444AlphaIsStraight) {
	for (bool bMetal : {false, true}) {
		fs::path	out = fs::temp_directory_path() / "whorld_test_alpha.mov";
		VideoWriter	w;
		std::string	err;
		CHECK(w.Open(out.string(), 64, 48, 30, VideoWriter::CODEC_PRORES_4444, &err, 0, bMetal));
		for (int i = 0; i < 2; i++) {
			IRenderer	*r = w.BeginFrame();
			CHECK(r != nullptr);
			if (!r)
				break;
			r->Clear(ColorF{1, 1, 1, 0.5f});
			CHECK(w.EndFrame(&err));
		}
		CHECK(w.Close(&err));
		AVURLAsset	*asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(out.c_str())] options:nil];
		AVAssetTrack	*track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
		CMFormatDescriptionRef	fd = track ? (__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject : nullptr;
		CFTypeRef	mode = fd ? CMFormatDescriptionGetExtension(fd, kCMFormatDescriptionExtension_AlphaChannelMode) : nullptr;
		CHECK(mode && CFEqual(mode, kCMFormatDescriptionAlphaChannelMode_StraightAlpha));
		VideoInfo	info;
		CHECK(ReadVideo(out, 1, info));
		if (info.frame.aPixel.size() >= 4) {
			const uint8_t	*p = &info.frame.aPixel[(size_t(24) * info.frame.nWidth + 32) * 4];
			std::printf("  %s: %d %d %d alpha %d\n", bMetal ? "Metal" : "Core Graphics", p[0], p[1], p[2], p[3]);
			CHECK(p[0] >= 250 && p[1] >= 250 && p[2] >= 250);
			CHECK(std::abs(int(p[3]) - 128) <= 2);
		}
		fs::remove(out);
	}
}

TEST(HevcExport) {
	if (!fs::exists(SampleMovie()))
		return;
	ExportAndCheck(VideoWriter::CODEC_HEVC, 12, 2);
}

namespace {

// HAP (2026-11-29): the frames as written (AVFoundation can't decode them),
// checked with HapEncoder::Decode against the direct render
void ExportHapAndCheck(VideoWriter::Codec codec, double fMaxMean)
{
	fs::path	out = fs::temp_directory_path() / (std::string("whorld_test_") + VideoWriter::CodecName(codec) + ".mov");
	WhorldEngine	eng;
	eng.OnResize(SizeF{510, 382});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.codec = codec;
	opts.bMetal = CanUseMetal();
	opts.nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	opts.szImage = IntSize{510, 382};	// not a multiple of 4: the texture is padded
	opts.nStartFrame = 100;
	opts.nEndFrame = 159;
	std::string	err;
	bool	bOk = ExportMovieVideo(eng, out.string(), opts, [](int64_t, int64_t) { return true; }, &err);
	if (!bOk)
		std::fprintf(stderr, "  %s: %s\n", VideoWriter::CodecName(codec), err.c_str());
	CHECK(bOk);
	AVURLAsset	*asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(out.c_str())] options:nil];
	NSArray	*tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
	CHECK_EQ(int(tracks.count), 1);
	if (tracks.count != 1)
		return;
	AVAssetTrack	*track = tracks[0];
	CMFormatDescriptionRef	desc = (__bridge CMFormatDescriptionRef)track.formatDescriptions.firstObject;
	auto	format = HapEncoder::Format(codec - VideoWriter::CODEC_HAP);
	CHECK_EQ(CMFormatDescriptionGetMediaSubType(desc), HapEncoder::CodecType(format));
	CHECK_EQ(int(track.naturalSize.width), 510);
	CHECK_EQ(int(track.naturalSize.height), 382);
	CHECK_NEAR(track.nominalFrameRate, 144, 0.5);
	CHECK_NEAR(CMTimeGetSeconds(asset.duration), 60 / 144.0, 1e-3);
	AVAssetReader	*reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
	AVAssetReaderTrackOutput	*rd = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
	[reader addOutput:rd];
	CHECK(([reader startReading]));
	int		nFrames = 0;
	size_t	nBytes = 0;
	std::vector<uint8_t>	rgba;
	bool	bDecoded = false;
	while (CMSampleBufferRef sample = [rd copyNextSampleBuffer]) {
		CMBlockBufferRef	block = CMSampleBufferGetDataBuffer(sample);
		if (block) {
			std::vector<uint8_t>	frame(CMBlockBufferGetDataLength(block));
			CMBlockBufferCopyDataBytes(block, 0, frame.size(), frame.data());
			nBytes += frame.size();
			if (nFrames == 30)
				bDecoded = HapEncoder::Decode(frame.data(), frame.size(), 510, 382, rgba);
			nFrames++;
		}
		CFRelease(sample);
	}
	CHECK_EQ(nFrames, 60);
	CHECK(bDecoded);
	if (!bDecoded)
		return;
	ImageRGBA	img;
	img.nWidth = 510;
	img.nHeight = 382;
	img.aPixel = rgba;
	ImageRGBA	ref = RenderMovieFrame(130, IntSize{510, 382}, WhorldBase::EF_SCALE_FIT_BOTH, opts.bMetal);
	ImageDiff	d = CompareImages(ref, img, 32);
	std::printf("  %s: 60 frames, %.0f KB a frame; frame 130 vs direct render: mean %.2f, %.2f%% over 32\n",
		VideoWriter::CodecName(codec), nBytes / 60.0 / 1024, d.fMeanAbs, d.fFracOver * 100);
	CHECK(d.bSameSize);
	CHECK(d.fMeanAbs <= fMaxMean);
	fs::remove(out);
}

} // namespace

TEST(HapExport) {
	if (!fs::exists(SampleMovie()))
		return;
	ExportHapAndCheck(VideoWriter::CODEC_HAP, 3.5);
	ExportHapAndCheck(VideoWriter::CODEC_HAP_ALPHA, 3.5);
	ExportHapAndCheck(VideoWriter::CODEC_HAP_Q, 2.5);
	ExportHapAndCheck(VideoWriter::CODEC_HAP_R, 1.5);
}

// Each HAP format on a smooth picture (no movie needed): colors right,
// rows top first, alpha straight where it's kept
TEST(HapEncoderRoundTrip) {
	const int	w = 37, h = 21;	// not multiples of 4
	std::vector<uint8_t>	bgra(size_t(w) * h * 4);
	for (int y = 0; y < h; y++) {
		for (int x = 0; x < w; x++) {
			uint8_t	*p = &bgra[(size_t(y) * w + x) * 4];
			p[0] = uint8_t(40 + y * 6);	// blue grows downwards
			p[1] = uint8_t(200 - x * 3);
			p[2] = uint8_t(60 + x * 4);
			p[3] = 255;
		}
	}
	for (int f = HapEncoder::HAP; f <= HapEncoder::HAP_R; f++) {
		HapEncoder	enc;
		std::vector<uint8_t>	frame, rgba;
		CHECK(enc.Encode(HapEncoder::Format(f), bgra.data(), size_t(w) * 4, w, h, frame));
		CHECK(HapEncoder::Decode(frame.data(), frame.size(), w, h, rgba));
		if (rgba.size() != bgra.size())
			continue;
		double	fSum = 0;
		for (size_t i = 0; i < size_t(w) * h; i++)
			for (int c = 0; c < 3; c++)
				fSum += std::abs(int(rgba[i * 4 + c]) - int(bgra[i * 4 + 2 - c]));
		double	fMean = fSum / (w * h * 3.0);
		std::printf("  %s: %zu bytes, mean error %.2f\n", HapEncoder::Name(HapEncoder::Format(f)), frame.size(), fMean);
		CHECK(fMean < 3);
		CHECK(rgba[2] < rgba[(size_t(h - 1) * w) * 4 + 2]);	// top row less blue than the bottom
	}
	// half-transparent white, premultiplied, comes back straight
	std::vector<uint8_t>	half(16 * 4, 128);
	for (int f : {HapEncoder::HAP_ALPHA, HapEncoder::HAP_R}) {
		HapEncoder	enc;
		std::vector<uint8_t>	frame, rgba;
		CHECK(enc.Encode(HapEncoder::Format(f), half.data(), 16, 4, 4, frame));
		CHECK(HapEncoder::Decode(frame.data(), frame.size(), 4, 4, rgba));
		if (rgba.size() == 64) {
			CHECK(rgba[0] >= 250);
			CHECK(std::abs(int(rgba[3]) - 128) <= 2);
		}
	}
}

TEST(OddSizeIsRoundedDown) {	// with each renderer
	for (bool bMetal : {false, true}) {
		fs::path	out = fs::temp_directory_path() / "whorld_test_odd.mov";
		VideoWriter	w;
		std::string	err;
		CHECK(w.Open(out.string(), 321, 241, 30, VideoWriter::CODEC_H264, &err, 0, bMetal));
		CHECK_EQ(w.GetWidth(), 320);
		CHECK_EQ(w.GetHeight(), 240);
		CHECK_EQ(w.UsesMetal(), bMetal && MetalRenderer::CanDrawCoverage(320, 240));
		for (int i = 0; i < 3; i++) {
			IRenderer	*r = w.BeginFrame();
			CHECK(r != nullptr);
			if (!r)
				break;
			r->Clear(ColorF{1, 0, 0, 1});
			CHECK(w.EndFrame(&err));
		}
		CHECK(w.Close(&err));
		VideoInfo	info;
		CHECK(ReadVideo(out, 1, info));
		CHECK_EQ(info.nFrames, 3);
		CHECK(info.frame.aPixel.size() > 0 && info.frame.aPixel[0] > 200 && info.frame.aPixel[1] < 40);	// red
		fs::remove(out);
	}
}

TEST(CancelDeletesFile) {
	if (!fs::exists(SampleMovie()))
		return;
	fs::path	out = fs::temp_directory_path() / "whorld_test_cancel.mov";
	WhorldEngine	eng;
	eng.OnResize(SizeF{320, 240});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.szImage = IntSize{320, 240};
	std::string	err;
	CHECK(!ExportMovieVideo(eng, out.string(), opts, [](int64_t n, int64_t) { return n < 5; }, &err));
	CHECK_EQ(err, std::string("Canceled."));
	CHECK(!fs::exists(out));
}

TEST(ModulationFileReadsTheBeatLfo) {	// the Modulation window's export, as whorld-render --mod reads it
	fs::path	path = fs::temp_directory_path() / "whorld_test_mod.json";
	FILE	*f = fopen(path.c_str(), "w");
	CHECK(f != nullptr);
	if (!f)
		return;
	fputs("{\"depth\": 0.5, \"rows\": ["
		"{\"source\": \"BeatLFO\", \"target\": \"LineWidth\", \"lfoBeats\": 8, \"lfoShape\": 3, \"lfoPhaseDeg\": -90},"
		"{\"source\": \"BeatLFO\", \"target\": \"RingGrowth\", \"lfoBeats\": 0, \"lfoShape\": 9},"
		"{\"source\": \"Bass\", \"target\": \"RingGrowth\"}]}", f);
	fclose(f);
	AudioVideoOptions	opts;
	std::string	err;
	CHECK(ReadModulationFile(path.string(), opts, &err));
	fs::remove(path);
	CHECK_EQ(opts.aRow.size(), size_t(3));
	if (opts.aRow.size() != 3)
		return;
	CHECK_EQ(opts.aRow[0].iSource, int(ModSources::SRC_BeatLFO));
	CHECK_EQ(opts.aRow[0].fLfoBeats, 8.0);
	CHECK_EQ(opts.aRow[0].nLfoShape, int(ModRow::LFO_RampDown));
	CHECK_NEAR(opts.aRow[0].fLfoPhase, 0.75, 1e-12);
	CHECK_EQ(opts.aRow[1].fLfoBeats, 4.0);	// out of range: the defaults
	CHECK_EQ(opts.aRow[1].nLfoShape, int(ModRow::LFO_Sine));
	CHECK_EQ(opts.aRow[2].fLfoBeats, 4.0);	// missing: the defaults
	CHECK_EQ(opts.aRow[2].fLfoPhase, 0.0);
}

TEST(ModulationFileReadsOscillatorRowsAndOlderSyncs) {
	// Frequency targets (a row on a parameter's Frequency column) lock the
	// oscillator; a file from before them keeps its "syncs", which come first
	fs::path	path = fs::temp_directory_path() / "whorld_test_mod_osc.json";
	FILE	*f = fopen(path.c_str(), "w");
	CHECK(f != nullptr);
	if (!f)
		return;
	fputs("{\"rows\": ["
		"{\"source\": \"Bar\", \"target\": \"StarFactor\", \"prop\": 3, \"lfoBeats\": 2, \"lfoPhaseDeg\": 90, \"offsetMs\": -20},"
		"{\"source\": \"Bass\", \"target\": \"Fill\", \"prop\": 3}],"	// not a parameter, nor modulatable: skipped
		"\"syncs\": [{\"param\": \"PolySides\", \"beats\": 16}]}", f);
	fclose(f);
	AudioVideoOptions	opts;
	std::string	err;
	CHECK(ReadModulationFile(path.string(), opts, &err));
	fs::remove(path);
	CHECK_EQ(opts.aRow.size(), size_t(1));
	CHECK_EQ(opts.aSync.size(), size_t(2));
	if (opts.aSync.size() != 2)
		return;
	CHECK_EQ(opts.aSync[0].iParam, int(WhorldBase::PARAM_PolySides));	// the older form
	CHECK_EQ(opts.aSync[0].fBeats, 16.0);
	CHECK_EQ(opts.aSync[1].iParam, int(WhorldBase::PARAM_StarFactor));	// the row
	CHECK_EQ(opts.aSync[1].fBeats, 2.0);
	CHECK_NEAR(opts.aSync[1].fPhase, 0.25, 1e-12);
	CHECK_NEAR(opts.aSync[1].fOffset, -0.02, 1e-12);
	CHECK(opts.aSync[1].bOn);
}

// Phase 10.4: a lower frame rate takes the nearest movie frame: frames 100
// to 159 of the 144 fps movie at 72 fps are 30 frames, every other one
TEST(LowerFrameRateTakesEveryOtherFrame) {
	if (!fs::exists(SampleMovie()))
		return;
	fs::path	out = fs::temp_directory_path() / "whorld_test_72fps.mov";
	WhorldEngine	eng;
	eng.OnResize(SizeF{512, 384});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.codec = VideoWriter::CODEC_PRORES_4444;
	opts.bMetal = CanUseMetal();
	opts.nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	opts.szImage = IntSize{512, 384};
	opts.nStartFrame = 100;
	opts.nEndFrame = 159;
	opts.fFrameRate = 72;
	int64_t	nLast = 0, nTotal = 0;
	std::string	err;
	CHECK(ExportMovieVideo(eng, out.string(), opts, [&](int64_t n, int64_t t) { nLast = n; nTotal = t; return true; }, &err));
	CHECK_EQ(nLast, int64_t(30));
	CHECK_EQ(nTotal, int64_t(30));
	VideoInfo	info;
	CHECK(ReadVideo(out, 15, info));	// video frame 15: movie frame 130
	CHECK_EQ(info.nFrames, 30);
	CHECK_NEAR(info.fFrameRate, 72, 0.5);
	ImageRGBA	ref = RenderMovieFrame(130, IntSize{512, 384}, WhorldBase::EF_SCALE_FIT_BOTH, opts.bMetal);
	ImageRGBA	wrong = RenderMovieFrame(131, IntSize{512, 384}, WhorldBase::EF_SCALE_FIT_BOTH, opts.bMetal);
	ImageDiff	d = CompareImages(ref, info.frame, 32);
	ImageDiff	dWrong = CompareImages(wrong, info.frame, 32);
	std::printf("  72 fps: 30 frames; frame 15 vs movie frame 130: mean %.2f; vs 131: mean %.2f\n", d.fMeanAbs, dWrong.fMeanAbs);
	CHECK(d.fMeanAbs <= 2);
	CHECK(d.fMeanAbs < dWrong.fMeanAbs);
	// a rate at or above the movie's is the movie's
	opts.fFrameRate = 200;
	CHECK(ExportMovieVideo(eng, out.string(), opts, [&](int64_t n, int64_t) { nLast = n; return true; }, &err));
	CHECK_EQ(nLast, int64_t(60));
	fs::remove(out);
}

// Phase 10.3: a movie's recorded sound goes with the frames exported, from
// the first one's time. The sound is silent until frame 100's time, then a
// tone; frames 100 to 243 (one second at the movie's 144 fps) should get one
// second of sound, loud from its start.
TEST(MovieSoundStartsAtTheFirstFrame) {
	fs::path	wav = fs::temp_directory_path() / "whorld_test_sound.wav";
	fs::path	out = fs::temp_directory_path() / "whorld_test_sound.mov";
	const double	fRate = 48000, fToneAt = 100 / 144.0;
	{
		AVAudioFormat	*fmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:fRate channels:2];
		NSError	*err = nil;
		AVAudioFile	*file = [[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:@(wav.c_str())]
			settings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(fRate), AVNumberOfChannelsKey: @2,
				AVLinearPCMBitDepthKey: @24, AVLinearPCMIsFloatKey: @NO} error:&err];
		CHECK(file != nil);
		AVAudioFrameCount	n = AVAudioFrameCount(3 * fRate);
		AVAudioPCMBuffer	*buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:n];
		buf.frameLength = n;
		for (AVAudioFrameCount i = 0; i < n; i++) {
			double	t = i / fRate;
			float	v = t < fToneAt ? 0 : float(0.5 * std::sin(2 * M_PI * 440 * t));
			buf.floatChannelData[0][i] = buf.floatChannelData[1][i] = v;
		}
		CHECK([file writeFromBuffer:buf error:&err]);
	}
	WhorldEngine	eng;
	eng.OnResize(SizeF{256, 192});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.codec = VideoWriter::CODEC_H264;
	opts.bMetal = CanUseMetal();
	opts.nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	opts.szImage = IntSize{256, 192};
	opts.nStartFrame = 100;
	opts.nEndFrame = 243;
	opts.sAudioPath = wav.string();
	std::string	err;
	bool	bOk = ExportMovieVideo(eng, out.string(), opts, nullptr, &err);
	if (!bOk)
		std::fprintf(stderr, "  %s\n", err.c_str());
	CHECK(bOk);
	AVURLAsset	*asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(out.c_str())] options:nil];
	__block NSArray<AVAssetTrack *>	*tracks = nil;
	dispatch_semaphore_t	done = dispatch_semaphore_create(0);
	[asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *a, NSError *) {
		tracks = a;
		dispatch_semaphore_signal(done);
	}];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	CHECK_EQ(int(tracks.count), 1);
	if (tracks.count != 1)
		return;
	AVAssetReader	*reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
	AVAssetReaderTrackOutput	*output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tracks[0] outputSettings:@{
		AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(fRate), AVNumberOfChannelsKey: @1,
		AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO}];
	[reader addOutput:output];
	CHECK([reader startReading]);
	std::vector<float>	samples;
	while (CMSampleBufferRef sb = [output copyNextSampleBuffer]) {
		CMBlockBufferRef	block = CMSampleBufferGetDataBuffer(sb);
		size_t	nBytes = CMBlockBufferGetDataLength(block);
		size_t	n0 = samples.size();
		samples.resize(n0 + nBytes / sizeof(float));
		CMBlockBufferCopyDataBytes(block, 0, nBytes, samples.data() + n0);
		CFRelease(sb);
	}
	double	fSeconds = samples.size() / fRate;
	auto	rms = [&](double t0, double t1) {
		size_t	a = size_t(t0 * fRate), b = std::min(samples.size(), size_t(t1 * fRate));
		double	sum = 0;
		for (size_t i = a; i < b; i++)
			sum += double(samples[i]) * samples[i];
		return b > a ? std::sqrt(sum / double(b - a)) : 0.0;
	};
	double	fStart = rms(0.02, 0.1), fMiddle = rms(0.4, 0.6);
	std::printf("  sound: %.3f s for 1 s of frames; level %.2f at the start, %.2f in the middle\n", fSeconds, fStart, fMiddle);
	CHECK_NEAR(fSeconds, 1.0, 0.05);	// AAC adds a little priming
	CHECK(fStart > 0.2);	// the tone, not the silence before frame 100
	CHECK(fMiddle > 0.2);
	// Phase 10.4: a sound start (a music file's) instead: from the file's
	// start, so the video opens with its silence, the tone from 0.69 s
	opts.fAudioStart = 0;
	CHECK(ExportMovieVideo(eng, out.string(), opts, nullptr, &err));
	samples.clear();
	{
		AVURLAsset	*a2 = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(out.c_str())] options:nil];
		__block NSArray<AVAssetTrack *>	*t2 = nil;
		dispatch_semaphore_t	d2 = dispatch_semaphore_create(0);
		[a2 loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *a, NSError *) {
			t2 = a;
			dispatch_semaphore_signal(d2);
		}];
		dispatch_semaphore_wait(d2, DISPATCH_TIME_FOREVER);
		CHECK_EQ(int(t2.count), 1);
		if (t2.count != 1)
			return;
		AVAssetReader	*r2 = [AVAssetReader assetReaderWithAsset:a2 error:nil];
		AVAssetReaderTrackOutput	*o2 = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t2[0] outputSettings:output.outputSettings];
		[r2 addOutput:o2];
		CHECK([r2 startReading]);
		while (CMSampleBufferRef sb = [o2 copyNextSampleBuffer]) {
			CMBlockBufferRef	block = CMSampleBufferGetDataBuffer(sb);
			size_t	nBytes = CMBlockBufferGetDataLength(block);
			size_t	n0 = samples.size();
			samples.resize(n0 + nBytes / sizeof(float));
			CMBlockBufferCopyDataBytes(block, 0, nBytes, samples.data() + n0);
			CFRelease(sb);
		}
	}
	double	fQuiet = rms(0.05, 0.6), fTone = rms(0.75, 0.95);
	std::printf("  from 0 s: level %.2f before 0.69 s, %.2f after\n", fQuiet, fTone);
	CHECK(fQuiet < 0.01);
	CHECK(fTone > 0.2);
	fs::remove(wav);
	fs::remove(out);
}

// Seamless loops (2026-11-29): 144 frames of the 144 fps sample, the first
// 24 a lead-in before the downbeat, are a 120-frame video from movie frame
// 24, exactly the loop's length (between frames, so the last is held to
// it); its last 24 fade into the lead-in: frame 108 about half movie frame
// 12 over 132, frame 119 mostly 23 (which leads to the first, 24)
TEST(SeamlessLoopFadesIntoTheLeadIn) {
	if (!fs::exists(SampleMovie()))
		return;
	fs::path	out = fs::temp_directory_path() / "whorld_test_loop.mov";
	WhorldEngine	eng;
	eng.OnResize(SizeF{256, 192});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.codec = VideoWriter::CODEC_PRORES_4444;
	opts.bMetal = CanUseMetal();
	opts.nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	opts.szImage = IntSize{256, 192};
	opts.nStartFrame = 0;
	opts.nEndFrame = 143;
	opts.nCrossfade = 24;
	opts.fDuration = 120.4 / 144;
	std::string	err;
	int64_t	nTotal = 0;
	bool	bOk = ExportMovieVideo(eng, out.string(), opts, [&](int64_t, int64_t t) { nTotal = t; return true; }, &err);
	if (!bOk)
		std::fprintf(stderr, "  %s\n", err.c_str());
	CHECK(bOk);
	CHECK_EQ(nTotal, int64_t(120));
	IntSize	sz{256, 192};
	uint32_t	nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	auto	movie = [&](int64_t i) { return RenderMovieFrame(i, sz, nFlags, opts.bMetal); };
	auto	frame = [&](int i) { VideoInfo info; CHECK(ReadVideo(out, i, info)); return info; };
	VideoInfo	first = frame(0);
	CHECK_EQ(first.nFrames, 120);
	std::printf("  loop: %d frames, %.4f s (wanted %.4f)\n", first.nFrames, first.fDuration, opts.fDuration);
	CHECK_NEAR(first.fDuration, opts.fDuration, 1e-3);
	ImageDiff	d0 = CompareImages(movie(24), first.frame, 32);
	std::printf("  frame 0 vs movie frame 24 (the downbeat): mean %.2f\n", d0.fMeanAbs);
	CHECK(d0.fMeanAbs <= 4);	// ProRes at this small size: about 3
	ImageDiff	d30 = CompareImages(movie(54), frame(30).frame, 32);
	std::printf("  frame 30 vs movie frame 54: mean %.2f\n", d30.fMeanAbs);
	CHECK(d30.fMeanAbs <= 4);
	ImageRGBA	m12 = movie(12), m132 = movie(132);	// 12.5 / 24 = 52% of frame 12 over frame 132
	ImageRGBA	mix = m132;
	for (size_t i = 0; i < mix.aPixel.size(); i++)
		mix.aPixel[i] = uint8_t(std::lround(m132.aPixel[i] + (double(m12.aPixel[i]) - m132.aPixel[i]) * (12.5 / 24)));
	ImageRGBA	f108 = frame(108).frame;
	ImageDiff	dMix = CompareImages(mix, f108, 32), dPlain = CompareImages(m132, f108, 32);
	std::printf("  frame 108 vs the blend: mean %.2f; vs movie frame 132 alone: mean %.2f\n", dMix.fMeanAbs, dPlain.fMeanAbs);
	CHECK(dMix.fMeanAbs <= 4);
	CHECK(dMix.fMeanAbs < dPlain.fMeanAbs);
	ImageRGBA	f119 = frame(119).frame;
	ImageDiff	dLead = CompareImages(movie(23), f119, 32), dLoop = CompareImages(movie(143), f119, 32);
	std::printf("  frame 119 vs movie frame 23 (the lead-in's last): mean %.2f; vs 143: mean %.2f\n", dLead.fMeanAbs, dLoop.fMeanAbs);
	CHECK(dLead.fMeanAbs <= 4);
	CHECK(dLead.fMeanAbs * 3 < dLoop.fMeanAbs);
	fs::remove(out);
}

// Seamless loops: uncompressed sound, exactly the loop's length (AAC's
// padding would leave a gap where a player loops it)
TEST(LoopSoundIsUncompressedAndExact) {
	if (!fs::exists(SampleMovie()))
		return;
	fs::path	wav = fs::temp_directory_path() / "whorld_test_loop.wav";
	fs::path	out = fs::temp_directory_path() / "whorld_test_loop_sound.mov";
	const double	fRate = 48000, fLength = 120.4 / 144;
	{
		AVAudioFormat	*fmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:fRate channels:2];
		NSError	*err = nil;
		AVAudioFile	*file = [[AVAudioFile alloc] initForWriting:[NSURL fileURLWithPath:@(wav.c_str())]
			settings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(fRate), AVNumberOfChannelsKey: @2,
				AVLinearPCMBitDepthKey: @24, AVLinearPCMIsFloatKey: @NO} error:&err];
		CHECK(file != nil);
		AVAudioFrameCount	n = AVAudioFrameCount(std::llround(fLength * fRate));
		AVAudioPCMBuffer	*buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:n];
		buf.frameLength = n;
		for (AVAudioFrameCount i = 0; i < n; i++)
			buf.floatChannelData[0][i] = buf.floatChannelData[1][i] = float(0.5 * std::sin(2 * M_PI * 440 * i / fRate));
		CHECK([file writeFromBuffer:buf error:&err]);
	}
	WhorldEngine	eng;
	eng.OnResize(SizeF{256, 192});
	std::string	sPath = SampleMovie().string();
	eng.OnMoviePlay(&sPath, true);
	VideoExportOptions	opts;
	opts.codec = VideoWriter::CODEC_H264;
	opts.bMetal = CanUseMetal();
	opts.nFlags = WhorldBase::EF_SCALE_FIT_BOTH;
	opts.szImage = IntSize{256, 192};
	opts.nStartFrame = 0;
	opts.nEndFrame = 143;
	opts.nCrossfade = 24;
	opts.fDuration = fLength;
	opts.sAudioPath = wav.string();
	opts.bAudioPCM = true;
	std::string	err;
	bool	bOk = ExportMovieVideo(eng, out.string(), opts, nullptr, &err);
	if (!bOk)
		std::fprintf(stderr, "  %s\n", err.c_str());
	CHECK(bOk);
	AVURLAsset	*asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(out.c_str())] options:nil];
	__block NSArray<AVAssetTrack *>	*tracks = nil;
	dispatch_semaphore_t	done = dispatch_semaphore_create(0);
	[asset loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVAssetTrack *> *a, NSError *) {
		tracks = a;
		dispatch_semaphore_signal(done);
	}];
	dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	CHECK_EQ(int(tracks.count), 1);
	if (tracks.count != 1)
		return;
	CMFormatDescriptionRef	desc = (__bridge CMFormatDescriptionRef)tracks[0].formatDescriptions.firstObject;
	CHECK_EQ(int(CMFormatDescriptionGetMediaSubType(desc)), int(kAudioFormatLinearPCM));
	AVAssetReader	*reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
	AVAssetReaderTrackOutput	*output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tracks[0] outputSettings:@{
		AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(fRate), AVNumberOfChannelsKey: @1,
		AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO}];
	[reader addOutput:output];
	CHECK([reader startReading]);
	size_t	nSamples = 0;
	float	fFirst = 0;
	while (CMSampleBufferRef sb = [output copyNextSampleBuffer]) {
		CMBlockBufferRef	block = CMSampleBufferGetDataBuffer(sb);
		if (nSamples == 0 && CMBlockBufferGetDataLength(block) >= 8 * sizeof(float)) {
			float	a[8];
			CMBlockBufferCopyDataBytes(block, 0, sizeof(a), a);
			fFirst = std::fabs(a[4]);	// the tone from its first sample: no priming silence
		}
		nSamples += CMBlockBufferGetDataLength(block) / sizeof(float);
		CFRelease(sb);
	}
	VideoInfo	info;
	CHECK(ReadVideo(out, 0, info));
	std::printf("  loop sound: %zu samples (wanted %lld), video %.4f s, first samples %.3f\n",
		nSamples, std::llround(fLength * fRate), info.fDuration, fFirst);
	CHECK(std::llabs(int64_t(nSamples) - std::llround(fLength * fRate)) <= 1);
	CHECK_NEAR(info.fDuration, fLength, 1e-3);
	CHECK(fFirst > 0.05);
	fs::remove(wav);
	fs::remove(out);
}

int main() { return RunAllTests(); }
