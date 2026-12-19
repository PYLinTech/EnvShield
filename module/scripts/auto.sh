#!/system/bin/sh
# EnvShield — Zero-Click Default Optimization Engine
# Automates HMA-OSS app-list hiding, initial PIF Canary fetch,
# and keybox-gated TEESimulator scope expansion without overwriting user customizations.

_hma_find_dir() {
    for _d in "$HMA_MISC_DIR"/hide_my_applist_*; do
        [ -d "$_d" ] && { printf '%s' "$_d"; return 0; }
    done
    return 1
}

_hma_rand16() {
    _s=$(LC_ALL=C tr -dc 'a-z0-9' < /dev/urandom 2>/dev/null | head -c 16)
    [ "${#_s}" -ge 8 ] || _s="es$(date '+%s' 2>/dev/null || echo 1000)01"
    printf '%s' "$_s"
}

_hma_is_unconfigured() {
    [ -s "$1" ] || return 0
    _compact=$(tr -d ' \t\r\n' < "$1" 2>/dev/null || true)
    case "$_compact" in
        '{}'|'') return 0 ;;
        *'"scope":{}'*'"templates":{}'*|*'"templates":{}'*'"scope":{}'*) return 0 ;;
    esac
    # Treat configs with empty templates and zero effective per-app rules as unconfigured
    case "$_compact" in
        *'"templates":{}'*)
            case "$_compact" in
                *'"useWhitelist":true'*|\
                *'"applyTemplates":["'*|\
                *'"applyPresets":["'*|\
                *'"applySettingTemplates":["'*|\
                *'"applySettingsPresets":["'*|\
                *'"extraAppList":["'*|\
                *'"extraOppositeAppList":["'*)
                    return 1 ;;
                *)
                    return 0 ;;
            esac
            ;;
    esac
    return 1
}

_hma_input_sig() {
    _his_u=""
    [ -r "$DATA_DIR/hma_blacklist.txt" ] && _his_u="$DATA_DIR/hma_blacklist.txt"
    cksum "$PKG_LIST_FILE" "$BLACKLIST_FILE" "$MODDIR/scripts/auto.sh" $_his_u 2>/dev/null | awk '{ printf "%s:%s;", $1, $2 }'
}

