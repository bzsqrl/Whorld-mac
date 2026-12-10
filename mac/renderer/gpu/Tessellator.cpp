// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#include "Tessellator.h"

#include <algorithm>
#include <cmath>

namespace whorld {
namespace gpu {

namespace {

// Direct2D's default miter limit, in multiples of half the stroke width
// (see CGRenderer.mm for how it relates to Core Graphics' limit).
const float kMiterLimit = 10;
const int kMaxCurveSteps = 512;

inline Vec2 operator+(Vec2 a, Vec2 b) { return Vec2{a.x + b.x, a.y + b.y}; }
inline Vec2 operator-(Vec2 a, Vec2 b) { return Vec2{a.x - b.x, a.y - b.y}; }
inline Vec2 operator*(Vec2 a, float s) { return Vec2{a.x * s, a.y * s}; }
inline float Dot(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
inline float Cross(Vec2 a, Vec2 b) { return a.x * b.y - a.y * b.x; }
inline float Len(Vec2 a) { return std::sqrt(Dot(a, a)); }
inline Vec2 Perp(Vec2 a) { return Vec2{-a.y, a.x}; }

inline bool Normalize(Vec2& v)
{
	float	l = Len(v);
	if (!(l > 1e-6f))
		return false;
	v = v * (1 / l);
	return true;
}

inline void Tri(std::vector<Vec2>& t, Vec2 a, Vec2 b, Vec2 c)
{
	t.push_back(a);
	t.push_back(b);
	t.push_back(c);
}

void AddPoint(Contour& out, Vec2 p, bool bCorner)
{
	if (!out.pts.empty()) {
		Vec2	q = out.pts.back();
		if (std::fabs(p.x - q.x) < 1e-4f && std::fabs(p.y - q.y) < 1e-4f) {
			if (bCorner)
				out.corner.back() = 1;
			return;
		}
	}
	out.pts.push_back(p);
	out.corner.push_back(bCorner ? 1 : 0);
	out.tanIn.push_back(Vec2{0, 0});
	out.tanOut.push_back(Vec2{0, 0});
}

// Unit tangent at the end p of a cubic, toward the curve: q1, q2, q3 are the
// other points in order along it, the first that differs from p is used.
// ported from CGRenderer.mm BezierEndTangent
bool BezierEndTangent(Vec2 p, Vec2 q1, Vec2 q2, Vec2 q3, Vec2& t)
{
	for (Vec2 q : {q1, q2, q3}) {
		t = q - p;
		if (Normalize(t))
			return true;
	}
	return false;
}

// Bevel and miter at corner p for incoming direction a and outgoing b (unit
// vectors): Direct2D's miter, clipped (not beveled) at the limit.
void Miter(std::vector<Vec2>& tris, Vec2 p, Vec2 a, Vec2 b, float hw)
{
	float	cr = Cross(a, b), dt = Dot(a, b);
	if (std::fabs(cr) < 1e-6f && dt > 0)
		return;	// straight through
	// outer-side normals, as in CGRenderer.mm AddClippedMiters
	float	s = cr > 0 ? -1.0f : 1.0f;
	Vec2	na = Perp(a) * s, nb = Perp(b) * s;
	Vec2	o1 = p + na * hw, o2 = p + nb * hw;
	Tri(tris, p, o1, o2);	// bevel
	Vec2	m = a - b;	// miter direction, out of the corner
	if (!Normalize(m))
		return;
	float	fDot = Dot(m, na);	// cos of half the exterior angle
	float	fLimit = kMiterLimit * hw;
	float	fMiter = fDot > 1e-6f ? hw / fDot : HUGE_VALF;
	if (fMiter <= fLimit) {
		Tri(tris, o1, p + m * fMiter, o2);
	} else {
		float	fA = Dot(a, m), fB = Dot(b, m);
		if (!(fA > 1e-6f) || !(fB < -1e-6f))
			return;
		Vec2	x1 = o1 + a * ((fLimit - Dot(o1 - p, m)) / fA);
		Vec2	x2 = o2 + b * ((fLimit - Dot(o2 - p, m)) / fB);
		Tri(tris, o1, x1, x2);
		Tri(tris, o1, x2, o2);
	}
}

// Join at vertex p between incoming direction a and outgoing direction b
// (unit vectors, the chords). At a corner, ta and tb are the exact tangents
// (the chords where they're unset): the miter follows them, and a bevel from
// the chords joins it to the segments' square ends.
void Join(std::vector<Vec2>& tris, Vec2 p, Vec2 a, Vec2 b, Vec2 ta, Vec2 tb, float hw, bool bCorner,
	float fTolerance)
{
	if (bCorner) {
		bool	bTangents = (ta.x != a.x || ta.y != a.y || tb.x != b.x || tb.y != b.y);
		if (bTangents) {
			float	cr = Cross(a, b), dt = Dot(a, b);
			if (!(std::fabs(cr) < 1e-6f && dt > 0)) {
				float	s = cr > 0 ? -1.0f : 1.0f;
				Tri(tris, p, p + Perp(a) * (s * hw), p + Perp(b) * (s * hw));	// chord bevel
			}
		}
		Miter(tris, p, ta, tb, hw);
		return;
	}
	float	cr = Cross(a, b), dt = Dot(a, b);
	if (std::fabs(cr) < 1e-6f && dt > 0)
		return;	// straight through
	float	s = cr > 0 ? -1.0f : 1.0f;
	Vec2	na = Perp(a) * s, nb = Perp(b) * s;
	Vec2	o1 = p + na * hw, o2 = p + nb * hw;
	{	// inside a flattened curve: round join
		float	fAngle = std::atan2(std::fabs(cr), dt);	// turn angle, 0..pi
		// step angle keeping the arc within the tolerance
		float	fStep = hw > fTolerance ? 2 * std::acos(1 - fTolerance / hw) : 3.14159265f;
		int		n = std::max(1, int(std::ceil(fAngle / std::max(fStep, 1e-3f))));
		n = std::min(n, 64);
		float	fDir = Cross(na, nb) > 0 ? 1.0f : -1.0f;
		Vec2	prev = o1;
		for (int i = 1; i <= n; i++) {
			Vec2	cur;
			if (i == n) {
				cur = o2;
			} else {
				float	th = fDir * fAngle * i / n;
				float	c = std::cos(th), sn = std::sin(th);
				cur = p + Vec2{na.x * c - na.y * sn, na.x * sn + na.y * c} * hw;
			}
			Tri(tris, p, prev, cur);
			prev = cur;
		}
	}
}

// Thinning a flattened curve (2026-12-08): a curve only partly near the
// target is still split into up to kMaxCurveSteps points along its whole
// length, and each is stroked. Points far outside the clip rectangle can go,
// with nothing inside it changing:
//  - a stroke piece's exact shape (strips, folds, joins) depends on the
//    points up to three away on either side, so a point is dropped only if
//    the four segments on each side of it all lie entirely outside the
//    rectangle (which is grown by the stroke's reach): every segment that
//    can be drawn keeps the same neighbors;
//  - the dropped points between two kept ones are replaced by the chord,
//    and only while the bounding box of that stretch, chord ends included,
//    lies outside the rectangle, as for a whole segment.
// Points are only removed, never moved: the kept ones are where they were.
// Which stretches are far is found without computing their points: the
// point range is halved, each half's own control points (which contain its
// stretch of the curve) tested against the rectangle, until a stretch is
// wholly outside or a few points long. Only the points kept are computed.
const int kThinMin = 16;	// fewer points: not worth it
const int kThinLeaf = 8;	// stop halving at this many steps

template <class FnAt>
void AddThinned(Contour& out, int n, const Vec2 c[4], FnAt At, const ClipRect& rc)
{
	struct Range { int j0, j1; bool bFar; float box[4]; };
	thread_local std::vector<Range>	aRange;
	aRange.clear();
	// rounding: a computed point may stray slightly from its exact place
	float	fMax = 0;
	for (int i = 0; i < 4; i++)
		fMax = std::max(fMax, std::max(std::fabs(c[i].x), std::fabs(c[i].y)));
	const float	e = 1 + 1e-5f * fMax;
	auto	Outside = [&rc, e](const float b[4]) {
		return b[2] < rc.left - e || b[0] > rc.right + e || b[3] < rc.top - e || b[1] > rc.bottom + e;
	};
	// the stretch of points j0..j1 (t = j / n), with its control points q
	auto	Split = [&](auto& self, int j0, int j1, const Vec2 q[4]) -> void {
		Range	r{j0, j1, false, {q[0].x, q[0].y, q[0].x, q[0].y}};
		for (int i = 1; i < 4; i++) {
			r.box[0] = std::min(r.box[0], q[i].x); r.box[1] = std::min(r.box[1], q[i].y);
			r.box[2] = std::max(r.box[2], q[i].x); r.box[3] = std::max(r.box[3], q[i].y);
		}
		r.bFar = Outside(r.box);
		if (r.bFar || j1 - j0 <= kThinLeaf) {
			aRange.push_back(r);
			return;
		}
		int		m = (j0 + j1) / 2;
		float	s = float(m - j0) / float(j1 - j0), u = 1 - s;	// de Casteljau at s
		Vec2	a = q[0] * u + q[1] * s, b = q[1] * u + q[2] * s, d = q[2] * u + q[3] * s;
		Vec2	ab = a * u + b * s, bd = b * u + d * s, mid = ab * u + bd * s;
		const Vec2	l[4] = {q[0], a, ab, mid}, h[4] = {mid, bd, d, q[3]};
		self(self, j0, m, l);
		self(self, m, j1, h);
	};
	Split(Split, 0, n, c);
	// runs of far stretches whose combined box is still outside: points
	// four steps in from each end of a run go (its segments are far, and a
	// chord between kept points stays in the box)
	thread_local std::vector<std::pair<int, int>>	aDrop;	// dropped points a..b inclusive
	aDrop.clear();
	for (size_t i = 0; i < aRange.size();) {
		if (!aRange[i].bFar) {
			i++;
			continue;
		}
		float	box[4] = {aRange[i].box[0], aRange[i].box[1], aRange[i].box[2], aRange[i].box[3]};
		int		j0 = aRange[i].j0, j1 = aRange[i].j1;
		size_t	k = i + 1;
		for (; k < aRange.size() && aRange[k].bFar; k++) {
			float	b[4] = {std::min(box[0], aRange[k].box[0]), std::min(box[1], aRange[k].box[1]),
				std::max(box[2], aRange[k].box[2]), std::max(box[3], aRange[k].box[3])};
			if (!Outside(b))
				break;
			std::copy(b, b + 4, box);
			j1 = aRange[k].j1;
		}
		if (j1 - j0 >= 8)
			aDrop.push_back({j0 + 4, j1 - 4});
		i = k;
	}
	size_t	iDrop = 0;
	for (int j = 1; j < n; j++) {
		if (iDrop < aDrop.size() && j == aDrop[iDrop].first) {
			j = aDrop[iDrop].second;	// the loop steps past it
			iDrop++;
			continue;
		}
		AddPoint(out, At(j), false);
	}
}

} // namespace

void FlattenFigure(const PointF* pStart, int nSegments, bool bCurved, float fScale,
	float fTolerance, Contour& out, const ClipRect* pClip)
{
	out.pts.clear();
	out.corner.clear();
	out.tanIn.clear();
	out.tanOut.clear();
	auto	P = [fScale](const PointF& p) { return Vec2{p.x * fScale, p.y * fScale}; };
	Vec2	cur = P(pStart[0]);
	AddPoint(out, cur, true);
	if (bCurved) {
		for (int i = 0; i < nSegments; i++) {
			Vec2	p1 = P(pStart[1 + i * 3]), p2 = P(pStart[2 + i * 3]), p3 = P(pStart[3 + i * 3]);
			// exact tangents at both ends (a segment that's a point has none)
			Vec2	t0, t1;
			if (BezierEndTangent(cur, p1, p2, p3, t0)) {
				BezierEndTangent(p3, p2, p1, cur, t1);
				out.tanOut.back() = t0;
				t1 = t1 * -1;	// direction of travel
			} else {
				t1 = Vec2{0, 0};
			}
			// Wang's formula: n >= sqrt(3/4 * max|second difference| / tol)
			float	d = std::max(Len(cur - p1 * 2 + p2), Len(p1 - p2 * 2 + p3));
			int		n = int(std::ceil(std::sqrt(0.75f * d / fTolerance)));
			n = std::clamp(n, 1, kMaxCurveSteps);
			if (pClip && n > 1) {	// entirely outside: the chord will do
				float	x0 = std::min(std::min(cur.x, p1.x), std::min(p2.x, p3.x));
				float	x1 = std::max(std::max(cur.x, p1.x), std::max(p2.x, p3.x));
				float	y0 = std::min(std::min(cur.y, p1.y), std::min(p2.y, p3.y));
				float	y1 = std::max(std::max(cur.y, p1.y), std::max(p2.y, p3.y));
				if (x1 < pClip->left || x0 > pClip->right || y1 < pClip->top || y0 > pClip->bottom)
					n = 1;
			}
			auto	At = [&](int j) {	// point j of n along the curve
				float	t = float(j) / n, u = 1 - t;
				float	b0 = u * u * u, b1 = 3 * u * u * t, b2 = 3 * u * t * t, b3 = t * t * t;
				return Vec2{b0 * cur.x + b1 * p1.x + b2 * p2.x + b3 * p3.x,
					b0 * cur.y + b1 * p1.y + b2 * p2.y + b3 * p3.y};
			};
			if (pClip && n >= kThinMin) {	// partly outside: thin the points far outside
				const Vec2	c[4] = {cur, p1, p2, p3};
				AddThinned(out, n, c, At, *pClip);
			} else {
				for (int j = 1; j < n; j++)
					AddPoint(out, At(j), false);
			}
			AddPoint(out, p3, true);
			if (t1.x != 0 || t1.y != 0)
				out.tanIn.back() = t1;
			cur = p3;
		}
	} else {
		for (int i = 1; i <= nSegments; i++)
			AddPoint(out, P(pStart[i]), true);
	}
	// the closing edge is implied: drop a last point equal to the first
	if (out.pts.size() > 1) {
		Vec2	a = out.pts.front(), b = out.pts.back();
		if (std::fabs(a.x - b.x) < 1e-4f && std::fabs(a.y - b.y) < 1e-4f) {
			if (out.corner.back())
				out.corner.front() = 1;
			if (out.tanIn.back().x != 0 || out.tanIn.back().y != 0)
				out.tanIn.front() = out.tanIn.back();
			out.pts.pop_back();
			out.corner.pop_back();
			out.tanIn.pop_back();
			out.tanOut.pop_back();
		}
	}
}

void StrokeContours(const Contour* pContour, size_t nContours, float fWidth, float fTolerance,
	std::vector<Vec2>& tris, std::vector<Vec2>* pQuads, const ClipRect* pClip)
{
	float	hw = std::fabs(fWidth) / 2;
	if (!(hw > 0))
		return;
	// with pClip: how far a piece reaches past its points, plus 2 pixels for
	// antialiasing (a renderer grows triangles by under a pixel). A segment's
	// quad reaches hw, or hw / cos(theta / 2) <= hw + fTolerance at a strip
	// point; a join, up to the miter limit.
	const float	fSegReach = hw + fTolerance + 2, fJoinReach = kMiterLimit * hw + fTolerance + 2;
	auto	Near = [pClip](Vec2 a, Vec2 b, float r) {
		return std::max(a.x, b.x) >= pClip->left - r && std::min(a.x, b.x) <= pClip->right + r
			&& std::max(a.y, b.y) >= pClip->top - r && std::min(a.y, b.y) <= pClip->bottom + r;
	};
	// scratch, kept by each thread from call to call (2026-12-10)
	thread_local std::vector<Vec2>	dir;
	thread_local std::vector<float>	len, shift;	// strips: segment lengths, inner shift at each point
	thread_local std::vector<Vec2>	ofs;	// strips: offset from point i to its shared edge's + end (0: no strip)
	// a strip point's miter reaches hw / cos(theta / 2) instead of hw
	const float	fMinCosHalf = 1 / (1 + fTolerance / hw);
	for (size_t c = 0; c < nContours; c++) {
		const Contour&	ct = pContour[c];
		size_t	n = ct.pts.size();
		if (n < 2)
			continue;
		dir.resize(n);
		len.resize(n);
		for (size_t i = 0; i < n; i++) {	// segment i: point i to point i + 1
			Vec2	d = ct.pts[(i + 1) % n] - ct.pts[i];
			len[i] = Len(d);
			if (!Normalize(d))
				d = Vec2{1, 0};	// can't happen after merging duplicates
			dir[i] = d;
		}
		const bool	bTan = ct.tanIn.size() == n && ct.tanOut.size() == n;
		auto	SegNear = [&](size_t i) { return !pClip || Near(ct.pts[i], ct.pts[(i + 1) % n], fSegReach); };
		auto	JoinNear = [&](size_t i) { return !pClip || Near(ct.pts[i], ct.pts[i], fJoinReach); };
		auto	JoinAt = [&](size_t i) {
			Vec2	a = dir[(i + n - 1) % n], b = dir[i];
			Vec2	ta = a, tb = b;
			if (bTan && ct.corner[i]) {
				if (ct.tanIn[i].x != 0 || ct.tanIn[i].y != 0)
					ta = ct.tanIn[i];
				if (ct.tanOut[i].x != 0 || ct.tanOut[i].y != 0)
					tb = ct.tanOut[i];
			}
			Join(tris, ct.pts[i], a, b, ta, tb, hw, ct.corner[i] != 0, fTolerance);
		};
		if (!pQuads || n < 3) {
			for (size_t i = 0; i < n; i++) {
				if (!SegNear(i))
					continue;
				Vec2	nrm = Perp(dir[i]) * hw;
				Vec2	p0 = ct.pts[i], p1 = ct.pts[(i + 1) % n];
				Tri(tris, p0 + nrm, p0 - nrm, p1 + nrm);
				Tri(tris, p1 + nrm, p0 - nrm, p1 - nrm);
			}
			for (size_t i = 0; i < n; i++) {	// join at point i
				if (JoinNear(i))
					JoinAt(i);
			}
			continue;
		}
		// which points join their segments in a strip
		ofs.assign(n, Vec2{0, 0});
		shift.assign(n, 0);
		for (size_t i = 0; i < n; i++) {
			if (ct.corner[i])
				continue;	// Direct2D miter: keep the exact join
			Vec2	a = dir[(i + n - 1) % n], b = dir[i];
			float	cosT = Dot(a, b);
			if (!(cosT > 0))
				continue;
			float	cosHalf = std::sqrt((1 + cosT) / 2);
			if (cosHalf < fMinCosHalf)
				continue;
			Vec2	m = Perp(a) + Perp(b);	// bisector, on the + (left) side
			if (!Normalize(m))
				continue;
			ofs[i] = m * (hw / cosHalf);
			shift[i] = hw * std::sqrt(std::max(0.f, 1 - cosHalf * cosHalf)) / cosHalf;	// hw tan(theta / 2)
		}
		for (size_t i = 0; i < n; i++) {	// the inner side mustn't fold over a short segment
			size_t	j = (i + 1) % n;
			if (shift[i] + shift[j] >= len[i] * 0.5f) {
				ofs[i] = ofs[j] = Vec2{0, 0};
				shift[i] = shift[j] = 0;
			}
		}
		auto	IsStrip = [&](size_t i) { return ofs[i].x != 0 || ofs[i].y != 0; };
		for (size_t i = 0; i < n; i++) {	// segment i as a quad
			if (!SegNear(i))
				continue;
			size_t	j = (i + 1) % n;
			Vec2	p0 = ct.pts[i], p1 = ct.pts[j];
			Vec2	nrm = Perp(dir[i]) * hw;
			Vec2	o0 = IsStrip(i) ? ofs[i] : nrm, o1 = IsStrip(j) ? ofs[j] : nrm;
			pQuads->push_back(p0 + o0);
			pQuads->push_back(p1 + o1);
			pQuads->push_back(p1 - o1);
			pQuads->push_back(p0 - o0);
		}
		for (size_t i = 0; i < n; i++) {	// joins at the other points
			if (!IsStrip(i) && JoinNear(i))
				JoinAt(i);
		}
	}
}

void FanContours(const Contour* pContour, size_t nContours, std::vector<Vec2>& tris)
{
	// pivot at the center of the bounding box keeps the fan's overdraw small
	float	x0 = HUGE_VALF, y0 = HUGE_VALF, x1 = -HUGE_VALF, y1 = -HUGE_VALF;
	for (size_t c = 0; c < nContours; c++) {
		for (Vec2 p : pContour[c].pts) {
			x0 = std::min(x0, p.x);
			y0 = std::min(y0, p.y);
			x1 = std::max(x1, p.x);
			y1 = std::max(y1, p.y);
		}
	}
	if (!(x1 >= x0))
		return;
	Vec2	pivot{(x0 + x1) / 2, (y0 + y1) / 2};
	for (size_t c = 0; c < nContours; c++) {
		const std::vector<Vec2>&	pts = pContour[c].pts;
		size_t	n = pts.size();
		if (n < 3)
			continue;
		for (size_t i = 0; i < n; i++)
			Tri(tris, pivot, pts[i], pts[(i + 1) % n]);
	}
}

namespace {

// The span builder; Emit(x0, x1, row) gets each row's spans in order of x
// and the rows in order.
template <class Emit>
void SpanContoursT(const Contour* pContour, size_t nContours, int nWidth, int nHeight, Emit emit)
{
	if (nWidth <= 0 || nHeight <= 0)
		return;
	// visible rows the contours touch
	float	y0 = HUGE_VALF, y1 = -HUGE_VALF;
	for (size_t c = 0; c < nContours; c++) {
		for (Vec2 p : pContour[c].pts) {
			y0 = std::min(y0, p.y);
			y1 = std::max(y1, p.y);
		}
	}
	if (!(y1 > y0))
		return;
	// row r has its centers at y = r + 0.5; an edge crosses rows with
	// ymin <= r + 0.5 < ymax
	int	r0 = std::max(0, int(std::ceil(y0 - 0.5f))), r1 = std::min(nHeight, int(std::ceil(y1 - 0.5f)));
	if (r1 <= r0)
		return;
	int	nRows = r1 - r0;
	// A crossing at x only matters as the first pixel whose center is past
	// it, k = ceil(x - 0.5), clamped to the target: pixels k0 <= x < k1
	// between crossings 2i and 2i + 1, in order. So a crossing with k <= 0
	// (left of the target) only counts toward the row's parity on the left,
	// and one with k >= nWidth (right of it) not at all: every row has an
	// even number of crossings (closed contours, half-open in y), so after
	// the ones on the target, an odd count closes at the right edge. The
	// spans are the same as sorting every crossing (2026-12-08: huge rings
	// cross every row mostly off the target, and sorting each row's floats
	// was most of a fill's cost).
	//
	// An edge entirely left of the target (every crossing's k <= 0) flips
	// the parity of each row it crosses: a run of rows, recorded at its two
	// ends and summed, not row by row. One entirely right of it does
	// nothing. Huge rings are mostly such edges. The margin covers the
	// rounding of x between the ends.
	//
	// The other edges are swept down the rows (2026-12-08): the edges a row
	// crosses, kept in the order of their crossings on the row above, are
	// nearly in order on this one, so an insertion sort costs little.
	// (2026-12-10: each active edge kept with its crossing, the ones that
	// have ended dropped as the next row's crossings are worked out, and
	// the edges put in order of their first rows by counting: the same
	// spans, in less time.)
	thread_local std::vector<uint8_t>	aLeft;	// differences, then each row's parity left of the target
	aLeft.assign(size_t(nRows) + 1, 0);
	struct Edge { int ra, rb; float ax, ay, k; };
	thread_local std::vector<Edge>	aEdge, aByRow;
	thread_local std::vector<uint32_t>	aRowStart;	// counting sort: each row's first edge in aByRow
	aEdge.clear();
	const float	fRight = float(nWidth) + 1;
	for (size_t c = 0; c < nContours; c++) {
		const std::vector<Vec2>&	pts = pContour[c].pts;
		size_t	n = pts.size();
		if (n < 2)
			continue;
		for (size_t i = 0; i < n; i++) {
			Vec2	a = pts[i], b = pts[(i + 1) % n];
			if (a.y == b.y)
				continue;
			if (a.y > b.y)
				std::swap(a, b);
			int	ra = std::max(r0, int(std::ceil(a.y - 0.5f))), rb = std::min(r1, int(std::ceil(b.y - 0.5f)));
			if (rb <= ra)
				continue;
			float	m = 1 + 1e-5f * (std::fabs(a.x) + std::fabs(b.x));
			if (std::max(a.x, b.x) < -m) {	// left of the target: parity only
				aLeft[size_t(ra - r0)] ^= 1;
				aLeft[size_t(rb - r0)] ^= 1;
				continue;
			}
			if (std::min(a.x, b.x) > fRight + m)	// right of it: nothing
				continue;
			aEdge.push_back(Edge{ra, rb, a.x, a.y, (b.x - a.x) / (b.y - a.y)});
		}
	}
	for (int r = 1; r < nRows; r++)
		aLeft[size_t(r)] ^= aLeft[size_t(r) - 1];
	aRowStart.assign(size_t(nRows) + 1, 0);
	for (const Edge& e : aEdge)
		aRowStart[size_t(e.ra - r0) + 1]++;
	for (int r = 0; r < nRows; r++)
		aRowStart[size_t(r) + 1] += aRowStart[size_t(r)];
	aByRow.resize(aEdge.size());
	{
		thread_local std::vector<uint32_t>	aFill;
		aFill.assign(aRowStart.begin(), aRowStart.end() - 1);
		for (const Edge& e : aEdge)
			aByRow[aFill[size_t(e.ra - r0)]++] = e;
	}
	// the edges crossing the row, in order of the last row's crossings,
	// each with its crossing on this row (its first pixel past it)
	struct Active { float ax, ay, k; int rb; int32_t x; };
	thread_local std::vector<Active>	aAct;
	aAct.clear();
	for (int row = r0; row < r1; row++) {
		for (uint32_t j = aRowStart[size_t(row - r0)], jEnd = aRowStart[size_t(row - r0) + 1]; j < jEnd; j++) {
			const Edge&	e = aByRow[j];	// edges starting here
			aAct.push_back(Active{e.ax, e.ay, e.k, e.rb, 0});
		}
		const float	fy = row + 0.5f;
		size_t	nActive = 0;
		for (size_t i = 0, n = aAct.size(); i < n; i++) {	// ended edges leave, the rest keep their order
			Active	a = aAct[i];
			if (a.rb <= row)
				continue;
			float	x = a.ax + (fy - a.ay) * a.k;	// as before: the crossing's x
			float	c = std::ceil(x - 0.5f);	// clamped before converting (far off: no overflow)
			a.x = c <= 0 ? 0 : c >= float(nWidth) ? nWidth : int(c);
			aAct[nActive++] = a;
		}
		aAct.resize(nActive);
		Active	*pAct = aAct.data();
		for (size_t i = 1; i < nActive; i++) {	// insertion sort, by crossing
			if (pAct[i - 1].x <= pAct[i].x)
				continue;
			Active	v = pAct[i];
			size_t	t = i;
			for (; t > 0 && pAct[t - 1].x > v.x; t--)
				pAct[t] = pAct[t - 1];
			pAct[t] = v;
		}
		bool	bInside = aLeft[size_t(row - r0)] != 0;	// even-odd: inside after an odd count
		int		xa = 0;
		size_t	i = 0;
		for (; i < nActive && pAct[i].x <= 0; i++)	// left of the target
			bInside = !bInside;
		for (; i < nActive && pAct[i].x < nWidth; i++) {
			if (bInside) {
				if (pAct[i].x > xa)
					emit(xa, pAct[i].x, row);
			} else {
				xa = pAct[i].x;
			}
			bInside = !bInside;
		}
		if (bInside && nWidth > xa)	// closed by a crossing past the right edge
			emit(xa, nWidth, row);
	}
}

} // namespace

void SpanContours(const Contour* pContour, size_t nContours, int nWidth, int nHeight,
	std::vector<Vec2>& spans)
{
	SpanContoursT(pContour, nContours, nWidth, nHeight, [&spans](int x0, int x1, int row) {
		spans.push_back(Vec2{float(x0), float(row)});
		spans.push_back(Vec2{float(x1), float(row)});
	});
}

void SpanContours(const Contour* pContour, size_t nContours, int nWidth, int nHeight,
	std::vector<Span>& spans)
{
	if (nWidth > 65535 || nHeight > 65535)
		return;
	// this row's spans start at iRow, the last row's at iLast: when this
	// row ends with the same spans as the last, which reach down to it,
	// they grow a row instead
	size_t	iLast = spans.size(), iRow = spans.size();
	int		nRow = -1;
	auto	EndRow = [&]() {
		size_t	nThis = spans.size() - iRow, nLast = iRow - iLast;
		bool	bSame = nThis == nLast && nThis > 0;
		for (size_t i = 0; bSame && i < nThis; i++) {
			const Span&	a = spans[iLast + i];
			const Span&	b = spans[iRow + i];
			bSame = a.x0 == b.x0 && a.x1 == b.x1 && a.y + a.h == b.y && a.h < 65535;
		}
		if (bSame) {
			for (size_t i = 0; i < nThis; i++)
				spans[iLast + i].h++;
			spans.resize(iRow);
		} else {
			iLast = iRow;
			iRow = spans.size();
		}
	};
	SpanContoursT(pContour, nContours, nWidth, nHeight, [&](int x0, int x1, int row) {
		if (row != nRow) {
			if (nRow >= 0)
				EndRow();
			if (row != nRow + 1)	// a row without spans between: nothing to join
				iLast = iRow = spans.size();
			nRow = row;
		}
		spans.push_back(Span{uint16_t(x0), uint16_t(x1), uint16_t(row), 1});
	});
	if (nRow >= 0)
		EndRow();
}

void RectTriangles(float left, float top, float right, float bottom, std::vector<Vec2>& tris)
{
	Tri(tris, Vec2{left, top}, Vec2{right, top}, Vec2{left, bottom});
	Tri(tris, Vec2{right, top}, Vec2{right, bottom}, Vec2{left, bottom});
}

} // namespace gpu
} // namespace whorld
