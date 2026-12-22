// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#pragma once

// Core Graphics implementation of whorld::IRenderer, drawing into a bitmap
// it owns. The bitmap matches Direct2D's swap chain format: 8-bit BGRA,
// premultiplied alpha, sRGB values written without color management.
//
// Coordinates: the engine draws in Direct2D DIPs with a top-left origin and
// y down. The renderer maps them to pixels with a flipped, scaled CTM, so
// one DIP is `scale` pixels (the Retina backing scale; 1 for exports).

#include "AliasedRaster.h"
#include "whorld/IRenderer.h"

#include <CoreGraphics/CoreGraphics.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace whorld {

class CGBitmapRenderer : public IRenderer {
public:
	// Bitmap of nWidth x nHeight pixels; DIP size is pixels / fScale.
	CGBitmapRenderer(int nWidth, int nHeight, double fScale = 1);
	// Draws into caller-owned BGRA premultiplied memory (for example an
	// IOSurface); it must outlive the renderer.
	CGBitmapRenderer(uint8_t* pPixels, int nWidth, int nHeight, size_t nStride, double fScale);
	~CGBitmapRenderer() override;
	CGBitmapRenderer(const CGBitmapRenderer&) = delete;
	CGBitmapRenderer& operator=(const CGBitmapRenderer&) = delete;

// Attributes
	bool	IsValid() const { return m_ctx != nullptr; }
	int		GetPixelWidth() const { return m_nWidth; }
	int		GetPixelHeight() const { return m_nHeight; }
	double	GetScale() const { return m_fScale; }
	SizeF	GetSizeDIPs() const;
	CGContextRef	GetContext() const { return m_ctx; }
	// Pixel access: BGRA, premultiplied; row 0 is the top of the image.
	const uint8_t*	GetPixels() const { return m_pPixels; }
	size_t	GetStride() const { return m_nStride; }

// Frame (the host's BeginDraw / EndDraw)
	void	BeginFrame();
	void	EndFrame();
	// Deferred mode records the frame's calls and draws them at EndFrame,
	// building all stroke outlines in parallel first. The output is the
	// same; it's faster on multicore machines because stroke geometry is
	// most of Core Graphics' cost. Rasterizing is split into horizontal bands
	// drawn in parallel, with the same pixels. Off by default.
	void	SetDeferred(bool bEnable) { m_bDeferred = bEnable; }
	// How far, in pixels, flattened curves may stray from the true curve
	// (Settings > Rendering > Curve quality; 0.1 by default, as Metal's).
	// Aliased drawing flattens to it; antialiased drawing passes it to Core
	// Graphics as the flatness, when coarser than the default.
	// false: drawn without antialiasing whatever the engine asks
	// (Automatic quality), from the next frame
	void	SetAntialiasingAllowed(bool bAllowed) { m_bAntialiasAllowed = bAllowed; }
	void	SetTolerance(float fPixels) { m_fTolerance = fPixels > 0 ? fPixels : 0.1f; }
	bool	IsDeferred() const { return m_bDeferred; }

// Output
	CGImageRef	CopyImage() const;	// caller releases
	// Writes the bitmap as PNG the way WriteCapturedBitmap does on Windows:
	// the premultiplied bytes are written as straight (unpremultiplied)
	// BGRA. Identical for opaque images.
	bool	WritePNG(const std::string& sPath, std::string* pError = nullptr) const;

// IRenderer
	void	SetAntialiasing(bool bEnable) override;
	void	Clear(const ColorF& clr) override;
	void	BeginPath() override;
	void	AddFigure(const PointF* pStart, int nSegments, bool bCurved, bool bFilled) override;
	void	EndPath() override;
	void	FillPath(const ColorF& clr) override;
	void	StrokePath(const ColorF& clr, float fWidth) override;
	void	FillRect(const RectF& rect, const ColorF& clr) override;
	bool	BeginQuadMirror() override;
	bool	EndQuadMirror() override;

protected:
	int		m_nWidth;
	int		m_nHeight;
	double	m_fScale;
	size_t	m_nStride;
	std::vector<uint8_t>	m_aPixel;	// owned pixels, unless external
	uint8_t*	m_pPixels = nullptr;
	CGColorSpaceRef	m_space = nullptr;
	CGContextRef	m_ctx = nullptr;
	CGMutablePathRef	m_pathFilled = nullptr;	// figures begun FILLED
	CGMutablePathRef	m_pathAll = nullptr;	// all figures, for stroking
	// copy of each figure's points, for computing joins and for aliased
	// drawing; shared by the path's deferred ops
	using Figures = std::vector<aliased::Figure>;
	std::shared_ptr<Figures>	m_pFigures;
	bool	m_bInFrame = false;
	// Aliased fills, strokes and rectangles are drawn by the pixel-center
	// rule (AliasedRaster.h), as Direct2D draws them, not by Core Graphics
	bool	m_bAntialias = true;	// as last set; the context's default
	bool	m_bAntialiasAllowed = true;
	float	m_fTolerance = 0.1f;	// curve flattening, pixels
	bool	m_bMirrorClip = false;	// true while the mirror clip is pushed
	int		m_nQuadWidth = 0;	// mirror quadrant size in pixels
	int		m_nQuadHeight = 0;

