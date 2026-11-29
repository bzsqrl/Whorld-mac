// This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
// Copyright 2026 Jeff Matson.
// Written with Claude (Anthropic).
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version. See the LICENSE file at the repository root.
//
// The libraries HAP video export uses (2026-11-29), compiled as one unit so
// neither the CMake build nor the Xcode project needs their own build
// systems. Each keeps its own license (all GPL-compatible):
//   mac/third_party/snappy   Google's Snappy (BSD 3-clause), HAP's second-stage compressor
//   mac/third_party/hap      Vidvox's HAP reference code (BSD 2-clause), the frame format
//   mac/third_party/bc7enc   Richard Geldreich's rgbcx, bc7enc and bc7decomp
//                            (MIT or public domain): DXT1/DXT5 and BC7 textures
// Include paths: mac/renderer/hap (snappy-stubs-public.h) and the three
// folders above. Compiled with warnings off: it isn't our code.

// Snappy's config.h, as its CMake build finds it on macOS with clang
// (HAVE_CONFIG_H isn't defined, so these stand in for it)
#define HAVE_BUILTIN_EXPECT 1
#define HAVE_BUILTIN_CTZ 1
#define HAVE_BUILTIN_PREFETCH 1
#define HAVE_ATTRIBUTE_ALWAYS_INLINE 1
#define HAVE_FUNC_MMAP 1
#define HAVE_FUNC_SYSCONF 1
#define HAVE_SYS_MMAN_H 1
#define HAVE_SYS_RESOURCE_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_UIO_H 1
#define HAVE_UNISTD_H 1
#if defined(__ARM_NEON)	// Apple silicon
#define SNAPPY_HAVE_NEON 1
#endif
#if defined(__SSSE3__)	// every Intel Mac
#define SNAPPY_HAVE_SSSE3 1
#endif
#include "snappy.cc"
#include "snappy-sinksource.cc"
#include "snappy-stubs-internal.cc"
#include "snappy-c.cc"

#include "hap.c"

#include "bc7enc.c"
#include "bc7decomp.cpp"
#define RGBCX_IMPLEMENTATION
#include "rgbcx.h"
