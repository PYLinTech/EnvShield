#!/system/bin/sh
# EnvShield — Lazy-Loaded Administrative CLI Handlers
# Sourced by bin/envctl only for infrequent management commands so hot WebUI requests stay minimal.

_rule_path() {
    case "$1" in
        hma_blacklist)  printf '%s/hma_blacklist.txt' "$DATA_DIR" ;;
        sus_path)       printf '%s/sus_path.txt' "$SUSFS_DIR" ;;
        sus_mount)      printf '%s/sus_mount.txt' "$SUSFS_DIR" ;;
        try_umount)     printf '%s/try_umount.txt' "$SUSFS_DIR" ;;
        sus_path_loop)  printf '%s/sus_path_loop.txt' "$SUSFS_DIR" ;;
        nohello_umount) printf '%s/umount' "$NOHELLO_DIR" ;;
        teesim_config)  printf '%s/config.json' "$TEESIM_DIR" ;;
        *)              return 1 ;;
    esac
}

cmd_status() {
    cfg_load
    _probe_runtime 0
    _read_sys_zero_fork
    probe_sys_props
    _detect_preset_var _preset

    _sus="未检测到 SUSFS 内核"
    if [ "$_sus_active" = 1 ]; then _sus="已激活 (${_sus_ver:-ok})"
    elif [ "$ENABLE_SUSFS" = 0 ]; then _sus="已手动关闭"
    fi

    _nh="停用"
    if [ "$ENABLE_ZYGISK" != 1 ] && [ "$ENABLE_NOHELLO" != 0 ]; then _nh="未加载（依赖 ReZygisk 未启用）"
    elif [ "$_nh_eff" = 1 ]; then _nh="运行中 (配置=$ENABLE_NOHELLO)"
    elif [ "$ENABLE_NOHELLO" = "auto" ] && [ "$_sus_active" = 1 ]; then _nh="自动让位 SUSFS"
    fi

    _ts="停用"
    if [ "$ENABLE_TEESIM" = 1 ]; then
        [ "$_ts_run" = 1 ] && _ts="运行中" || _ts="已启用（守护未运行）"
        [ "$_ts_kb" = 1 ] && _ts="$_ts · keybox 已就绪" || _ts="$_ts · 未放 keybox.xml"
    fi

    _pf="停用"
    if [ "$ENABLE_PIF" = 1 ]; then
        if [ "$ENABLE_ZYGISK" != 1 ]; then _pf="未加载（依赖 ReZygisk 未启用）"
        elif [ "$_pif_configured" = 1 ]; then _pf="已启用 · ${_pif_model:-指纹已配置}${_pif_patch:+ ($_pif_patch)}"
        else _pf="已启用 · 未拉取指纹（执行 envctl pif-fetch）"
        fi
    fi

    _hm="停用"
    if [ "$ENABLE_HMA" = 1 ]; then
        if [ "$ENABLE_ZYGISK" != 1 ]; then _hm="未加载（依赖 ReZygisk 未启用）"
        elif [ "$_hma_run" = 1 ]; then _hm="运行中 (system_server 已注入)"
        elif [ "$_hma_wm" = 2 ]; then _hm="冲突已跳过"
        else _hm="未注入 system_server（请重启）"
        fi
        if [ "$_hma_mode" = "auto" ]; then _hm="$_hm · 自动规则 (${_hma_scnt:-0} 应用)"
        elif [ "$_hma_mode" = "user" ]; then _hm="$_hm · 自定义规则"
        fi
    fi

    _vc="停用"
    if [ "$ENABLE_VECTOR" = 1 ]; then
        if [ "$ENABLE_ZYGISK" != 1 ]; then _vc="未加载（依赖 ReZygisk 未启用）"
        elif [ "$_vec_run" = 1 ]; then _vc="运行中"
        else _vc="已启用（守护未运行）"
        fi
        if [ "$ENABLE_ZYGISK" = 1 ] && [ "${VECTOR_DEX2OAT_GUARD:-1}" = 1 ]; then
            if [ "${_d2o_all:-0}" = 1 ]; then
                _vc="$_vc · 纯净编译回退（全量作用域）"
            else
                _vc="$_vc · 纯净编译 (${_d2o_scnt:-0} 作用域)"
            fi
        fi
    fi

    case "$_prop_adb_mode" in
        wifi) _adb_txt="已开启 (USB + 无线)" ;;
        usb)  _adb_txt="已开启 (USB)" ;;
        *)    _adb_txt="已关闭" ;;
    esac

    echo "================ EnvShield 状态 ================"
    echo "内核版本    : $_kern"
    echo "SELinux     : $_sel"
    echo "ADB 调试    : $_adb_txt"
    echo "场景方案    : $_preset"
    echo "ReZygisk    : $([ "$ENABLE_ZYGISK" = 1 ] && echo "已启用 (注入状态: $_zt)" || echo "停用")"
    echo "SUSFS       : $_sus"
    echo "NoHello     : $_nh"
    echo "属性加固    : $([ "$ENABLE_PROPS" = 1 ] && echo "已启用 (vb=${_prop_vb_state:-?}, state=${_prop_vb_lock:-?})" || echo "停用")"
    echo "TEESimulator: $_ts"
    echo "PIFork      : $_pf"
    echo "HMA-OSS     : $_hm"
    echo "Vector(LSP) : $_vc"
    [ "$_zmods_json" != "[]" ] && echo "Zygisk 插件 : $_zmods_json"
    echo "================================================"
    if [ "${1:-}" = "--refresh" ]; then ksu_update_desc; fi
}

