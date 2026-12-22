// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#pragma once

// Metal implementation of whorld::IRenderer (Phase 8 spike). It records a
// frame's calls, tessellates the paths on the CPU in parallel at EndFrame
// (gpu/Tessellator.h), and draws them on the GPU:
// - antialiasing by multisampling, resolved into a BGRA8 texture that holds
//   sRGB values without color management, as the CG renderer does;
// - even-odd fills by stencil, then cover;
// - strokes with a per-stroke stencil reference, so a translucent stroke
//   covers each sample once even where its triangles overlap;
// - quad mirroring by a pass that copies the upper-left quadrant flipped.
//
// Coordinates are the engine's DIPs, top-left origin, y down; one DIP is
// `scale` pixels.

#include "whorld/IRenderer.h"
#include "gpu/Tessellator.h"

#include <IOSurface/IOSurfaceRef.h>

#include <cstdint>
#include <atomic>
#include <functional>
#include <memory>
#include <vector>

#ifdef __OBJC__
@protocol MTLDevice;
@protocol MTLTexture;
#endif

namespace whorld {

class MetalRenderer : public IRenderer {
public:
	// nSamples: multisample count for antialiased frames (1, 2, 4 or 8), or
	// 0 for coverage mode: per-path 64-sample coverage, blended per shape as
	// Direct2D does (Apple GPUs only).
	MetalRenderer(int nWidth, int nHeight, double fScale, int nSamples = 4);
	~MetalRenderer() override;
	MetalRenderer(const MetalRenderer&) = delete;
	MetalRenderer& operator=(const MetalRenderer&) = delete;

	bool	IsValid() const;
	// A new size (2026-12-08): only the size's textures are made again; the
	// shaders, pipelines and queue stay, so automatic quality's change of
	// render scale costs no frame (a new renderer took 11 to 44 ms). Frames
	// already sent keep their textures until done. False if it can't (the
	// renderer isn't valid, or the size is 0): make a new one then.
	bool	Resize(int nWidth, int nHeight, double fScale);
	int		GetPixelWidth() const { return m_nWidth; }
	int		GetPixelHeight() const { return m_nHeight; }
	double	GetScale() const { return m_fScale; }
	SizeF	GetSizeDIPs() const;
	// false: frames are drawn without antialiasing whatever the engine asks
	// (Automatic quality), from the next BeginFrame
	void	SetAntialiasingAllowed(bool bAllowed) { m_bAntialiasAllowed = bAllowed; }
	void	SetTolerance(float fPixels) { m_fTolerance = fPixels > 0 ? fPixels : 0.1f; }	// curve flattening (Curve quality)

	// Frame. EndFrame tessellates, encodes and commits; WaitUntilDone blocks
	// until the GPU has finished the last committed frame. Up to three frames
	// can be in flight (the vertex buffers are a ring of three); EndFrame
	// waits if a fourth would reuse a buffer the GPU still reads.
	void	BeginFrame();
	void	EndFrame();
	void	WaitUntilDone();
	// EndFrame that calls fnDone, on a Metal thread, when the GPU has
	// finished the frame: bOk is false if it failed (or nothing was drawn),
	// fGpuMs is its GPU time. Called exactly once.
	void	EndFrame(std::function<void(bool bOk, double fGpuMs)> fnDone);

	// Draws the following frames into an IOSurface (BGRA8, this renderer's
	// pixel size) instead of the renderer's own texture; nullptr goes back to
	// it. The texture wrapping the surface is made per frame and held only by
	// the frame's GPU work, so the surface is retained exactly while that
	// work is pending. Returns false if the surface can't be used.
	bool	SetTargetSurface(IOSurfaceRef surface);

	// True if this Mac's GPU can run coverage mode (nSamples 0): an Apple GPU.
	// WHORLD_NO_METAL set in the environment makes it false, to try the Intel
	// fallback (Core Graphics everywhere) on Apple silicon.
	static bool	IsCoverageModeSupported();
	// True if coverage mode can draw a frame this size: an Apple GPU, and
	// within Metal's texture size limit. Exports draw with Metal when it can
	// (exact every run, unlike Core Graphics drawing on several threads),
	// else with Core Graphics.
	static bool	CanDrawCoverage(int nWidth, int nHeight);

	// Pixels of the last finished frame: BGRA, premultiplied, row 0 at top.
	bool	ReadPixels(std::vector<uint8_t>& aPixel, size_t& nStride);

