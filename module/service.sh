#!/system/bin/sh
# EnvShield — KernelSU late_start service stage
# Applies mid-boot props, SUSFS service rules, and launches out-of-process daemons (TEESimulator & Vector).

MODDIR=${0%/*}
export MODDIR

. "$MODDIR/scripts/core.sh"
. "$MODDIR/scripts/props.sh"
. "$MODDIR/scripts/susfs.sh"
. "$MODDIR/scripts/plugins.sh"
. "$MODDIR/scripts/auto.sh"

log_msg BOOT "service stage start"
cfg_load

props_service
susfs_service
auto_teesim_sync
auto_dex2oat_sync
plugins_start_daemons