cmd_hma_sync() {
    . "$MODDIR/scripts/auto.sh"
    cfg_load
    _hs_parts=""
    _hs_add() { [ -n "$_hs_parts" ] && _hs_parts="${_hs_parts}、$1" || _hs_parts="$1"; }
    _hs_need_reboot=0
    _hs_hma_ran=0
    _UIDHIDE_ACTIVE=0
    _UIDHIDE_SYNCED_CNT=0

    # 1. HMA-OSS app hiding rules (installed-only blacklist + third-party scope; also syncs kernel UID bitmap)
    if [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_HMA" = 1 ]; then
        _hs_hma_ran=1
        auto_hma_sync "${1:-}" || _fail "同步 HMA 隐藏规则失败"
        _hm=""; read_val _hm "$DATA_DIR/.hma_mode" || true
        if [ "$_hm" = "user" ]; then
            _hs_add "HMA 保留手动规则"
        else
            _sc=0; read_int _sc "$DATA_DIR/.hma_scope_cnt" || _sc=0
            _hma_probe_status
            if [ "$_hma_run" = 1 ]; then
                _hs_add "HMA（${_sc} 个应用，已热重载）"
            else
                _hs_need_reboot=1
                _hs_add "HMA（${_sc} 个应用，重启生效）"
            fi
        fi
    fi

    # 2. Kernel UID-hide bitmap (sync directly when HMA did not run)
    [ "$_hs_hma_ran" = 1 ] || auto_uid_hide_sync || true
    if [ "${_UIDHIDE_ACTIVE:-0}" = 1 ]; then
        _hs_add "内核 UID 隐藏（${_UIDHIDE_SYNCED_CNT} 项，已生效）"
    fi

    # 3. TEESimulator detector scope (hot-reload teesim only if config changed)
    if [ "$ENABLE_TEESIM" = 1 ] && [ "$AUTO_TEESIM_SCOPE" = 1 ]; then
        auto_teesim_sync || true
        if [ "${_TEESIM_SYNC_CHANGED:-0}" = 1 ]; then
            . "$MODDIR/scripts/plugins.sh"
            plugins_reload_daemons
            _hs_add "密钥证明范围（已重载）"
        fi
    fi

    # 4. Vector dex2oat scope guard + tainted non-scoped ODEX cleanup
    if [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_VECTOR" = 1 ]; then
        auto_dex2oat_sync || true
        if [ "${VECTOR_DEX2OAT_GUARD:-1}" = 1 ]; then
            auto_dex2oat_clean || true
            if [ "${_DEX2OAT_CLEANED_CNT:-0}" -gt 0 ]; then
                _hs_add "纯净编译（清理 ${_DEX2OAT_CLEANED_CNT} 个残留 ODEX）"
            elif [ "${_DEX2OAT_ALL_APPS:-0}" = 1 ]; then
                _hs_add "纯净编译（全量作用域回退）"
            elif [ "${_DEX2OAT_SYNCED:-0}" = 1 ]; then
                _hs_add "纯净编译（${_DEX2OAT_SCOPE_CNT} 个作用域）"
            fi
        fi
    fi

    [ -n "$_hs_parts" ] || _fail "当前无启用中的可同步隐藏组件"
    if [ "$_hs_need_reboot" = 1 ]; then
        : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
    fi
    _ok_reply "已同步：${_hs_parts}" fast
}

cmd_lkm_patch() {
    _lp_act=${1:-status}
    cfg_load
    lkm_probe_status
    case "$_lp_act" in
        status)
            if [ "$JSON_MODE" = 1 ]; then
                _set_bool _bl_el  "$_lkm_eligible"
                _set_bool _bl_res "$_lkm_can_restore"
                _set_bool _bl_sup "$_lkm_supported"
                _set_bool _bl_en  "$_lkm_enabled"
                _set_bool _bl_hk  "$_lkm_hook"
                json_esc _el_kmi  "$_lkm_kmi"
                json_esc _el_part "$_lkm_part"
                json_esc _el_tag  "$_lkm_tag"
                json_esc _el_rsn  "$_lkm_reason"
                printf '{"ok":true,"lkm_patch":{"eligible":%s,"can_restore":%s,"supported":%s,"enabled":%s,"hook_active":%s,"hidden_count":%s,"kmi":"%s","partition":"%s","base_tag":"%s","reason":"%s"}}\n' \
                    "$_bl_el" "$_bl_res" "$_bl_sup" "$_bl_en" "$_bl_hk" "${_lkm_hidden_cnt:-0}" \
                    "$_el_kmi" "$_el_part" "$_el_tag" "$_el_rsn"
            else
                echo "KSU Version : ${_lkm_ksu_ver} (LKM=${_lkm_is_lkm})"
                echo "KMI / Part  : ${_lkm_kmi:-unknown} / ${_lkm_part:-unknown}"
                echo "Active      : ${_lkm_supported} (enabled=${_lkm_enabled}, hook=${_lkm_hook}, hidden=${_lkm_hidden_cnt})"
                echo "Eligible    : ${_lkm_eligible}${_lkm_reason:+ ($_lkm_reason)}"
            fi ;;
        apply)
            [ "$_lkm_eligible" = 1 ] || _fail "${_lkm_reason:-当前环境不满足安全修补条件}"
            lkm_verify_ko "$_lkm_ko_path" "$_lkm_kmi" || _fail "LKM 镜像 SHA-256 校验失败，已中止修补"
            _lp_err=$("$KSUD_BIN" boot-patch -f -m "$_lkm_ko_path" 2>&1) || {
                log_msg LKM "boot-patch apply failed: $_lp_err"
                _fail "修补 ${_lkm_part} 失败，原分区未受影响"
            }
            log_msg LKM "patched ${_lkm_part} with ${_lkm_kmi}_kernelsu.ko (${_lkm_tag})"
            : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
            _ok_reply "已修补 ${_lkm_part}（${_lkm_kmi}），请重启生效" fast ;;
        restore)
            [ "$_lkm_can_restore" = 1 ] || _fail "${_lkm_reason:-当前环境不支持还原官方 LKM}"
            _lp_err=$("$KSUD_BIN" boot-patch -f 2>&1) || {
                log_msg LKM "boot-patch restore failed: $_lp_err"
                _fail "还原官方 LKM 失败"
            }
            log_msg LKM "restored official KernelSU LKM via ksud boot-patch -f"
            : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
            _ok_reply "已还原官方版本，请重启生效" fast ;;
        toggle)
            _tv=${2:-}
            case "$_tv" in 0|1) ;; *) _fail "用法：envctl lkm-patch toggle <0|1>" ;; esac
            cfg_set ENABLE_LKM_UID_HIDE "$_tv"
            cfg_load
            . "$MODDIR/scripts/auto.sh"
            auto_uid_hide_sync || true
            if [ "$_tv" = 1 ]; then
                _ok_reply "已开启进程 UID 隐藏" fast
            else
                _ok_reply "已暂停进程 UID 隐藏" fast
            fi ;;
        *)
            _fail "用法：envctl lkm-patch <status|apply|restore|toggle>" ;;
    esac
}

