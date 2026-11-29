// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.

#include "HapEncoder.h"

#include "hap.h"
#include "rgbcx.h"
#include "bc7enc.h"
#include "bc7decomp.h"

#include <dispatch/dispatch.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <mutex>

namespace whorld {

namespace {

// rgbcx's quality level for DXT1 and DXT5 (0 to 18): 10 is near its best
// for a fraction of the time of 18
const uint32_t	kDxtLevel = 10;
// chunks a frame is split into, which players decompress on several
// threads (HAP reference code: fewer if the blocks don't divide evenly)
const unsigned int	kChunks = 8;

void InitEncoders()
{
	static std::once_flag	once;
	std::call_once(once, [] {
		rgbcx::init(rgbcx::bc1_approx_mode::cBC1Ideal);
		bc7enc_compress_block_init();
	});
}

int BytesPerBlock(HapEncoder::Format format)
{
	return format == HapEncoder::HAP ? 8 : 16;
}

unsigned int TextureFormat(HapEncoder::Format format)
{
	switch (format) {
	case HapEncoder::HAP_ALPHA: return HapTextureFormat_RGBA_DXT5;
	case HapEncoder::HAP_Q: return HapTextureFormat_YCoCg_DXT5;
	case HapEncoder::HAP_R: return HapTextureFormat_RGBA_BPTC_UNORM;
	default: return HapTextureFormat_RGB_DXT1;
	}
}

uint8_t ClampByte(double f)
{
	return uint8_t(std::min(std::max(std::lround(f), 0L), 255L));
}

// Scaled YCoCg (Hap Q), from J.M.P. van Waveren and I. Castaño, "Real-Time
// YCoCg-DXT Compression" (NVIDIA, 2007), as HAP's decoders undo it:
// R = Y + Co - Cg, G = Y + Cg, B = Y - Co - Cg, with Co and Cg stored as
// 128 + scale x value in red and green, the block's scale (1, 2 or 4) in
// blue as (scale - 1) x 8, and Y in alpha. A block with little color uses
// a larger scale, for more of the 5 and 6 bits.
void ToScaledYCoCg(uint8_t px[64])
{
	double	co[16], cg[16], y[16];
	double	fMax = 0;
	for (int i = 0; i < 16; i++) {
		double	r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2];
		co[i] = (r - b) / 2;
		cg[i] = (2 * g - r - b) / 4;
		y[i] = (r + 2 * g + b) / 4;
		fMax = std::max(fMax, std::max(std::fabs(co[i]), std::fabs(cg[i])));
	}
	int	nScale = fMax < 32 ? 4 : fMax < 64 ? 2 : 1;
	for (int i = 0; i < 16; i++) {
		px[i * 4] = ClampByte(128 + co[i] * nScale);
		px[i * 4 + 1] = ClampByte(128 + cg[i] * nScale);
		px[i * 4 + 2] = uint8_t((nScale - 1) * 8);
		px[i * 4 + 3] = ClampByte(y[i]);
	}
}

struct EncodeJob {
	HapEncoder::Format	format;
	const uint8_t	*pBGRA;
	size_t	nStride;
	int		nWidth, nHeight;
	int		nBlocksWide;
	uint8_t	*pTexture;
	bc7enc_compress_block_params	bc7;
};

// one row of 4x4 blocks
void EncodeBlockRow(void *context, size_t iRow)
{
	const EncodeJob&	job = *static_cast<const EncodeJob *>(context);
	int		nBlockBytes = BytesPerBlock(job.format);
	bool	bAlpha = HapEncoder::HasAlpha(job.format);
	uint8_t	*pOut = job.pTexture + iRow * size_t(job.nBlocksWide) * nBlockBytes;
	uint8_t	px[64];	// RGBA, R first
	for (int bx = 0; bx < job.nBlocksWide; bx++) {
		for (int j = 0; j < 4; j++) {
			int	y = std::min(int(iRow) * 4 + j, job.nHeight - 1);	// the edges repeated
			const uint8_t	*pRow = job.pBGRA + y * job.nStride;
			for (int i = 0; i < 4; i++) {
				int	x = std::min(bx * 4 + i, job.nWidth - 1);
				const uint8_t	*p = pRow + x * 4;
				uint8_t	*q = px + (j * 4 + i) * 4;
				uint8_t	a = p[3];
				if (bAlpha && a < 255) {	// HAP's alpha is straight
					for (int c = 0; c < 3; c++)
						q[c] = a ? uint8_t(std::min(255, (p[2 - c] * 255 + a / 2) / a)) : 0;
				} else {
					q[0] = p[2];
					q[1] = p[1];
					q[2] = p[0];
				}
				q[3] = bAlpha ? a : 255;
			}
		}
		switch (job.format) {
		case HapEncoder::HAP:
			rgbcx::encode_bc1(kDxtLevel, pOut, px, true, false);	// 3-color blocks allowed, never transparent
			break;
		case HapEncoder::HAP_ALPHA:
			rgbcx::encode_bc3(kDxtLevel, pOut, px);
			break;
		case HapEncoder::HAP_Q:
			ToScaledYCoCg(px);
			rgbcx::encode_bc3(kDxtLevel, pOut, px);
			break;
		case HapEncoder::HAP_R:
			bc7enc_compress_block(pOut, px, &job.bc7);
			break;
		}
		pOut += nBlockBytes;
	}
}

void DecodeSerially(HapDecodeWorkFunction function, void *p, unsigned int count, void *)
{
	for (unsigned int i = 0; i < count; i++)
		function(p, i);
}

}	// namespace