# Pre-seed or refresh HMA-OSS native config.json BEFORE system_server starts.
# Preserves user-edited configs automatically via cksum verification and fast-skips unchanged boots.
auto_hma_sync() {
    _force=0
    [ "${1:-}" = "--force" ] && _force=1

    [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_HMA" = 1 ] || return 0
    [ "$AUTO_HMA_CONFIG" = 1 ] || [ "$_force" = 1 ] || return 0
    [ -r "$PKG_LIST_FILE" ] || return 0

    # Migrate any leftover non-randomized directory from legacy tools
    if [ -d "$HMA_MISC_DIR/hide_my_applist" ] && ! _hma_find_dir >/dev/null 2>&1; then
        mv "$HMA_MISC_DIR/hide_my_applist" "$HMA_MISC_DIR/hide_my_applist_$(_hma_rand16)" 2>/dev/null || true
    fi

    _in_sig=$(_hma_input_sig)
    _hma_dir=$(_hma_find_dir || true)
    _hma_cfg=""
    if [ -n "$_hma_dir" ]; then
        _hma_cfg="$_hma_dir/config.json"
        if [ "$_force" = 0 ] && [ -s "$_hma_cfg" ]; then
            if ! _hma_is_unconfigured "$_hma_cfg"; then
                _saved_sum=""
                _cur_sum=$(cksum < "$_hma_cfg" 2>/dev/null || true)
                read_val _saved_sum "$DATA_DIR/.hma_cksum" || true
                # Preserve user config if cksum changed AND either HMA Manager is installed or EnvShield template was removed
                _still_auto=0
                if [ -n "$_saved_sum" ] && [ "$_cur_sum" = "$_saved_sum" ]; then
                    _still_auto=1
                elif ! grep -q '^org\.frknkrc44\.hma_oss ' "$PKG_LIST_FILE" 2>/dev/null && [ ! -d /data/user/0/org.frknkrc44.hma_oss ] && grep -q '"EnvShield"' "$_hma_cfg" 2>/dev/null; then
                    _still_auto=1
                fi
                if [ "$_still_auto" = 0 ]; then
                    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
                    printf 'user\n' > "$DATA_DIR/.hma_mode"
                    log_msg HMA "preserving existing user config"
                    auto_uid_hide_sync || true
                    return 0
                fi
                # Fast-skip regeneration on boot when neither packages.list nor blacklists changed
                if [ -n "$_in_sig" ] && [ -n "$_saved_sum" ] && [ "$_cur_sum" = "$_saved_sum" ]; then
                    _saved_in=""
                    read_val _saved_in "$DATA_DIR/.hma_in_sig" || true
                    if [ "$_in_sig" = "$_saved_in" ] && [ -r "$DATA_DIR/.hidden_uids" ]; then
                        auto_uid_hide_sync 1 || true
                        return 0
                    fi
                fi
            fi
        fi
    else
        _hma_dir="$HMA_MISC_DIR/hide_my_applist_$(_hma_rand16)"
        mkdir -p "$_hma_dir" 2>/dev/null || { log_msg HMA "failed to create $_hma_dir"; return 1; }
        _hma_cfg="$_hma_dir/config.json"
    fi

    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
    _ES_BL="$BLACKLIST_FILE" _ES_USER_BL="$DATA_DIR/hma_blacklist.txt" _ES_CNT_FILE="$_hma_cfg.cnt" _ES_UID_FILE="$DATA_DIR/.hidden_uids.tmp" awk '
        BEGIN {
            hcnt = 0
            ucnt = 0
            scnt = 0
            bl_paths[1] = ENVIRON["_ES_BL"]
            bl_paths[2] = ENVIRON["_ES_USER_BL"]
            for (bi = 1; bi <= 2; bi++) {
                p = bl_paths[bi]
                if (p == "") continue
                while ((getline line < p) > 0) {
                    gsub(/\r/, "", line)
                    sub(/[ \t]*#.*$/, "", line)
                    gsub(/^[ \t]+|[ \t]+$/, "", line)
                    if (line == "" || line ~ /[^A-Za-z0-9._-]/) continue
                    risky[line] = 1
                }
                close(p)
            }
        }
        NF >= 5 {
            pkg = $1
            uid = $2 + 0
            se = $5
            if (pkg == "" || pkg ~ /[^A-Za-z0-9._-]/) next
            app_id = uid % 100000
            if (app_id < 10000 || app_id > 19999) next
            low = tolower(pkg)

            is_ime = (low ~ /(inputmethod|\.ime$|keyboard|baidu\.input|iflytek\.input|sogou\.input|tencent\.wetype|swiftkey|fcitx|osfans\.trime|florisboard)/)
            is_risky = (pkg in risky) ||
                (!is_ime &&
                 low !~ /(clashofclans|clashroyale|clashmini|clashquest)/ &&
                 low ~ /(kernelsu|ksunext|sukisu|resukisu|mksu|bakasu|magisk|apatch|permissionmanager|lsposed|xposed|vector\.manager|hidemyapplist|hma_oss|shizuku|dhizuku|customiuizer|hyperceiler|tornaco\..*(thanos|shortx)|fakelocation|motion_emulator|luckytool|bootloaderspoofer|adbhelper|termux|mt\.plus|mt\.termex|(^|\.)clash($|\.)|clash(meta|verge|box|ray|forandroid)|flclash|metacubex|v2ray|sagernet|nekobox|nb4a|singbox|nekohasekai\.sfa|mihomo|hiddify|(^|\.)karing($|\.)|getsurfboard|shadowsocks|httpcanary|reqable|remote_capture)/)

            if (is_risky) {
                if (!(pkg in seen_h)) {
                    seen_h[pkg] = 1
                    hidden[++hcnt] = pkg
                }
                if (!(app_id in seen_u)) {
                    seen_u[app_id] = 1
                    hidden_uids[++ucnt] = app_id
                }
                next
            }

            # Ordinary third-party user apps only (exclude OEM privapps, partition preinstalls & IMEs)
            if (is_ime) next
            if (se !~ /^(default|untrusted(_app)?)($|:)/) next
            if (se ~ /:(privapp|partition=(system|system_ext|vendor|product|odm))($|:)/) next
            if (pkg ~ /^(android|com\.android\.|com\.google\.android\.|com\.miui\.|com\.xiaomi\.|com\.qualcomm\.|com\.mediatek\.|com\.oppo\.|com\.oplus\.|com\.oneplus\.|com\.coloros\.|com\.samsung\.|com\.huawei\.|com\.vivo\.|com\.bbk\.|com\.meizu\.|com\.flyme\.|org\.lineageos\.)/) next
            if (low ~ /(launcher|webview)/) next

            if (!(pkg in seen_s)) {
                seen_s[pkg] = 1
                scope[++scnt] = pkg
            }
        }
        END {
            app_cfg = "{\"useWhitelist\":false,\"excludeSystemApps\":true,\"applyTemplates\":[\"EnvShield\"],\"applyPresets\":[\"root_apps\",\"xposed\",\"sus_apps\",\"shizuku_dhizuku\"]}"

            printf "{\n"
            printf "  \"configVersion\": 95,\n"
            printf "  \"detailLog\": false,\n"
            printf "  \"errorOnlyLog\": false,\n"
            printf "  \"maxLogSize\": 512,\n"
            printf "  \"forceMountData\": true,\n"
            printf "  \"disableActivityLaunchProtection\": false,\n"
            printf "  \"altAppDataIsolation\": false,\n"
            printf "  \"altVoldAppDataIsolation\": false,\n"
            printf "  \"skipSystemAppDataIsolation\": true,\n"
            printf "  \"defaultConfig\": %s,\n", app_cfg
            printf "  \"ignoredPackagesForPresets\": [],\n"
            printf "  \"templates\": {\n"
            printf "    \"EnvShield\": {\n"
            printf "      \"isWhitelist\": false,\n"
            printf "      \"appList\": ["
            for (i = 1; i <= hcnt; i++) {
                printf "\"%s\"%s", hidden[i], (i < hcnt ? "," : "")
            }
            printf "]\n"
            printf "    }\n"
            printf "  },\n"
            printf "  \"settingsTemplates\": {},\n"
            printf "  \"disabledHooks\": [],\n"
            printf "  \"scope\": {"
            if (scnt > 0) printf "\n"
            for (i = 1; i <= scnt; i++) {
                printf "    \"%s\": %s%s\n", scope[i], app_cfg, (i < scnt ? "," : "")
            }
            printf "  }\n"
            printf "}\n"
            printf "%d:%d\n", scnt, hcnt > ENVIRON["_ES_CNT_FILE"]
            close(ENVIRON["_ES_CNT_FILE"])
            printf "" > ENVIRON["_ES_UID_FILE"]
            for (i = 1; i <= ucnt; i++) {
                printf "%d\n", hidden_uids[i] >> ENVIRON["_ES_UID_FILE"]
            }
            close(ENVIRON["_ES_UID_FILE"])
        }
    ' "$PKG_LIST_FILE" > "$_hma_cfg.tmp" || {
        rm -f "$_hma_cfg.tmp" "$_hma_cfg.cnt" "$DATA_DIR/.hidden_uids.tmp"
        log_msg HMA "failed to generate config.json"
        return 1
    }

    mv -f "$DATA_DIR/.hidden_uids.tmp" "$DATA_DIR/.hidden_uids" 2>/dev/null || true
    _counts=""
    read_val _counts "$_hma_cfg.cnt" || true
    rm -f "$_hma_cfg.cnt"
    _scnt=${_counts%%:*}
    _hcnt=${_counts#*:}

    if [ -f "$_hma_cfg" ] && cmp -s "$_hma_cfg.tmp" "$_hma_cfg" 2>/dev/null; then
        rm -f "$_hma_cfg.tmp"
        [ -n "$_in_sig" ] && printf '%s\n' "$_in_sig" > "$DATA_DIR/.hma_in_sig"
        printf '%s\n' "${_scnt:-0}" > "$DATA_DIR/.hma_scope_cnt"
        printf 'auto\n' > "$DATA_DIR/.hma_mode"
        auto_uid_hide_sync 1 || true
        return 0
    fi

    if [ ! -s "$_hma_cfg.tmp" ]; then
        rm -f "$_hma_cfg.tmp"
        log_msg HMA "generated empty config.json, aborting write"
        return 1
    fi
    mv -f "$_hma_cfg.tmp" "$_hma_cfg"
    chown -R 1000:1000 "$_hma_dir" 2>/dev/null || chown 1000:1000 "$_hma_dir" "$_hma_cfg" 2>/dev/null || true
    chmod 0700 "$_hma_dir" 2>/dev/null || true
    chmod 0600 "$_hma_cfg" 2>/dev/null || true
    chcon --reference="$HMA_MISC_DIR" "$_hma_dir" "$_hma_cfg" 2>/dev/null || \
        chcon u:object_r:system_data_file:s0 "$_hma_dir" "$_hma_cfg" 2>/dev/null || true

    cksum < "$_hma_cfg" > "$DATA_DIR/.hma_cksum" 2>/dev/null || true
    [ -n "$_in_sig" ] && printf '%s\n' "$_in_sig" > "$DATA_DIR/.hma_in_sig"
    printf '%s\n' "${_scnt:-0}" > "$DATA_DIR/.hma_scope_cnt"
    printf 'auto\n' > "$DATA_DIR/.hma_mode"
    log_msg HMA "auto-configured ${_scnt:-0} user apps (hidden ${_hcnt:-0} installed risky pkgs + presets) -> ${_hma_dir##*/}"
    auto_uid_hide_sync 1 || true
}

# Collect installed blacklisted appids into $DATA_DIR/.hidden_uids (used when HMA is disabled/user-mode)
_auto_collect_hidden_uids() {
    [ -r "$PKG_LIST_FILE" ] || return 1
    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
    _ES_BL="$BLACKLIST_FILE" _ES_USER_BL="$DATA_DIR/hma_blacklist.txt" awk '
        BEGIN {
            bl_paths[1] = ENVIRON["_ES_BL"]
            bl_paths[2] = ENVIRON["_ES_USER_BL"]
            for (bi = 1; bi <= 2; bi++) {
                p = bl_paths[bi]
                if (p == "") continue
                while ((getline line < p) > 0) {
                    gsub(/\r/, "", line)
                    sub(/[ \t]*#.*$/, "", line)
                    gsub(/^[ \t]+|[ \t]+$/, "", line)
                    if (line == "" || line ~ /[^A-Za-z0-9._-]/) continue
                    risky[line] = 1
                }
                close(p)
            }
        }
        NF >= 2 {
            pkg = $1
            app_id = ($2 + 0) % 100000
            if (pkg == "" || pkg ~ /[^A-Za-z0-9._-]/ || app_id < 10000 || app_id > 19999) next
            low = tolower(pkg)
            is_ime = (low ~ /(inputmethod|\.ime$|keyboard|baidu\.input|iflytek\.input|sogou\.input|tencent\.wetype|swiftkey|fcitx|osfans\.trime|florisboard)/)
            is_risky = (pkg in risky) ||
                (!is_ime &&
                 low !~ /(clashofclans|clashroyale|clashmini|clashquest)/ &&
                 low ~ /(kernelsu|ksunext|sukisu|resukisu|mksu|bakasu|magisk|apatch|permissionmanager|lsposed|xposed|vector\.manager|hidemyapplist|hma_oss|shizuku|dhizuku|customiuizer|hyperceiler|tornaco\..*(thanos|shortx)|fakelocation|motion_emulator|luckytool|bootloaderspoofer|adbhelper|termux|mt\.plus|mt\.termex|(^|\.)clash($|\.)|clash(meta|verge|box|ray|forandroid)|flclash|metacubex|v2ray|sagernet|nekobox|nb4a|singbox|nekohasekai\.sfa|mihomo|hiddify|(^|\.)karing($|\.)|getsurfboard|shadowsocks|httpcanary|reqable|remote_capture)/)
            if (is_risky && !(app_id in seen)) {
                seen[app_id] = 1
                print app_id
            }
        }
    ' "$PKG_LIST_FILE" > "$DATA_DIR/.hidden_uids.tmp" 2>/dev/null || {
        rm -f "$DATA_DIR/.hidden_uids.tmp"
        return 1
    }
    mv -f "$DATA_DIR/.hidden_uids.tmp" "$DATA_DIR/.hidden_uids"
}

# Sync installed hidden appids to patched KernelSU LKM getpriority filter (no-op on stock KSU).
# Usage: auto_uid_hide_sync [reuse_cached_file=0|1]
# Sets: _UIDHIDE_ACTIVE=0|1, _UIDHIDE_SYNCED_CNT
auto_uid_hide_sync() {
    _uh_reuse=${1:-0}
    _UIDHIDE_ACTIVE=0
    _UIDHIDE_SYNCED_CNT=0
    [ -x "$UIDCTL_BIN" ] || return 0

    _uh_st=$("$UIDCTL_BIN" status 2>/dev/null || true)
    case "$_uh_st" in
        *uid_hide_supported=1*) ;;
        *) return 0 ;;
    esac

    if [ "${ENABLE_LKM_UID_HIDE:-1}" != "1" ]; then
        "$UIDCTL_BIN" enable 0 >/dev/null 2>&1 || true
        log_msg UIDHIDE "kernel UID filter paused by config"
        return 0
    fi

    if [ "$_uh_reuse" != "1" ] || [ ! -r "$DATA_DIR/.hidden_uids" ]; then
        _auto_collect_hidden_uids || return 0
    fi

    "$UIDCTL_BIN" enable 1 >/dev/null 2>&1 || true
    _uh_cnt=$("$UIDCTL_BIN" sync-file "$DATA_DIR/.hidden_uids" 2>/dev/null || true)
    case "$_uh_cnt" in
        ''|*[!0-9]*) return 1 ;;
    esac
    _UIDHIDE_ACTIVE=1
    _UIDHIDE_SYNCED_CNT="$_uh_cnt"
    log_msg UIDHIDE "synced ${_uh_cnt} installed hidden appid(s) to kernel"
    return 0
}

