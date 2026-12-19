#!/system/bin/sh
# EnvShield — Core Runtime Library (Pure Modern KernelSU, Zero-Fork Fast Paths)
# Strict whitelisted atomic config store, zero-fork JSON/file I/O, idempotent writes,
# single-call ksud snapshot backup, and dynamic live description (`override.description`).

PATH=/data/adb/ksu/bin:/system/bin:/vendor/bin:$PATH
export PATH
umask 022

MODID="${KSU_MODULE:-envshield}"
[ -n "$MODDIR" ] || MODDIR="/data/adb/modules/$MODID"
DATA_DIR="/data/adb/envshield"
CFG_FILE="$DATA_DIR/config.env"
CFG_LOCK="$DATA_DIR/.cfg.lock"
LOG_FILE="$DATA_DIR/envshield.log"
PIF_DIR="$DATA_DIR/pif"
SUSFS_DIR="$DATA_DIR/susfs"
NOHELLO_DIR="/data/adb/nohello"
TEESIM_DIR="/data/adb/teesim"
HMA_MISC_DIR="/data/misc"
PKG_LIST_FILE="/data/system/packages.list"

MODULES_DIR="${ENVSHIELD_MODULES_DIR:-/data/adb/modules}"
MODULES_UPDATE_DIR="${ENVSHIELD_MODULES_UPDATE_DIR:-/data/adb/modules_update}"
BLACKLIST_FILE="$MODDIR/scripts/blacklist.txt"

# One-time KernelSU binary discovery
KSUD_BIN=""
for _p in /data/adb/ksud /data/adb/ksu/bin/ksud; do
    [ -x "$_p" ] && { KSUD_BIN="$_p"; break; }
done
[ -n "$KSUD_BIN" ] || KSUD_BIN=$(command -v ksud 2>/dev/null || true)

RESETPROP_BIN=""
[ -x /data/adb/ksu/bin/resetprop ] && RESETPROP_BIN="/data/adb/ksu/bin/resetprop"
[ -n "$RESETPROP_BIN" ] || RESETPROP_BIN=$(command -v resetprop 2>/dev/null || true)

SUSFS_BIN="$MODDIR/bin/ksu_susfs"
[ -x /data/adb/ksu/bin/ksu_susfs ] && SUSFS_BIN="/data/adb/ksu/bin/ksu_susfs"

UIDCTL_BIN="${ENVSHIELD_UIDCTL_BIN:-$MODDIR/bin/ksu-uidctl}"
LKM_DIR="${ENVSHIELD_LKM_DIR:-$MODDIR/lkm}"

_CR=$(printf '\r')
_NL='
'

