#!/bin/sh
# EnvShield — Build & Package KernelSU Module ZIP
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$ROOT"

echo "1/3 Checking POSIX shell & WebUI syntax..."
for f in \
    module/*.sh \
    module/scripts/*.sh \
    module/bin/envctl \
    module/plugins/teesim/daemon \
    module/plugins/vector/daemon \
    module/plugins/vector/cli; do
    sh -n "$f"
done
if command -v node >/dev/null 2>&1; then
    node --check module/webroot/app.js
fi
echo "  ✓ All shell & WebUI scripts passed syntax checks"

echo "2/3 Checking required binaries, WebUI assets, and SELinux rules..."
for req in \
    module/module.prop \
    module/sepolicy.rule \
    module/bin/envctl \
    module/bin/ksu-uidctl \
    module/scripts/core.sh \
    module/scripts/admin.sh \
    module/scripts/auto.sh \
    module/scripts/lkm.sh \
    module/scripts/blacklist.txt \
    module/webroot/index.html \
    module/webroot/style.css \
    module/webroot/app.js \
    module/bin/zygiskd64 \
    module/bin/zygisk-ptrace64 \
    module/post-mount.sh \
    module/lib64/libzygisk.so \
    module/lib64/libsys_bridge.so \
    module/bin/ksu_susfs \
    module/plugins/nohello/module.prop \
    module/plugins/nohello/umount.default \
    module/plugins/nohello/zygisk/arm64-v8a.so \
    module/plugins/pif/module.prop \
    module/plugins/pif/zygisk/arm64-v8a.so \
    module/plugins/pif/classes.dex \
    module/plugins/hma/module.prop \
    module/plugins/hma/zygisk/arm64-v8a.so \
    module/plugins/hma/classes.dex \
    module/plugins/vector/module.prop \
    module/plugins/vector/daemon \
    module/plugins/vector/cli \
    module/plugins/vector/zygisk/arm64-v8a.so \
    module/plugins/vector/daemon.apk \
    module/plugins/vector/framework/vector.dex \
    module/plugins/teesim/daemon \
    module/plugins/teesim/config.default.json \
    module/plugins/teesim/arm64-v8a/inject \
    module/plugins/teesim/arm64-v8a/libteesim_keystore.so \
    module/plugins/teesim/arm64-v8a/libteesim_keymint.so \
    module/plugins/teesim/classes.dex; do
    test -s "$req" || { echo "Missing required artifact: $req" >&2; exit 1; }
done
test -f module/plugins/hma/packages/android || { echo "Missing required marker: module/plugins/hma/packages/android" >&2; exit 1; }
echo "  ✓ All native components and WebUI assets verified"

echo "3/3 Syncing versionCode & packaging KernelSU module ZIP..."
MOD_NAME=$(sed -n 's/^name=//p' module/module.prop | tr -d '\r')
MOD_VER=$(sed -n 's/^version=//p' module/module.prop | tr -d '\r')
CALC_CODE=$(printf '%s\n' "${MOD_VER#v}" | awk -F'[.-]' '{ printf "%d", ($1+0)*10000 + ($2+0)*100 + ($3+0) }')
CUR_CODE=$(sed -n 's/^versionCode=//p' module/module.prop | tr -d '\r')
if [ -n "$CALC_CODE" ] && [ "$CALC_CODE" -gt 0 ] && [ "$CUR_CODE" != "$CALC_CODE" ]; then
    awk -v vc="$CALC_CODE" 'BEGIN{FS=OFS="="} $1=="versionCode"{$2=vc} {print}' module/module.prop > module/module.prop.tmp
    mv -f module/module.prop.tmp module/module.prop
    echo "  ✓ Synced versionCode=${CALC_CODE} from version=${MOD_VER}"
fi
OUT_ZIP="$ROOT/dist/${MOD_NAME}_${MOD_VER}.zip"
mkdir -p "$ROOT/dist"
rm -f "$OUT_ZIP" "${OUT_ZIP}.sha256"

(
    cd "$ROOT/module"
    find . -type f -exec chmod 0644 {} +
    chmod 0755 \
        ./*.sh \
        ./scripts/*.sh \
        ./bin/* \
        ./plugins/teesim/daemon \
        ./plugins/teesim/arm64-v8a/inject \
        ./plugins/vector/daemon \
        ./plugins/vector/cli
    [ -f ./plugins/vector/bin/dex2oat32 ] && chmod 0755 ./plugins/vector/bin/dex2oat32
    [ -f ./plugins/vector/bin/dex2oat64 ] && chmod 0755 ./plugins/vector/bin/dex2oat64
    zip -r9X "$OUT_ZIP" . -x "*.DS_Store" -x "__MACOSX/*" >/dev/null
)

unzip -tq "$OUT_ZIP" >/dev/null

if command -v sha256sum >/dev/null 2>&1; then
    (cd "$ROOT/dist" && sha256sum "$(basename "$OUT_ZIP")" > "$(basename "$OUT_ZIP").sha256")
elif command -v shasum >/dev/null 2>&1; then
    (cd "$ROOT/dist" && shasum -a 256 "$(basename "$OUT_ZIP")" > "$(basename "$OUT_ZIP").sha256")
fi

ls -lh "$OUT_ZIP"
[ -f "${OUT_ZIP}.sha256" ] && cat "${OUT_ZIP}.sha256"