# Sync Vector enabled module scopes into dex2oat64/dex2oat32 config trailers.
# Non-scoped user apps compile cleanly via stock dex2oat (eliminates ART ODEX inlining flag leaks).
# Sets: _DEX2OAT_SYNCED=0|1, _DEX2OAT_SCOPE_CNT, _DEX2OAT_ALL_APPS
auto_dex2oat_sync() {
    _DEX2OAT_SYNCED=0
    _DEX2OAT_SCOPE_CNT=0
    _DEX2OAT_ALL_APPS=0
    [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_VECTOR" = 1 ] || return 0
    [ -x "$DEX2OAT_CTL_BIN" ] || return 0

    _d2o_en=${VECTOR_DEX2OAT_GUARD:-1}
    _d2o_changed=0
    _d2o_any=0

    for _d2o_bin in "$MODDIR/plugins/vector/bin/dex2oat64" "$MODDIR/plugins/vector/bin/dex2oat32"; do
        [ -f "$_d2o_bin" ] || continue
        _d2o_out=$("$DEX2OAT_CTL_BIN" sync "$_d2o_bin" "$_d2o_en" "$VECTOR_DB_FILE" 2>/dev/null || true)
        [ -n "$_d2o_out" ] || continue
        _d2o_any=1
        for _kv in $_d2o_out; do
            case "$_kv" in
                scope_count=*) _DEX2OAT_SCOPE_CNT=${_kv#scope_count=} ;;
                all_apps=*)    _DEX2OAT_ALL_APPS=${_kv#all_apps=} ;;
                changed=1)     _d2o_changed=1 ;;
            esac
        done
    done
    [ "$_d2o_any" = 1 ] || return 0

    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
    printf '%s\n' "${_DEX2OAT_SCOPE_CNT:-0}" > "$DATA_DIR/.dex2oat_scope_cnt"
    printf '%s\n' "${_DEX2OAT_ALL_APPS:-0}" > "$DATA_DIR/.dex2oat_all_apps"
    _DEX2OAT_SYNCED=1

    if [ "$_d2o_changed" = 1 ]; then
        if [ "$_d2o_en" != 1 ]; then
            log_msg VECTOR "dex2oat guard disabled (Vector default compilation)"
        elif [ "$_DEX2OAT_ALL_APPS" = 1 ]; then
            log_msg VECTOR "dex2oat guard fallback (auto_include module active)"
        else
            log_msg VECTOR "dex2oat guard synced (${_DEX2OAT_SCOPE_CNT} scoped user app(s))"
        fi
    fi
    return 0
}

