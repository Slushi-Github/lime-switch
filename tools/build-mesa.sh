#!/usr/bin/env bash
#
# Stage the Mesa/NVK Vulkan runtime used by -Dlime_vulkan builds.
#
# Output layout (git-ignored):
#   project/build/vulkan/include/vulkan/*.h
#   project/build/vulkan/lib/libvulkan.a
#   project/build/vulkan/lib/libexpat.a   (when available)
#   project/build/vulkan/lib/libzstd.a    (when available)
#
# Sources, in order of preference:
#   1. ./build-switch.sh inside project/switchLibs/mesa-switch (needs Docker).
#   2. An already-finished builddir-switch tree.
#   3. A prebuilt archive pointed to by MESA_SWITCH_PREBUILT.
#
# The archive must be loaderless (export vk_icdGetInstanceProcAddr) and
# support VK_NN_vi_surface. jhuz0/nvk-switch releases qualify.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MESA_DIR="$ROOT/project/switchLibs/mesa-switch"
OUT_DIR="$ROOT/project/build/vulkan"
OUT_LIB="$OUT_DIR/lib"
OUT_INC="$OUT_DIR/include"

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

if [ -f "$OUT_LIB/libvulkan.a" ] && [ "$FORCE" -eq 0 ]; then
    echo "Vulkan runtime already staged at $OUT_LIB/libvulkan.a"
    echo "Use --force to rebuild."
    exit 0
fi

mkdir -p "$OUT_LIB" "$OUT_INC"

ARCHIVE=""
HEADERS=""

if command -v docker >/dev/null 2>&1; then
    echo "==> Building Mesa/NVK in Docker (this takes a while)..."
    ( cd "$MESA_DIR" && ./build-switch.sh )
fi

if [ -z "$ARCHIVE" ] && [ -f "$MESA_DIR/builddir-switch/src/nouveau/vulkan/libvulkan.a" ]; then
    ARCHIVE="$MESA_DIR/builddir-switch/src/nouveau/vulkan/libvulkan.a"
    HEADERS="$MESA_DIR/include"
fi

if [ -z "$ARCHIVE" ] && [ -n "${MESA_SWITCH_PREBUILT:-}" ]; then
    if [ -f "$MESA_SWITCH_PREBUILT/lib/libvulkan.a" ]; then
        ARCHIVE="$MESA_SWITCH_PREBUILT/lib/libvulkan.a"
        HEADERS="$MESA_SWITCH_PREBUILT/include"
    elif [ -f "$MESA_SWITCH_PREBUILT/libvulkan.a" ]; then
        ARCHIVE="$MESA_SWITCH_PREBUILT/libvulkan.a"
        HEADERS="$MESA_SWITCH_PREBUILT/include"
    fi
fi

if [ -z "$ARCHIVE" ] || [ ! -f "$ARCHIVE" ]; then
    echo "error: no libvulkan.a found." >&2
    echo "" >&2
    echo "Either install Docker and rerun this script, or point" >&2
    echo "MESA_SWITCH_PREBUILT at a prefix that contains:" >&2
    echo "  lib/libvulkan.a" >&2
    echo "  include/vulkan/vulkan.h" >&2
    exit 1
fi

echo "==> Staging $ARCHIVE"
cp -f "$ARCHIVE" "$OUT_LIB/libvulkan.a"

if [ -d "$HEADERS/vulkan" ]; then
    mkdir -p "$OUT_INC"
    cp -Rf "$HEADERS/vulkan" "$OUT_INC/"
fi

# Recent vulkan_core.h includes vk_video/*.h unconditionally, but some
# prebuilt archives ship the core headers without that directory. Fetch
# just vk_video from Vulkan-Headers at the archive's header version.
if [ -f "$OUT_INC/vulkan/vulkan_core.h" ] && [ ! -d "$OUT_INC/vulkan/vk_video" ]; then
    VKVER="$(sed -n 's/^#define VK_HEADER_VERSION[[:space:]]*\([0-9]*\).*/\1/p' "$OUT_INC/vulkan/vulkan_core.h" | head -1)"
    VKVER="${VKVER:-305}"
    echo "==> Fetching vk_video headers (Vulkan-Headers 1.4.$VKVER)"
    TMP_VK="$(mktemp -d)"
    if curl -L --fail -o "$TMP_VK/vk.tar.gz" \
        "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v1.4.$VKVER.tar.gz" \
        && tar -xf "$TMP_VK/vk.tar.gz" -C "$TMP_VK" \
        && cp -Rf "$TMP_VK/Vulkan-Headers-1.4.$VKVER/include/vk_video" "$OUT_INC/vulkan/"; then
        echo "    staged $OUT_INC/vulkan/vk_video"
    else
        echo "warning: could not fetch vk_video headers; VKRenderer.cpp may fail to compile" >&2
    fi
    rm -rf "$TMP_VK"
fi

if [ -n "${DEVKITPRO:-}" ] && [ -d "$DEVKITPRO/portlibs/switch/lib" ]; then
    for lib in libexpat.a libzstd.a; do
        if [ -f "$DEVKITPRO/portlibs/switch/lib/$lib" ]; then
            cp -f "$DEVKITPRO/portlibs/switch/lib/$lib" "$OUT_LIB/"
        fi
    done
fi

echo "==> Vulkan runtime staged in $OUT_DIR"
