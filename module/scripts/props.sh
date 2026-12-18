#!/system/bin/sh
# EnvShield — Unified OEM-Safe Property Hardening Engine (Single-Pass Diff)
# Reads the property table once per stage via awk and invokes `resetprop -n/-d`
# ONLY on properties that actually exist and differ (OEM-safe, minimal forks).

_rp_apply_batch() {
    # $1 = newline-separated rules:
    #   D|key|target       (diff: set key=target if key exists & non-empty & != target)
    #   M|key|old|new      (match: set key=new if key == old)
    #   X|key              (delete: delete key if key exists & non-empty)
    #   P|regex|target     (pattern: set matching key=target if non-empty & != target)
    [ -n "$RESETPROP_BIN" ] || return 0

    "$RESETPROP_BIN" 2>/dev/null | _RP_RULES=$1 awk '
        BEGIN {
            n = split(ENVIRON["_RP_RULES"], rlines, "\n")
            pcnt = 0
            for (i = 1; i <= n; i++) {
                if (rlines[i] == "") continue
                m = split(rlines[i], f, "|")
                op = f[1]
                if (op == "D")      diff_t[f[2]] = f[3]
                else if (op == "M") { match_k[f[2]] = 1; match_n[f[2] SUBSEP f[3]] = f[4] }
                else if (op == "X") del_k[f[2]] = 1
                else if (op == "P") { pcnt++; pat_r[pcnt] = f[2]; pat_t[pcnt] = f[3] }
            }
        }
        {
            sep = index($0, "]: [")
            if (sep <= 2 || substr($0, 1, 1) != "[" || substr($0, length($0), 1) != "]") next
            k = substr($0, 2, sep - 2)
            v = substr($0, sep + 4, length($0) - sep - 4)
            if (v == "") next

            if (k in del_k) {
                print "X|" k "|"
                next
            }
            if (k in match_k) {
                if ((k SUBSEP v) in match_n) print "S|" k "|" match_n[k SUBSEP v]
                next
            }
            if (k in diff_t) {
                if (v != diff_t[k]) print "S|" k "|" diff_t[k]
                next
            }
            for (i = 1; i <= pcnt; i++) {
                if (k ~ pat_r[i]) {
                    if (v != pat_t[i]) print "S|" k "|" pat_t[i]
                    break
                }
            }
        }
    ' | while IFS='|' read -r _op _k _v; do
        case "$_op" in
            S) "$RESETPROP_BIN" -n "$_k" "$_v" >/dev/null 2>&1 || true ;;
            X) "$RESETPROP_BIN" -d "$_k" >/dev/null 2>&1 || true ;;
        esac
    done
}

# Stage 1: post-fs-data (safe before init finishes boot)
props_early() {
    [ "$ENABLE_PROPS" = 1 ] && [ -n "$RESETPROP_BIN" ] || return 0

    _r="D|ro.boot.warranty_bit|0
D|ro.warranty_bit|0
D|ro.vendor.boot.warranty_bit|0
D|ro.vendor.warranty_bit|0
M|ro.boot.knox.state|TRIPPED|NORMAL
M|ro.boot.knox.state|0x1|0x0
M|ro.boot.knox.state|1|0
M|ro.boot.secureboot|0|1
D|ro.boot.realmebootstate|green
D|ro.is_ever_orange|0
D|ro.debuggable|0
D|ro.force.debuggable|0
D|ro.secure|1
D|ro.adb.secure|1
D|ro.build.tags|release-keys
D|ro.build.keys|release-keys
D|ro.build.type|user
M|service.adb.root|1|0
M|persist.sys.test_harness|1|0
M|ro.allow.mock.location|1|0
M|ro.allow.mock.location|true|0
P|^ro\..*\.build\.tags$|release-keys
P|^ro\..*\.build\.type$|user"

    if [ "$PROPS_DEL_VERITY_ERR" = 1 ]; then
        _r="${_r}
X|ro.boot.verifiedbooterror
X|ro.boot.verifyerrorpart
X|ro.kernel.ksu
X|ro.ksu.version
X|ro.kernel.kpatch
X|ro.apatch.version
X|ro.kernel.apatch
X|ro.magisk.hide"
    fi

    _rp_apply_batch "$_r"
    log_msg PROPS "early properties hardened"
}

