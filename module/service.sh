#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

MODDIR="${0%/*}"
. "$MODDIR/scripts/common.sh"

run_service() {
    [ -f "$MODDIR/disable" ] && return 0
    ensure_storage

    local timeout=120
    local elapsed=0
    while [ "$(get_prop_clean sys.boot_completed)" != "1" ]; do
        if [ "$elapsed" -ge "$timeout" ]; then
            log_warn "service.sh: sys.boot_completed timeout (${timeout}s); exiting."
            return 1
        fi
        sleep 2
        elapsed=$((elapsed + 2))
    done

    sleep 3
    apply_art_props
    start_daemon
}

run_service
