#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

MODDIR="${0%/*}"
. "$MODDIR/scripts/common.sh"

ensure_storage
stop_daemon
apply_art_props
start_daemon
log_info "hotinstall.sh: DexForge v4.0.0 activated rebootlessly."