	// deferred drawing
	struct Op {
		enum Type { ANTIALIAS, CLEAR, FILL, STROKE, RECT, MIRROR_BEGIN, MIRROR_END };
		Type	type;
		ColorF	clr{0, 0, 0, 0};
		float	fWidth = 0;
		RectF	rect{0, 0, 0, 0};
		bool	bFlag = false;
		CGPathRef	path = nullptr;		// fill path, or stroke source path
		CGPathRef	miters = nullptr;	// clipped miter polygons for a stroke
		CGPathRef	outline = nullptr;	// stroke outline, built in parallel
		bool	bAliased = false;	// FILL, STROKE, RECT: drawn as spans
		std::shared_ptr<const Figures>	pFigures;	// aliased: the path
		std::vector<aliased::Span>	spans;	// aliased: built in parallel
	};
	bool	m_bDeferred = false;
	bool	m_bMirrorPending = false;	// deferred: a mirror begin is recorded
	std::vector<Op>	m_aOp;
	bool	m_bMirrorBegun = false;	// deferred: mirror begun in the current segment
	void	Flush();
	void	ReplayOp(CGContextRef ctx, const Op& op, bool& bMirrorClip, int y0, int y1);
	void	DrawAliased(Op& op);
	void	BuildSpans(Op& op) const;	// aliased ops
	void	BlendSpans(const Op& op, bool bMirrorClip, int y0, int y1);
	void	DoAntialiasing(CGContextRef ctx, bool bEnable);
	void	DoClear(CGContextRef ctx, const ColorF& clr);
	void	DoFill(CGContextRef ctx, CGPathRef path, const ColorF& clr);
	void	DoStroke(CGContextRef ctx, CGPathRef path, CGPathRef outline, CGPathRef miters, const ColorF& clr, float fWidth);
	void	DoFillRect(CGContextRef ctx, const RectF& rect, const ColorF& clr);
	bool	DoBeginQuadMirror();
	bool	DoEndQuadMirror();
	void	MirrorPixels();

	void	SetFillColor(CGContextRef ctx, const ColorF& clr);
	void	SetStrokeColor(CGContextRef ctx, const ColorF& clr);
	void	ReleasePaths();
	void	ApplyBaseState();
	void	ApplyFlatness(CGContextRef ctx) const;
	void	CreateContext();
	// Adds Direct2D's clipped miters for joins whose miter exceeds the limit.
	// Returns false if no join needs one.
	bool	AddClippedMiters(CGMutablePathRef path, float fWidth) const;
};

} // namespace whorld
