#!/system/bin/sh
# EnvShield — KernelSU Installer (ARM64, Android 11+, SKIPMOUNT=1)

SKIPMOUNT=1
MODDIR="$MODPATH"
export MODDIR

. "$MODPATH/scripts/core.sh"
. "$MODPATH/scripts/susfs.sh"
. "$MODPATH/scripts/plugins.sh"
. "$MODPATH/scripts/lkm.sh"

_sec() {
    ui_print " "
    ui_print "  $1"
}

_ok() {
    ui_print "  ✓ $1"
}

_note() {
    ui_print "  · $1"
}

# Read module version dynamically from module.prop
_mod_ver=""
if [ -r "$MODPATH/module.prop" ]; then
    while IFS= read -r _ml || [ -n "$_ml" ]; do
        case "$_ml" in version=*) _mod_ver=${_ml#version=}; _mod_ver=${_mod_ver%"$_CR"}; break ;; esac
    done < "$MODPATH/module.prop"
fi

ui_print " "
ui_print "  EnvShield${_mod_ver:+ ${_mod_ver}}"
ui_print "  KernelSU 一键常用组件套件"
ui_print "  ──────────────────────────────"

# 1. Strict modern KernelSU / ARM64 / API >= 30 gate
_sec "[1/4] 环境检查"
[ "$KSU" = "true" ] || abort "! 仅支持 KernelSU 环境（不支持 Magisk / APatch）"
[ "$ARCH" = "arm64" ] || abort "! 不支持的架构：${ARCH}（仅支持 ARM64）"
[ "${API:-0}" -ge 30 ] || abort "! 系统版本过低：API ${API:-?}（需要 Android 11 / API 30+）"

_and_rel=$(getprop ro.build.version.release 2>/dev/null || true)
_ok "KernelSU ${KSU_VER:-unknown} (${KSU_KERNEL_VER_CODE:-?}/${KSU_VER_CODE:-?})"
if [ -n "$_and_rel" ]; then
    _ok "ARM64 · Android ${_and_rel} (API ${API})"
else
    _ok "ARM64 · API ${API}"
fi

# 2. Prune 32-bit binaries automatically on 64-bit-only devices
if [ -z "$(getprop ro.product.cpu.abilist32 2>/dev/null)" ]; then
    rm -f "$MODPATH/plugins/nohello/zygisk/armeabi-v7a.so" \
          "$MODPATH/plugins/pif/zygisk/armeabi-v7a.so" \
          "$MODPATH/plugins/hma/zygisk/armeabi-v7a.so" \
          "$MODPATH/plugins/vector/zygisk/armeabi-v7a.so"
    _ok "纯 64 位设备，已精简 32 位库"
else
    _ok "64/32 位兼容模式"
fi

# 3. Migrate/load config first so conflict resolution respects user state & writes to log
cfg_migrate
cfg_load

_sec "[2/4] 冲突检查"
conflict_resolve install
if [ "$_CONF_FOUND" -eq 0 ]; then
    _ok "未发现同类型主流模块，内置组件按默认启用"
elif [ "$_CONF_ACTIONS" -gt 0 ]; then
    _note "以上调整已记入运行日志，可随时在 WebUI 手动调整"
fi

# Prune unused KMI .ko files cleanly (never touches boot/init_boot partitions during install)
_LKM_PRUNE_MSG=""
lkm_prune_unused "$MODPATH/lkm"
[ -n "$_LKM_PRUNE_MSG" ] && _ok "$_LKM_PRUNE_MSG"

# 4. Component setup, permissions & SELinux contexts
_sec "[3/4] 组件与策略"
if [ -d "$MODPATH/plugins/vector" ]; then
    _rand=$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c 32)
    if [ "${#_rand}" -eq 32 ]; then
        for _vf in "$MODPATH/plugins/vector/daemon.apk" \
                   "$MODPATH/plugins/vector/bin/dex2oat32" \
                   "$MODPATH/plugins/vector/bin/dex2oat64"; do
            [ -f "$_vf" ] && sed -i "s/5291374ceda0aef7c5d86cd2a4f6a3ac/$_rand/g" "$_vf" 2>/dev/null || true
        done
        _ok "Vector 路径已随机化"
    fi
fi