cmd_teesim_apps() {
    _act=${1:-}
    _pkg=${2:-}
    case "$_act" in
        add|remove) ;;
        *) _fail "用法：envctl teesim-apps <add|remove> <包名>" ;;
    esac
    case "$_pkg" in
        [A-Za-z]*.*[A-Za-z0-9_]) ;;
        *) _fail "包名格式无效（示例：com.example.app）" ;;
    esac
    case "$_pkg" in
        *[!A-Za-z0-9._-]*|*..*) _fail "包名包含非法字符" ;;
    esac
    [ "${#_pkg}" -le 128 ] || _fail "包名长度超出限制"

    . "$MODDIR/scripts/auto.sh"
    teesim_edit_apps "$_act" "$_pkg"
    _rc=$?
    cfg_load
    if [ "$_rc" = 3 ]; then
        if [ "$_act" = "add" ]; then
            _ok_reply "该包名已在证明作用域中" fast
        else
            _ok_reply "作用域中未找到该包名" fast
        fi
        return 0
    elif [ "$_rc" != 0 ]; then
        _fail "config.json 中未找到合法的 apps 数组，请检查或重置默认配置"
    fi

    if [ "$_act" = "add" ]; then
        _ok_reply "已添加 ${_pkg}（点击「重载守护」即可生效）" fast
    else
        _ok_reply "已移除 ${_pkg}（点击「重载守护」即可生效）" fast
    fi
}

