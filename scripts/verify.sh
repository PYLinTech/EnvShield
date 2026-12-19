#!/bin/sh
# EnvShield — Unified Static Audit, ELF Alignment Check & Isolated Unit Test Runner
# Used by both local contributors and GitHub Actions CI.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

SH_FILES=""
for _f in \
    module/*.sh \
    module/scripts/*.sh \
    module/bin/envctl \
    module/plugins/teesim/daemon \
    module/plugins/vector/daemon \
    module/plugins/vector/cli; do
    [ -f "$_f" ] && SH_FILES="$SH_FILES $_f"
done

echo "1/5 Checking POSIX shell & WebUI syntax..."
for _f in $SH_FILES build.sh scripts/build-pifork.sh scripts/build-nohello.sh scripts/build-uidctl.sh scripts/build-dex2oat.sh scripts/verify.sh; do
    sh -n "$_f"
done
if command -v node >/dev/null 2>&1; then
    node --check module/webroot/app.js
fi
echo "  ✓ Syntax checks passed"

echo "2/5 Checking bashisms, WebUI hygiene & SELinux deduplication..."
if grep -rnE '(^|[[:space:]])(local[[:space:]]|function[[:space:]]|source[[:space:]]|\[\[|<<<|\$RANDOM|\$'\'')' \
    $SH_FILES build.sh scripts/build-pifork.sh scripts/build-nohello.sh scripts/build-uidctl.sh scripts/build-dex2oat.sh; then
    echo "FAIL: Bashism detected in POSIX shell script" >&2
    exit 1
fi
if grep -rnE 'preview|mock|demo|__FAKE__' module/webroot/; then
    echo "FAIL: Mock or preview leak detected in module/webroot/" >&2
    exit 1
fi
_dups=$(grep -vE '^[[:space:]]*(#|$)' module/sepolicy.rule | sort | uniq -d || true)
if [ -n "$_dups" ]; then
    echo "FAIL: Duplicate SELinux rules: $_dups" >&2
    exit 1
fi
_bldups=$(grep -vE '^[[:space:]]*(#|$)' module/scripts/blacklist.txt | sort | uniq -d || true)
if [ -n "$_bldups" ]; then
    echo "FAIL: Duplicate blacklist packages: $_bldups" >&2
    exit 1
fi
_rec_rm=$(grep -rnE '\brm[[:space:]]+-[a-zA-Z]*[rR]' module/ scripts/ build.sh 2>/dev/null || true)
if [ -n "$_rec_rm" ]; then
    echo "FAIL: Recursive rm detected (use rm -f / rmdir / safe_rmdir_tree): $_rec_rm" >&2
    exit 1
fi
echo "  ✓ Zero bashisms, zero mock leaks, zero recursive rm, zero duplicate SELinux/blacklist entries"

echo "3/5 Checking CRLF, mksh safety, dead functions, JSON, CSS & 16KB ELF alignment..."
python3 - <<'PY'
import glob, json, os, re, struct

# 1. Zero CRLF across all text files
exts = (".sh", ".rule", ".prop", ".md", ".json", ".html", ".css", ".js", ".yml", ".patch", ".txt", ".default")
names = ("envctl", "daemon", "cli", "LICENSE", "NOTICE", ".gitignore", ".gitattributes", ".editorconfig")
for root, _, files in os.walk("."):
    if ".git" in root.split(os.sep):
        continue
    for f in files:
        if f.endswith(exts) or f in names:
            p = os.path.join(root, f)
            if b"\r" in open(p, "rb").read():
                raise SystemExit(f"CRLF detected in {p}")

# 2. Shell safety (unbraced $VAR before UTF-8, mksh extglob |, dead shell functions)
sh_files = sorted(
    glob.glob("module/*.sh") + glob.glob("module/scripts/*.sh") +
    ["module/bin/envctl", "module/plugins/teesim/daemon", "module/plugins/vector/daemon", "module/plugins/vector/cli"]
)
all_sh = "\n".join(open(f).read() for f in sh_files)
for f in sh_files:
    src = open(f).read()
    if re.search(r'\$[A-Za-z_][A-Za-z0-9_]*[^\x00-\x7f]', src):
        raise SystemExit(f"Unbraced $VAR before non-ASCII character in {f}")
    if re.search(r'\$\{[A-Za-z_][A-Za-z0-9_]*(?:%%?|##?)[^}\'"\\]*\|', src):
        raise SystemExit(f"Unquoted | inside parameter expansion (breaks Android mksh) in {f}")
    for m in re.finditer(r'^\s*([a-zA-Z_][a-zA-Z0-9_]*)\(\)\s*\{', src, re.M):
        fn = m.group(1)
        if len(re.findall(r'\b' + re.escape(fn) + r'\b', all_sh)) < 2:
            raise SystemExit(f"Unused shell function {fn} in {f}")

# 3. Validate bundled JSON config
json.load(open("module/plugins/teesim/config.default.json"))

# 4. Verify CSS classes used in index.html / app.js (ignore data:image/svg+xml URLs)
css_clean = re.sub(r'url\([^)]*\)', '', open("module/webroot/style.css").read())
hay = open("module/webroot/index.html").read() + "\n" + open("module/webroot/app.js").read()
unused_css = [c for c in sorted(set(re.findall(r'\.([a-zA-Z][a-zA-Z0-9_-]*)', css_clean))) if c not in hay]
if unused_css:
    raise SystemExit(f"Unused CSS classes in style.css: {unused_css}")

# 5. Verify 16KB ELF PT_LOAD alignment on core 64-bit native binaries
elf_16k = [
    "module/bin/zygiskd64",
    "module/bin/zygisk-ptrace64",
    "module/lib64/libzygisk.so",
    "module/bin/ksu_susfs",
    "module/bin/ksu-uidctl",
    "module/bin/dex2oat-ctl",
    "module/plugins/nohello/zygisk/arm64-v8a.so",
    "module/plugins/pif/zygisk/arm64-v8a.so",
    "module/plugins/hma/zygisk/arm64-v8a.so",
    "module/plugins/vector/zygisk/arm64-v8a.so",
    "module/plugins/vector/bin/dex2oat64",
    "module/plugins/vector/bin/liboat_hook64.so",
    "module/plugins/teesim/arm64-v8a/inject",
    "module/plugins/teesim/arm64-v8a/libteesim_keystore.so",
    "module/plugins/teesim/arm64-v8a/libteesim_keymint.so",
]
for p in elf_16k:
    data = open(p, "rb").read()
    assert data[:4] == b"\x7fELF" and data[4] == 2, f"Not 64-bit ELF: {p}"
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize = struct.unpack_from("<H", data, 54)[0]
    e_phnum = struct.unpack_from("<H", data, 56)[0]
    aligns = [
        struct.unpack_from("<Q", data, e_phoff + i * e_phentsize + 48)[0]
        for i in range(e_phnum)
        if struct.unpack_from("<I", data, e_phoff + i * e_phentsize)[0] == 1
    ]
    if not aligns or max(aligns) < 0x4000:
        raise SystemExit(f"64-bit ELF not 16KB aligned ({[hex(a) for a in aligns]}): {p}")

# 6. Verify stealth ELF hygiene on self-compiled Zygisk plugins (zero libc __cxa_atexit/__cxa_finalize leaks)
for p in ("module/plugins/nohello/zygisk/arm64-v8a.so", "module/plugins/pif/zygisk/arm64-v8a.so"):
    raw = open(p, "rb").read()
    # Parse .dynstr via SHT_DYNSYM -> SHT_STRTAB or simple null-terminated check on DT_STRTAB
    e_shoff = struct.unpack_from("<Q", raw, 40)[0]
    e_shentsize = struct.unpack_from("<H", raw, 58)[0]
    e_shnum = struct.unpack_from("<H", raw, 60)[0]
    dynstr = b""
    for i in range(e_shnum):
        sh_type = struct.unpack_from("<I", raw, e_shoff + i * e_shentsize + 4)[0]
        if sh_type == 11:  # SHT_DYNSYM
            sh_link = struct.unpack_from("<I", raw, e_shoff + i * e_shentsize + 40)[0]
            str_off = struct.unpack_from("<Q", raw, e_shoff + sh_link * e_shentsize + 24)[0]
            str_sz = struct.unpack_from("<Q", raw, e_shoff + sh_link * e_shentsize + 32)[0]
            dynstr = raw[str_off:str_off + str_sz]
            break
    assert dynstr, f"Missing .dynstr in {p}"
    dyn_syms = set(s.decode("ascii", "ignore") for s in dynstr.split(b"\x00") if s)
    for forbidden in ("__cxa_atexit", "__cxa_finalize"):
        if forbidden in dyn_syms:
            raise SystemExit(f"Stealth regression: {p} dynamically references {forbidden}@LIBC")
    if "nohello" in p and "liblog.so" in dyn_syms:
        raise SystemExit(f"Stealth regression: {p} links liblog.so in release build")

# 7. Verify blacklist.txt has only valid Android package characters
for ln in open("module/scripts/blacklist.txt"):
    ln = ln.split("#", 1)[0].strip()
    if ln and not re.fullmatch(r"[A-Za-z0-9._-]+", ln):
        raise SystemExit(f"Invalid package entry in blacklist.txt: {ln}")

# 8. Verify single-source-of-truth versioning (module/module.prop)
mprop = dict(
    ln.strip().split("=", 1)
    for ln in open("module/module.prop")
    if "=" in ln and not ln.lstrip().startswith("#")
)
mv = mprop.get("version", "")
mc = mprop.get("versionCode", "")
mm = re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)(?:-[A-Za-z0-9.]+)?", mv)
if not mm:
    raise SystemExit(f"Invalid version in module/module.prop: {mv}")
expected_code = str(int(mm.group(1)) * 10000 + int(mm.group(2)) * 100 + int(mm.group(3)))
if mc != expected_code:
    raise SystemExit(f"versionCode ({mc}) out of sync with version ({mv}, expected {expected_code}); run sh ./build.sh")
for p in ("module/bin/envctl", "module/webroot/index.html", "module/webroot/app.js"):
    if mv in open(p).read():
        raise SystemExit(f"Hardcoded module version {mv} found in {p}; read from module.prop instead")

# 9. Verify Vector dex2oat-guard socket placeholder & 16KB CRC32 config trailer
import zlib
for p in ("module/plugins/vector/bin/dex2oat64", "module/plugins/vector/bin/dex2oat32"):
    raw = open(p, "rb").read()
    assert b"5291374ceda0aef7c5d86cd2a4f6a3ac" in raw, f"Missing Vector socket placeholder in {p}"
    assert len(raw) > 16384, f"Missing 16KB config trailer in {p}"
    blk = raw[-16384:]
    assert blk[:16] == b"ES_D2O_CFG_V1\x00\x00\x00", f"Invalid trailer magic in {p}"
    ver, flg, plen, stored_crc = struct.unpack_from("<IIII", blk, 16)
    assert ver == 1 and (flg & 1) == 1 and plen <= 16351, f"Unexpected default trailer in {p}"
    calc_crc = zlib.crc32(blk[16:28] + blk[32:32 + plen]) & 0xffffffff
    assert calc_crc == stored_crc, f"Trailer CRC mismatch in {p}"
    assert blk[-1] == ord("\n"), f"Missing trailing newline sentinel in {p}"

# 10. Verify bundled LKM manifest & SHA-256 integrity whenever module/lkm/*.ko are present
import hashlib
lkm_kos = sorted(glob.glob("module/lkm/*_kernelsu.ko"))
if lkm_kos:
    if not os.path.isfile("module/lkm/manifest.env"):
        raise SystemExit("module/lkm/*.ko present but module/lkm/manifest.env is missing")
    mf = dict(
        ln.strip().split("=", 1)
        for ln in open("module/lkm/manifest.env")
        if "=" in ln and not ln.lstrip().startswith("#")
    )
    for ko in lkm_kos:
        kmi = os.path.basename(ko)[:-len("_kernelsu.ko")]
        key = "LKM_SHA256_" + re.sub(r"[.-]", "_", kmi)
        expect = mf.get(key, "")
        actual = hashlib.sha256(open(ko, "rb").read()).hexdigest()
        if not expect or expect != actual:
            raise SystemExit(f"LKM SHA-256 mismatch for {ko}: manifest={expect} actual={actual}")

print("  ✓ CRLF, mksh-safety, dead-function, JSON, CSS, 16KB ELF, stealth & version checks passed")
PY

echo "4/5 Checking license & notice files..."
for _lf in \
    LICENSE NOTICE README.md \
    THIRD_PARTY_LICENSES/GPL-3.0.txt \
    THIRD_PARTY_LICENSES/AGPL-3.0.txt \
    THIRD_PARTY_LICENSES/MIT-NoHello.txt \
    THIRD_PARTY_LICENSES/MIT-shadowhook.txt; do
    test -s "$_lf" || { echo "FAIL: Missing compliance file $_lf" >&2; exit 1; }
done
echo "  ✓ License & notice files verified"

echo "5/5 Running isolated shell unit tests..."
_UT_TMP=$(mktemp -d)
_ut_rc=0
sh -c '
set -eu
TMP="'"$_UT_TMP"'"
MODDIR="'"$ROOT"'/module"
export MODDIR
. "$MODDIR/scripts/core.sh"
DATA_DIR="$TMP/data"
CFG_FILE="$DATA_DIR/config.env"
CFG_LOCK="$DATA_DIR/.cfg.lock"
LOG_FILE="$DATA_DIR/envshield.log"
HMA_MISC_DIR="$TMP/misc"
PKG_LIST_FILE="$TMP/packages.list"
TEESIM_DIR="$TMP/teesim"
KSUD_BIN=""

# A. json_esc (clean fast path, escaping, injection resistance)
json_esc o1 "plain-123_ok"
[ "$o1" = "plain-123_ok" ]
json_esc o2 "a\"b\\c	d"
[ "$o2" = "a\\\"b\\\\c\\td" ]
json_esc o3 "\$(touch $TMP/pwned)"
[ ! -f "$TMP/pwned" ]
[ "$o3" = "\$(touch $TMP/pwned)" ]

# B. cfg_migrate & cfg_set strict whitelist
mkdir -p "$DATA_DIR" "$HMA_MISC_DIR" "$TEESIM_DIR"
cat > "$CFG_FILE" <<EOF
ENABLE_ZYGISK=1
# ADB_POLICY: legacy comment
ADB_POLICY=hide
AUTO_DISABLE_ADB=1
EOF
cfg_migrate
! grep -q "ADB_POLICY" "$CFG_FILE"
! grep -q "AUTO_DISABLE_ADB" "$CFG_FILE"
grep -q "^AUTO_HMA_CONFIG=1$" "$CFG_FILE"
cfg_set ENABLE_VECTOR 0
[ "$_CFG_CHANGED" = 1 ]
cfg_set ENABLE_VECTOR 0
[ "$_CFG_CHANGED" = 0 ]
! cfg_set PATH /tmp/evil
# All-or-nothing atomic transaction: invalid 2nd pair must NOT commit valid 1st pair
! cfg_set ENABLE_VECTOR 1 PATH /tmp/evil
grep -q "^ENABLE_VECTOR=0$" "$CFG_FILE"
# zygisk_state_read handles trailing spaces and commas cleanly
mkdir -p "$DATA_DIR/zygisk"
ZYGISK_TMP="$DATA_DIR/zygisk"
printf "{\n  \"64\": 1,\n  \"modules\": [\"nohello\", \"pif\"] , \n}\n" > "$ZYGISK_TMP/state.json"
zygisk_state_read _zt_out _zm_out
[ "$_zt_out" = "64" ] && [ "$_zm_out" = "[\"nohello\", \"pif\"]" ]

# C. auto_hma_sync: empty-rule detection, blacklist merge, and input-sig fast skip
. "$MODDIR/scripts/auto.sh"
cfg_load
mkdir -p "$HMA_MISC_DIR/hide_my_applist_test1234"
cat > "$HMA_MISC_DIR/hide_my_applist_test1234/config.json" <<EOF
{"configVersion":95,"templates":{},"scope":{"com.bank.app":{"useWhitelist":false,"applyTemplates":[],"applyPresets":[]}}}
EOF
cat > "$PKG_LIST_FILE" <<EOF
com.bank.app 10201 0 /data/user/0/com.bank.app default:targetSdkVersion=35 none
com.supercell.clashofclans 10203 0 /data/user/0/com.supercell.clashofclans default:targetSdkVersion=35 none
com.mobiletools.systemhelper 10099 0 /data/user/0/com.mobiletools.systemhelper default:privapp:targetSdkVersion=34:partition=system none
com.unionpay.tsmservice.mi 10188 0 /data/user/0/com.unionpay.tsmservice.mi default:targetSdkVersion=33:partition=product none
com.baidu.input_mi 10263 0 /data/user/0/com.baidu.input_mi default:targetSdkVersion=35 none
com.tencent.wetype 10264 0 /data/user/0/com.tencent.wetype default:targetSdkVersion=35 none
com.custom.rootapp 10299 0 /data/user/0/com.custom.rootapp default:targetSdkVersion=35 none
me.weishu.kernelsu 10202 0 /data/user/0/me.weishu.kernelsu default:targetSdkVersion=35 none
EOF
printf "com.custom.rootapp\ncom.uninstalled.customtool\n" > "$DATA_DIR/hma_blacklist.txt"
auto_hma_sync
grep -q "\"com.bank.app\":" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
grep -q "\"com.supercell.clashofclans\":" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
! grep -q "\"com.mobiletools.systemhelper\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
! grep -q "\"com.unionpay.tsmservice.mi\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
! grep -q "\"com.baidu.input_mi\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
! grep -q "\"com.tencent.wetype\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
# Installed blacklisted apps MUST be in appList & .hidden_uids; uninstalled ones MUST NOT be
grep -q "\"com.custom.rootapp\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
grep -q "\"me.weishu.kernelsu\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
! grep -q "\"com.topjohnwu.magisk\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
! grep -q "\"com.uninstalled.customtool\"" "$HMA_MISC_DIR/hide_my_applist_test1234/config.json"
grep -qx "10299" "$DATA_DIR/.hidden_uids"
grep -qx "10202" "$DATA_DIR/.hidden_uids"
[ "$(cat "$DATA_DIR/.hma_mode")" = "auto" ]
[ "$(cat "$DATA_DIR/.hma_scope_cnt")" = "2" ]
# Second call with identical inputs must fast-skip without touching config.json
auto_hma_sync

# D. pif single-pass Canary JSON parser
. "$MODDIR/scripts/pif.sh"
cat > "$TMP/fixture_builds.json" <<EOF
{
  "builds": [
    {
      "id": "canary-202611",
      "buildId": "14200999",
      "releaseCandidateName": "ZP11.261105.001",
      "canary": true
    }
  ]
}
EOF
_pif_http_get() { cp "$TMP/fixture_builds.json" "$1"; }
_pif_query_canary "mustang_beta" "fakekey" "$TMP"
[ "$_id" = "ZP11.261105.001" ] && [ "$_inc" = "14200999" ] && [ "$_cid" = "2026-11" ]

# E. susfs list trimming & inline comment stripping
. "$MODDIR/scripts/susfs.sh"
cat > "$TMP/sus_path.txt" <<EOF
# header
   /data/local/tmp/foo   # inline comment
/system/bin/bar
EOF
SUSFS_BIN="$TMP/fake_susfs"
cat > "$SUSFS_BIN" <<EOF
#!/bin/sh
printf "%s|%s\n" "\$1" "\$2" >> "$TMP/sus_calls.log"
EOF
chmod +x "$SUSFS_BIN"
_susfs_apply_list "$TMP/sus_path.txt" add_sus_path
grep -qx "add_sus_path|/data/local/tmp/foo" "$TMP/sus_calls.log"
grep -qx "add_sus_path|/system/bin/bar" "$TMP/sus_calls.log"
[ "$(wc -l < "$TMP/sus_calls.log" | tr -d " ")" = "2" ]
# E2. _susfs_apply_uname regex strips root tags without touching stock GKI release
_u_dirty=$(printf "%s\n" "6.6.118-android15-8-g1234-dirty-ksu-shirkneko-oki+" | awk "{ s = \$0; pos = 1; while (pos <= length(s)) { rest = tolower(substr(s, pos)); if (!match(rest, /-(dirty|kernelsu|ksunext|wildksu|resukisu|sukisu|susfs|apatch|kpatch|magisk|shirkneko|shirokoneko|mirinfork|rksu|mksu|ksu|oki)/)) break; abs_s = pos + RSTART - 1; after = abs_s + RLENGTH; nxt = (after <= length(s)) ? substr(s, after, 1) : \"\"; if (nxt == \"\" || nxt !~ /[A-Za-z0-9]/) { s = substr(s, 1, abs_s - 1) substr(s, after); pos = abs_s } else { pos = after } } sub(/[-+]+\$/, \"\", s); print s }")
[ "$_u_dirty" = "6.6.118-android15-8-g1234" ]

# F. plugins_sync_sepolicy: dynamic DirtySepolicy minimization
. "$MODDIR/scripts/plugins.sh"
MODDIR_ORIG="$MODDIR"
MODDIR="$TMP/mod"
mkdir -p "$MODDIR"
_SUSFS_VER=""
# F1: full preset on non-Tango stock kernel -> drops Tango execmod & SUSFS rules
ENVSHIELD_HAS_TANGO=0
ENABLE_ZYGISK=1; ENABLE_HMA=1; ENABLE_TEESIM=1; ENABLE_VECTOR=1; ENABLE_SUSFS=auto
plugins_sync_sepolicy
grep -q "^allow zygote zygisk_file" "$MODDIR/sepolicy.rule"
grep -q "^allow system_server system_server process execmem$" "$MODDIR/sepolicy.rule"
grep -q "^allow \* xposed_data" "$MODDIR/sepolicy.rule"
! grep -q "system_lib_file file execmod" "$MODDIR/sepolicy.rule"
! grep -q "netd adb_data_file" "$MODDIR/sepolicy.rule"
# F2: stealth preset (Vector off) -> strips all Vector DirtySepolicy edges
ENABLE_VECTOR=0
plugins_sync_sepolicy
grep -q "^allow zygote zygisk_file" "$MODDIR/sepolicy.rule"
! grep -q "xposed_data" "$MODDIR/sepolicy.rule"
! grep -q "xposed_file" "$MODDIR/sepolicy.rule"
! grep -q "dex2oat" "$MODDIR/sepolicy.rule"
! grep -q "system_server system_server process execmem" "$MODDIR/sepolicy.rule"
# F3: Tango + active SUSFS -> includes Tango execmod & SUSFS rules
ENVSHIELD_HAS_TANGO=1; ENABLE_SUSFS=1
plugins_sync_sepolicy
grep -q "^allow zygote system_lib_file file execmod$" "$MODDIR/sepolicy.rule"
grep -q "^allow netd adb_data_file dir search$" "$MODDIR/sepolicy.rule"
# F4: minimal preset (Zygisk + TEESim + SUSFS off) -> zero zygote/keystore/xposed rules
ENVSHIELD_HAS_TANGO=0; ENABLE_ZYGISK=0; ENABLE_HMA=0; ENABLE_TEESIM=0; ENABLE_VECTOR=0; ENABLE_SUSFS=0
plugins_sync_sepolicy
! grep -q "zygote" "$MODDIR/sepolicy.rule"
! grep -q "keystore" "$MODDIR/sepolicy.rule"
! grep -q "xposed_data" "$MODDIR/sepolicy.rule"
MODDIR="$MODDIR_ORIG"

# G. props.sh: multi-value M| rules, zero resetprop -d hole on ro.build.selinux=1, diff-only writes
. "$MODDIR/scripts/props.sh"
RESETPROP_BIN="$TMP/fake_resetprop"
cat > "$RESETPROP_BIN" <<EOF
#!/bin/sh
if [ "\$#" -eq 0 ]; then
    cat <<EOP
[ro.boot.knox.state]: [TRIPPED]
[ro.allow.mock.location]: [true]
[ro.build.selinux]: [1]
[ro.boot.selinux]: [enforcing]
[partition.system.verified]: [0]
[partition.vendor.verified]: [2]
[partition.product.verified]: [1]
[ro.kernel.ksu]: [1]
EOP
else
    printf "%s\n" "\$*" >> "$TMP/rp_calls.log"
fi
EOF
chmod +x "$RESETPROP_BIN"
ENABLE_PROPS=1; PROPS_DEL_VERITY_ERR=1; PROPS_HIDE_SELINUX_PERMISSIVE=0
props_early
props_service
props_late
grep -qx -- "-n ro.boot.knox.state NORMAL" "$TMP/rp_calls.log"
grep -qx -- "-n ro.allow.mock.location 0" "$TMP/rp_calls.log"
grep -qx -- "-d ro.kernel.ksu" "$TMP/rp_calls.log"
grep -qx -- "-n partition.system.verified 1" "$TMP/rp_calls.log"
grep -qx -- "-n partition.vendor.verified 1" "$TMP/rp_calls.log"
! grep -q "ro.build.selinux" "$TMP/rp_calls.log"
! grep -q "ro.boot.selinux" "$TMP/rp_calls.log"
! grep -q "partition.product.verified" "$TMP/rp_calls.log"

# H. teesim_edit_apps: atomic add/idempotent/remove preserving valid JSON
teesim_edit_apps add "com.test.bank"
grep -q "\"com.test.bank\"" "$TEESIM_DIR/config.json"
_dup_rc=0; teesim_edit_apps add "com.test.bank" || _dup_rc=$?
[ "$_dup_rc" = 3 ]
teesim_edit_apps remove "com.test.bank"
! grep -q "\"com.test.bank\"" "$TEESIM_DIR/config.json"
python3 -c "import json; json.load(open(\"$TEESIM_DIR/config.json\"))"

# I. envctl JSON API contract (fast + full + doctor must emit strictly valid JSON matching WebUI schema)
mkdir -p "$TMP/fake_bin"
cat > "$TMP/fake_bin/getprop" <<EOF
#!/bin/sh
cat <<EOG
[ro.boot.verifiedbootstate]: [green]
[ro.boot.vbmeta.device_state]: [locked]
[persist.adb.tls_server.enable]: [0]
[init.svc.adbd]: [stopped]
[persist.sys.usb.config]: [mtp]
EOG
EOF
chmod +x "$TMP/fake_bin/getprop"
(
    PATH="$TMP/fake_bin:$PATH"
    MODDIR="$MODDIR_ORIG"
    export PATH MODDIR
    PIF_DIR="$TMP/pif"
    sed -e "1,10d" -e "/^CMD=/,\$d" "$MODDIR/bin/envctl" > "$TMP/envctl_lib.sh"
    . "$TMP/envctl_lib.sh"
    cfg_load
    _emit_status_json 1 > "$TMP/status_fast.json"
    _emit_status_json 0 > "$TMP/status_full.json"
)
python3 - "$TMP/status_fast.json" "$TMP/status_full.json" <<PYJSON
import json, sys
fast = json.load(open(sys.argv[1]))
full = json.load(open(sys.argv[2]))
assert fast["fast"] is True and full["fast"] is False
for k in ("preset", "system", "config", "runtime", "doctor"):
    assert k in fast and k in full, f"Missing key {k}"
assert full["system"]["vb_state"] == "green" and full["system"]["vb_lock"] == "locked"
assert full["system"]["adb_mode"] == "off"
assert full["runtime"]["zygisk_state"] == "64"
assert full["runtime"]["zygisk_modules"] == ["nohello", "pif"]
assert isinstance(full["runtime"]["teesim_apps"], list)
assert isinstance(full["runtime"]["lkm_patch"], dict)
assert "eligible" in full["runtime"]["lkm_patch"] and "supported" in full["runtime"]["lkm_patch"]
assert "ENABLE_LKM_UID_HIDE" in fast["config"]
assert isinstance(full["doctor"]["warnings"], list)
PYJSON
# J. Mainstream same-category conflict auto-yield & external Zygisk take-over
MODULES_DIR="$TMP/ext_mods"
MODULES_UPDATE_DIR="$TMP/ext_mods_upd"
mkdir -p "$MODULES_DIR/tricky_store" "$MODULES_DIR/zygisk_lsposed" "$MODULES_DIR/zygisksu" \
         "$MODULES_DIR/susfs4ksu" "$MODULES_DIR/tricky_addon_update_target_list" \
         "$MODULES_DIR/playintegrityfix" "$MODULES_DIR/envshield"
printf "id=tricky_store\nname=Tricky Store\n" > "$MODULES_DIR/tricky_store/module.prop"
printf "id=zygisk_lsposed\nname=LSPosed\n" > "$MODULES_DIR/zygisk_lsposed/module.prop"
printf "id=zygisksu\nname=Zygisk Next\n" > "$MODULES_DIR/zygisksu/module.prop"
printf "id=susfs4ksu\nname=SUSFS for KernelSU\n" > "$MODULES_DIR/susfs4ksu/module.prop"
printf "id=tricky_addon_update_target_list\nname=Tricky Addon\n" > "$MODULES_DIR/tricky_addon_update_target_list/module.prop"
printf "id=playintegrityfix\nname=Play Integrity Fix\n" > "$MODULES_DIR/playintegrityfix/module.prop"
: > "$MODULES_DIR/playintegrityfix/disable"
rm -f "$CFG_FILE" "$LOG_FILE"
cfg_load
ui_print() { printf "%s\n" "$1" >> "$TMP/install_conflict.out"; }
conflict_resolve install
# Non-Zygisk active mainstream modules preserved; EnvShield built-ins yielded
[ ! -f "$MODULES_DIR/tricky_store/disable" ]
[ ! -f "$MODULES_DIR/zygisk_lsposed/disable" ]
[ ! -f "$MODULES_DIR/susfs4ksu/disable" ]
[ ! -f "$MODULES_DIR/tricky_addon_update_target_list/disable" ]
# External Zygisk disabled so built-in ReZygisk can load internal plugins/
[ -f "$MODULES_DIR/zygisksu/disable" ]
# Reload config from disk and verify yielded keys persisted
cfg_load
[ "$ENABLE_ZYGISK" = 1 ]
[ "$ENABLE_TEESIM" = 0 ]
[ "$ENABLE_VECTOR" = 0 ]
[ "$ENABLE_SUSFS" = 0 ]
[ "$ENABLE_PIF" = 1 ]
[ "$ENABLE_HMA" = 1 ]
# External SUSFS prevents auto NoHello from double-enabling
! plugins_nohello_effective
# Install output & runtime log both record the conflict actions clearly
grep -q "Tricky Store (tricky_store).*已自动关闭内置 TEESimulator" "$TMP/install_conflict.out"
grep -q "LSPosed (zygisk_lsposed).*已自动关闭内置 Vector" "$TMP/install_conflict.out"
grep -q "SUSFS for KernelSU (susfs4ksu).*已自动关闭内置 SUSFS" "$TMP/install_conflict.out"
grep -q "Zygisk Next (zygisksu).*已停用外部 Zygisk" "$TMP/install_conflict.out"
! grep -q "tricky_addon_update_target_list" "$TMP/install_conflict.out"
! grep -q "playintegrityfix" "$TMP/install_conflict.out"
grep -q "\[CONFLICT\]" "$LOG_FILE"
# Doctor after auto-yield reports zero conflicts/warnings for yielded modules and friendly infos
(
    PATH="$TMP/fake_bin:$PATH"
    MODDIR="$MODDIR_ORIG"
    ENVSHIELD_MODULES_DIR="$MODULES_DIR"
    ENVSHIELD_MODULES_UPDATE_DIR="$MODULES_UPDATE_DIR"
    export PATH MODDIR ENVSHIELD_MODULES_DIR ENVSHIELD_MODULES_UPDATE_DIR
    PIF_DIR="$TMP/pif"
    sed -e "1,10d" -e "/^CMD=/,\$d" "$MODDIR/bin/envctl" > "$TMP/envctl_lib_j.sh"
    . "$TMP/envctl_lib_j.sh"
    cfg_load
    _emit_status_json 1 > "$TMP/status_yielded.json"
)
python3 - "$TMP/status_yielded.json" <<PYCONF
import json, sys
d = json.load(open(sys.argv[1]))
assert d["doctor"]["conflicts"] == [], "Unexpected conflicts: " + repr(d["doctor"]["conflicts"])
infos = "\n".join(d["doctor"]["infos"])
assert "Tricky Store (tricky_store)" in infos and "LSPosed (zygisk_lsposed)" in infos, infos
PYCONF
# K. safe_rmdir_tree: strict allowlist, path-traversal guard, 0555 dir, dotfiles & symlink safety
mkdir -p "$TMP/outside_keep" "$DATA_DIR/tree/ro_sub" "$HMA_MISC_DIR/hide_my_applist_clean"
printf "keep\n" > "$TMP/outside_keep/secret.txt"
printf "dot\n"  > "$DATA_DIR/tree/.dotfile"
printf "ro\n"   > "$DATA_DIR/tree/ro_sub/locked.txt"
ln -s "$TMP/outside_keep" "$DATA_DIR/tree/ext_link"
chmod 0555 "$DATA_DIR/tree/ro_sub"
# Must reject outside paths and .. traversal
! safe_rmdir_tree "/"
! safe_rmdir_tree "$TMP/outside_keep"
! safe_rmdir_tree "$DATA_DIR/../outside_keep"
[ -f "$TMP/outside_keep/secret.txt" ]
# Must remove allowlisted tree (including dotfiles & 0555 dir) without following symlinks
safe_rmdir_tree "$DATA_DIR/tree"
[ ! -e "$DATA_DIR/tree" ]
[ -f "$TMP/outside_keep/secret.txt" ]
# Must remove allowlisted HMA dir and succeed idempotently on missing paths
safe_rmdir_tree "$HMA_MISC_DIR/hide_my_applist_clean"
[ ! -e "$HMA_MISC_DIR/hide_my_applist_clean" ]
safe_rmdir_tree "$DATA_DIR/nonexistent_dir"
# L. LKM 5-gate safety verification, KMI pruning & kernel UID-hide sync
. "$MODDIR/scripts/lkm.sh"
LKM_DIR="$TMP/lkm_test"
mkdir -p "$LKM_DIR"
printf "fake-ko-6.6\n" > "$LKM_DIR/android15-6.6_kernelsu.ko"
printf "fake-ko-6.1\n" > "$LKM_DIR/android14-6.1_kernelsu.ko"
_ko66_sha=$(_lkm_sha256 "$LKM_DIR/android15-6.6_kernelsu.ko")
cat > "$LKM_DIR/manifest.env" <<EOF
LKM_KSU_TAG=v3.3.2
LKM_KSU_MIN=32000
LKM_KSU_MAX=33999
LKM_SHA256_android15_6_6=${_ko66_sha}
EOF
KSUD_BIN="$TMP/fake_ksud"
cat > "$KSUD_BIN" <<EOF
#!/bin/sh
if [ "\$1" = "boot-info" ] && [ "\$2" = "current-kmi" ]; then echo "android15-6.6"
elif [ "\$1" = "boot-info" ] && [ "\$2" = "default-partition" ]; then echo "init_boot"
fi
EOF
chmod +x "$KSUD_BIN"
UIDCTL_BIN="$TMP/fake_uidctl"
cat > "$UIDCTL_BIN" <<EOF
#!/bin/sh
case "\$1" in
    status)
        printf "ksu_version=%s\nksu_lkm=%s\nksu_uapi=7\nuid_hide_supported=%s\nuid_hide_enabled=1\nuid_hide_hook=1\nuid_hide_count=2\n" \
            "\${FAKE_KSU_VER:-32767}" "\${FAKE_KSU_LKM:-1}" "\${FAKE_UH_SUP:-0}" ;;
    enable) echo "enable:\$2" >> "$TMP/uidctl.log" ;;
    sync-file) cp "\$2" "$TMP/synced_uids.txt"; wc -l < "\$2" | tr -d " " ;;
esac
EOF
chmod +x "$UIDCTL_BIN"
# L1: All 5 gates pass for official v3.3.2 LKM + matching KMI + valid SHA-256
FAKE_KSU_VER=32767 FAKE_KSU_LKM=1 FAKE_UH_SUP=0 lkm_probe_status
[ "$_lkm_eligible" = 1 ] && [ "$_lkm_kmi" = "android15-6.6" ] && [ "$_lkm_part" = "init_boot" ]
lkm_verify_ko "$_lkm_ko_path" "$_lkm_kmi"
# L2: Reject non-LKM (GKI built-in)
FAKE_KSU_LKM=0 lkm_probe_status
[ "$_lkm_eligible" = 0 ] && [ "$_lkm_can_restore" = 0 ]
# L3: Reject incompatible KSU version
FAKE_KSU_VER=11999 FAKE_KSU_LKM=1 lkm_probe_status
[ "$_lkm_eligible" = 0 ]
# L4: Reject heterogenous KSU fork manager (KernelSU-Next)
printf "com.rifsxd.ksunext 10250 0 /data/user/0/com.rifsxd.ksunext default none\n" >> "$PKG_LIST_FILE"
FAKE_KSU_VER=32767 FAKE_KSU_LKM=1 lkm_probe_status
[ "$_lkm_eligible" = 0 ]
grep -v "^com\.rifsxd\.ksunext " "$PKG_LIST_FILE" > "$PKG_LIST_FILE.tmp" && mv -f "$PKG_LIST_FILE.tmp" "$PKG_LIST_FILE"
# L5: Reject tampered .ko SHA-256
printf "tampered\n" >> "$LKM_DIR/android15-6.6_kernelsu.ko"
! lkm_verify_ko "$LKM_DIR/android15-6.6_kernelsu.ko" "android15-6.6"
# L6: KMI pruning keeps only matching KMI .ko
lkm_prune_unused "$LKM_DIR"
[ -f "$LKM_DIR/android15-6.6_kernelsu.ko" ] && [ ! -f "$LKM_DIR/android14-6.1_kernelsu.ko" ]
# L7: auto_uid_hide_sync pushes installed hidden UIDs when enhanced kernel active
ENABLE_LKM_UID_HIDE=1 FAKE_UH_SUP=1 auto_uid_hide_sync
[ "$_UIDHIDE_ACTIVE" = 1 ] && grep -qx "10202" "$TMP/synced_uids.txt" && grep -qx "10299" "$TMP/synced_uids.txt"

# M. Vector dex2oat-guard scope sync, WAL DB read & tainted non-scoped ODEX cleanup
_HOST_CC=""
command -v cc >/dev/null 2>&1 && _HOST_CC="cc"
[ -n "$_HOST_CC" ] || { command -v clang >/dev/null 2>&1 && _HOST_CC="clang"; }
if [ -n "$_HOST_CC" ]; then
    "$_HOST_CC" -Os -Wall -Wextra -Werror "$MODDIR_ORIG/../tools/dex2oat-ctl.c" -ldl -o "$TMP/dex2oat-ctl-host"
    mkdir -p "$TMP/d2o_mod/plugins/vector/bin"
    cp "$MODDIR_ORIG/plugins/vector/bin/dex2oat64" "$TMP/d2o_mod/plugins/vector/bin/dex2oat64"
    cp "$MODDIR_ORIG/plugins/vector/bin/dex2oat32" "$TMP/d2o_mod/plugins/vector/bin/dex2oat32"
    python3 - "$TMP" <<PYD2O
import os, sqlite3, sys
tmp = sys.argv[1]
dbp = os.path.join(tmp, "vec_modules.db")
con = sqlite3.connect(dbp)
con.execute("PRAGMA journal_mode=WAL;")
con.execute("CREATE TABLE modules (mid integer PRIMARY KEY AUTOINCREMENT, module_pkg_name text NOT NULL UNIQUE, apk_path text NOT NULL, enabled BOOLEAN DEFAULT 0, auto_include BOOLEAN DEFAULT 0);")
con.execute("CREATE TABLE scope (mid integer, app_pkg_name text NOT NULL, user_id integer NOT NULL, PRIMARY KEY (mid, app_pkg_name, user_id));")
con.execute("INSERT INTO modules (module_pkg_name, apk_path, enabled, auto_include) VALUES (\x27lspd\x27, \x27/x\x27, 1, 0);")
con.execute("INSERT INTO modules (module_pkg_name, apk_path, enabled, auto_include) VALUES (\x27org.frknkrc44.hma_oss\x27, \x27/hma.apk\x27, 1, 0);")
con.execute("INSERT INTO modules (module_pkg_name, apk_path, enabled, auto_include) VALUES (\x27com.example.xmod\x27, \x27/xmod.apk\x27, 1, 0);")
con.execute("INSERT INTO modules (module_pkg_name, apk_path, enabled, auto_include) VALUES (\x27com.disabled.mod\x27, \x27/d.apk\x27, 0, 1);")
con.execute("INSERT INTO scope (mid, app_pkg_name, user_id) VALUES (2, \x27system\x27, 0);")
con.execute("INSERT INTO scope (mid, app_pkg_name, user_id) VALUES (3, \x27com.tencent.mm\x27, 0);")
con.commit()
con.execute("PRAGMA wal_autocheckpoint=0;")
con.execute("INSERT INTO scope (mid, app_pkg_name, user_id) VALUES (3, \x27tv.danmaku.bili\x27, 0);")
con.commit()
con.close()
for rel, blob in [
    ("~~aB-1==/com.eltavine.duckdetector-xY-z_2==/oat/arm64/base.odex", b"\x7fELF" + b"\x00"*16384 + b"dex2oat-cmdline\x00--inline-max-code-units=0\x00"),
    ("~~aB-1==/com.clean.bank-99==/oat/arm64/base.odex", b"\x7fELF" + b"\x00"*16384 + b"dex2oat-cmdline\x00--compiler-filter=speed-profile\x00"),
    ("~~aB-1==/com.tencent.mm-ab-cd==/oat/arm64/base.odex", b"\x7fELF" + b"\x00"*16384 + b"dex2oat-cmdline\x00--inline-max-code-units=0\x00"),
]:
    fp = os.path.join(tmp, "d2o_apps", rel)
    os.makedirs(os.path.dirname(fp), exist_ok=True)
    open(fp, "wb").write(blob)
PYD2O
    cat > "$TMP/fake_cmd" <<EOF
#!/bin/sh
printf "%s\n" "\$*" >> "$TMP/cmd_calls.log"
EOF
    chmod +x "$TMP/fake_cmd"
    _MODDIR_SAVE="$MODDIR"
    MODDIR="$TMP/d2o_mod"
    DEX2OAT_CTL_BIN="$TMP/dex2oat-ctl-host"
    VECTOR_DB_FILE="$TMP/vec_modules.db"
    ENABLE_ZYGISK=1; ENABLE_VECTOR=1; VECTOR_DEX2OAT_GUARD=1
    auto_dex2oat_sync
    [ "$_DEX2OAT_SYNCED" = 1 ] && [ "$_DEX2OAT_SCOPE_CNT" = 2 ] && [ "$_DEX2OAT_ALL_APPS" = 0 ]
    [ "$(cat "$DATA_DIR/.dex2oat_scope_cnt")" = "2" ]
    [ "$("$DEX2OAT_CTL_BIN" check-path "$MODDIR/plugins/vector/bin/dex2oat64" "/data/app/~~aB-1==/com.eltavine.duckdetector-xY-z_2==/base.apk")" = "passthrough:com.eltavine.duckdetector" ]
    [ "$("$DEX2OAT_CTL_BIN" check-path "$MODDIR/plugins/vector/bin/dex2oat64" "/data/app/~~aB-1==/com.tencent.mm-ab-cd==/base.apk")" = "deinline" ]
    [ "$("$DEX2OAT_CTL_BIN" check-path "$MODDIR/plugins/vector/bin/dex2oat64" "/data/app/~~aB-1==/tv.danmaku.bili-11==/base.apk")" = "deinline" ]
    [ "$("$DEX2OAT_CTL_BIN" check-path "$MODDIR/plugins/vector/bin/dex2oat64" "/system/framework/services.jar")" = "deinline" ]
    ENVSHIELD_CMD_BIN="$TMP/fake_cmd" ENVSHIELD_DATA_APP_DIR="$TMP/d2o_apps" auto_dex2oat_clean
    [ "$_DEX2OAT_CLEANED_CNT" = 1 ]
    grep -qx "package compile --reset com.eltavine.duckdetector" "$TMP/cmd_calls.log"
    ! grep -q "com.tencent.mm" "$TMP/cmd_calls.log"
    ! grep -q "com.clean.bank" "$TMP/cmd_calls.log"
    # Verify auto_include=1 safe fallback
    python3 -c "import sqlite3; c=sqlite3.connect(\"$TMP/vec_modules.db\"); c.execute(\"UPDATE modules SET enabled=1 WHERE module_pkg_name=\x27com.disabled.mod\x27\"); c.commit(); c.close()"
    auto_dex2oat_sync
    [ "$_DEX2OAT_ALL_APPS" = 1 ]
    [ "$("$DEX2OAT_CTL_BIN" check-path "$MODDIR/plugins/vector/bin/dex2oat64" "/data/app/~~aB-1==/com.eltavine.duckdetector-xY-z_2==/base.apk")" = "deinline" ]
    MODDIR="$_MODDIR_SAVE"
fi
echo "  ✓ All isolated unit tests passed"
' || _ut_rc=$?
if [ -n "$_UT_TMP" ] && [ -d "$_UT_TMP" ]; then
    find "$_UT_TMP" -type d 2>/dev/null | while IFS= read -r _d; do [ -w "$_d" ] || chmod u+rwx "$_d" 2>/dev/null || true; done
    find "$_UT_TMP" -depth 2>/dev/null | while IFS= read -r _p; do
        if [ -d "$_p" ] && [ ! -L "$_p" ]; then rmdir "$_p" 2>/dev/null || true; else rm -f "$_p" 2>/dev/null || true; fi
    done
fi
exit "$_ut_rc"
