#!/bin/sh
# Build PlayIntegrityFork Zygisk native library (arm64-v8a + armeabi-v7a) with Android NDK
set -eu

if [ "$#" -lt 3 ]; then
    echo "Usage: $0 <pif_src_dir> <shadowhook_src_dir> <out_dir>" >&2
    exit 1
fi

PIF_SRC=$1
SH_SRC=$2
OUT_DIR=$3
NDK_PATH=${NDK_PATH:-${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}}
if [ -z "$NDK_PATH" ] || [ ! -d "$NDK_PATH" ]; then
    echo "Set NDK_PATH (or ANDROID_NDK_HOME) to a valid Android NDK directory" >&2
    exit 1
fi
HOST_OS=$(uname -s | tr 'A-Z' 'a-z')
TC="$NDK_PATH/toolchains/llvm/prebuilt/${HOST_OS}-x86_64"
CC="$TC/bin/clang"
CXX="$TC/bin/clang++"
STRIP="$TC/bin/llvm-strip"
SYSROOT="$TC/sysroot"

# Apply upstream CMakeLists.txt shadowhook linker-init patch idempotently
perl -pi -e 's/\bsh_linker_init\b/sh_linker_init_dummy/g' "$SH_SRC/shadowhook/src/main/cpp/sh_linker.c"

SH_ROOT="$SH_SRC/shadowhook/src/main/cpp"
SH_INC="-I$SH_ROOT -I$SH_ROOT/common -I$SH_ROOT/include -I$SH_ROOT/third_party/bsd -I$SH_ROOT/third_party/lss -I$SH_ROOT/third_party/xdl"
PIF_CPP="$PIF_SRC/app/src/main/cpp"

build_abi() {
    ABI=$1
    TARGET=$2
    SH_ARCH=$3
    WORK="$OUT_DIR/.obj/$ABI"
    rm -f "$WORK"/*.o 2>/dev/null || true
    rmdir "$WORK" 2>/dev/null || true
    mkdir -p "$WORK" "$OUT_DIR"

    COMMON_FLAGS="--target=$TARGET --sysroot=$SYSROOT -DANDROID -O3 -fPIC -fdata-sections -ffunction-sections -fvisibility=hidden -fno-unwind-tables -fno-asynchronous-unwind-tables"
    C_FLAGS="$COMMON_FLAGS $SH_INC -I$SH_ROOT/arch/$SH_ARCH"
    CXX_FLAGS="$COMMON_FLAGS -std=c++23 -fno-exceptions -fno-rtti -fvisibility-inlines-hidden -I$PIF_CPP $SH_INC -I$SH_ROOT/arch/$SH_ARCH"

    OBJS=""
    for src in "$SH_ROOT"/*.c "$SH_ROOT"/common/*.c "$SH_ROOT"/third_party/xdl/*.c "$SH_ROOT"/arch/"$SH_ARCH"/*.c "$SH_ROOT"/arch/"$SH_ARCH"/*.S; do
        [ -f "$src" ] || continue
        base=$(basename "$src")
        obj="$WORK/${base}.o"
        "$CC" $C_FLAGS -c "$src" -o "$obj"
        OBJS="$OBJS $obj"
    done

    "$CXX" $CXX_FLAGS -c "$PIF_CPP/main.cpp" -o "$WORK/main.cpp.o"
    "$CXX" $CXX_FLAGS -c "$PIF_CPP/local_cxa_atexit_finalize_impl/atexit.cpp" -o "$WORK/atexit.cpp.o"
    OBJS="$OBJS $WORK/main.cpp.o $WORK/atexit.cpp.o"

    "$CXX" --target="$TARGET" --sysroot="$SYSROOT" -shared -fPIC \
        -static-libstdc++ -Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,-z,max-page-size=16384 \
        $OBJS -llog -o "$OUT_DIR/${ABI}.so"
    "$STRIP" --strip-all "$OUT_DIR/${ABI}.so"
}

build_abi arm64-v8a aarch64-linux-android30 arm64
build_abi armeabi-v7a armv7a-linux-androideabi30 arm
rm -f "$OUT_DIR/.obj"/arm64-v8a/*.o "$OUT_DIR/.obj"/armeabi-v7a/*.o 2>/dev/null || true
rmdir "$OUT_DIR/.obj/arm64-v8a" "$OUT_DIR/.obj/armeabi-v7a" "$OUT_DIR/.obj" 2>/dev/null || true
