#!/usr/bin/env bash
# Cross-compile a minimal LGPL 2.1 shared FFmpeg for 64-bit Windows on Linux.
#
#   build_ffmpeg.sh <archives-dir> <out-dir> <extra-version>
#
# <archives-dir> must hold the three archives pinned below; each is checked
# against its SHA-256 (the workflow has already verified FFmpeg's signature).
# <out-dir> receives bin/*.dll, licenses/, BUILD_INFO.txt and ffmpeg-config.h.
# <extra-version> goes to FFmpeg's --extra-version and so into the version
# string the DLLs report.
#
# External libraries: libvpx and zlib, both static, nothing else. No
# --enable-gpl, --enable-nonfree or --enable-version3. No network code, no
# capture or playback devices. The MinGW runtime is linked statically, so the
# DLLs depend only on each other and on Windows.
set -euo pipefail

if [ "$#" -ne 3 ]; then
    echo "usage: $0 <archives-dir> <out-dir> <extra-version>" >&2
    exit 2
fi
ARCHIVES=$(cd "$1" && pwd)
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
EXTRA_VERSION=$3

FFMPEG_VERSION=8.0.4
LIBVPX_VERSION=1.17.0
ZLIB_VERSION=1.3.1
declare -A PINS=(
    ["ffmpeg-${FFMPEG_VERSION}.tar.xz"]=4ac09a40b68b0d5328c195b264ed92021d821bfc26dfba80c3be25c47aec2e3a
    ["libvpx-${LIBVPX_VERSION}.tar.gz"]=1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a
    ["zlib-${ZLIB_VERSION}.tar.xz"]=38ef96b8dfe510d42707d9c781877914792541133e1870841463bfa73f883e32
)
for name in "${!PINS[@]}"; do
    echo "${PINS[$name]}  $ARCHIVES/$name" | sha256sum --check --strict
done

HOST=x86_64-w64-mingw32
WORK=$(mktemp -d)
PREFIX="$WORK/prefix"
mkdir -p "$PREFIX/lib/pkgconfig" "$PREFIX/include" "$OUT/bin" "$OUT/licenses"
JOBS=$(nproc)

# zlib: static.
tar -xJf "$ARCHIVES/zlib-${ZLIB_VERSION}.tar.xz" -C "$WORK"
(
    cd "$WORK/zlib-${ZLIB_VERSION}"
    make -f win32/Makefile.gcc PREFIX="${HOST}-" libz.a
    cp libz.a "$PREFIX/lib/"
    cp zlib.h zconf.h "$PREFIX/include/"
    cp LICENSE "$OUT/licenses/zlib-LICENSE.txt"
)
cat > "$PREFIX/lib/pkgconfig/zlib.pc" <<EOF
prefix=$PREFIX
libdir=\${prefix}/lib
includedir=\${prefix}/include
Name: zlib
Description: zlib compression library
Version: ${ZLIB_VERSION}
Libs: -L\${libdir} -lz
Cflags: -I\${includedir}
EOF

# libvpx: static, VP8 and VP9.
tar -xzf "$ARCHIVES/libvpx-${LIBVPX_VERSION}.tar.gz" -C "$WORK"
LIBVPX_CONFIGURE=(
    --target=x86_64-win64-gcc --prefix="$PREFIX"
    --enable-static --disable-shared
    --disable-examples --disable-tools --disable-docs --disable-unit-tests
    --enable-vp8 --enable-vp9 --enable-vp9-highbitdepth --enable-runtime-cpu-detect
)
(
    cd "$WORK/libvpx-${LIBVPX_VERSION}"
    CROSS="${HOST}-" ./configure "${LIBVPX_CONFIGURE[@]}"
    make -j"$JOBS"
    make install
    cp LICENSE "$OUT/licenses/libvpx-LICENSE.txt"
    cp PATENTS "$OUT/licenses/libvpx-PATENTS.txt"
)

