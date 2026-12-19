#!/bin/sh
# Build 16KB-page-aligned EnvShield Vector dex2oat-guard (ARM64 + ARM32) and dex2oat-ctl (ARM64).
set -eu

REPO=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
SRC_GUARD="$REPO/tools/dex2oat-guard.c"
SRC_CTL="$REPO/tools/dex2oat-ctl.c"
OUT_D64="$REPO/module/plugins/vector/bin/dex2oat64"
OUT_D32="$REPO/module/plugins/vector/bin/dex2oat32"
OUT_CTL="$REPO/module/bin/dex2oat-ctl"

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

BIN_DIR="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"
CC64="$BIN_DIR/aarch64-linux-android30-clang"
CC32="$BIN_DIR/armv7a-linux-androideabi30-clang"
STRIP="$BIN_DIR/llvm-strip"

mkdir -p "$(dirname "$OUT_D64")" "$(dirname "$OUT_CTL")"

# 1. Build 16KB-aligned ARM64 dex2oat64 wrapper (zero liblog/C++ deps)
"$CC64" -Os -Wall -Wextra -Werror \
    -fPIE -pie \
    -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -Wl,-z,max-page-size=16384 \
    "$SRC_GUARD" -o "$OUT_D64"
"$STRIP" --strip-all "$OUT_D64"

# 2. Build ARM32 dex2oat32 wrapper (32-bit compatibility devices)
"$CC32" -Os -Wall -Wextra -Werror \
    -fPIE -pie \
    -ffunction-sections -fdata-sections \
    -Wl,--gc-sections \
    "$SRC_GUARD" -o "$OUT_D32"
"$STRIP" --strip-all "$OUT_D32"

# 3. Append default 16KB CRC32-verified config trailer (guard=ON, empty scope) & verify socket literal
python3 - "$OUT_D64" "$OUT_D32" <<'PY'
import struct, sys, zlib

MAGIC = b"ES_D2O_CFG_V1\x00\x00\x00"
BLOCK_SZ = 16384
SOCK = b"5291374ceda0aef7c5d86cd2a4f6a3ac"

def make_default_block():
    hdr = struct.pack("<III", 1, 1, 0)  # version=1, flags=GUARD_ON, payload_len=0
    crc = zlib.crc32(hdr) & 0xffffffff
    block = bytearray(BLOCK_SZ)
    block[0:16] = MAGIC
    block[16:28] = hdr
    block[28:32] = struct.pack("<I", crc)
    block[BLOCK_SZ - 1] = ord("\n")
    return bytes(block)

trailer = make_default_block()
for path in sys.argv[1:]:
    raw = open(path, "rb").read()
    if SOCK not in raw:
        raise SystemExit(f"ERROR: Vector socket placeholder missing from {path}")
    with open(path, "ab") as f:
        f.write(trailer)
PY

# 4. Build 16KB-aligned ARM64 dex2oat-ctl helper
"$CC64" -Os -Wall -Wextra -Werror \
    -fPIE -pie \
    -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -Wl,-z,max-page-size=16384 \
    "$SRC_CTL" -ldl -o "$OUT_CTL"
"$STRIP" --strip-all "$OUT_CTL"

chmod 0755 "$OUT_D64" "$OUT_D32" "$OUT_CTL"
ls -lh "$OUT_D64" "$OUT_D32" "$OUT_CTL"