# Scan & reset pre-existing tainted non-scoped /data/app ODEX artifacts containing inline-max-code-units=.
# Sets: _DEX2OAT_CLEANED_CNT
auto_dex2oat_clean() {
    _DEX2OAT_CLEANED_CNT=0
    [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_VECTOR" = 1 ] && [ "${VECTOR_DEX2OAT_GUARD:-1}" = 1 ] || return 0
    [ -x "$DEX2OAT_CTL_BIN" ] || return 0
    _d2o_bin="$MODDIR/plugins/vector/bin/dex2oat64"
    [ -f "$_d2o_bin" ] || return 0

    _d2o_cmd="${ENVSHIELD_CMD_BIN:-cmd}"
    command -v "$_d2o_cmd" >/dev/null 2>&1 || return 0
    _d2o_root="${ENVSHIELD_DATA_APP_DIR:-/data/app}"

    _d2o_pkgs=$("$DEX2OAT_CTL_BIN" scan-tainted "$_d2o_bin" "$_d2o_root" 2>/dev/null || true)
    [ -n "$_d2o_pkgs" ] || return 0

    _d2o_seen=" "
    for _d2o_pkg in $_d2o_pkgs; do
        case "$_d2o_pkg" in
            ''|*[!A-Za-z0-9._]*) continue ;;
        esac
        case "$_d2o_seen" in *" $_d2o_pkg "*) continue ;; esac
        _d2o_seen="${_d2o_seen}${_d2o_pkg} "
        if "$_d2o_cmd" package compile --reset "$_d2o_pkg" >/dev/null 2>&1; then
            _DEX2OAT_CLEANED_CNT=$((_DEX2OAT_CLEANED_CNT + 1))
        fi
    done

    if [ "$_DEX2OAT_CLEANED_CNT" -gt 0 ]; then
        log_msg VECTOR "reset ${_DEX2OAT_CLEANED_CNT} tainted non-scoped ODEX package(s)"
    fi
    return 0
}

