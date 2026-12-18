#!/bin/sh
# Build 16KB-page-aligned ARM64 EnvShield ksu-uidctl helper via Android NDK.
set -eu

REPO=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
SRC="$REPO/tools/ksu-uidctl.c"
OUT="$REPO/module/bin/ksu-uidctl"

if [ -z "${NDK:-}" ]; then
    for _cand in "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}" \
                 "$HOME/Library/Android/sdk/ndk"/* "$HOME/Android/Sdk/ndk"/*; do
        [ -d "$_cand/toolchains/llvm/prebuilt" ] && { NDK="$_cand"; break; }
    done
fi
[ -n "${NDK:-}" ] && [ -d "$NDK" ] || {
    echo "ERROR: Set NDK=/path/to/android-ndk before running $0" >&2
    exit 1
}

HOST_TAG=""
for _t in linux-x86_64 darwin-x86_64 darwin-arm64; do
    [ -d "$NDK/toolchains/llvm/prebuilt/$_t/bin" ] && { HOST_TAG="$_t"; break; }
done
[ -n "$HOST_TAG" ] || { echo "ERROR: Unsupported NDK host toolchain" >&2; exit 1; }

CC="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin/aarch64-linux-android30-clang"
STRIP="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin/llvm-strip"

mkdir -p "$(dirname "$OUT")"
"$CC" -Os -Wall -Wextra -Werror \
    -fPIE -pie \
    -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -Wl,-z,max-page-size=16384 \
    "$SRC" -o "$OUT"
"$STRIP" --strip-all "$OUT"
chmod 0755 "$OUT"
ls -lh "$OUT"
