#!/system/bin/sh
# EnvShield — KernelSU post-mount stage
# Applies SUSFS post-mount rules (instant no-op on non-SUSFS kernels).

MODDIR=${0%/*}
export MODDIR

. "$MODDIR/scripts/core.sh"
. "$MODDIR/scripts/susfs.sh"

cfg_load
susfs_post_mount
