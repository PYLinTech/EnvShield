#!/system/bin/sh
# EnvShield — Auto-Adaptive SUSFS Kernel Controller (v1.5.x & v2.0+ Compatible)
# Zero-overhead no-op on stock GKI kernels; full VFS/mount/uname/AVC hiding on SUSFS kernels.

_SUSFS_VER=""
_SUSFS_PROBED=0

susfs_probe() {
    [ "$_SUSFS_PROBED" = 1 ] && { [ -n "$_SUSFS_VER" ]; return; }
    _SUSFS_PROBED=1
    _SUSFS_VER=""
    [ "$ENABLE_SUSFS" = 0 ] && return 1
    [ -x "$SUSFS_BIN" ] || return 1

    _ver=""
    IFS= read -r _ver <<EOF
$("$SUSFS_BIN" show version 2>/dev/null)
EOF
    _ver=${_ver%"$_CR"}
    case "$_ver" in
        v[0-9]*|[0-9]*.[0-9]*)
            _SUSFS_VER=$_ver
            return 0 ;;
    esac
    return 1
}

_susfs_apply_list() {
    _file=$1
    _cmd=$2
    _extra=${3:-}
    [ -r "$_file" ] || return 0
    while IFS= read -r _line || [ -n "$_line" ]; do
        _line=${_line%"$_CR"}
        _line=${_line%%#*}
        _line=${_line#"${_line%%[! 	]*}"}
        _line=${_line%"${_line##*[! 	]}"}
        [ -n "$_line" ] || continue
        if [ -n "$_extra" ]; then
            "$SUSFS_BIN" "$_cmd" "$_line" "$_extra" >/dev/null 2>&1 || true
        else
            "$SUSFS_BIN" "$_cmd" "$_line" >/dev/null 2>&1 || true
        fi
    done < "$_file"
}

_susfs_apply_umount_list() {
    _file=$1
    [ -r "$_file" ] || return 0
    _use_ksud=0
    if [ -r "$DATA_DIR/.susfs_features" ] && ! grep -q "CONFIG_KSU_SUSFS_TRY_UMOUNT" "$DATA_DIR/.susfs_features" 2>/dev/null; then
        [ -n "$KSUD_BIN" ] && _use_ksud=1
    fi
    while IFS= read -r _line || [ -n "$_line" ]; do
        _line=${_line%"$_CR"}
        _line=${_line%%#*}
        _line=${_line#"${_line%%[! 	]*}"}
        _line=${_line%"${_line##*[! 	]}"}
        [ -n "$_line" ] || continue
        if [ "$_use_ksud" = 1 ]; then
            "$KSUD_BIN" kernel umount add "$_line" --flags 2 >/dev/null 2>&1 || true
        else
            "$SUSFS_BIN" add_try_umount "$_line" 1 >/dev/null 2>&1 || {
                [ -n "$KSUD_BIN" ] && "$KSUD_BIN" kernel umount add "$_line" --flags 2 >/dev/null 2>&1 || true
            }
        fi
    done < "$_file"
}

_susfs_spoof_cmdline() {
    [ "$SUSFS_SPOOF_CMDLINE" = 1 ] || return 0
    _src=""
    if [ -s /proc/bootconfig ]; then
        _src=/proc/bootconfig
    elif [ -s /proc/cmdline ]; then
        _src=/proc/cmdline
    else
        return 0
    fi
    _out="$DATA_DIR/.susfs_cmdline"
    sed -e 's/androidboot\.verifiedbootstate=orange/androidboot.verifiedbootstate=green/g' \
        -e 's/androidboot\.verifiedbootstate=yellow/androidboot.verifiedbootstate=green/g' \
        -e 's/androidboot\.verifiedbootstate=red/androidboot.verifiedbootstate=green/g' \
        -e 's/androidboot\.verifiedbootstate = "orange"/androidboot.verifiedbootstate = "green"/g' \
        -e 's/androidboot\.verifiedbootstate = "yellow"/androidboot.verifiedbootstate = "green"/g' \
        -e 's/androidboot\.verifiedbootstate = "red"/androidboot.verifiedbootstate = "green"/g' \
        -e 's/androidboot\.vbmeta\.device_state=unlocked/androidboot.vbmeta.device_state=locked/g' \
        -e 's/androidboot\.vbmeta\.device_state = "unlocked"/androidboot.vbmeta.device_state = "locked"/g' \
        -e 's/androidboot\.flash\.locked=0/androidboot.flash.locked=1/g' \
        -e 's/androidboot\.flash\.locked = "0"/androidboot.flash.locked = "1"/g' \
        -e 's/androidboot\.veritymode=disabled/androidboot.veritymode=enforcing/g' \
        -e 's/androidboot\.veritymode=logging/androidboot.veritymode=enforcing/g' \
        -e 's/androidboot\.veritymode=eio/androidboot.veritymode=enforcing/g' \
        -e 's/androidboot\.veritymode = "disabled"/androidboot.veritymode = "enforcing"/g' \
        -e 's/androidboot\.veritymode = "logging"/androidboot.veritymode = "enforcing"/g' \
        -e 's/androidboot\.veritymode = "eio"/androidboot.veritymode = "enforcing"/g' \
        -e 's/androidboot\.selinux=permissive/androidboot.selinux=enforcing/g' \
        -e 's/androidboot\.selinux = "permissive"/androidboot.selinux = "enforcing"/g' \
        -e 's/androidboot\.enable_dm_verity=0/androidboot.enable_dm_verity=1/g' \
        -e 's/androidboot\.enable_dm_verity = "0"/androidboot.enable_dm_verity = "1"/g' \
        -e 's/androidboot\.secboot=disabled/androidboot.secboot=enabled/g' \
        -e 's/androidboot\.secboot = "disabled"/androidboot.secboot = "enabled"/g' \
        -e 's/androidboot\.warranty_bit=1/androidboot.warranty_bit=0/g' \
        -e 's/androidboot\.warranty_bit = "1"/androidboot.warranty_bit = "0"/g' \
        "$_src" > "$_out" 2>/dev/null || { rm -f "$_out"; return 0; }
    if ! cmp -s "$_src" "$_out" 2>/dev/null; then
        "$SUSFS_BIN" set_cmdline_or_bootconfig "$_out" >/dev/null 2>&1 || true
    else
        rm -f "$_out"
    fi
}

_susfs_apply_uname() {
    case "$SUSFS_SPOOF_UNAME" in
        1)
            "$SUSFS_BIN" set_uname "${SUSFS_UNAME_RELEASE:-default}" "${SUSFS_UNAME_VERSION:-default}" >/dev/null 2>&1 || true
            ;;
        auto)
            _rel=""
            read_val _rel /proc/sys/kernel/osrelease || return 0
            _clean=$(printf '%s\n' "$_rel" | awk '{
                s = $0
                pos = 1
                while (pos <= length(s)) {
                    rest = tolower(substr(s, pos))
                    if (!match(rest, /-(dirty|kernelsu|ksunext|wildksu|resukisu|sukisu|susfs|apatch|kpatch|magisk|shirkneko|shirokoneko|mirinfork|rksu|mksu|ksu|oki)/)) break
                    abs_s = pos + RSTART - 1
                    after = abs_s + RLENGTH
                    nxt = (after <= length(s)) ? substr(s, after, 1) : ""
                    if (nxt == "" || nxt !~ /[A-Za-z0-9]/) {
                        s = substr(s, 1, abs_s - 1) substr(s, after)
                        pos = abs_s
                    } else {
                        pos = after
                    }
                }
                sub(/[-+]+$/, "", s)
                print s
            }')
            if [ -n "$_clean" ] && [ "$_clean" != "$_rel" ]; then
                "$SUSFS_BIN" set_uname "$_clean" default >/dev/null 2>&1 || true
                log_msg SUSFS "sanitized uname release ($_rel -> $_clean)"
            fi
            ;;
    esac
}

susfs_post_fs_data() {
    rm -f "$DATA_DIR/.susfs_active" "$DATA_DIR/.susfs_features" "$DATA_DIR/.susfs_cmdline"
    if ! susfs_probe; then
        return 0
    fi

    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
    printf '%s\n' "$_SUSFS_VER" > "$DATA_DIR/.susfs_active"
    "$SUSFS_BIN" show enabled_features > "$DATA_DIR/.susfs_features" 2>/dev/null || true
    [ -d "$SUSFS_DIR" ] || mkdir -p "$SUSFS_DIR" 2>/dev/null || true

    # Silence SUSFS kernel dmesg trace by default
    "$SUSFS_BIN" enable_log 0 >/dev/null 2>&1 || true

    # Enable kernel-side mount hiding (v2.0+ non_su_procs preferred so root retains visibility; v1.5.x fallback)
    if [ "$SUSFS_HIDE_MOUNTS" = 1 ]; then
        "$SUSFS_BIN" hide_sus_mnts_for_non_su_procs 1 >/dev/null 2>&1 || \
            "$SUSFS_BIN" hide_sus_mnts_for_all_procs 1 >/dev/null 2>&1 || true
    fi
    [ "$SUSFS_AVC_SPOOF" = 1 ] && "$SUSFS_BIN" enable_avc_log_spoofing 1 >/dev/null 2>&1 || true

    # Sanitize unlocked tokens in /proc/bootconfig or /proc/cmdline and clean suspicious uname tags
    _susfs_spoof_cmdline
    _susfs_apply_uname

    # Hide user-configured suspicious paths
    _susfs_apply_list "$SUSFS_DIR/sus_path.txt" add_sus_path
    log_msg SUSFS "active ($_SUSFS_VER) in post-fs-data"
}

susfs_post_mount() {
    [ -f "$DATA_DIR/.susfs_active" ] && [ -x "$SUSFS_BIN" ] || return 0
    [ "$SUSFS_HIDE_MOUNTS" = 1 ] && _susfs_apply_list "$SUSFS_DIR/sus_mount.txt" add_sus_mount
    [ "$SUSFS_TRY_UMOUNT" = 1 ]  && _susfs_apply_umount_list "$SUSFS_DIR/try_umount.txt"
}

susfs_service() {
    [ -f "$DATA_DIR/.susfs_active" ] && [ -x "$SUSFS_BIN" ] || return 0

    if [ "$SUSFS_HIDE_LOOPS" = 1 ]; then
        awk '$1 ~ /^\/dev\/block\/loop/ && $2 !~ /^\/(apex|system|system_ext|vendor|product|odm|vendor_dlkm|odm_dlkm|system_dlkm)\// { print $2 }' /proc/self/mounts 2>/dev/null | while IFS= read -r _mp; do
            "$SUSFS_BIN" add_sus_mount "$_mp" >/dev/null 2>&1 || true
        done
    fi
}

susfs_boot_completed() {
    [ -f "$DATA_DIR/.susfs_active" ] && [ -x "$SUSFS_BIN" ] || return 0
    _susfs_apply_list "$SUSFS_DIR/sus_path_loop.txt" add_sus_path_loop
    log_msg SUSFS "boot-completed rules applied"
}