cmd_boot_hash() {
    _val=${1:-}
    cfg_load
    if [ -z "$_val" ]; then
        _cur=$(getprop ro.boot.vbmeta.digest 2>/dev/null || true)
        _ok_reply "${_cur:-未设置}" none
        return 0
    fi
    if [ "$_val" = "clear" ]; then
        rm -f "$DATA_DIR/boot_hash.txt"
        : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
        _ok_reply "已清除自定义 VerifiedBootHash（重启恢复原生值）" fast
        return 0
    fi
    _clean=$(printf '%s' "$_val" | tr -dc '0-9a-fA-F' | tr 'A-F' 'a-f')
    [ "${#_clean}" -eq 64 ] || _fail "VerifiedBootHash 必须为 64 位十六进制 SHA-256 字符串"
    mkdir -p "$DATA_DIR" 2>/dev/null || _fail "无法创建目录：$DATA_DIR"
    printf '%s\n' "$_clean" > "$DATA_DIR/boot_hash.txt"
    chmod 0644 "$DATA_DIR/boot_hash.txt" 2>/dev/null || true
    [ -n "$RESETPROP_BIN" ] && "$RESETPROP_BIN" -n ro.boot.vbmeta.digest "$_clean" >/dev/null 2>&1 || true
    _ok_reply "已保存并应用 VerifiedBootHash" fast
}

cmd_scan_risky_apps() {
    _scan_risky_apps
    if [ "$JSON_MODE" = 1 ]; then
        printf '{"ok":true,"risky_apps":%s}\n' "$_risky_json"
    elif [ -n "$_risky_list" ]; then
        printf '%s\n' "$_risky_list"
    else
        echo "未检测到常见敏感包名"
    fi
}

cmd_rule_get() {
    _rf=$(_rule_path "$1") || _fail "不支持的规则标识：$1"
    _content=""
    if [ -r "$_rf" ]; then
        _content=$(cat "$_rf" 2>/dev/null)
    elif [ "$1" = "hma_blacklist" ]; then
        _content='# EnvShield 自定义应用隐藏黑名单（每行一个包名，追加于内置清单之上）
# 示例：com.example.roottool'
    fi
    if [ "$JSON_MODE" = 1 ]; then
        json_esc _rg_id "$1"
        json_esc _rg_rf "$_rf"
        json_esc _rg_ct "$_content"
        printf '{"ok":true,"id":"%s","path":"%s","content":"%s"}\n' \
            "$_rg_id" "$_rg_rf" "$_rg_ct"
    else
        printf '%s\n' "$_content"
    fi
}

