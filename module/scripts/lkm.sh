#!/system/bin/sh
# EnvShield — KernelSU LKM UID-Hide Patch Manager (5-Gate Safe Apply & Official Restore)
# Never runs automatically during module install; triggered explicitly by user via CLI/WebUI.

# Detect current GKI KMI (e.g. android15-6.6) via official ksud or uname -r fallback.
lkm_detect_kmi() {
    _lk_kmi=""
    if [ -n "$KSUD_BIN" ] && [ -x "$KSUD_BIN" ]; then
        _lk_kmi=$("$KSUD_BIN" boot-info current-kmi 2>/dev/null | head -n 1 | tr -d '\r ')
    fi
    if [ -z "$_lk_kmi" ]; then
        _lk_un=$(uname -r 2>/dev/null || true)
        _lk_kmi=$(printf '%s\n' "$_lk_un" | awk '
            match($0, /^[0-9]+\.[0-9]+/) {
                kv = substr($0, RSTART, RLENGTH)
                if (match($0, /android[0-9]+/)) {
                    av = substr($0, RSTART, RLENGTH)
                    printf "%s-%s\n", av, kv
                }
            }
        ')
    fi
    case "$_lk_kmi" in
        android[0-9]*-[0-9]*.[0-9]*) printf '%s' "$_lk_kmi" ;;
        *) printf '' ;;
    esac
}

# Normalize KMI string into manifest key suffix (android15-6.6 -> android15_6_6)
_lkm_kmi_key() {
    printf '%s' "$1" | tr '.-' '__'
}

# Compute SHA-256 hex digest using available host/device tool
_lkm_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" 2>/dev/null | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" 2>/dev/null | awk '{print $1}'
    elif [ -x /data/adb/ksu/bin/busybox ]; then
        /data/adb/ksu/bin/busybox sha256sum "$1" 2>/dev/null | awk '{print $1}'
    fi
}

# Read manifest.env cleanly (whitelist LKM_* keys only)
_lkm_load_manifest() {
    LKM_KSU_TAG=""
    LKM_KSU_MIN=0
    LKM_KSU_MAX=0
    _lkm_has_manifest=0
    [ -r "$LKM_DIR/manifest.env" ] || return 1
    _lkm_has_manifest=1
    while IFS= read -r _ml || [ -n "$_ml" ]; do
        _ml=${_ml%"$_CR"}
        case "$_ml" in
            ''|'#'*) continue ;;
            LKM_KSU_TAG=*|LKM_KSU_MIN=*|LKM_KSU_MAX=*|LKM_SHA256_*=*)
                _mk=${_ml%%=*}
                _mv=${_ml#*=}
                case "$_mk" in *[!A-Za-z0-9_]*) continue ;; esac
                case "$_mv" in *[!A-Za-z0-9._-]*) continue ;; esac
                eval "${_mk}=\"\$_mv\""
                ;;
        esac
    done < "$LKM_DIR/manifest.env"
    return 0
}

