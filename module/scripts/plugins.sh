#!/system/bin/sh
# EnvShield — Unified Plugin Orchestrator & Conflict Arbiter
# Coordinates NyaZygisk (single-directory plugins/ scan), NoHello <-> SUSFS arbitration, PIF, HMA-OSS, Vector, and TEESimulator.

_set_plugin_state() {
    _pdir="$MODDIR/plugins/$1"
    _en=$2
    [ -d "$_pdir" ] || return 0
    if [ "$_en" = 1 ]; then
        rm -f "$_pdir/disable" 2>/dev/null || true
    else
        : > "$_pdir/disable"
    fi
}

# Resolve effective NoHello state: auto-disables when built-in or external SUSFS is active
plugins_nohello_effective() {
    case "$ENABLE_NOHELLO" in
        1) return 0 ;;
        0) return 1 ;;
        *) [ ! -f "$DATA_DIR/.susfs_active" ] && ! conflict_has_active_cat susfs ;;
    esac
}

# Dynamically minimize sepolicy.rule to match active components and device capabilities.
# Eliminates unused DirtySepolicy edges (Tango execmod on non-Tango devices,
# Vector xposed_data/dex2oat/system_server execmem in stealth mode, Zygisk in minimal mode,
# and SUSFS companion rules on stock non-SUSFS kernels).
plugins_sync_sepolicy() {
    [ -d "$MODDIR" ] || return 0
    _sp_tmp="$MODDIR/sepolicy.rule.tmp"
    _has_tango=0
    if [ "${ENVSHIELD_HAS_TANGO:-}" = 1 ]; then
        _has_tango=1
    elif [ "${ENVSHIELD_HAS_TANGO:-}" != 0 ] && {
        [ -x /system/bin/tango_translator ] ||
        [ -x /system_ext/bin/tango_translator ] ||
        [ -x /vendor/bin/tango_translator ]
    }; then
        _has_tango=1
    fi

    _need_susfs=0
    if [ "$ENABLE_SUSFS" = 1 ] || [ -f "$DATA_DIR/.susfs_active" ] || [ -n "${_SUSFS_VER:-}" ]; then
        _need_susfs=1
    fi

    {
        printf '# EnvShield — Dynamic Minimal SELinux Policy (auto-generated)\n'

        if [ "$ENABLE_ZYGISK" = 1 ]; then
            cat <<'EOF'

# ── NyaZygisk & NoHello ──────────────────────────────────────────────────────
allow zygote zygote_socket sock_file { read write getattr }
allow system_server zygote_socket sock_file { read write getattr }
allow system_server zygote unix_stream_socket connectto
allow zygote unlabeled file { read open }
allow zygote zygote capability sys_chroot
allow zygote su dir search
allow zygote su { lnk_file file } read
allow zygote su fd use
allow zygote ksu dir search
allow zygote ksu { lnk_file file } read
allow zygote ksu fd use
allow zygote adb_data_file dir { open read getattr search }
allow zygote adb_data_file file *
allow zygote system_file dir { open read getattr search }
allow zygote su memfd_file { getattr read write map execute }
allow zygote ksu memfd_file { getattr read write map execute }
allow zygote proc file *
allow zygote nsfs file *
allow zygote zygote process execmem
allow system_server tmpfs file { getattr read write map execute }
allow system_server magisk memfd_file { getattr read write map execute }
allow system_server su memfd_file { getattr read write map execute }
allow system_server system_server_tmpfs file { getattr read write map execute }
allow system_server system_server memfd_file { getattr read write map execute }
allow zygote magisk lnk_file read
allow zygote magisk memfd_file { getattr read write map execute }
allow zygote tmpfs file *
allow zygote appdomain_tmpfs file *
allow system_server system_server process execmem
allow init init unix_dgram_socket sendto
EOF
            if [ "$_has_tango" = 1 ]; then
                printf 'allow zygote system_lib_file file execmod\n'
            fi
            if [ "$ENABLE_HMA" = 1 ]; then
                cat <<'EOF'
allow system_server adb_data_file dir { open read getattr search }
allow system_server adb_data_file file { open read getattr map }
EOF
            fi
        fi

        if [ "$ENABLE_TEESIM" = 1 ]; then
            cat <<'EOF'

# ── TEESimulator (keystore2 Binder Hook) ─────────────────────────────────────
allow keystore self unix_stream_socket { create bind listen accept getopt setopt read write shutdown }
allow su keystore unix_stream_socket connectto
allow ksu keystore unix_stream_socket connectto
allow crash_dump keystore process *
allow keystore adb_data_file file *
EOF
        fi

        if [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_VECTOR" = 1 ]; then
            cat <<'EOF'

# ── Vector (LSPosed / artd injection via ZN API) ─────────────────────────────
allow dex2oat dex2oat_exec file { read open getattr execute_no_trans }
allow dex2oat system_linker_exec file execute_no_trans
allow shell shell dir write
type xposed_file file_type
typeattribute xposed_file mlstrustedobject
allow { dex2oat installd isolated_app shell artd } xposed_file { file dir } *
allow { dex2oat installd artd } adb_data_file file { open read getattr map execute }
allow { dex2oat installd artd } adb_data_file dir search
allow dex2oat { unlabeled tmpfs } file *
allow zygote dex2oat unix_stream_socket *
allow artd dex2oat process2 nosuid_transition
allow installd dex2oat process2 nosuid_transition
allow artd artd process execmem
allow installd installd process execmem
type xposed_data file_type
typeattribute xposed_data mlstrustedobject
allow * xposed_data { file dir } *
allow system_server default_android_service service_manager find
EOF
        fi

        if [ "$_need_susfs" = 1 ]; then
            cat <<'EOF'

# ── SUSFS Companion ──────────────────────────────────────────────────────────
allow netd adb_data_file dir search
allow zygote apk_data_file dir search
allow zygote shell_data_file dir search
allow zygote labeledfs filesystem unmount
EOF
        fi
    } > "$_sp_tmp" 2>/dev/null || { rm -f "$_sp_tmp"; return 1; }

    if [ -s "$_sp_tmp" ]; then
        if [ -f "$MODDIR/sepolicy.rule" ] && cmp -s "$_sp_tmp" "$MODDIR/sepolicy.rule" 2>/dev/null; then
            rm -f "$_sp_tmp"
        else
            mv -f "$_sp_tmp" "$MODDIR/sepolicy.rule"
            chmod 0644 "$MODDIR/sepolicy.rule" 2>/dev/null || true
        fi
    else
        rm -f "$_sp_tmp"
    fi
}

# Must run BEFORE NyaZygisk starts so zygiskd sees the exact enabled plugin set
plugins_sync_flags() {
    if plugins_nohello_effective; then
        _set_plugin_state nohello 1
        [ -d "$NOHELLO_DIR" ] || mkdir -p "$NOHELLO_DIR" 2>/dev/null || true
        # NyaZygisk clears ptrace msg natively; inform NoHello
        : > "$NOHELLO_DIR/no_clr_ptracemsg"
        if [ ! -f "$NOHELLO_DIR/umount" ] && [ -f "$MODDIR/plugins/nohello/umount.default" ]; then
            cp -f "$MODDIR/plugins/nohello/umount.default" "$NOHELLO_DIR/umount"
        fi
    else
        _set_plugin_state nohello 0
    fi

    _set_plugin_state pif    "$ENABLE_PIF"
    _set_plugin_state hma    "$ENABLE_HMA"
    _set_plugin_state vector "$ENABLE_VECTOR"

    if [ "$ENABLE_HMA" = 1 ] && [ -d "$MODDIR/plugins/hma" ]; then
        # Ensure HMA-OSS ZygoteLoader directory & classes.dex carry system_file context
        chcon -R u:object_r:system_file:s0 "$MODDIR/plugins/hma" 2>/dev/null || true
    fi

    if [ "$ENABLE_ZYGISK" = 1 ] && [ "$ENABLE_VECTOR" = 1 ] && [ -d "$MODDIR/plugins/vector/bin" ]; then
        chcon -R u:object_r:xposed_file:s0 "$MODDIR/plugins/vector/bin" 2>/dev/null || true
    fi

    if [ "$ENABLE_PIF" = 1 ]; then
        [ -d "$PIF_DIR" ] || mkdir -p "$PIF_DIR" 2>/dev/null || true
    fi

    plugins_sync_sepolicy
}

_plugins_nya_workdir() {
    _nw_dir="${ENVSHIELD_NYA_WORKDIR:-/data/system_de/nyazygisk}"
    mkdir -p "$_nw_dir" 2>/dev/null || true
    chmod 0550 "$_nw_dir" 2>/dev/null || true
    chown system:system "$_nw_dir" 2>/dev/null || true
    chcon u:object_r:system_file:s0 "$_nw_dir" 2>/dev/null || true
}

# Launch patched NyaZygisk stage post-fs-data (ARM64, single-directory plugins/ scan)
plugins_start_zygisk() {
    [ "$ENABLE_ZYGISK" = 1 ] || { log_msg ZYGISK "disabled by config"; return 0; }
    [ -x "$MODDIR/bin/zygisk-ptrace64" ] || { log_msg ZYGISK "missing bin/zygisk-ptrace64"; return 1; }

    mkdir -p "$DATA_DIR" 2>/dev/null || true
    chmod 0755 "$DATA_DIR" 2>/dev/null || true
    chcon u:object_r:adb_data_file:s0 "$DATA_DIR" 2>/dev/null || true
    _plugins_nya_workdir

    "$MODDIR/bin/zygisk-ptrace64" stage post-fs-data "$@" </dev/null >/dev/null 2>&1 || true
    log_msg ZYGISK "NyaZygisk post-fs-data stage executed (arm64)"
}

plugins_post_mount_zygisk() {
    [ "$ENABLE_ZYGISK" = 1 ] && [ -x "$MODDIR/bin/zygisk-ptrace64" ] || return 0
    "$MODDIR/bin/zygisk-ptrace64" stage post-mount "$@" </dev/null >/dev/null 2>&1 || true
}

plugins_service_zygisk() {
    [ "$ENABLE_ZYGISK" = 1 ] && [ -x "$MODDIR/bin/zygisk-ptrace64" ] || return 0
    "$MODDIR/bin/zygisk-ptrace64" stage service "$@" </dev/null >/dev/null 2>&1 || true
}

plugins_stop_teesim() {
    # Stop supervisor first so it cannot race-respawn teesim during teardown
    for _pf in "$DATA_DIR/teesim_sup.pid" "$DATA_DIR/teesim.pid"; do
        _p=0
        read_int _p "$_pf" && [ "$_p" -gt 1 ] && kill "$_p" 2>/dev/null || true
        rm -f "$_pf"
    done
    pkill -f "^teesim" >/dev/null 2>&1 || pkill -f "^/system/bin/app_process.*org\.matrix\.teesim\.App" >/dev/null 2>&1 || true
    pkill -f "^logcat.*TEESimulator" >/dev/null 2>&1 || true
}

plugins_stop_vector() {
    _p=0
    read_int _p "$DATA_DIR/vector.pid" && [ "$_p" -gt 1 ] && kill "$_p" 2>/dev/null || true
    rm -f "$DATA_DIR/vector.pid"
    pkill -f "^vectord" >/dev/null 2>&1 || pkill -f "^/system/bin/app_process.*VectorDaemon" >/dev/null 2>&1 || true
}

plugins_stop_daemons() {
    plugins_stop_teesim
    plugins_stop_vector
}

_plugins_launch_teesim() {
    [ "$ENABLE_TEESIM" = 1 ] && [ -x "$MODDIR/plugins/teesim/daemon" ] || return 0
    [ -d "$TEESIM_DIR" ] || mkdir -p "$TEESIM_DIR" 2>/dev/null || true
    if [ ! -f "$TEESIM_DIR/config.json" ] && [ -f "$MODDIR/plugins/teesim/config.default.json" ]; then
        cp -f "$MODDIR/plugins/teesim/config.default.json" "$TEESIM_DIR/config.json"
    fi
    chmod 0600 "$TEESIM_DIR/admin.token" 2>/dev/null || true
    (
        if [ -x /data/adb/ksu/bin/busybox ]; then
            exec /data/adb/ksu/bin/busybox sh "$MODDIR/plugins/teesim/daemon" --supervise "$MODDIR" "$DATA_DIR"
        else
            exec sh "$MODDIR/plugins/teesim/daemon" --supervise "$MODDIR" "$DATA_DIR"
        fi
    ) </dev/null >/dev/null 2>&1 &
    printf '%d\n' "$!" > "$DATA_DIR/teesim_sup.pid"
    log_msg TEESIM "daemon supervisor started (pid=$!)"
}

_plugins_launch_vector() {
    [ "$ENABLE_VECTOR" = 1 ] && [ "$ENABLE_ZYGISK" = 1 ] && [ -x "$MODDIR/plugins/vector/daemon" ] || return 0
    (
        cd "$MODDIR/plugins/vector" || exit 1
        if command -v unshare >/dev/null 2>&1; then
            exec unshare -m /system/bin/sh -c '
                mount -o rslave none / 2>/dev/null || true
                ENVSHIELD_VECTOR_ISOLATED=1 exec "$0" "$@"
            ' "$MODDIR/plugins/vector/daemon"
        elif [ -x /data/adb/ksu/bin/busybox ] && /data/adb/ksu/bin/busybox unshare --help >/dev/null 2>&1; then
            exec /data/adb/ksu/bin/busybox unshare -m /system/bin/sh -c '
                mount -o rslave none / 2>/dev/null || true
                ENVSHIELD_VECTOR_ISOLATED=1 exec "$0" "$@"
            ' "$MODDIR/plugins/vector/daemon"
        else
            ENVSHIELD_VECTOR_ISOLATED=0 exec "$MODDIR/plugins/vector/daemon"
        fi
    ) </dev/null >/dev/null 2>&1 &
    printf '%d\n' "$!" > "$DATA_DIR/vector.pid"
    log_msg VECTOR "daemon started (pid=$!)"
}

# Boot-time launch (service.sh): clean start of enabled out-of-process daemons
plugins_start_daemons() {
    plugins_stop_daemons
    _plugins_launch_teesim
    _plugins_launch_vector
}

# Runtime hot-reload (envctl restart-daemons): restarts TEESimulator for keybox/config
# changes while preserving a live system_server-bound Vector daemon.
plugins_reload_daemons() {
    plugins_stop_teesim
    _plugins_launch_teesim

    if [ "$ENABLE_VECTOR" = 1 ] && [ "$ENABLE_ZYGISK" = 1 ]; then
        if ! pid_cmdline_has "$DATA_DIR/vector.pid" "vectord" && ! pgrep -f "^vectord" >/dev/null 2>&1; then
            _plugins_launch_vector
        fi
    else
        plugins_stop_vector
    fi
}
