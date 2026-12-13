#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

MODDIR="${0%/*}"
. "$MODDIR/scripts/common.sh"

[ -f "$MODDIR/disable" ] && exit 0
ensure_storage
apply_art_props
start_daemon
