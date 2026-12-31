#!/bin/bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
destination="$(cd "$1" && pwd)"

work="$(mktemp -d "${TMPDIR:-/tmp}/maomijian-ffmpeg.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
version=9.1
archive="ffmpeg-$version.tar.xz"
dav1d_version=1.5.4
dav1d_archive="dav1d-$dav1d_version.tar.xz"

unpack() {
  local name="$1" url="$2" checksum="$3"
  if [[ -n "${MAOMIJIAN_MEDIA_SOURCE_DIR:-}" && -f "$MAOMIJIAN_MEDIA_SOURCE_DIR/$name" ]]; then
    cp "$MAOMIJIAN_MEDIA_SOURCE_DIR/$name" "$work/$name"
  else
    curl --http1.1 --connect-timeout 15 --retry 3 --retry-all-errors -fsSL "$url" -o "$work/$name"
  fi
  printf '%s  %s\n' "$checksum" "$work/$name" | shasum -a 256 -c -
  tar -xf "$work/$name" -C "$work"
}

unpack "$archive" "https://ffmpeg.org/releases/$archive" \
  1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
unpack "$dav1d_archive" "https://download.videolan.org/pub/videolan/dav1d/$dav1d_version/$dav1d_archive" \
  686616b7c69eb88d44459391ab25cac13b6647a3b288835c5784e71c1514a5c5

if ! command -v meson >/dev/null || ! command -v ninja >/dev/null; then
  python3 -m venv "$work/tools"
  "$work/tools/bin/python" -m pip --isolated install --disable-pip-version-check \
    --no-cache-dir --only-binary=:all: meson==1.8.2 ninja==1.11.1.4
  export PATH="$work/tools/bin:$PATH"
fi

export MACOSX_DEPLOYMENT_TARGET=14.0
asm=true
if [[ "$(uname -m)" != arm64 ]]; then asm=false; fi
meson setup "$work/dav1d-build" "$work/dav1d-$dav1d_version" \
  --prefix="$work/dav1d-install" --libdir=lib --buildtype=release --default-library=static \
  -Denable_tests=false -Denable_tools=false -Denable_asm="$asm"
meson compile -C "$work/dav1d-build" -j 6
meson install -C "$work/dav1d-build"

cd "$work/ffmpeg-$version"
export PKG_CONFIG_PATH="$work/dav1d-install/lib/pkgconfig"
# The local helper converts WebM, exports AAC and filters decoded CAF audio.
./configure --disable-everything --disable-autodetect --disable-network \
  --disable-asm --disable-doc --disable-debug --disable-ffplay --disable-ffprobe \
  --extra-cflags=-mmacosx-version-min=14.0 --extra-ldflags=-mmacosx-version-min=14.0 \
  --pkg-config-flags=--static --enable-libdav1d --enable-videotoolbox \
  --enable-protocol=file --enable-demuxer=wav,matroska,caf \
  --enable-decoder=pcm_s16le,vp8,vp9,libdav1d,opus,vorbis \
  --enable-parser=vp8,vp9,av1,opus,vorbis \
  --enable-encoder=aac,h264_videotoolbox,pcm_s16le --enable-muxer=ipod,mp4,caf \
  --enable-filter=aresample,pad,scale,apad,afftdn,atrim,asetpts,asetrate,atempo
make -j 6 ffmpeg

notices="$destination/Resources/AudioExport"
mkdir -p "$destination/Helpers" "$notices"
install -m 755 ffmpeg "$destination/Helpers/ffmpeg"
codesign --force --sign - "$destination/Helpers/ffmpeg"
cp COPYING.LGPLv2.1 "$notices/"
cp "$work/dav1d-$dav1d_version/COPYING" "$notices/COPYING.dav1d"
cp "$work/$archive" "$work/$dav1d_archive" "$notices/"
cp "$source_dir/bundle-m4a.sh" "$notices/"
