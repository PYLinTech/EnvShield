#!/system/bin/sh
# EnvShield — Clean Uninstall & Teardown
# Preserves user's /data/adb/teesim/keybox.xml while cleaning module runtime data and ksud config.

MODDIR=${0%/*}
export MODDIR

. "$MODDIR/scripts/core.sh"
. "$MODDIR/scripts/plugins.sh"

[ -x "$MODDIR/bin/zygisk-ptrace64" ] && "$MODDIR/bin/zygisk-ptrace64" ctl exit >/dev/null 2>&1 || true
[ -x "$MODDIR/bin/zygisk-ptrace32" ] && "$MODDIR/bin/zygisk-ptrace32" ctl exit >/dev/null 2>&1 || true
plugins_stop_daemons

# Remove EnvShield auto-generated HMA config only if untouched by user
if [ -r "$DATA_DIR/.hma_cksum" ]; then
    _saved_sum=""
    read_val _saved_sum "$DATA_DIR/.hma_cksum" || true
    for _hd in "$HMA_MISC_DIR"/hide_my_applist_*; do
        if [ -r "$_hd/config.json" ] && [ -n "$_saved_sum" ]; then
            _cur_sum=$(cksum < "$_hd/config.json" 2>/dev/null || true)
            [ "$_cur_sum" = "$_saved_sum" ] && safe_rmdir_tree "$_hd"
        fi
    done
fi

safe_rmdir_tree "$DATA_DIR"
rm -f "$NOHELLO_DIR/no_clr_ptracemsg" 2>/dev/null || true

if [ -n "$KSUD_BIN" ]; then
    KSU_MODULE="$MODID" "$KSUD_BIN" module config clear >/dev/null 2>&1 || true
    KSU_MODULE="$MODID" "$KSUD_BIN" module config clear --temp >/dev/null 2>&1 || true
fi