constexpr uint32_t FourCC(const char (&s)[5])
{
	return uint32_t(uint8_t(s[0])) << 24 | uint32_t(uint8_t(s[1])) << 16 | uint32_t(uint8_t(s[2])) << 8 | uint8_t(s[3]);
}

uint32_t HapEncoder::CodecType(Format format)
{
	switch (format) {
	case HAP_ALPHA: return FourCC("Hap5");
	case HAP_Q: return FourCC("HapY");
	case HAP_R: return FourCC("Hap7");
	default: return FourCC("Hap1");
	}
}

const char* HapEncoder::Name(Format format)
{
	switch (format) {
	case HAP_ALPHA: return "Hap Alpha";
	case HAP_Q: return "Hap Q";
	case HAP_R: return "Hap R";
	default: return "Hap";
	}
}

bool HapEncoder::HasAlpha(Format format)
{
	return format == HAP_ALPHA || format == HAP_R;
}

bool HapEncoder::Encode(Format format, const uint8_t* pBGRA, size_t nStride, int nWidth, int nHeight,
	std::vector<uint8_t>& frame)
{
	if (!pBGRA || nWidth <= 0 || nHeight <= 0)
		return false;
	InitEncoders();
	EncodeJob	job = {};
	job.format = format;
	job.pBGRA = pBGRA;
	job.nStride = nStride;
	job.nWidth = nWidth;
	job.nHeight = nHeight;
	job.nBlocksWide = (nWidth + 3) / 4;
	int		nBlocksHigh = (nHeight + 3) / 4;
	unsigned long	nTextureBytes = (unsigned long)job.nBlocksWide * nBlocksHigh * BytesPerBlock(format);
	m_texture.resize(nTextureBytes);
	job.pTexture = m_texture.data();
	bc7enc_compress_block_params_init(&job.bc7);	// uber level 0: its fastest good setting
	dispatch_apply_f(size_t(nBlocksHigh), DISPATCH_APPLY_AUTO, &job, EncodeBlockRow);

	const void	*pInput = m_texture.data();
	unsigned int	nFormat = TextureFormat(format);
	unsigned int	nCompressor = HapCompressorSnappy;
	unsigned int	nChunks = kChunks;
	unsigned long	nMax = HapMaxEncodedLength(1, &nTextureBytes, &nFormat, &nChunks);
	if (!nMax)
		return false;
	frame.resize(nMax);
	unsigned long	nUsed = 0;
	if (HapEncode(1, &pInput, &nTextureBytes, &nFormat, &nCompressor, &nChunks,
		frame.data(), nMax, &nUsed) != HapResult_No_Error)
		return false;
	frame.resize(nUsed);
	return true;
}

bool HapEncoder::Decode(const uint8_t* pFrame, size_t nBytes, int nWidth, int nHeight,
	std::vector<uint8_t>& rgba)
{
	InitEncoders();
	int		nBlocksWide = (nWidth + 3) / 4, nBlocksHigh = (nHeight + 3) / 4;
	std::vector<uint8_t>	texture(size_t(nBlocksWide) * nBlocksHigh * 16);
	unsigned long	nUsed = 0;
	unsigned int	nFormat = 0;
	if (HapDecode(pFrame, nBytes, 0, DecodeSerially, nullptr, texture.data(), texture.size(),
		&nUsed, &nFormat) != HapResult_No_Error)
		return false;
	int		nBlockBytes = nFormat == HapTextureFormat_RGB_DXT1 ? 8 : 16;
	if (nUsed != size_t(nBlocksWide) * nBlocksHigh * nBlockBytes)
		return false;
	rgba.assign(size_t(nWidth) * nHeight * 4, 0);
	for (int by = 0; by < nBlocksHigh; by++) {
		for (int bx = 0; bx < nBlocksWide; bx++) {
			const uint8_t	*pBlock = texture.data() + (size_t(by) * nBlocksWide + bx) * nBlockBytes;
			uint8_t	px[64];
			switch (nFormat) {
			case HapTextureFormat_RGB_DXT1:
				rgbcx::unpack_bc1(pBlock, px);
				break;
			case HapTextureFormat_RGBA_DXT5:
			case HapTextureFormat_YCoCg_DXT5:
				rgbcx::unpack_bc3(pBlock, px);
				break;
			case HapTextureFormat_RGBA_BPTC_UNORM:
				bc7decomp::unpack_bc7(pBlock, reinterpret_cast<bc7decomp::color_rgba *>(px));
				break;
			default:
				return false;
			}
			if (nFormat == HapTextureFormat_YCoCg_DXT5) {	// as HAP's Hap Q shader
				for (int i = 0; i < 16; i++) {
					uint8_t	*q = px + i * 4;
					double	fScale = q[2] / 8.0 + 1;
					double	co = (q[0] - 128) / fScale, cg = (q[1] - 128) / fScale, y = q[3];
					q[0] = ClampByte(y + co - cg);
					q[1] = ClampByte(y + cg);
					q[2] = ClampByte(y - co - cg);
					q[3] = 255;
				}
			}
			for (int j = 0; j < 4; j++) {
				int	y = by * 4 + j;
				if (y >= nHeight)
					break;
				for (int i = 0; i < 4; i++) {
					int	x = bx * 4 + i;
					if (x < nWidth)
						std::memcpy(&rgba[(size_t(y) * nWidth + x) * 4], px + (j * 4 + i) * 4, 4);
				}
			}
		}
	}
	return true;
}

}	// namespace whorld
