#!/system/bin/sh
# EnvShield — KernelSU native boot-completed stage
# Applies late OEM-safe verified-boot props, SUSFS late rules, and live KernelSU description.

MODDIR=${0%/*}
export MODDIR

. "$MODDIR/scripts/core.sh"
. "$MODDIR/scripts/props.sh"
. "$MODDIR/scripts/susfs.sh"
. "$MODDIR/scripts/auto.sh"

# Atomic per-boot guard: prevents duplicate parallel execution on multi-stage boot-completed hooks
[ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null || true
_bid=""
read_val _bid /proc/sys/kernel/random/boot_id || true
_bid=${_bid%%[!A-Za-z0-9-]*}
mkdir "$DATA_DIR/.boot_${_bid:-done}" 2>/dev/null || exit 0

log_msg BOOT "boot-completed hook triggered"
cfg_load

props_late
auto_uid_hide_sync
auto_dex2oat_sync
( auto_dex2oat_clean ) </dev/null >/dev/null 2>&1 &
auto_pif_bootstrap
susfs_boot_completed
ksu_update_desc
