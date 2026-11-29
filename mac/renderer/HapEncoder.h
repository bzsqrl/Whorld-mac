// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.
//
// HAP video frames (2026-11-29): Vidvox's GPU-decoded codec, used by VJ
// software. macOS can carry HAP frames in a QuickTime movie but has no
// encoder, so this makes them: the picture as DXT1/DXT5/BC7 texture blocks
// (rgbcx, bc7enc), then HAP's frame format with Snappy compression (the
// HAP reference code). Format: github.com/Vidvox/hap, documentation/
// HapVideoDRAFT.md. Not part of Windows Whorld.

#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace whorld {

class HapEncoder {
public:
	enum Format {
		HAP,		// RGB DXT1: smallest
		HAP_ALPHA,	// RGBA DXT5
		HAP_Q,		// scaled YCoCg DXT5: better quality, twice the size
		HAP_R,		// RGBA BC7: best quality, newer players only
	};
	static uint32_t	CodecType(Format format);	// QuickTime four-character code: 'Hap1' ...
	static const char*	Name(Format format);
	static bool	HasAlpha(Format format);

	// Encodes a picture (BGRA, premultiplied, rows top first) as one HAP
	// frame, its texture rows top first too. The texture's size is the
	// picture's rounded up to a multiple of 4, the edges repeated. Blocks
	// are encoded on several threads.
	bool	Encode(Format format, const uint8_t* pBGRA, size_t nStride, int nWidth, int nHeight,
		std::vector<uint8_t>& frame);

	// Decodes a HAP frame to RGBA (straight alpha), nWidth x nHeight, for
	// tests: checks what Encode made
	static bool	Decode(const uint8_t* pFrame, size_t nBytes, int nWidth, int nHeight,
		std::vector<uint8_t>& rgba);

private:
	std::vector<uint8_t>	m_texture;	// the DXT/BC7 blocks
};

}	// namespace whorld
