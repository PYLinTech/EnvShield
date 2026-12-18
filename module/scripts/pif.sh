#!/system/bin/sh
# EnvShield — Pure-KernelSU Pixel Canary Fingerprint Fetcher (Zero legacy baggage)
# Fetches latest Pixel Canary metadata via KernelSU BusyBox wget and writes
# /data/adb/envshield/pif/custom.pif.prop atomically, auto-coordinating with TEESimulator.

_pif_http_get() {
    _out=$1
    _url=$2
    _hdr=${3:-}
    if [ -x /data/adb/ksu/bin/busybox ]; then
        set -- /data/adb/ksu/bin/busybox wget -q -T 15 -O "$_out" --no-check-certificate
        [ -n "$_hdr" ] && set -- "$@" --header "$_hdr"
        "$@" "$_url" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
        set -- wget -q -T 15 -O "$_out" --no-check-certificate
        [ -n "$_hdr" ] && set -- "$@" --header "$_hdr"
        "$@" "$_url" 2>/dev/null
    elif command -v curl >/dev/null 2>&1; then
        set -- curl -fsSL -k --connect-timeout 10 -m 15 -o "$_out"
        [ -n "$_hdr" ] && set -- "$@" -H "$_hdr"
        "$@" "$_url" 2>/dev/null
    else
        return 1
    fi
}

_pif_rand_idx() {
    _n=$1
    [ "${_n:-0}" -gt 1 ] || { printf '1'; return; }
    _r=$(od -An -N2 -tu2 /dev/urandom 2>/dev/null | tr -dc '0-9')
    [ -n "$_r" ] || _r=$(date '+%S' | sed 's/^0//')
    printf '%d' $(( (${_r:-1} % _n) + 1 ))
}

_pif_first_api() {
    case "$1" in
        bluejay)                              printf '32' ;; # Pixel 6a
        panther|cheetah|lynx|felix|tangorpro) printf '33' ;; # Pixel 7 / Fold / Tablet
        shiba|husky|akita|tokay|caiman|komodo|comet) printf '34' ;; # Pixel 8 / 9
        tegu|stallion)                        printf '35' ;; # Pixel 9a / 10a
        frankel|blazer|mustang|rango)         printf '36' ;; # Pixel 10
        *)                                    printf '37' ;; # Pixel 11+
    esac
}

# Zero-fork single-pass reader for existing custom.pif.prop advanced flags
_pif_load_adv() {
    _s_build=1; _s_props=1; _s_prov=1; _s_sig=0; _s_vf=0; _s_vs=0; _v_log=0
    [ -r "$1" ] || return 0
    while IFS= read -r _pl || [ -n "$_pl" ]; do
        _pl=${_pl%"$_CR"}
        case "$_pl" in ''|'#'*) continue ;; esac
        _pk=${_pl%%=*}
        _pv=${_pl#*=}
        _pv=${_pv%%#*}
        _pv=${_pv#"${_pv%%[! 	]*}"}
        _pv=${_pv%"${_pv##*[! 	]}"}
        [ -n "$_pv" ] || continue
        case "$_pk" in
            spoofBuild)         _s_build=$_pv ;;
            spoofProps)         _s_props=$_pv ;;
            spoofProvider)      _s_prov=$_pv ;;
            spoofSignature)     _s_sig=$_pv ;;
            spoofVendingFinger) _s_vf=$_pv ;;
            spoofVendingSdk)    _s_vs=$_pv ;;
            verboseLogs)        _v_log=$_pv ;;
        esac
    done < "$1"
}

