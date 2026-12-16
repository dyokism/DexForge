#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

MODDIR="${0%/*}"
. "$MODDIR/scripts/common.sh"

ensure_storage
stop_daemon
apply_art_props
start_daemon
ver=$(grep -m1 '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2- | tr -d '\r\n')
log_info "hotinstall.sh: DexForge ${ver:-v4.0.1} activated rebootlessly."
