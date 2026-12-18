#!/system/bin/sh
# EnvShield — KernelSU Manager Action Button (Live Status & Description Refresh)

MODDIR=${0%/*}
export MODDIR

if [ -x /data/adb/ksu/bin/busybox ]; then
    exec /data/adb/ksu/bin/busybox sh "$MODDIR/bin/envctl" status --refresh
fi
exec sh "$MODDIR/bin/envctl" status --refresh