# ── Zero-Fork File Readers & Fast-Path JSON Encoder ──────────────────────────
# Safely remove an EnvShield-owned directory tree without recursive `rm`.
# Enforces an explicit path allowlist, rejects `..` traversal, never follows symlinks,
# and removes entries bottom-up via POSIX `find -depth` + `rm -f` / `rmdir`.
safe_rmdir_tree() {
    _srt_target=$1
    [ -n "$_srt_target" ] || return 0
    case "$_srt_target" in
        '/'|'..'|*'/..'|*'/..'/*|'../'*) return 1 ;;
    esac
    [ -n "${DATA_DIR:-}" ] && [ "$DATA_DIR" != "/" ] || return 1
    case "$_srt_target" in
        "$DATA_DIR"|"$DATA_DIR"/*|"$PIF_DIR"/*|"$HMA_MISC_DIR"/hide_my_applist_*) ;;
        *) return 1 ;;
    esac
    [ -e "$_srt_target" ] || [ -L "$_srt_target" ] || return 0
    if [ -L "$_srt_target" ] || [ ! -d "$_srt_target" ]; then
        rm -f "$_srt_target" 2>/dev/null || true
        return 0
    fi
    find "$_srt_target" -type d 2>/dev/null | while IFS= read -r _srt_d; do
        [ -w "$_srt_d" ] || chmod u+rwx "$_srt_d" 2>/dev/null || true
    done
    find "$_srt_target" -depth 2>/dev/null | while IFS= read -r _srt_p; do
        if [ -d "$_srt_p" ] && [ ! -L "$_srt_p" ]; then
            rmdir "$_srt_p" 2>/dev/null || true
        else
            rm -f "$_srt_p" 2>/dev/null || true
        fi
    done
}

read_val() {
    eval "$1=''"
    [ -r "$2" ] || return 1
    IFS= read -r "$1" < "$2" 2>/dev/null || return 0
}

read_int() {
    _ri_raw=""
    read_val _ri_raw "$2" || { eval "$1=0"; return 1; }
    _ri_raw=${_ri_raw#"${_ri_raw%%[! 	]*}"}
    _ri_raw=${_ri_raw%%[!0-9]*}
    eval "$1=${_ri_raw:-0}"
}

# Zero-fork PID-file liveness check against /proc/<pid>/cmdline
pid_cmdline_has() {
    _pc_pid=0
    if read_int _pc_pid "$1" && [ "$_pc_pid" -gt 1 ] && [ -r "/proc/$_pc_pid/cmdline" ]; then
        _pc_cmd=""
        IFS= read -r _pc_cmd < "/proc/$_pc_pid/cmdline" 2>/dev/null || true
        case "$_pc_cmd" in
            *"$2"*) return 0 ;;
        esac
    fi
    return 1
}

# Zero-fork in-process JSON escaper: json_esc <out_var> <raw_value>
json_esc() {
    _je_var=$1
    _je_val=$2
    case "$_je_val" in
        *[\"\\]*|*"$_CR"*|*'	'*|*"$_NL"*)
            _je_val=$(printf '%s' "$_je_val" | awk '
                BEGIN { ORS="" }
                {
                    if (NR > 1) printf "\\n"
                    for (i = 1; i <= length($0); i++) {
                        c = substr($0, i, 1)
                        if (c == "\\") printf "\\\\"
                        else if (c == "\"") printf "\\\""
                        else if (c == "\r") continue
                        else if (c == "\t") printf "\\t"
                        else printf "%s", c
                    }
                }
            ')
            ;;
    esac
    eval "${_je_var}=\"\$_je_val\""
}

# ── Rotating Logger ──────────────────────────────────────────────────────────
_LOG_WRITES=0
log_msg() {
    _tag=$1
    shift
    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
    printf '%s [%s] %s\n' "$(date '+%m-%d %H:%M:%S')" "$_tag" "$*" >> "$LOG_FILE" 2>/dev/null
    _LOG_WRITES=$((_LOG_WRITES + 1))
    if [ "$_tag" = "BOOT" ] || [ $((_LOG_WRITES & 15)) -eq 0 ]; then
        _sz=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
        if [ "${_sz:-0}" -gt 131072 ] 2>/dev/null; then
            tail -n 250 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv -f "$LOG_FILE.tmp" "$LOG_FILE"
        fi
    fi
}

# ── Strict Whitelisted Atomic Configuration Store ────────────────────────────
_CFG_CHANGED=0

cfg_is_key() {
    case "$1" in
        ENABLE_ZYGISK|ENABLE_SUSFS|ENABLE_NOHELLO|ENABLE_PROPS|\
        ENABLE_TEESIM|ENABLE_PIF|ENABLE_HMA|ENABLE_VECTOR|\
        AUTO_HMA_CONFIG|AUTO_PIF_FETCH|AUTO_TEESIM_SCOPE|ENABLE_LKM_UID_HIDE|\
        SUSFS_HIDE_MOUNTS|SUSFS_TRY_UMOUNT|SUSFS_HIDE_LOOPS|\
        SUSFS_AVC_SPOOF|SUSFS_SPOOF_CMDLINE|SUSFS_SPOOF_UNAME|SUSFS_UNAME_RELEASE|SUSFS_UNAME_VERSION|\
        PROPS_DEL_VERITY_ERR|PROPS_HIDE_SELINUX_PERMISSIVE)
            return 0 ;;
        *) return 1 ;;
    esac
}

cfg_valid_val() {
    case "$1" in
        ENABLE_SUSFS|ENABLE_NOHELLO|SUSFS_SPOOF_UNAME)
            case "$2" in 0|1|auto) return 0 ;; *) return 1 ;; esac ;;
        SUSFS_UNAME_RELEASE|SUSFS_UNAME_VERSION)
            [ -n "$2" ] ;;
        *)
            cfg_is_key "$1" || return 1
            case "$2" in 0|1) return 0 ;; *) return 1 ;; esac ;;
    esac
}

_cfg_defaults() {
    ENABLE_ZYGISK=1
    ENABLE_SUSFS=auto
    ENABLE_NOHELLO=auto
    ENABLE_PROPS=1
    ENABLE_TEESIM=1
    ENABLE_PIF=1
    ENABLE_HMA=1
    ENABLE_VECTOR=1

    AUTO_HMA_CONFIG=1
    AUTO_PIF_FETCH=1
    AUTO_TEESIM_SCOPE=1
    ENABLE_LKM_UID_HIDE=1

    SUSFS_HIDE_MOUNTS=1
    SUSFS_TRY_UMOUNT=1
    SUSFS_HIDE_LOOPS=1
    SUSFS_AVC_SPOOF=1
    SUSFS_SPOOF_CMDLINE=1
    SUSFS_SPOOF_UNAME=auto
    SUSFS_UNAME_RELEASE=default
    SUSFS_UNAME_VERSION=default

    PROPS_DEL_VERITY_ERR=1
    PROPS_HIDE_SELINUX_PERMISSIVE=1
}

_cfg_lock() {
    _i=0
    while ! mkdir "$CFG_LOCK" 2>/dev/null; do
        _i=$((_i + 1))
        if [ "$_i" -ge 30 ]; then
            rmdir "$CFG_LOCK" 2>/dev/null || true
            mkdir "$CFG_LOCK" 2>/dev/null || break
            break
        fi
        sleep 0.05
    done
}

_cfg_unlock() {
    rmdir "$CFG_LOCK" 2>/dev/null || true
}

_cfg_clean_val() {
    # Zero-fork fast path when value contains only permitted characters
    case "$1" in
        ''|*[!A-Za-z0-9._:/#+,[:space:]-]*|*"$_NL"*|*"$_CR"*)
            printf '%s' "$1" | tr -cd 'A-Za-z0-9._:/#+, -' ;;
        *)
            printf '%s' "$1" ;;
    esac
}

cfg_init() {
    [ -f "$CFG_FILE" ] && return 0
    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
    if [ -n "$KSUD_BIN" ]; then
        if KSU_MODULE="$MODID" "$KSUD_BIN" module config get config_backup > "$CFG_FILE.bak" 2>/dev/null && grep -q '^ENABLE_ZYGISK=' "$CFG_FILE.bak" 2>/dev/null; then
            mv -f "$CFG_FILE.bak" "$CFG_FILE"
            chmod 0644 "$CFG_FILE" 2>/dev/null || true
            return 0
        fi
        rm -f "$CFG_FILE.bak"
    fi
    cat > "$CFG_FILE" <<'EOF'
# EnvShield — Unified Component Configuration
# Values: 1 (enabled), 0 (disabled), auto (kernel-adaptive for SUSFS/NoHello)
ENABLE_ZYGISK=1
ENABLE_SUSFS=auto
ENABLE_NOHELLO=auto
ENABLE_PROPS=1
ENABLE_TEESIM=1
ENABLE_PIF=1
ENABLE_HMA=1
ENABLE_VECTOR=1

# Zero-Click Default Optimizations
AUTO_HMA_CONFIG=1
AUTO_PIF_FETCH=1
AUTO_TEESIM_SCOPE=1
ENABLE_LKM_UID_HIDE=1

# SUSFS (only active when running on a SUSFS-patched kernel)
SUSFS_HIDE_MOUNTS=1
SUSFS_TRY_UMOUNT=1
SUSFS_HIDE_LOOPS=1
SUSFS_AVC_SPOOF=1
SUSFS_SPOOF_CMDLINE=1
SUSFS_SPOOF_UNAME=auto
SUSFS_UNAME_RELEASE=default
SUSFS_UNAME_VERSION=default

# Property Hardening
PROPS_DEL_VERITY_ERR=1
PROPS_HIDE_SELINUX_PERMISSIVE=1
EOF
}

# Append newly introduced default keys on module upgrade without overwriting user choices
cfg_migrate() {
    cfg_init
    _cfg_lock
    _added=0
    if grep -qE '^(AUTO_DISABLE_ADB|ADB_POLICY)=|^# ADB_POLICY:' "$CFG_FILE" 2>/dev/null; then
        if grep -vE '^(AUTO_DISABLE_ADB|ADB_POLICY)=|^# ADB_POLICY:' "$CFG_FILE" > "$CFG_FILE.tmp" && [ -s "$CFG_FILE.tmp" ]; then
            mv -f "$CFG_FILE.tmp" "$CFG_FILE"
            _added=1
        else
            rm -f "$CFG_FILE.tmp"
        fi
    fi
    for _pair in \
        "AUTO_HMA_CONFIG=1" \
        "AUTO_PIF_FETCH=1" \
        "AUTO_TEESIM_SCOPE=1" \
        "ENABLE_LKM_UID_HIDE=1" \
        "SUSFS_SPOOF_CMDLINE=1" \
        "SUSFS_SPOOF_UNAME=auto"; do
        _mk=${_pair%%=*}
        if ! grep -q "^${_mk}=" "$CFG_FILE" 2>/dev/null; then
            printf '%s\n' "$_pair" >> "$CFG_FILE"
            _added=1
        fi
    done
    if [ "$_added" = 1 ] && [ -n "$KSUD_BIN" ]; then
        KSU_MODULE="$MODID" "$KSUD_BIN" module config set config_backup --stdin < "$CFG_FILE" >/dev/null 2>&1 || true
    fi
    _cfg_unlock
}

cfg_load() {
    cfg_init
    _cfg_defaults
    while IFS= read -r _cl || [ -n "$_cl" ]; do
        _cl=${_cl%"$_CR"}
        case "$_cl" in
            ''|'#'*) continue ;;
            *=*)
                _ck=${_cl%%=*}
                _cv=${_cl#*=}
                cfg_is_key "$_ck" || continue
                case "$_cv" in
                    \"*\") _cv=${_cv#\"}; _cv=${_cv%\"} ;;
                    \'*\') _cv=${_cv#\'}; _cv=${_cv%\'} ;;
                esac
                case "$_cv" in *[\$\`\"\'\\\;\|\&\<\>\(\)\{\}]*) continue ;; esac
                cfg_valid_val "$_ck" "$_cv" || continue
                eval "${_ck}=\"\$_cv\""
                ;;
        esac
    done < "$CFG_FILE"
}

cfg_set() {
    cfg_init
    _cfg_lock
    _CFG_CHANGED=0
    _pairs=""
    _err=0
    while [ "$#" -ge 2 ]; do
        _k=$1
        _v=$(_cfg_clean_val "$2")
        shift 2
        if ! cfg_valid_val "$_k" "$_v"; then
            _err=1
            continue
        fi
        case "$_v" in
            *' '*) _entry="${_k}=\"${_v}\"" ;;
            *)     _entry="${_k}=${_v}" ;;
        esac
        _pairs="${_pairs}${_k}|${_entry}
"
    done

    if [ "$_err" = 0 ] && [ -n "$_pairs" ]; then
        _CFG_PAIRS="$_pairs" awk '
            BEGIN {
                n = split(ENVIRON["_CFG_PAIRS"], lines, "\n")
                for (i = 1; i <= n; i++) {
                    if (lines[i] == "") continue
                    p = index(lines[i], "|")
                    k = substr(lines[i], 1, p - 1)
                    map[k] = substr(lines[i], p + 1)
                    order[++cnt] = k
                }
            }
            {
                eq = index($0, "=")
                if (eq > 1) {
                    k = substr($0, 1, eq - 1)
                    if (k in map) {
                        print map[k]
                        seen[k] = 1
                        next
                    }
                }
                print
            }
            END {
                for (i = 1; i <= cnt; i++) {
                    k = order[i]
                    if (!(k in seen)) print map[k]
                }
            }
        ' "$CFG_FILE" > "$CFG_FILE.tmp"
        if [ ! -s "$CFG_FILE.tmp" ] || ! grep -q '^ENABLE_ZYGISK=' "$CFG_FILE.tmp" 2>/dev/null; then
            rm -f "$CFG_FILE.tmp"
            _err=1
        elif ! cmp -s "$CFG_FILE" "$CFG_FILE.tmp" 2>/dev/null; then
            mv -f "$CFG_FILE.tmp" "$CFG_FILE"
            chmod 0644 "$CFG_FILE" 2>/dev/null || true
            _CFG_CHANGED=1
            if [ -n "$KSUD_BIN" ]; then
                KSU_MODULE="$MODID" "$KSUD_BIN" module config set config_backup --stdin < "$CFG_FILE" >/dev/null 2>&1 || true
            fi
        else
            rm -f "$CFG_FILE.tmp"
        fi
    fi
    _cfg_unlock
    [ "$_err" = 0 ]
}

# ── Zero-Fork / Single-Pass Runtime State Probes ─────────────────────────────
adb_probe_mode() {
    _adb_tls=$(getprop persist.adb.tls_server.enable 2>/dev/null || true)
    if [ "$_adb_tls" = "1" ]; then
        printf 'wifi'
        return 0
    fi
    _adb_svc=$(getprop init.svc.adbd 2>/dev/null || true)
    if [ "$_adb_svc" = "running" ]; then
        printf 'usb'
        return 0
    fi
    _adb_usb=$(getprop persist.sys.usb.config 2>/dev/null || true)
    case "$_adb_usb" in
        *adb*) printf 'usb' ;;
        *)     printf 'off' ;;
    esac
}

# Single-pass getprop reader for status/WebUI (1 fork instead of 5, zero temp files)
# Sets: _prop_vb_state, _prop_vb_lock, _prop_adb_mode
probe_sys_props() {
    _prop_vb_state=""
    _prop_vb_lock=""
    _prop_adb_tls=""
    _prop_adb_svc=""
    _prop_adb_usb=""
    _psp_line=$(getprop 2>/dev/null | awk '
        /^\[(ro\.boot\.verifiedbootstate|ro\.boot\.vbmeta\.device_state|persist\.adb\.tls_server\.enable|init\.svc\.adbd|persist\.sys\.usb\.config)\]: \[/ {
            p = index($0, "]: [")
            if (p <= 2 || substr($0, length($0), 1) != "]") next
            k = substr($0, 2, p - 2)
            v = substr($0, p + 4, length($0) - p - 4)
            gsub(/;/, "", v)
            if (k == "ro.boot.verifiedbootstate")         vb   = v
            else if (k == "ro.boot.vbmeta.device_state")  lock = v
            else if (k == "persist.adb.tls_server.enable") tls = v
            else if (k == "init.svc.adbd")                svc  = v
            else if (k == "persist.sys.usb.config")       usb  = v
        }
        END { printf "%s;%s;%s;%s;%s\n", vb, lock, tls, svc, usb }
    ')
    if [ -n "$_psp_line" ]; then
        _prop_vb_state=${_psp_line%%;*}; _psp_rest=${_psp_line#*;}
        _prop_vb_lock=${_psp_rest%%;*};  _psp_rest=${_psp_rest#*;}
        _prop_adb_tls=${_psp_rest%%;*};  _psp_rest=${_psp_rest#*;}
        _prop_adb_svc=${_psp_rest%%;*};  _prop_adb_usb=${_psp_rest#*;}
    fi
    if [ "$_prop_adb_tls" = "1" ]; then
        _prop_adb_mode="wifi"
    else
        case "${_prop_adb_svc}:${_prop_adb_usb}" in
            running:*|*adb*) _prop_adb_mode="usb" ;;
            *) _prop_adb_mode="off" ;;
        esac
    fi
}

# Zero-fork runtime status reader for NyaZygisk (/data/system_de/nyazygisk/module.prop)
# zygisk_state_read <out_tag_var> [out_modules_json_var]
zygisk_state_read() {
    _zsr_tag="off"
    _zsr_mods="[]"
    _nya_wd="${ENVSHIELD_NYA_WORKDIR:-/data/system_de/nyazygisk}"
    if [ "${ENABLE_ZYGISK:-1}" = 1 ]; then
        _nya_ms=""
        if [ -r "$_nya_wd/module.prop" ]; then
            while IFS= read -r _nl || [ -n "$_nl" ]; do
                case "$_nl" in
                    monitor_status=*) _nya_ms=${_nl#monitor_status=}; _nya_ms=${_nya_ms%"$_CR"}; break ;;
                esac
            done < "$_nya_wd/module.prop"
        fi
        case "$_nya_ms" in
            agent|tracing) _zsr_tag="64" ;;
            stopped|exited) _zsr_tag="off" ;;
            *)
                if [ -S "$_nya_wd/cp64.sock" ] || [ -e "$_nya_wd/init_monitor" ] || [ -e "$_nya_wd/init_monitor.lock" ] || \
                   pgrep -f "zygiskd64|zygisk-ptrace64" >/dev/null 2>&1; then
                    _zsr_tag="64"
                fi ;;
        esac
        if [ "$_zsr_tag" = "64" ]; then
            _zm_list=""
            for _nm in nohello pif hma vector; do
                if [ -d "$MODDIR/plugins/$_nm" ] && [ ! -f "$MODDIR/plugins/$_nm/disable" ] && [ ! -f "$MODDIR/plugins/$_nm/remove" ]; then
                    if [ -n "$_zm_list" ]; then _zm_list="${_zm_list}, \"${_nm}\""; else _zm_list="\"${_nm}\""; fi
                fi
            done
            _zsr_mods="[${_zm_list}]"
        fi
    fi
    eval "$1=\"\$_zsr_tag\""
    [ -n "${2:-}" ] && eval "$2=\"\$_zsr_mods\""
}

# ── Mainstream Same-Category Module Conflict Detection & Auto-Yield Engine ───
# Policy:
# - External non-Zygisk mainstream modules (SUSFS/NoHello/TEESim/PIF/HMA/Vector):
#   keep the external module intact and automatically yield (disable) EnvShield's
#   matching built-in component, logging every adjustment to both install output
#   and $LOG_FILE.
# - External Zygisk runtime modules (Zygisk Next / NyaZygisk / NeoZygisk):
#   when built-in NyaZygisk is enabled, disable the external Zygisk module (touch
#   `disable`, never delete files) because external Zygisk runtimes cannot load
#   EnvShield's internal `plugins/` directory.

conflict_classify() {
    _cc_id=$1
    _cc_cat=""; _cc_key=""; _cc_comp=""; _cc_mode=""
    case "$_cc_id" in
        ''|*[!A-Za-z0-9._-]*) return 1 ;;
        *[A-Z]*) _cc_id=$(printf '%s' "$_cc_id" | tr 'A-Z' 'a-z') ;;
    esac
    # Exclude companion/addon/helper/webui/manager/keybox modules
    case "$_cc_id" in
        *addon*|*webui*|*helper*|*updater*|*manager*|*companion*|*keybox*) return 1 ;;
    esac
    case "$_cc_id" in
        rezygisk|rezygisk_*|rezygisk-*|zygisksu|zygisksu_*|zygisk_next|zygisknext|zygisk-next|neozygisk|neozygisk_*|nyazygisk|nyazygisk_*|nyazygisk-*|krizygisk|krizygisk_*|yukizygisk|yukizygisk_*|znnext|znnext_*|zygisk_builtin|magisk_zygisk)
            _cc_cat="zygisk"; _cc_key="ENABLE_ZYGISK"; _cc_comp="NyaZygisk"; _cc_mode="take_over" ;;
        susfs4ksu|susfs4ksu_*|susfs4ksu-*|ksu_susfs|susfs)
            _cc_cat="susfs"; _cc_key="ENABLE_SUSFS"; _cc_comp="SUSFS"; _cc_mode="yield" ;;
        zygisk_nohello|nohello|treat_wheel|treatwheel|zygisk-assistant|zygisk_assistant|zygisk_shamiko|shamiko|zygisk_zn_magiskhide|zn-magiskhide|zn_magiskhide|zn_magisk_hide)
            _cc_cat="nohello"; _cc_key="ENABLE_NOHELLO"; _cc_comp="NoHello"; _cc_mode="yield" ;;
        tricky_store|tricky_store_*|tricky_store-*|trickystore|teesim|teesimulator|tee_simulator|tee-simulator)
            _cc_cat="teesim"; _cc_key="ENABLE_TEESIM"; _cc_comp="TEESimulator"; _cc_mode="yield" ;;
        playintegrityfix|playintegrityfix_*|playintegrityfix-*|playintegrityfork|playintegrityfork_*|playintegrityfork-*|playintegrityinject*|playintegritynext*|pif|pif_next|pif-next|pif_inject|pif-inject|pif_fork|pif-fork|safetynet-fix|safetynet_fix)
            _cc_cat="pif"; _cc_key="ENABLE_PIF"; _cc_comp="PlayIntegrityFork"; _cc_mode="yield" ;;
        hma_oss_zygisk|hma-oss|hma_oss|zygisk_hma|hmazygisk|hide_my_applist|hidemyapplist)
            _cc_cat="hma"; _cc_key="ENABLE_HMA"; _cc_comp="HMA-OSS"; _cc_mode="yield" ;;
        zygisk_lsposed|zygisk_lsposed_*|zygisk_lsposed-*|riru_lsposed|lsposed|lsposed_*|lsposed-*|zygisk_vector|vector|riru_vector|edxp|riru_edxposed|edxposed)
            _cc_cat="vector"; _cc_key="ENABLE_VECTOR"; _cc_comp="Vector"; _cc_mode="yield" ;;
        *) return 1 ;;
    esac
    return 0
}

conflict_is_active() {
    _cia_id=$1
    [ -n "$_cia_id" ] || return 1
    [ "$_cia_id" = "$MODID" ] || [ "$_cia_id" = "envshield" ] && return 1
    [ -d "$MODULES_DIR/$_cia_id" ] || [ -d "$MODULES_UPDATE_DIR/$_cia_id" ] || return 1
    [ -f "$MODULES_DIR/$_cia_id/remove" ] || [ -f "$MODULES_UPDATE_DIR/$_cia_id/remove" ] && return 1
    [ -f "$MODULES_DIR/$_cia_id/disable" ] || [ -f "$MODULES_UPDATE_DIR/$_cia_id/disable" ] && return 1
    return 0
}

conflict_format_label() {
    _cfl_id=$1
    _cfl_name=""
    _cfl_prop=""
    if [ -r "$MODULES_UPDATE_DIR/$_cfl_id/module.prop" ]; then
        _cfl_prop="$MODULES_UPDATE_DIR/$_cfl_id/module.prop"
    elif [ -r "$MODULES_DIR/$_cfl_id/module.prop" ]; then
        _cfl_prop="$MODULES_DIR/$_cfl_id/module.prop"
    fi
    if [ -n "$_cfl_prop" ]; then
        while IFS= read -r _cfl_l || [ -n "$_cfl_l" ]; do
            case "$_cfl_l" in
                name=*)
                    _cfl_name=${_cfl_l#name=}
                    _cfl_name=${_cfl_name%"$_CR"}
                    break ;;
            esac
        done < "$_cfl_prop"
    fi
    if [ -n "$_cfl_name" ] && [ "$_cfl_name" != "$_cfl_id" ]; then
        _cc_label="${_cfl_name} (${_cfl_id})"
    else
        _cc_label="$_cfl_id"
    fi
}

conflict_scan_active() {
    _CONFLICT_ACTIVE_IDS=""
    for _csa_root in "$MODULES_DIR" "$MODULES_UPDATE_DIR"; do
        [ -d "$_csa_root" ] || continue
        for _csa_dir in "$_csa_root"/*; do
            [ -d "$_csa_dir" ] || continue
            _csa_id=${_csa_dir##*/}
            case " $_CONFLICT_ACTIVE_IDS " in
                *" $_csa_id "*) continue ;;
            esac
            conflict_is_active "$_csa_id" || continue
            conflict_classify "$_csa_id" || continue
            if [ -n "$_CONFLICT_ACTIVE_IDS" ]; then
                _CONFLICT_ACTIVE_IDS="${_CONFLICT_ACTIVE_IDS} ${_csa_id}"
            else
                _CONFLICT_ACTIVE_IDS="$_csa_id"
            fi
        done
    done
}

