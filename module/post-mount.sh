#!/system/bin/sh
# EnvShield — KernelSU post-mount stage (SUSFS + NyaZygisk)

MODDIR=${0%/*}
export MODDIR

. "$MODDIR/scripts/core.sh"
. "$MODDIR/scripts/susfs.sh"
. "$MODDIR/scripts/plugins.sh"

cfg_load
susfs_post_mount
plugins_post_mount_zygisk "$@"