cmd_rule_set() {
    _rid=${1:-}
    _b64=${2:-}
    _rf=$(_rule_path "$1") || _fail "不支持的规则标识：$1"
    [ "${#_b64}" -le 45000 ] || _fail "规则内容超出 32 KB 上限"

    _rdir=${_rf%/*}
    mkdir -p "$_rdir" 2>/dev/null || _fail "无法创建目录：$_rdir"

    if [ -z "$_b64" ]; then
        : > "$_rf.tmp"
    else
        _dec_ok=0
        if [ -x /data/adb/ksu/bin/busybox ]; then
            printf '%s' "$_b64" | /data/adb/ksu/bin/busybox base64 -d 2>/dev/null | tr -d '\r' > "$_rf.tmp" && _dec_ok=1
        elif command -v base64 >/dev/null 2>&1; then
            printf '%s' "$_b64" | base64 -d 2>/dev/null | tr -d '\r' > "$_rf.tmp" && _dec_ok=1
        fi
        [ "$_dec_ok" = 1 ] || { rm -f "$_rf.tmp"; _fail "规则解码失败"; }
    fi

    if [ "$_rid" = "teesim_config" ]; then
        _trim=$(tr -d ' \t\r\n' < "$_rf.tmp")
        case "$_trim" in
            '{'*'}') ;;
            *) rm -f "$_rf.tmp"; _fail "config.json 必须为合法 JSON 对象（以 { 开头、} 结尾）" ;;
        esac
    fi

    [ -f "$_rf" ] && cp -f "$_rf" "$_rf.bak" 2>/dev/null || true
    mv -f "$_rf.tmp" "$_rf"
    chmod 0644 "$_rf" 2>/dev/null || true

    cfg_load
    if [ "$_rid" = "teesim_config" ]; then
        _ok_reply "已保存 config.json（点击「重载守护」即可生效）" fast
    elif [ "$_rid" = "nohello_umount" ]; then
        _ok_reply "已保存 NoHello 卸载规则（新启动应用即时生效，无需重启）" fast
    elif [ "$_rid" = "hma_blacklist" ]; then
        . "$MODDIR/scripts/auto.sh"
        if [ "$AUTO_HMA_CONFIG" = 1 ] && [ "$ENABLE_HMA" = 1 ] && [ "$ENABLE_ZYGISK" = 1 ]; then
            auto_hma_sync || true
            _hm=""; read_val _hm "$DATA_DIR/.hma_mode" || true
            if [ "$_hm" = "auto" ]; then
                _hma_probe_status
                if [ "$_hma_run" = 1 ]; then
                    _ok_reply "已保存并同步自定义黑名单（已即时生效）" fast
                else
                    : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
                    _ok_reply "已保存并同步自定义黑名单（重启设备后生效）" fast
                fi
                return 0
            fi
            _ok_reply "已保存自定义黑名单（HMA 为手动规则未覆盖，内核位图已同步）" fast
            return 0
        fi
        auto_uid_hide_sync || true
        _ok_reply "已保存自定义黑名单" fast
    else
        : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
        _ok_reply "规则已保存（重启设备后生效）" fast
    fi
}

cmd_rule_reset() {
    _rid=$1
    _rf=$(_rule_path "$_rid") || _fail "不支持的规则标识：$_rid"
    mkdir -p "${_rf%/*}" 2>/dev/null || true
    case "$_rid" in
        hma_blacklist)
            printf '# EnvShield 自定义应用隐藏黑名单（每行一个包名，追加于内置清单之上）\n# 示例：com.example.roottool\n' > "$_rf" ;;
        nohello_umount)
            [ -f "$MODDIR/plugins/nohello/umount.default" ] && cp -f "$MODDIR/plugins/nohello/umount.default" "$_rf" ;;
        teesim_config)
            [ -f "$MODDIR/plugins/teesim/config.default.json" ] && cp -f "$MODDIR/plugins/teesim/config.default.json" "$_rf" ;;
        *)
            printf '# EnvShield SUSFS %s.txt (每行一条路径)\n' "$_rid" > "$_rf" ;;
    esac
    _content=$(cat "$_rf" 2>/dev/null || true)
    cfg_load
    if [ "$_rid" = "hma_blacklist" ]; then
        . "$MODDIR/scripts/auto.sh"
        if [ "$AUTO_HMA_CONFIG" = 1 ] && [ "$ENABLE_HMA" = 1 ] && [ "$ENABLE_ZYGISK" = 1 ]; then
            auto_hma_sync || true
        else
            auto_uid_hide_sync || true
        fi
    fi
    if [ "$JSON_MODE" = 1 ]; then
        json_esc _rc_out "$_content"
        printf '{"ok":true,"message":"已恢复默认规则","content":"%s","state":' "$_rc_out"
        _emit_status_json 1
        printf '}\n'
    else
        echo "已恢复默认规则：$_rf"
    fi
}

cmd_restart_daemons() {
    . "$MODDIR/scripts/plugins.sh"
    . "$MODDIR/scripts/auto.sh"
    cfg_load
    if [ "$ENABLE_TEESIM" != 1 ] && { [ "$ENABLE_VECTOR" != 1 ] || [ "$ENABLE_ZYGISK" != 1 ]; }; then
        plugins_stop_daemons
        _ok_reply "相关守护组件当前未启用" full
        return 0
    fi
    auto_teesim_sync
    plugins_reload_daemons
    sleep 0.4
    ksu_update_desc
    _ok_reply "TEESimulator 守护已重新加载（Vector 会话保持不断线）" full
}

cmd_disable_conflicts() {
    . "$MODDIR/scripts/plugins.sh"
    cfg_load
    conflict_resolve manual
    if [ "$_CONF_ACTIONS" -gt 0 ]; then
        cfg_load
        plugins_sync_flags
        : > "$DATA_DIR/.reboot_pending" 2>/dev/null || true
        ksu_update_desc
        if [ "$_CONF_YIELDED" -gt 0 ] && [ "$_CONF_DISABLED_EXT" -gt 0 ]; then
            _ok_reply "已关闭 ${_CONF_YIELDED} 项冲突内置组件并停用 ${_CONF_DISABLED_EXT} 个外部 Zygisk（重启后生效）" fast
        elif [ "$_CONF_YIELDED" -gt 0 ]; then
            _ok_reply "已保留外部模块，自动关闭 ${_CONF_YIELDED} 项冲突内置组件（重启后生效）" fast
        else
            _ok_reply "已停用 ${_CONF_DISABLED_EXT} 个外部 Zygisk，由内置 ReZygisk 接管（重启后生效）" fast
        fi
    else
        _ok_reply "未发现需要处理的模块冲突" fast
    fi
}

cmd_install_manager() {
    _tgt=${1:-hma}
    _inst() {
        _apk=$1; _name=$2
        [ -f "$_apk" ] || _fail "未找到 $_apk"
        if [ "$JSON_MODE" = 1 ]; then
            pm install -r "$_apk" >/dev/null 2>&1 || _fail "$_name 安装失败，请检查系统安装权限"
        else
            echo "- 安装 $_name 管理器..."
            pm install -r "$_apk" || _fail "$_name 安装失败，请手动安装：$_apk"
        fi
    }
    case "$_tgt" in
        hma)    _inst "$MODDIR/plugins/hma/manager.apk" "HMA-OSS" ;;
        vector) _inst "$MODDIR/plugins/vector/manager.apk" "Vector (LSPosed)" ;;
        all)
            _inst "$MODDIR/plugins/hma/manager.apk" "HMA-OSS"
            _inst "$MODDIR/plugins/vector/manager.apk" "Vector (LSPosed)" ;;
        *) _fail "用法：envctl install-manager <hma|vector|all>" ;;
    esac
    cfg_load
    _ok_reply "管理应用安装完成" full
}

cmd_doctor() {
    cfg_load
    _probe_runtime 0
    _collect_doctor
    if [ "$JSON_MODE" = 1 ]; then
        printf '{"ok":true,"conflicts":[%s],"warnings":[%s],"infos":[%s]}\n' \
            "$_conf_arr" "$_warn_arr" "$_info_arr"
        return 0
    fi
    echo "=== EnvShield 环境自检 ==="
    [ -n "$_warn_lines" ] && printf '%s' "$_warn_lines"
    [ -n "$_info_lines" ] && printf '%s' "$_info_lines"
    [ "$_warn_cnt" = 0 ] && echo "[OK] 未发现组件冲突或异常"
}
