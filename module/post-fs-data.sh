#!/system/bin/sh
# EnvShield — KernelSU post-fs-data stage
# Strict boot order: SUSFS probe/rules -> plugin flag arbitration -> early props -> ReZygisk monitor.

MODDIR=${0%/*}
export MODDIR

. "$MODDIR/scripts/core.sh"
. "$MODDIR/scripts/susfs.sh"
. "$MODDIR/scripts/props.sh"
. "$MODDIR/scripts/plugins.sh"
. "$MODDIR/scripts/auto.sh"

log_msg BOOT "post-fs-data start"
rmdir "$DATA_DIR"/.boot_* "$CFG_LOCK" 2>/dev/null || true
rm -f "$DATA_DIR/.reboot_pending" 2>/dev/null || true
cfg_load

conflict_resolve boot
susfs_post_fs_data
plugins_sync_flags
auto_hma_sync
props_early
plugins_start_zygisk