# Shared atomic JSON "apps" array editor for TEESimulator config.json
# Usage: teesim_edit_apps <add|remove> <newline-separated pkg list>
# Returns: 0 = modified, 3 = unchanged (no-op), 2 = invalid/missing apps array
teesim_edit_apps() {
    _te_act=$1
    _te_pkgs=$2
    _cf="$TEESIM_DIR/config.json"
    mkdir -p "$TEESIM_DIR" 2>/dev/null || return 2
    if [ ! -s "$_cf" ] && [ -f "$MODDIR/plugins/teesim/config.default.json" ]; then
        cp -f "$MODDIR/plugins/teesim/config.default.json" "$_cf"
    fi
    [ -r "$_cf" ] || return 2

    _TS_ACT="$_te_act" _TS_PKGS="$_te_pkgs" awk '
        BEGIN {
            act = ENVIRON["_TS_ACT"]
            n = split(ENVIRON["_TS_PKGS"], req, "\n")
            rcnt = 0
            for (i = 1; i <= n; i++) {
                if (req[i] != "") {
                    req_list[++rcnt] = req[i]
                    req_set[req[i]] = 1
                }
            }
            buf = ""
        }
        { buf = (NR == 1 ? $0 : buf "\n" $0) }
        END {
            len = length(buf)
            scan = 1; lbr = 0
            while (scan <= len) {
                rel = index(substr(buf, scan), "\"apps\"")
                if (rel == 0) break
                p = scan + rel - 1
                i = p + 6
                while (i <= len && substr(buf, i, 1) ~ /[ \t\r\n]/) i++
                if (substr(buf, i, 1) == ":") {
                    i++
                    while (i <= len && substr(buf, i, 1) ~ /[ \t\r\n]/) i++
                    if (substr(buf, i, 1) == "[") { lbr = i; break }
                }
                scan = p + 6
            }
            if (lbr == 0) exit 2
            i = lbr + 1; in_q = 0; rbr = 0
            while (i <= len) {
                c = substr(buf, i, 1)
                if (c == "\\" && in_q) { i += 2; continue }
                if (c == "\"") in_q = !in_q
                else if (c == "]" && !in_q) { rbr = i; break }
                i++
            }
            if (rbr == 0) exit 2

            inner = substr(buf, lbr + 1, rbr - lbr - 1)
            cnt = 0; pos = 1; ilen = length(inner)
            while (pos <= ilen) {
                q1 = index(substr(inner, pos), "\"")
                if (q1 == 0) break
                s = pos + q1
                q2 = index(substr(inner, s), "\"")
                if (q2 == 0) break
                item = substr(inner, s, q2 - 1)
                pos = s + q2
                if (item != "" && !(item in seen)) {
                    seen[item] = 1
                    items[++cnt] = item
                }
            }

            changed = 0
            out_cnt = 0
            if (act == "add") {
                for (j = 1; j <= cnt; j++) out[++out_cnt] = items[j]
                for (j = 1; j <= rcnt; j++) {
                    if (!(req_list[j] in seen)) {
                        seen[req_list[j]] = 1
                        out[++out_cnt] = req_list[j]
                        changed = 1
                    }
                }
            } else if (act == "remove") {
                for (j = 1; j <= cnt; j++) {
                    if (items[j] in req_set) changed = 1
                    else out[++out_cnt] = items[j]
                }
            } else {
                exit 2
            }
            if (!changed) exit 3

            if (out_cnt == 0) {
                rep = "[]"
            } else {
                rep = "[\n"
                for (j = 1; j <= out_cnt; j++) {
                    rep = rep "        \"" out[j] "\"" (j < out_cnt ? ",\n" : "\n")
                }
                rep = rep "      ]"
            }
            printf "%s%s%s\n", substr(buf, 1, lbr - 1), rep, substr(buf, rbr + 1)
        }
    ' "$_cf" > "$_cf.tmp"
    _rc=$?
    if [ "$_rc" = 0 ] && [ -s "$_cf.tmp" ]; then
        cp -f "$_cf" "$_cf.bak" 2>/dev/null || true
        mv -f "$_cf.tmp" "$_cf"
        chmod 0644 "$_cf" 2>/dev/null || true
        return 0
    fi
    rm -f "$_cf.tmp"
    return "$_rc"
}

