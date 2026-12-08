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
const int kThinMin = 16;	// fewer points: not worth it

template <class FnAt>
void AddThinned(Contour& out, int n, Vec2 p0, Vec2 pn, FnAt At, const ClipRect& rc)
{
	thread_local std::vector<Vec2>	pt;
	thread_local std::vector<uint8_t>	far, drop;
	pt.resize(size_t(n) + 1);
	pt[0] = p0;
	for (int j = 1; j < n; j++)
		pt[size_t(j)] = At(j);
	pt[size_t(n)] = pn;
	auto	Outside = [&rc](float x0, float y0, float x1, float y1) {
		return x1 < rc.left || x0 > rc.right || y1 < rc.top || y0 > rc.bottom;
	};
	far.resize(size_t(n));	// segment j: points j to j + 1
	for (int j = 0; j < n; j++) {
		Vec2	a = pt[size_t(j)], b = pt[size_t(j) + 1];
		far[size_t(j)] = Outside(std::min(a.x, b.x), std::min(a.y, b.y), std::max(a.x, b.x), std::max(a.y, b.y));
	}
	drop.assign(size_t(n) + 1, 0);	// point j may go: segments j - 4 to j + 3 all far
	for (int j = 4; j + 4 <= n; j++) {
		bool	b = true;
		for (int k = j - 4; b && k <= j + 3; k++)
			b = far[size_t(k)] != 0;
		drop[size_t(j)] = b;
	}
	int	j = 1;
	while (j < n) {
		if (!drop[size_t(j)]) {
			AddPoint(out, pt[size_t(j)], false);
			j++;
			continue;
		}
		// drop j .. k - 1, keeping k, while the stretch from j - 1 (kept) to k stays outside
		Vec2	a = pt[size_t(j) - 1];
		float	x0 = a.x, y0 = a.y, x1 = a.x, y1 = a.y;
		auto	Grow = [&](Vec2 q) {
			x0 = std::min(x0, q.x); y0 = std::min(y0, q.y);
			x1 = std::max(x1, q.x); y1 = std::max(y1, q.y);
		};
		Grow(pt[size_t(j)]);
		int	k = j;
		while (k < n && drop[size_t(k)]) {
			Vec2	q = pt[size_t(k) + 1];
			if (!Outside(std::min(x0, q.x), std::min(y0, q.y), std::max(x1, q.x), std::max(y1, q.y)))
				break;
			Grow(q);
			k++;
		}
		if (k == j) {	// not even one: keep it
			AddPoint(out, pt[size_t(j)], false);
			j++;
		} else {	// j .. k - 1 dropped; k kept (the curve's end, k == n, is added by the caller)
			if (k < n)
				AddPoint(out, pt[size_t(k)], false);
			j = k + 1;
		}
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
				AddThinned(out, n, cur, p3, At, *pClip);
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
	std::vector<Vec2>	dir;
	std::vector<float>	len, shift;	// strips: segment lengths, inner shift at each point
	std::vector<Vec2>	ofs;	// strips: offset from point i to its shared edge's + end (0: no strip)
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

void SpanContours(const Contour* pContour, size_t nContours, int nWidth, int nHeight,
	std::vector<Vec2>& spans)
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
	// the ones on the target, an odd count closes at the right edge. Only
	// the crossings on the target are stored and sorted, as integers
	// (2026-12-08: huge rings cross every row mostly off the target, and
	// sorting each row's floats was most of a fill's cost). The spans are
	// the same as sorting every crossing.
	thread_local std::vector<uint32_t>	aStart;
	thread_local std::vector<uint8_t>	aLeft;	// parity of crossings left of the target
	thread_local std::vector<int32_t>	aK;
	aStart.assign(size_t(nRows) + 1, 0);
	aLeft.assign(size_t(nRows) + 1, 0);	// first as differences, for whole edges left of the target
	// An edge entirely left of the target (every crossing's k <= 0) flips
	// the parity of each row it crosses: a run of rows, recorded at its two
	// ends and summed below, not row by row. One entirely right of it does
	// nothing. Huge rings are mostly such edges. The margin covers the
	// rounding of x between the ends.
	const float	fRight = float(nWidth) + 1;
	auto	Side = [fRight](Vec2 a, Vec2 b) {	// -1 left, 1 right, 0 maybe on the target
		float	m = 1 + 1e-5f * (std::fabs(a.x) + std::fabs(b.x));
		if (std::max(a.x, b.x) < -m)
			return -1;
		if (std::min(a.x, b.x) > fRight + m)
			return 1;
		return 0;
	};
	bool	bWhole = false;	// the first pass records whole edges
	auto	ForCrossings = [&](auto fn) {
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
				if (int side = Side(a, b)) {
					if (side < 0 && bWhole) {
						aLeft[size_t(ra - r0)] ^= 1;
						aLeft[size_t(rb - r0)] ^= 1;
					}
					continue;
				}
				float	k = (b.x - a.x) / (b.y - a.y);
				for (int r = ra; r < rb; r++) {
					float	x = a.x + (r + 0.5f - a.y) * k;	// as before: the crossing's x
					float	c = std::ceil(x - 0.5f);	// clamped before converting (far off: no overflow)
					fn(r - r0, c <= 0 ? 0 : c >= float(nWidth) ? nWidth : int(c));
				}
			}
		}
	};
	thread_local std::vector<uint8_t>	aLeftRow;	// crossings left of the target, row by row
	aLeftRow.assign(size_t(nRows), 0);
	bWhole = true;
	ForCrossings([&](int r, int x) {
		if (x <= 0)
			aLeftRow[size_t(r)] ^= 1;
		else if (x < nWidth)
			aStart[size_t(r) + 1]++;
	});
	bWhole = false;
	for (int r = 0; r < nRows; r++) {
		aStart[size_t(r) + 1] += aStart[size_t(r)];
		if (r > 0)
			aLeft[size_t(r)] ^= aLeft[size_t(r) - 1];	// the whole edges' runs, summed
	}
	for (int r = 0; r < nRows; r++)
		aLeft[size_t(r)] ^= aLeftRow[size_t(r)];
	aK.resize(aStart[size_t(nRows)]);
	{
		thread_local std::vector<uint32_t>	aFill;
		aFill.assign(aStart.begin(), aStart.end() - 1);
		ForCrossings([&](int r, int x) {
			if (x > 0 && x < nWidth)
				aK[aFill[size_t(r)]++] = x;
		});
	}
	for (int r = 0; r < nRows; r++) {
		int32_t	*p = aK.data() + aStart[size_t(r)], *e = aK.data() + aStart[size_t(r) + 1];
		if (e - p <= 16) {	// usually a few: insertion sort
			for (int32_t *q = p + 1; q < e; q++) {
				int32_t	v = *q, *t = q;
				for (; t > p && t[-1] > v; t--)
					*t = t[-1];
				*t = v;
			}
		} else {
			std::sort(p, e);
		}
		const float	fRow = float(r0 + r);
		bool	bInside = aLeft[size_t(r)] != 0;	// even-odd: inside after an odd count
		int		xa = 0;
		for (; p < e; p++) {
			if (bInside) {
				if (*p > xa) {
					spans.push_back(Vec2{float(xa), fRow});
					spans.push_back(Vec2{float(*p), fRow});
				}
			} else {
				xa = *p;
			}
			bInside = !bInside;
		}
		if (bInside && nWidth > xa) {	// closed by a crossing past the right edge
			spans.push_back(Vec2{float(xa), fRow});
			spans.push_back(Vec2{float(nWidth), fRow});
		}
	}
}

void RectTriangles(float left, float top, float right, float bottom, std::vector<Vec2>& tris)
{
	Tri(tris, Vec2{left, top}, Vec2{right, top}, Vec2{left, bottom});
	Tri(tris, Vec2{right, top}, Vec2{right, bottom}, Vec2{left, bottom});
}

} // namespace gpu
} // namespace whorld
