#!/bin/sh
# Build patched NoHello Zygisk native library (arm64-v8a + armeabi-v7a) with Android NDK (16KB ELF aligned)
set -eu

if [ "$#" -lt 2 ]; then
    echo "Usage: $0 <nohello_src_dir> <out_dir>" >&2
    exit 1
fi

NOHELLO_SRC=$1
OUT_DIR=$2
NDK_PATH=${NDK_PATH:-${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}}
if [ -z "$NDK_PATH" ] || [ ! -d "$NDK_PATH" ]; then
    echo "Set NDK_PATH (or ANDROID_NDK_HOME) to a valid Android NDK directory" >&2
    exit 1
fi
HOST_OS=$(uname -s | tr 'A-Z' 'a-z')
TC="$NDK_PATH/toolchains/llvm/prebuilt/${HOST_OS}-x86_64"
CXX="$TC/bin/clang++"
STRIP="$TC/bin/llvm-strip"
SYSROOT="$TC/sysroot"
CPP_DIR="$NOHELLO_SRC/module/src/main/cpp"

build_abi() {
    ABI=$1
    TARGET=$2
    EXTRA_FLAGS=$3
    WORK="$OUT_DIR/.obj/$ABI"
    rm -f "$WORK"/*.o 2>/dev/null || true
    rmdir "$WORK" 2>/dev/null || true
    mkdir -p "$WORK" "$OUT_DIR"

    # shellcheck disable=SC2086
    "$CXX" --target="$TARGET" --sysroot="$SYSROOT" \
        -DANDROID -std=c++20 -Os -fPIC \
        -fno-exceptions -fno-rtti \
        -fdata-sections -ffunction-sections \
        -fvisibility=hidden -fvisibility-inlines-hidden \
        -fno-unwind-tables -fno-asynchronous-unwind-tables \
        $EXTRA_FLAGS \
        -I"$CPP_DIR" \
        -c "$CPP_DIR/nohello.cpp" -o "$WORK/nohello.cpp.o"

    # shellcheck disable=SC2086
    "$CXX" --target="$TARGET" --sysroot="$SYSROOT" -shared -fPIC \
        $EXTRA_FLAGS \
        -static-libstdc++ \
        -Wl,--gc-sections -Wl,--icf=safe -Wl,--exclude-libs,ALL -Wl,--hash-style=both \
        -Wl,-z,max-page-size=16384 \
        "$WORK/nohello.cpp.o" -o "$OUT_DIR/${ABI}.so"

    "$STRIP" --strip-all "$OUT_DIR/${ABI}.so"
}

build_abi arm64-v8a aarch64-linux-android30 "-ffixed-x18"
build_abi armeabi-v7a armv7a-linux-androideabi30 ""
rm -f "$OUT_DIR/.obj"/arm64-v8a/*.o "$OUT_DIR/.obj"/armeabi-v7a/*.o 2>/dev/null || true
rmdir "$OUT_DIR/.obj/arm64-v8a" "$OUT_DIR/.obj/armeabi-v7a" "$OUT_DIR/.obj" 2>/dev/null || true