conflict_has_active_cat() {
    _chc_target=$1
    conflict_scan_active
    for _chc_id in $_CONFLICT_ACTIVE_IDS; do
        conflict_classify "$_chc_id" || continue
        [ "$_cc_cat" = "$_chc_target" ] && return 0
    done
    return 1
}

# conflict_resolve <install|boot|manual>
conflict_resolve() {
    _cr_ctx=${1:-manual}
    [ -n "${ENABLE_ZYGISK:-}" ] || cfg_load

    _CONF_FOUND=0
    _CONF_YIELDED=0
    _CONF_ALREADY_OFF=0
    _CONF_DISABLED_EXT=0
    _CONF_ACTIONS=0
    _cr_yield_pairs=""
    _cr_ui=0
    if [ "$_cr_ctx" = "install" ] && command -v ui_print >/dev/null 2>&1; then
        _cr_ui=1
    fi

    conflict_scan_active
    for _cr_id in $_CONFLICT_ACTIVE_IDS; do
        conflict_classify "$_cr_id" || continue
        conflict_format_label "$_cr_id"
        _CONF_FOUND=$((_CONF_FOUND + 1))
        eval "_cr_cur=\$$_cc_key"

        if [ "$_cc_mode" = "take_over" ]; then
            if [ "$ENABLE_ZYGISK" = 1 ]; then
                for _cr_root in "$MODULES_DIR" "$MODULES_UPDATE_DIR"; do
                    if [ -d "$_cr_root/$_cr_id" ] && [ ! -f "$_cr_root/$_cr_id/disable" ] && [ ! -f "$_cr_root/$_cr_id/remove" ]; then
                        : > "$_cr_root/$_cr_id/disable"
                    fi
                done
                _CONF_DISABLED_EXT=$((_CONF_DISABLED_EXT + 1))
                log_msg CONFLICT "${_cr_ctx}: 检测到 ${_cc_label} -> 已停用外部 Zygisk 模块（由内置 ${_cc_comp} 接管）"
                [ "$_cr_ui" = 1 ] && ui_print "  ! 检测到 ${_cc_label} → 已停用外部 Zygisk（由内置 ${_cc_comp} 接管）"
                [ "$_cr_ctx" = "boot" ] && : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
            else
                _CONF_ALREADY_OFF=$((_CONF_ALREADY_OFF + 1))
                [ "$_cr_ui" = 1 ] && ui_print "  · 检测到 ${_cc_label} → 内置 ${_cc_comp} 保持关闭"
            fi
        else
            if [ "$_cr_cur" != "0" ]; then
                eval "${_cc_key}=0"
                _cr_yield_pairs="${_cr_yield_pairs} ${_cc_key} 0"
                _CONF_YIELDED=$((_CONF_YIELDED + 1))
                log_msg CONFLICT "${_cr_ctx}: 检测到 ${_cc_label} -> 保留外部模块，已自动关闭内置 ${_cc_comp} (${_cc_key}=0)"
                [ "$_cr_ui" = 1 ] && ui_print "  ! 检测到 ${_cc_label} → 已自动关闭内置 ${_cc_comp}"
            else
                _CONF_ALREADY_OFF=$((_CONF_ALREADY_OFF + 1))
                if [ "$_cr_ctx" = "install" ]; then
                    log_msg CONFLICT "install: 检测到 ${_cc_label} -> 保留外部模块，内置 ${_cc_comp} 保持关闭"
                    [ "$_cr_ui" = 1 ] && ui_print "  · 检测到 ${_cc_label} → 内置 ${_cc_comp} 保持关闭"
                fi
            fi
        fi
    done

    if [ -n "$_cr_yield_pairs" ]; then
        # shellcheck disable=SC2086
        cfg_set $_cr_yield_pairs
    fi
    _CONF_ACTIONS=$((_CONF_YIELDED + _CONF_DISABLED_EXT))
}