_NYA_WORKDIR="/data/system_de/nyazygisk"
mkdir -p "$_NYA_WORKDIR" 2>/dev/null || true
chmod 0550 "$_NYA_WORKDIR" 2>/dev/null || true
chown system:system "$_NYA_WORKDIR" 2>/dev/null || true
chcon u:object_r:system_file:s0 "$_NYA_WORKDIR" 2>/dev/null || true

set_perm_recursive "$MODPATH" 0 0 0755 0644
for _exe in \
    "$MODPATH"/*.sh \
    "$MODPATH/scripts"/*.sh \
    "$MODPATH/bin"/* \
    "$MODPATH/plugins/teesim/daemon" \
    "$MODPATH/plugins/teesim/arm64-v8a/inject" \
    "$MODPATH/plugins/vector/daemon" \
    "$MODPATH/plugins/vector/cli"; do
    [ -f "$_exe" ] && set_perm "$_exe" 0 0 0755
done

[ -d "$MODPATH/lib" ]   && set_perm_recursive "$MODPATH/lib"   0 0 0755 0644 u:object_r:system_lib_file:s0
[ -d "$MODPATH/lib64" ] && set_perm_recursive "$MODPATH/lib64" 0 0 0755 0644 u:object_r:system_lib_file:s0
[ -d "$MODPATH/plugins/hma" ] && set_perm_recursive "$MODPATH/plugins/hma" 0 0 0755 0644 u:object_r:system_file:s0
[ -d "$MODPATH/plugins/vector/bin" ] && set_perm_recursive "$MODPATH/plugins/vector/bin" 0 2000 0755 0755 u:object_r:xposed_file:s0
_ok "权限与 SELinux 上下文已应用"

# 5. Seed persistent data directories without overwriting existing user configs
mkdir -p "$PIF_DIR" "$SUSFS_DIR" "$NOHELLO_DIR" "$TEESIM_DIR" 2>/dev/null || true

[ -f "$NOHELLO_DIR/umount" ] || cp -f "$MODPATH/plugins/nohello/umount.default" "$NOHELLO_DIR/umount" 2>/dev/null || true
[ -f "$TEESIM_DIR/config.json" ] || cp -f "$MODPATH/plugins/teesim/config.default.json" "$TEESIM_DIR/config.json" 2>/dev/null || true

for _sf in sus_path.txt sus_mount.txt try_umount.txt sus_path_loop.txt; do
    [ -f "$SUSFS_DIR/$_sf" ] || printf '# EnvShield SUSFS %s (每行一条路径)\n' "$_sf" > "$SUSFS_DIR/$_sf"
done
[ -f "$DATA_DIR/hma_blacklist.txt" ] || printf '# EnvShield 自定义应用隐藏黑名单（每行一个包名，追加于内置清单之上）\n# 示例：com.example.roottool\n' > "$DATA_DIR/hma_blacklist.txt"
_ok "配置与默认规则已就绪"

# 6. Probe kernel SUSFS capability & tailor minimal sepolicy.rule
if conflict_has_active_cat susfs; then
    _ok "隐藏引擎：保留外部 SUSFS（内置 SUSFS / NoHello 已避让）"
elif [ "$ENABLE_SUSFS" = 0 ]; then
    if [ "$ENABLE_NOHELLO" = 0 ]; then
        _note "内置 SUSFS 与 NoHello 均已关闭"
    else
        _ok "SUSFS 已停用 → NoHello 挂载隔离"
    fi
elif susfs_probe; then
    _ok "SUSFS ${_SUSFS_VER} → 内核态隐藏"
elif [ "$ENABLE_NOHELLO" = 0 ]; then
    _ok "标准内核 · 内置 NoHello 已关闭"
else
    _ok "标准内核 → NoHello 挂载隔离"
fi
plugins_sync_sepolicy
_ok "SELinux 最小策略已同步"

_sec "[4/4] 安装完成"
if [ "$_CONF_ACTIONS" -gt 0 ]; then
    _note "重启后生效，已按冲突检查自动调整内置组件"
else
    _note "重启后生效，常用组件与默认规则自动就绪"
fi
_note "WebUI：KernelSU 模块列表点击「打开」"
_note "CLI：envctl status"
ui_print " "
ui_print "  ──────────────────────────────"
ui_print " "