# Stage 2: service (recovery mode & SELinux presentation)
props_service() {
    [ "$ENABLE_PROPS" = 1 ] && [ -n "$RESETPROP_BIN" ] || return 0

    _r="M|ro.boot.mode|recovery|unknown
M|ro.bootmode|recovery|unknown
M|vendor.boot.mode|recovery|unknown
D|ro.boot.selinux|enforcing
M|ro.build.selinux|0|1"

    _rp_apply_batch "$_r"

    if [ "$PROPS_HIDE_SELINUX_PERMISSIVE" = 1 ] && [ -r /sys/fs/selinux/enforce ]; then
        _enf=""
        read_val _enf /sys/fs/selinux/enforce || true
        if [ "$_enf" = "0" ]; then
            chmod 0640 /sys/fs/selinux/enforce 2>/dev/null || true
            chmod 0440 /sys/fs/selinux/policy 2>/dev/null || true
        fi
    fi

    # Universal kernel pointer & dmesg privacy hygiene (restores AOSP defaults on weakened kernels)
    if [ -w /proc/sys/kernel/kptr_restrict ]; then
        _kp=0
        read_int _kp /proc/sys/kernel/kptr_restrict || _kp=0
        [ "$_kp" -lt 2 ] && printf '2\n' > /proc/sys/kernel/kptr_restrict 2>/dev/null || true
    fi
    if [ -w /proc/sys/kernel/dmesg_restrict ]; then
        _dm=0
        read_int _dm /proc/sys/kernel/dmesg_restrict || _dm=0
        [ "$_dm" -lt 1 ] && printf '1\n' > /proc/sys/kernel/dmesg_restrict 2>/dev/null || true
    fi
}

# Stage 3: boot-completed (deferred after boot_completed to protect Xiaomi/Oppo/OnePlus/Realme HALs)
props_late() {
    [ "$ENABLE_PROPS" = 1 ] && [ -n "$RESETPROP_BIN" ] || return 0

    _r="D|ro.secureboot.lockstate|locked
D|ro.boot.flash.locked|1
D|vendor.boot.flash.locked|1
D|ro.boot.realme.lockstate|1
D|ro.boot.vbmeta.device_state|locked
D|vendor.boot.vbmeta.device_state|locked
D|ro.boot.verifiedbootstate|green
D|vendor.boot.verifiedbootstate|green
D|ro.boot.veritymode|enforcing
D|vendor.boot.veritymode|enforcing
D|ro.boot.veritymode.managed|yes
D|ro.boot.vbmeta.invalidate_on_error|yes
M|partition.system.verified|0|1
M|partition.system.verified|2|1
M|partition.vendor.verified|0|1
M|partition.vendor.verified|2|1
M|partition.product.verified|0|1
M|partition.product.verified|2|1
M|partition.system_ext.verified|0|1
M|partition.system_ext.verified|2|1
M|partition.odm.verified|0|1
M|partition.odm.verified|2|1
D|sys.oem_unlock_allowed|0"

    # Normalize custom ROM PropImitationHooks when PIF is active
    if [ "$ENABLE_PIF" = 1 ]; then
        _r="${_r}
D|persist.sys.pihooks.disable.gms|true
D|persist.sys.pihooks.disable.gms_props|true
D|persist.sys.pihooks.disable.gms_key_attestation_block|true
D|persist.sys.entryhooks_enabled|false
D|persist.sys.spoof.gms|false
D|persist.sys.pixelprops.gms|false
D|persist.sys.pixelprops.gapps|false
D|persist.sys.pixelprops.google|false
D|persist.sys.pixelprops.pi|false
D|persist.sys.pp.gms|false
D|persist.sys.pp.finsky|false"
    fi

    _rp_apply_batch "$_r"

    # Apply user-supplied VerifiedBootHash (64-hex SHA-256) if present, never fabricates fake hashes
    _bh=""
    for _bf in "$DATA_DIR/boot_hash.txt" /data/adb/VerifiedBootHash/VerifiedBootHash.txt; do
        if [ -s "$_bf" ]; then
            _raw=$(tr -dc '0-9a-fA-F' < "$_bf" 2>/dev/null | head -c 64 | tr 'A-F' 'a-f')
            if [ "${#_raw}" -eq 64 ]; then
                _bh="$_raw"
                break
            fi
        fi
    done
    if [ -n "$_bh" ]; then
        _cur_bh=$(getprop ro.boot.vbmeta.digest 2>/dev/null || true)
        if [ "$_cur_bh" != "$_bh" ]; then
            "$RESETPROP_BIN" -n ro.boot.vbmeta.digest "$_bh" >/dev/null 2>&1 || true
            log_msg PROPS "applied VerifiedBootHash to ro.boot.vbmeta.digest"
        fi
    fi

    log_msg PROPS "late verified-boot properties hardened"
}