_pif_query_canary() {
    _q_prod=$1
    _q_key=$2
    _q_tmp=$3
    _id=""; _inc=""; _cid=""
    _pif_http_get "$_q_tmp/builds.json" "https://content-flashstation-pa.googleapis.com/v1/builds?product=${_q_prod}&key=${_q_key}" "Referer: https://flash.android.com" || return 1
    _q_parsed=$(awk '
        { lines[NR] = $0 }
        /"canary": true/ { last = NR }
        END {
            if (last <= 0) exit
            s = (last > 15) ? last - 15 : 1
            id = ""; inc = ""; cid = ""
            for (i = s; i <= last; i++) {
                ln = lines[i]
                if (id == "" && index(ln, "\"releaseCandidateName\"") > 0) {
                    n = split(ln, f, "\"")
                    if (n >= 4) id = f[4]
                }
                if (inc == "" && index(ln, "\"buildId\"") > 0) {
                    n = split(ln, f, "\"")
                    if (n >= 4) inc = f[4]
                }
                if (cid == "" && match(ln, /"canary-[0-9][0-9][0-9][0-9][0-9][0-9]"/)) {
                    ym = substr(ln, RSTART + 8, 6)
                    cid = substr(ym, 1, 4) "-" substr(ym, 5, 2)
                }
            }
            if (id != "" && inc != "" && cid != "") printf "%s:%s:%s\n", id, inc, cid
        }
    ' "$_q_tmp/builds.json")
    [ -n "$_q_parsed" ] || return 1
    _id=${_q_parsed%%:*}
    _q_rest=${_q_parsed#*:}
    _inc=${_q_rest%%:*}
    _cid=${_q_rest#*:}
    [ -n "$_id" ] && [ -n "$_inc" ] && [ -n "$_cid" ]
}

pif_kill_pi() {
    pkill -f '^com\.google\.android\.gms\.unstable$' >/dev/null 2>&1 || true
    pkill -f '^com\.android\.vending$' >/dev/null 2>&1 || true
}

pif_fetch() {
    _strong=0
    _match=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            -s|--strong) _strong=1 ;;
            -m|--match)  _match=1 ;;
            -h|--help)
                echo "用法: envctl pif-fetch [-s] [-m]"
                echo "  -s  强制关闭 spoofProvider（配合 keybox 实现 Strong 认证）"
                echo "  -m  优先匹配本机 Pixel 机型代号"
                return 0 ;;
        esac
        shift
    done

    # Auto-coordinate with TEESimulator hardware keybox when TEESimulator is enabled
    [ "${ENABLE_TEESIM:-1}" = 1 ] && [ -s "$TEESIM_DIR/keybox.xml" ] && _strong=1

    _tmp="$PIF_DIR/.fetch_tmp.$$"
    safe_rmdir_tree "$_tmp"
    mkdir -p "$PIF_DIR" "$_tmp" || { echo "! 无法创建目录：$PIF_DIR" >&2; return 1; }

    echo "- 拉取最新 Pixel Beta 机型列表..."
    _pif_http_get "$_tmp/versions.html" "https://developer.android.com/about/versions" || {
        safe_rmdir_tree "$_tmp"; echo "! 网络请求失败：developer.android.com" >&2; return 1
    }
    _latest=$(awk '
        { buf[NR] = $0 }
        /data-icon="preview/ {
            s = (NR > 4) ? NR - 4 : 1
            for (i = s; i <= NR; i++) {
                if (match(buf[i], /href="\/about\/versions\/[^"]*[0-9]"/)) {
                    print substr(buf[i], RSTART + 6, RLENGTH - 7); exit
                }
            }
            want = 2; next
        }
        want > 0 {
            want--
            if (match($0, /href="\/about\/versions\/[^"]*[0-9]"/)) {
                print substr($0, RSTART + 6, RLENGTH - 7); exit
            }
        }
    ' "$_tmp/versions.html")
    [ -n "$_latest" ] || _latest=$(grep -oE 'href="/about/versions/[0-9]{2}"' "$_tmp/versions.html" | cut -d'"' -f2 | sort -ru | head -n 1)
    [ -n "$_latest" ] || { safe_rmdir_tree "$_tmp"; echo "! 未解析到最新 Android 预览版页面" >&2; return 1; }

    _pif_http_get "$_tmp/latest.html" "https://developer.android.com$_latest" || { safe_rmdir_tree "$_tmp"; echo "! 下载版本页失败" >&2; return 1; }
    _dl_path=$(grep -o 'href="[^"]*download-ota[^"]*"' "$_tmp/latest.html" | cut -d'"' -f2 | sort -ru | head -n 1)
    [ -n "$_dl_path" ] || _dl_path=$(grep -o 'href="[^"]*download[^"]*"' "$_tmp/latest.html" | cut -d'"' -f2 | sort -ru | head -n 1)
    [ -n "$_dl_path" ] || { safe_rmdir_tree "$_tmp"; echo "! 未解析到 OTA 机型页链接" >&2; return 1; }
    case "$_dl_path" in
        http://*|https://*) _dl_url=$_dl_path ;;
        /*)                 _dl_url="https://developer.android.com$_dl_path" ;;
        *)                  _dl_url="https://developer.android.com/$_dl_path" ;;
    esac
    _pif_http_get "$_tmp/dl.html" "$_dl_url" || { safe_rmdir_tree "$_tmp"; echo "! 下载机型表失败" >&2; return 1; }

    awk '
        /<tr id="/ {
            s = $0; sub(/.*<tr id="/, "", s); sub(/".*/, "", s); id = s; next
        }
        id != "" && /<td>/ {
            m = $0; sub(/.*<td>/, "", m); sub(/<\/td>.*/, "", m)
            if (id != "" && m != "") print id "|" m
            id = ""
        }
    ' "$_tmp/dl.html" > "$_tmp/devices.txt"

    _cnt=$(wc -l < "$_tmp/devices.txt" 2>/dev/null | tr -d ' ')
    [ "${_cnt:-0}" -gt 0 ] || { safe_rmdir_tree "$_tmp"; echo "! 机型表为空" >&2; return 1; }

    _pick=""
    _matched_local=0
    if [ "$_match" = 1 ]; then
        _dev=$(getprop ro.product.device 2>/dev/null || true)
        [ -n "$_dev" ] && _pick=$(awk -F'|' -v d="$_dev" '$1 == d { print; exit }' "$_tmp/devices.txt")
        [ -n "$_pick" ] && _matched_local=1
    fi
    if [ -z "$_pick" ]; then
        _idx=$(_pif_rand_idx "$_cnt")
        _pick=$(sed -n "${_idx}p" "$_tmp/devices.txt")
    fi

    _device=${_pick%%\|*}
    _model=${_pick#*\|}
    _product="${_device}_beta"
    echo "- 选定机型：$_model ($_product)"

    echo "- 查询 Android Flash Tool Canary 构建信息..."
    _pif_http_get "$_tmp/flash.html" "https://flash.android.com/" || { safe_rmdir_tree "$_tmp"; echo "! 访问 flash.android.com 失败" >&2; return 1; }
    _apikey=$(grep -o '<body data-client-config=.*' "$_tmp/flash.html" | cut -d';' -f2 | cut -d'&' -f1)
    [ -n "$_apikey" ] || _apikey=$(grep -oE 'AIza[0-9A-Za-z_-]{30,45}' "$_tmp/flash.html" | head -n 1)
    [ -n "$_apikey" ] || { safe_rmdir_tree "$_tmp"; echo "! 未能提取 Flash API Key" >&2; return 1; }

    _canary_ok=0
    if _pif_query_canary "$_product" "$_apikey" "$_tmp"; then
        _canary_ok=1
    else
        _tried=" $_device "
        _base_idx=$(_pif_rand_idx "$_cnt")
        _try=0
        _max_try=3
        [ "$_cnt" -lt 4 ] && _max_try=$((_cnt - 1))
        while [ "$_try" -lt "$_max_try" ]; do
            _cand_idx=$(( ((_base_idx - 1 + _try) % _cnt) + 1 ))
            _try=$((_try + 1))
            _pick=$(sed -n "${_cand_idx}p" "$_tmp/devices.txt")
            [ -n "$_pick" ] || continue
            _cdev=${_pick%%\|*}
            case "$_tried" in *" $_cdev "*) continue ;; esac
            _tried="${_tried}${_cdev} "
            _device=$_cdev
            _model=${_pick#*\|}
            _product="${_device}_beta"
            echo "- 回退尝试机型：$_model ($_product)"
            if _pif_query_canary "$_product" "$_apikey" "$_tmp"; then
                _canary_ok=1
                break
            fi
        done
    fi
    [ "$_canary_ok" = 1 ] || { safe_rmdir_tree "$_tmp"; echo "! 解析 Canary 构建字段失败（请重试）" >&2; return 1; }

    _patch=""
    if _pif_http_get "$_tmp/sec.html" "https://source.android.com/docs/security/bulletin/pixel"; then
        _patch=$(grep "<td>$_cid" "$_tmp/sec.html" | sed 's/.*<td>\(.*\)<\/td>.*/\1/' | head -n 1)
    fi
    case "$_patch" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
        *) _patch="${_cid}-05" ;;
    esac
    _first_api=$(_pif_first_api "$_device")
    _fp="google/${_product}/${_device}:CANARY/${_id}/${_inc}:user/release-keys"

    _out="$PIF_DIR/custom.pif.prop"
    _pif_load_adv "$_out"
    [ "$_strong" = 1 ] && _s_prov=0

    [ -f "$_out" ] && cp -f "$_out" "$_out.bak" 2>/dev/null || true
    cat > "$_out.tmp" <<EOF
