#!/usr/bin/env bash
# Builds whisper.cpp as a static macOS (arm64) XCFramework with Metal and Accelerate,
# and places it where the WhisperEngine package expects it.
#
# Usage: Scripts/build-whisper.sh            (uses WHISPER_TAG, default below)
set -euo pipefail

WHISPER_TAG="${WHISPER_TAG:-v1.9.6}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/whisper.cpp"
BUILD="$SRC/build-meetingsentinel"
STAGE="$BUILD/xcframework-stage"
OUT="$ROOT/Packages/WhisperEngine/Frameworks/whisper.xcframework"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

if [ ! -d "$SRC/.git" ]; then
  git -c advice.detachedHead=false clone --depth 1 --branch "$WHISPER_TAG" \
    https://github.com/ggml-org/whisper.cpp.git "$SRC"
fi

cmake -S "$SRC" -B "$BUILD" -G "Unix Makefiles" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON \
  -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_BLAS_DEFAULT=ON \
  -DGGML_NATIVE=OFF \
  -DGGML_OPENMP=OFF \
  -DWHISPER_BUILD_EXAMPLES=OFF \
  -DWHISPER_BUILD_TESTS=OFF \
  -DWHISPER_BUILD_SERVER=OFF

cmake --build "$BUILD" -j "$(sysctl -n hw.ncpu)" --target whisper

rm -rf "$STAGE"
mkdir -p "$STAGE/include"

# One static library with whisper and every ggml backend it links against.
libtool -static -o "$STAGE/libwhisper.a" \
  "$BUILD/src/libwhisper.a" \
  "$BUILD/ggml/src/libggml.a" \
  "$BUILD/ggml/src/libggml-base.a" \
  "$BUILD/ggml/src/libggml-cpu.a" \
  "$BUILD/ggml/src/ggml-metal/libggml-metal.a" \
  "$BUILD/ggml/src/ggml-blas/libggml-blas.a"

cp "$SRC/include/whisper.h" "$STAGE/include/"
cp "$SRC/ggml/include/"{ggml.h,ggml-cpu.h,ggml-backend.h,ggml-alloc.h} "$STAGE/include/"

cat > "$STAGE/include/module.modulemap" <<'MODULEMAP'
module whisper {
    header "whisper.h"
    link "c++"
    link framework "Accelerate"
    link framework "Foundation"
    link framework "Metal"
    export *
}
MODULEMAP

rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
xcodebuild -create-xcframework -library "$STAGE/libwhisper.a" -headers "$STAGE/include" -output "$OUT"
echo "whisper.cpp $WHISPER_TAG → $OUT"
