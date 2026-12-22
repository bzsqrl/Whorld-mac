// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#include "RenderJobs.h"
#include "whorld/WhorldEngine.h"

namespace whorld {

IntSize PrepareSnapshotExport(WhorldEngine& eng, const Snapshot& snapshot,
	const SnapshotExportOptions& opts)
{
	SizeF	szView = opts.szView;
	if (!(szView.width > 0 && szView.height > 0))
		szView = SizeF{float(opts.szImage.cx), float(opts.szImage.cy)};
	eng.OnResize(szView);
	eng.SetSnapshotLetterbox(opts.bLetterbox);
	eng.SetLineWidthFloor(opts.bLineWidthFloor);
	eng.OnDisplaySnapshot(snapshot);	// CMainFrame::OnSnapshotExportAll: LoadSnapshot
	return eng.GetCaptureSize(opts.nFlags, opts.szImage);	// then CaptureBitmap
}

std::unique_ptr<CGBitmapRenderer> RenderSnapshotExport(const Snapshot& snapshot,
	const SnapshotExportOptions& opts)
{
	WhorldEngine	eng;
	IntSize	sz = PrepareSnapshotExport(eng, snapshot, opts);
	auto	pRenderer = std::make_unique<CGBitmapRenderer>(sz.cx, sz.cy, 1);
	if (!pRenderer->IsValid())
		return nullptr;
	pRenderer->SetDeferred(opts.bDeferred);
	pRenderer->BeginFrame();
	eng.DrawCapture(*pRenderer, opts.nFlags, opts.szImage);
	pRenderer->EndFrame();
	return pRenderer;
}

std::unique_ptr<CGBitmapRenderer> RenderPatch(const Patch& patch, const PatchRenderOptions& opts)
{
	auto	pRenderer = std::make_unique<CGBitmapRenderer>(opts.szImage.cx, opts.szImage.cy, opts.fScale);
	if (!pRenderer->IsValid())
		return nullptr;
	pRenderer->SetDeferred(opts.bDeferred);
	WhorldEngine	eng;
	eng.SetFrameRate(opts.nFrameRate);
	eng.SetRingFadeEased(opts.bRingFadeEased);
	eng.SetOldestFirst(opts.bOldestFirst);
	eng.OnResize(pRenderer->GetSizeDIPs());
	if (opts.nRingFade > 0) {	// --ring-fade: overrides the patch's Fade
		Patch	p = patch;
		p.m_master.fFade = opts.nRingFade;
		eng.OnSetPatch(p);
	} else {
		eng.OnSetPatch(patch);
	}
	for (int i = 0; i < opts.nFrames; i++) {
		pRenderer->BeginFrame();
		eng.Draw(*pRenderer);
		pRenderer->EndFrame();
	}
	return pRenderer;
}

} // namespace whorld