# Probe live kernel & evaluate all 5 strict safety gates.
# Sets: _lkm_ksu_ver, _lkm_is_lkm, _lkm_supported, _lkm_enabled, _lkm_hook, _lkm_hidden_cnt,
#       _lkm_kmi, _lkm_part, _lkm_ko_path, _lkm_tag, _lkm_eligible, _lkm_can_restore, _lkm_reason
lkm_probe_status() {
    _lkm_ksu_ver=0
    _lkm_is_lkm=0
    _lkm_uapi=0
    _lkm_supported=0
    _lkm_enabled=0
    _lkm_hook=0
    _lkm_hidden_cnt=0
    _lkm_kmi=""
    _lkm_part=""
    _lkm_ko_path=""
    _lkm_tag=""
    _lkm_eligible=0
    _lkm_can_restore=0
    _lkm_reason=""

    if [ -x "$UIDCTL_BIN" ]; then
        _lkm_out=$("$UIDCTL_BIN" status 2>/dev/null || true)
        while IFS= read -r _ll || [ -n "$_ll" ]; do
            case "$_ll" in
                ksu_version=*)        _lkm_ksu_ver=${_ll#ksu_version=} ;;
                ksu_lkm=*)            _lkm_is_lkm=${_ll#ksu_lkm=} ;;
                ksu_uapi=*)           _lkm_uapi=${_ll#ksu_uapi=} ;;
                uid_hide_supported=*) _lkm_supported=${_ll#uid_hide_supported=} ;;
                uid_hide_enabled=*)   _lkm_enabled=${_ll#uid_hide_enabled=} ;;
                uid_hide_hook=*)      _lkm_hook=${_ll#uid_hide_hook=} ;;
                uid_hide_count=*)     _lkm_hidden_cnt=${_ll#uid_hide_count=} ;;
            esac
        done <<EOF
$_lkm_out
EOF
    fi

    _lkm_load_manifest || true
    _lkm_tag="$LKM_KSU_TAG"
    _lkm_kmi=$(lkm_detect_kmi)

    # Gate 1: official ksud + LKM mode
    if [ -z "$KSUD_BIN" ] || [ ! -x "$KSUD_BIN" ]; then
        _lkm_reason="未找到 ksud 工具"
        return 0
    fi
    if [ "$_lkm_is_lkm" != "1" ]; then
        _lkm_reason="仅支持 KernelSU LKM 模式，GKI 内置内核不适用"
        return 0
    fi
    _lkm_can_restore=1

    # Gate 2: official KernelSU manager only (reject heterogenous forks)
    if [ -r "$PKG_LIST_FILE" ]; then
        if grep -qE '^(com\.rifsxd\.ksunext|me\.bmax\.apatch|com\.sukisu\.ultra|com\.sukisu\.manager|me\.garfieldhan\.kernelsu) ' "$PKG_LIST_FILE" 2>/dev/null; then
            _lkm_reason="仅支持官方 KernelSU，暂不支持第三方分支"
            return 0
        fi
        if ! grep -q '^me\.weishu\.kernelsu ' "$PKG_LIST_FILE" 2>/dev/null; then
            _lkm_reason="未检测到官方 KernelSU 管理器"
            return 0
        fi
    fi

    # Gate 3: bundled LKM manifest & KSU version compatibility range
    if [ "$_lkm_has_manifest" != "1" ]; then
        _lkm_reason="当前安装包未内置 LKM 补丁镜像"
        return 0
    fi
    if [ "${_lkm_ksu_ver:-0}" -lt "${LKM_KSU_MIN:-0}" ] || [ "${_lkm_ksu_ver:-0}" -gt "${LKM_KSU_MAX:-0}" ]; then
        _lkm_reason="KernelSU 版本（${_lkm_ksu_ver}）与补丁基线（${LKM_KSU_TAG}）不匹配"
        return 0
    fi

    # Gate 4: matching KMI .ko file & manifest SHA-256 entry
    if [ -z "$_lkm_kmi" ]; then
        _lkm_reason="无法识别当前内核 KMI"
        return 0
    fi
    _lkm_ko_path="$LKM_DIR/${_lkm_kmi}_kernelsu.ko"
    if [ ! -s "$_lkm_ko_path" ]; then
        _lkm_reason="暂未适配当前内核（${_lkm_kmi}）"
        return 0
    fi
    _lk_key=$(_lkm_kmi_key "$_lkm_kmi")
    eval "_lkm_expect_sha=\${LKM_SHA256_${_lk_key}:-}"
    if [ -z "$_lkm_expect_sha" ]; then
        _lkm_reason="manifest 缺少 ${_lkm_kmi} 的校验值"
        return 0
    fi

    # Gate 5: default boot partition resolvable
    _lkm_part=$("$KSUD_BIN" boot-info default-partition 2>/dev/null | head -n 1 | tr -d '\r ')
    case "$_lkm_part" in
        init_boot|boot|vendor_boot) ;;
        *)
            _lkm_reason="无法识别目标启动分区"
            return 0 ;;
    esac

    _lkm_eligible=1
    return 0
}

lkm_verify_ko() {
    _vk_path=$1
    _vk_kmi=$2
    _vk_key=$(_lkm_kmi_key "$_vk_kmi")
    eval "_vk_expect=\${LKM_SHA256_${_vk_key}:-}"
    [ -n "$_vk_expect" ] && [ -s "$_vk_path" ] || return 1
    _vk_actual=$(_lkm_sha256 "$_vk_path")
    [ -n "$_vk_actual" ] && [ "$_vk_actual" = "$_vk_expect" ]
}

# Called during customize.sh only: never modifies boot partitions; prunes unused KMI .ko files.
lkm_prune_unused() {
    _lp_dir="${1:-$MODPATH/lkm}"
    [ -d "$_lp_dir" ] || return 0
    _lp_has_ko=0
    for _f in "$_lp_dir"/*_kernelsu.ko; do
        [ -f "$_f" ] && { _lp_has_ko=1; break; }
    done
    [ "$_lp_has_ko" = 1 ] || return 0

    _lp_kmi=$(lkm_detect_kmi)
    _lp_keep=""
    if [ -n "$_lp_kmi" ] && [ -s "$_lp_dir/${_lp_kmi}_kernelsu.ko" ]; then
        _lp_keep="${_lp_kmi}_kernelsu.ko"
    fi

    for _f in "$_lp_dir"/*_kernelsu.ko; do
        [ -f "$_f" ] || continue
        if [ "${_f##*/}" != "$_lp_keep" ]; then
            rm -f "$_f" 2>/dev/null || true
        fi
    done

    if [ -z "$_lp_keep" ]; then
        rm -f "$_lp_dir/manifest.env" 2>/dev/null || true
        rmdir "$_lp_dir" 2>/dev/null || true
        _LKM_PRUNE_MSG="本机 KMI（${_lp_kmi:-未知}）无匹配 LKM，已清理冗余镜像"
    else
        _LKM_PRUNE_MSG="已保留本机 KMI 补丁镜像：${_lp_kmi}（需在 WebUI 手动启用）"
    fi
}