# FFmpeg: LGPL 2.1 shared libraries.
tar -xJf "$ARCHIVES/ffmpeg-${FFMPEG_VERSION}.tar.xz" -C "$WORK"
cd "$WORK/ffmpeg-${FFMPEG_VERSION}"
FFMPEG_CONFIGURE=(
    --prefix="$WORK/install"
    --arch=x86_64 --target-os=mingw32 --cross-prefix="${HOST}-"
    --pkg-config=pkg-config --pkg-config-flags=--static
    --enable-shared --disable-static
    --disable-programs --disable-doc --disable-debug
    --disable-autodetect --disable-network
    --disable-indevs --disable-outdevs
    --enable-w32threads --disable-pthreads
    --enable-zlib --enable-libvpx
    --extra-version="$EXTRA_VERSION"
    --extra-ldflags=-static
)
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
# Media Foundation gives the h264_mf encoder. It is an operating-system API,
# not a bundled library. Build without it if the toolchain's headers lack it.
MEDIA_FOUNDATION=--enable-mediafoundation
if ! ./configure "${FFMPEG_CONFIGURE[@]}" "$MEDIA_FOUNDATION"; then
    echo "configure with Media Foundation failed; configuring without it" >&2
    MEDIA_FOUNDATION=
    ./configure "${FFMPEG_CONFIGURE[@]}"
fi
grep -E '^#define (FFMPEG_CONFIGURATION|FFMPEG_LICENSE)' config.h
if ! grep -q '^#define FFMPEG_LICENSE "LGPL version 2.1 or later"' config.h; then
    echo "the configured license is not LGPL version 2.1 or later" >&2
    exit 1
fi
if grep -E '^#define CONFIG_(GPL|NONFREE|VERSION3|NETWORK|LIBX264|LIBX265|LIBOPENH264|CHROMAPRINT) 1' config.h; then
    echo "configure enabled a component this build must not contain" >&2
    exit 1
fi
make -j"$JOBS"
make install

cp "$WORK"/install/bin/*.dll "$OUT/bin/"
cp config.h "$OUT/ffmpeg-config.h"
cp COPYING.LGPLv2.1 "$OUT/licenses/ffmpeg-COPYING.LGPLv2.1.txt"
cp LICENSE.md "$OUT/licenses/ffmpeg-LICENSE.md.txt"
# The statically linked toolchain runtime: the distribution's own copyright
# files for the MinGW-w64 runtime (with winpthreads) and for GCC's libgcc.
for package in mingw-w64-x86-64-dev mingw-w64-common gcc-mingw-w64-x86-64-win32-runtime gcc-mingw-w64-base; do
    if [ -f "/usr/share/doc/$package/copyright" ]; then
        cp "/usr/share/doc/$package/copyright" "$OUT/licenses/toolchain-$package-copyright.txt"
    fi
done

{
    echo "Minimal LGPL 2.1 FFmpeg for 64-bit Windows"
    echo "extra version: $EXTRA_VERSION"
    echo "source archives (SHA-256):"
    for name in $(printf '%s\n' "${!PINS[@]}" | sort); do echo "  $name ${PINS[$name]}"; done
    echo "zlib: make -f win32/Makefile.gcc PREFIX=${HOST}- libz.a"
    echo "libvpx: CROSS=${HOST}- ./configure ${LIBVPX_CONFIGURE[*]}"
    echo "ffmpeg: ./configure ${FFMPEG_CONFIGURE[*]} $MEDIA_FOUNDATION"
    grep -E '^#define (FFMPEG_CONFIGURATION|FFMPEG_LICENSE)' config.h
    echo "toolchain:"
    echo "  $(${HOST}-gcc --version | head -n 1)"
    echo "  $(nasm -v)"
    echo "  $(make --version | head -n 1)"
    dpkg-query -W -f '  ${Package} ${Version}\n' 'mingw-w64*' 'gcc-mingw-w64*' 'binutils-mingw-w64*' nasm 2>/dev/null || true
    echo "runner: $(. /etc/os-release && echo "$PRETTY_NAME"), image ${ImageVersion:-unknown}"
    echo "repository: ${GITHUB_REPOSITORY:-local} at ${GITHUB_SHA:-unknown}, run ${GITHUB_RUN_ID:-none}"
    echo "DLLs (SHA-256):"
    (cd "$OUT/bin" && sha256sum ./*.dll | sed 's/^/  /')
} > "$OUT/BUILD_INFO.txt"
cat "$OUT/BUILD_INFO.txt"