# Auto-expand TEESimulator attestation scope ONLY when a valid keybox.xml is present.
# Never forces software self-signed attestation on detectors without a real keybox.
auto_teesim_sync() {
    _TEESIM_SYNC_CHANGED=0
    [ "$ENABLE_TEESIM" = 1 ] && [ "$AUTO_TEESIM_SCOPE" = 1 ] || return 0
    [ -s "$TEESIM_DIR/keybox.xml" ] || return 0
    grep -q '<Keybox' "$TEESIM_DIR/keybox.xml" 2>/dev/null || return 0
    [ -r "$PKG_LIST_FILE" ] || return 0

    _extra=$(awk '
        {
            pkg = $1
            app_id = ($2 + 0) % 100000
            if (app_id < 10000 || app_id > 19999 || pkg ~ /[^A-Za-z0-9._-]/) next
            low = tolower(pkg)
            if (low ~ /(duckdetector|keyattestation|nativecheck|nativetest|riskdetector|applistdetector|byxiaorun\.detector|luna\.safe\.luna|integritycheck|playintegrity|tbsafetychecker|safetynetchecker|rootcheck|rootdetector|femboydetector|lingqing\.detector|rookie\.detector|disclosure|suisho\.rc|garfieldhan|reveny\.native|vvb2060\.keyattestation|mahoshojo|holmes|zhenxi\.hunter)/) {
                print pkg
            }
        }
    ' "$PKG_LIST_FILE" 2>/dev/null || true)
    [ -n "$_extra" ] || return 0

    if teesim_edit_apps add "$_extra"; then
        _TEESIM_SYNC_CHANGED=1
        log_msg TEESIM "auto-synced detector apps into attestation scope (keybox present)"
    fi
}

# Auto-align PIF with keybox.xml and fetch initial Canary fingerprint on first boot if missing.
auto_pif_bootstrap() {
    [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_PIF" = 1 ] || return 0
    . "$MODDIR/scripts/pif.sh"

    if [ "$ENABLE_TEESIM" = 1 ] && [ -s "$TEESIM_DIR/keybox.xml" ] && [ -s "$PIF_DIR/custom.pif.prop" ]; then
        if grep -q '^spoofProvider=1' "$PIF_DIR/custom.pif.prop" 2>/dev/null; then
            if sed 's/^spoofProvider=1/spoofProvider=0/' "$PIF_DIR/custom.pif.prop" > "$PIF_DIR/custom.pif.prop.tmp" 2>/dev/null && [ -s "$PIF_DIR/custom.pif.prop.tmp" ]; then
                mv -f "$PIF_DIR/custom.pif.prop.tmp" "$PIF_DIR/custom.pif.prop"
                pif_kill_pi
                log_msg PIF "auto-aligned spoofProvider=0 with keybox.xml"
            else
                rm -f "$PIF_DIR/custom.pif.prop.tmp"
            fi
        fi
    fi

    [ "$AUTO_PIF_FETCH" = 1 ] || return 0
    { [ -s "$PIF_DIR/custom.pif.prop" ] || [ -s "$PIF_DIR/pif.prop" ]; } && return 0

    (
        for _wait in 6 20 45; do
            sleep "$_wait"
            [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] && exit 0
            { [ -s "$PIF_DIR/custom.pif.prop" ] || [ -s "$PIF_DIR/pif.prop" ]; } && exit 0
            if pif_fetch >/dev/null 2>&1; then
                ksu_update_desc
                exit 0
            fi
        done
        log_msg PIF "initial auto-fetch deferred (network unavailable)"
    ) </dev/null >/dev/null 2>&1 &
}
