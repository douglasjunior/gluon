#!/usr/bin/env bash
# Regenerates the two media fixtures of the media_test sample: a 1 second (25 frames) MPEG-1 video + MP2 audio program
# stream (clip.mpg) and a 1 second WMV2 video + WMA2 audio ASF file (clip.wmv). Both are synthetic (FFmpeg's test
# pattern and a sine tone), so they carry no third-party content, and tiny (about 16 KB each).
#
# The encoders are not in the runtime, which only decodes. This script builds an encoder-enabled FFmpeg from the same
# pinned archive (scripts/deps.sh) for the build machine into build/media-fixtures, then encodes the clips. Run it
# only when the fixtures need to change; the result is committed.
#
# Usage: tests/samples/media/generate.sh
set -euo pipefail

# shellcheck source=../../../scripts/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../../scripts/lib/common.sh"

readonly DEPS="$ROOT/scripts/deps.sh"
readonly WORK="$ROOT/build/media-fixtures"
readonly FIXTURES="$ROOT/tests/samples/media"
readonly SIZE=64x48 RATE=25 SECONDS_LONG=1 # 25 fps: MPEG-1 only allows a few frame rates

build_ffmpeg() {
  local archive
  archive="$("$DEPS" fetch ffmpeg "$ROOT/build/dl/$("$DEPS" get ffmpeg file)")"
  rm -rf "$WORK"
  mkdir -p "$WORK"
  tar -C "$WORK" -xf "$archive"
  (cd "$WORK/ffmpeg-$("$DEPS" get ffmpeg version)" \
    && ./configure --prefix="$WORK/prefix" --disable-everything --disable-autodetect --disable-doc --enable-ffmpeg \
      --enable-swscale --enable-swresample --enable-indev=lavfi --enable-protocol=file \
      --enable-filter=testsrc,sine,format,aformat,scale,aresample,fps,null,anull \
      --enable-filter=buffer,buffersink,abuffer,abuffersink \
      --enable-decoder=wrapped_avframe,pcm_s16le \
      --enable-encoder=mpeg1video,mp2,wmv2,wmav2 --enable-muxer=mpeg1system,asf \
    && make -j"$(cpu_count)" && make install) >"$WORK/build.log" 2>&1 || die "FFmpeg failed, see $WORK/build.log"
}

# encode <output> <container> <video codec> <audio codec>
encode() {
  "$WORK/prefix/bin/ffmpeg" -v error -y \
    -f lavfi -i "testsrc=size=$SIZE:rate=$RATE:duration=$SECONDS_LONG" \
    -f lavfi -i "sine=frequency=440:sample_rate=22050:duration=$SECONDS_LONG" \
    -c:v "$3" -c:a "$4" -b:v 100k -b:a 32k -ac 1 -fflags +bitexact -flags:v +bitexact -flags:a +bitexact -f "$2" "$1"
}

main() {
  build_ffmpeg
  encode "$FIXTURES/clip.mpg" mpeg mpeg1video mp2
  encode "$FIXTURES/clip.wmv" asf wmv2 wmav2
  ls -l "$FIXTURES"/clip.*
}

main "$@"
