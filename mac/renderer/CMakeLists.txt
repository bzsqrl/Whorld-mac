# This file is part of Whorld for macOS, a port of Whorld by Chris Korda.
# Copyright 2026 Jeff Matson.
# Written with Claude (Anthropic).
#
# This program is free software: you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by the Free
# Software Foundation, either version 3 of the License, or (at your option)
# any later version. See the LICENSE file at the repository root.

# Core Graphics renderer (macOS only).
add_library(whorld_renderer STATIC
  CGRenderer.mm
  AliasedRaster.mm
  ImageCompare.mm
  RenderJobs.mm
  VideoWriter.mm
  AudioVideoExport.mm
  MetalRenderer.mm
  HapEncoder.cpp
  hap/HapLibraries.cpp
)
target_include_directories(whorld_renderer PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
# HAP video (2026-11-29): Snappy, the HAP reference code and rgbcx/bc7enc,
# submodules compiled by hap/HapLibraries.cpp (see there)
set(WHORLD_THIRD_PARTY ${CMAKE_CURRENT_SOURCE_DIR}/../third_party)
target_include_directories(whorld_renderer PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/hap
  ${WHORLD_THIRD_PARTY}/snappy
  ${WHORLD_THIRD_PARTY}/hap/source
  ${WHORLD_THIRD_PARTY}/bc7enc)
set_source_files_properties(hap/HapLibraries.cpp PROPERTIES COMPILE_OPTIONS "-w")
target_link_libraries(whorld_renderer PUBLIC whorld_engine whorld_gpu_geometry
  "-framework CoreGraphics" "-framework ImageIO" "-framework CoreFoundation"
  "-framework AVFoundation" "-framework CoreVideo" "-framework CoreMedia" "-framework Foundation" "-framework Metal" "-framework IOSurface")
target_compile_options(whorld_renderer PRIVATE -Wall -Wextra $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)

add_subdirectory(tests)