	struct Stats {
		double	fTessMs = 0;	// CPU: flattening and tessellation (parallel)
		double	fEncodeMs = 0;	// CPU: buffer fill and command encoding
		double	fWaitMs = 0;	// of fEncodeMs, waiting for the GPU to finish with a buffer (frames queued)
		double	fGpuMs = 0;		// GPU time of the last finished frame
		size_t	nVertices = 0;
		size_t	nDraws = 0;
		struct Profile {	// coverage mode, with WHORLD_MTL_PROFILE: [fill, stroke, rect]
			size_t	nOps[3] = {};
			size_t	nTris[3] = {};
			double	fPx[3] = {};	// pixels rasterized by one draw (mask; the cover draw repeats it)
			double	fArea[3] = {};	// triangle area before growth
			size_t	nBoxTris = 0;	// thin triangles drawn as their bounding box
		} prof;
	};
	size_t	GetGeometryBytes() const;	// memory held for geometry (TrimMemory frees it)
	const Stats&	GetStats() const {	// fGpuMs from the completion handlers' atomic
		m_stats.fGpuMs = m_fGpuMs.load(std::memory_order_relaxed);
		return m_stats;
	}
	// coverage mode with WHORLD_MTL_PROFILE: the last frame's mask-draw
	// fragments by path through TriangleMask (see the shader), then [7] the
	// hybrid fills' fan-flip fragments
	bool	GetFragmentCounts(uint32_t aCount[8]) const;

// IRenderer
	void	SetAntialiasing(bool bEnable) override;
	void	SetXorMode(bool bEnable) override;	// coverage mode only (Apple GPUs); else drawn normally
	void	Clear(const ColorF& clr) override;
	void	BeginPath() override;
	void	AddFigure(const PointF* pStart, int nSegments, bool bCurved, bool bFilled) override;
	void	EndPath() override;
	void	FillPath(const ColorF& clr) override;
	void	StrokePath(const ColorF& clr, float fWidth) override;
	void	FillRect(const RectF& rect, const ColorF& clr) override;
	bool	BeginQuadMirror() override;
	bool	EndQuadMirror() override;

private:
	struct Impl;	// Metal objects
	std::unique_ptr<Impl>	m_pImpl;
	int		m_nWidth;
	int		m_nHeight;
	double	m_fScale;
	int		m_nSamples;
	float	m_fTolerance = 0.1f;
	mutable Stats	m_stats;

	struct Figure {
		size_t	iPt;		// first point in m_aPt
		int		nSegments;
		bool	bCurved;
		bool	bFilled;
	};
	struct Op {
		enum Type { CLEAR, FILL, STROKE, RECT, MIRROR_BEGIN, MIRROR_END };
		Type	type;
		ColorF	clr{0, 0, 0, 0};
		float	fWidth = 0;
		RectF	rect{0, 0, 0, 0};
		size_t	iFig = 0;	// figures [iFig, iFig + nFig)
		size_t	nFig = 0;
		std::vector<gpu::Vec2>	tris;	// built at EndFrame
		size_t	iVert = 0;	// first vertex in the frame's buffer
		float	box[4] = {};	// fills: bounding box in pixels (left, top, right, bottom)
		std::vector<gpu::Vec2>	quads;	// coverage-mode strokes: strip quads, four points each
		size_t	iQuad = 0;	// first quad point in the frame's buffer
		std::vector<gpu::Span>	spans;	// coverage-mode fills: pixel spans, packed, a vertex slot each
		size_t	iSpan = 0;	// first span in the frame's buffer, in vertex slots
		double	fSpanCost = 0;	// aliased fills: the GPU's work to cover the spans, in pixels (vs the box)
		bool	bXor = false;	// fills and strokes: XOR mode (SetXorMode)
	};
	std::vector<PointF>	m_aPt;
	std::vector<Figure>	m_aFig;
	std::vector<gpu::Contour>	m_aContour;	// one per figure, built at EndFrame
	std::vector<float>	m_aFigReach;	// per figure: how far its drawing reaches past it, in pixels (clipping)
	std::vector<Op>	m_aOp;
	// the last frames' geometry storage, by op index, for this frame's ops
	// to reuse (2026-12-10): a big fill's spans are megabytes, and growing
	// them afresh each frame cost time and fresh memory from the system
	std::vector<std::vector<gpu::Vec2>>	m_aPoolTris, m_aPoolQuads;
	std::vector<std::vector<gpu::Span>>	m_aPoolSpans;
	size_t	m_nPeakVert = 0;	// the most vertices of a frame since the last TrimMemory
	int		m_nPeakFrames = 0;	// frames since then
	size_t	m_nQueuePeakVert = 0;	// the most since the command queue was made
	size_t	GetPoolBytes() const;
	void	TrimMemory();
	size_t	m_iPathFig = 0;	// first figure of the current path
	bool	m_bInFrame = false;
	bool	m_bAntialias = true;
	bool	m_bAntialiasAllowed = true;
	bool	m_bAntialiasSet = false;	// first SetAntialiasing of the frame seen
	bool	m_bMirrorPending = false;
	bool	m_bXor = false;		// SetXorMode, for the ops that follow
	int		m_nAblate = 0;		// WHORLD_MTL_ABLATE (profiling)
	std::function<void(bool, double)>	m_fnDone;	// this frame's completion callback
	// the last finished frame's GPU time, written by Metal's completion
	// handlers, which can run at once on different threads (Thread
	// Sanitizer, 2026-11-27: they wrote m_stats.fGpuMs together)
	std::atomic<double>	m_fGpuMs{0};
	void	Commit(void *cmd, size_t nDraws);	// id<MTLCommandBuffer>
	bool	m_bProfile = false;	// WHORLD_MTL_PROFILE
	void	ProfileOp(const Op& op);

	void	Tessellate();
	void	Encode();
	void	EncodeCoverage();
};

} // namespace whorld