# ── Native KernelSU Live Description (`override.description`) ────────────────
ksu_update_desc() {
    [ -n "$KSUD_BIN" ] || return 0
    _custom=${1:-}
    if [ -n "$_custom" ]; then
        KSU_MODULE="$MODID" "$KSUD_BIN" module config set --temp override.description "$_custom" >/dev/null 2>&1 || true
        return 0
    fi

    [ -n "${ENABLE_ZYGISK:-}" ] || cfg_load
    _parts=""
    _add() { [ -n "$_parts" ] && _parts="${_parts} · $1" || _parts="$1"; }

    if [ "$ENABLE_ZYGISK" = 1 ]; then
        _zt=""
        zygisk_state_read _zt
        _add "NyaZygisk(${_zt})"
    fi

    if [ -f "$DATA_DIR/.susfs_active" ]; then
        _sv=""
        read_val _sv "$DATA_DIR/.susfs_active" || true
        _add "SUSFS${_sv:+($_sv)}"
    elif [ "$ENABLE_ZYGISK" = 1 ] && [ ! -f "$MODDIR/plugins/nohello/disable" ] && [ "$ENABLE_NOHELLO" != 0 ]; then
        _add "NoHello"
    fi

    [ "$ENABLE_TEESIM" = 1 ] && _add "TEESim"
    if [ "$ENABLE_ZYGISK" = 1 ]; then
        [ "$ENABLE_PIF" = 1 ]    && _add "PIF"
        [ "$ENABLE_HMA" = 1 ]    && _add "HMA"
        [ "$ENABLE_VECTOR" = 1 ] && _add "Vector"
    fi
    [ "$ENABLE_PROPS" = 1 ] && _add "Props"

    _desc="运行中 · ${_parts:-全部组件已停用}"
    KSU_MODULE="$MODID" "$KSUD_BIN" module config set --temp override.description "$_desc" >/dev/null 2>&1 || true
}
