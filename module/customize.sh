#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

MODDIR="${MODPATH:-${0%/*}}"
if [ -f "$MODDIR/scripts/common.sh" ]; then
    . "$MODDIR/scripts/common.sh"
else
    abort "! Corrupted package: scripts/common.sh missing."
fi

run_customize() {
    local api="${API:-0}"
    [ "$api" -eq 0 ] 2>/dev/null && api=$(get_prop_clean ro.build.version.sdk)
    case "$api" in ''|*[!0-9]*) api=0 ;; esac

    if [ "$api" -lt 29 ]; then
        abort "! Requires Android 10 (API 29) or higher (detected API $api)."
    fi

    local mgr
    mgr=$(detect_manager)
    ui_print "- Root Manager : $mgr"
    ui_print "- Android SDK  : API $api"

    local resolved mask threads
    resolved=$(resolve_cpu_profile "balanced")
    mask="${resolved%% *}"
    threads="${resolved#* }"
    ui_print "- SoC Balanced : CPUs ${mask} (${threads} threads)"

    ensure_storage
    # Mountless module: skip overlayfs/Magic Mount overhead
    touch "$MODPATH/skip_mount"

    set_perm_recursive "$MODPATH" 0 0 0755 0644
    set_perm_recursive "$MODPATH/scripts" 0 0 0755 0755
    for s in service.sh boot-completed.sh action.sh uninstall.sh hotinstall.sh; do
        [ -f "$MODPATH/$s" ] && set_perm "$MODPATH/$s" 0 0 0755
    done

    if [ "${KSU:-}" = "true" ]; then
        export MODULE_HOT_INSTALL_REQUEST=true
        export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
    fi

    local ver
    ver=$(grep -m1 '^version=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2- | tr -d '\r\n')
    ui_print "- DexForge ${ver:-v4.0.1} ready. Open WebUI to configure or reboot."
}

run_customize