# EnvShield PlayIntegrityFork Fingerprint ($(date '+%Y-%m-%d %H:%M'))
MANUFACTURER=Google
MODEL=$_model
FINGERPRINT=$_fp
BRAND=google
PRODUCT=$_product
DEVICE=$_device
RELEASE=CANARY
ID=$_id
INCREMENTAL=$_inc
TYPE=user
TAGS=release-keys
SECURITY_PATCH=$_patch
DEVICE_INITIAL_SDK_INT=$_first_api

# System Properties
ro.build.fingerprint=$_fp
ro.build.id=$_id
ro.product.device=$_device
ro.product.name=$_product
ro.build.version.security_patch=$_patch
ro.board.first_api_level=32
ro.product.first_api_level=$_first_api

# Advanced Settings
spoofBuild=$_s_build
spoofProps=$_s_props
spoofProvider=$_s_prov
spoofSignature=$_s_sig
spoofVendingFinger=$_s_vf
spoofVendingSdk=$_s_vs
verboseLogs=$_v_log
EOF
    [ -s "$_out.tmp" ] || { safe_rmdir_tree "$_tmp"; rm -f "$_out.tmp"; echo "! 写入指纹文件失败" >&2; return 1; }
    mv -f "$_out.tmp" "$_out"
    chmod 0644 "$_out" 2>/dev/null || true
    safe_rmdir_tree "$_tmp"

    echo "- 已写入 $_out"
    echo "  指纹：$_fp"
    echo "  补丁：$_patch (first_api=$_first_api, spoofProvider=$_s_prov)"
    pif_kill_pi
    echo "- 已重启 GMS DroidGuard 与 Play 商店进程"
    log_msg PIF "fetched $_device/$_id (patch=$_patch, spoofProvider=$_s_prov)"
}
