#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

MODDIR="${0%/*}"
. "$MODDIR/scripts/common.sh"

NO_WAIT=0
[ "${1:-}" = "--no-wait" ] && NO_WAIT=1

# Launch standalone WebUI viewer when available (ideal for Magisk)
if [ "$NO_WAIT" -eq 0 ]; then
    if pm path io.github.a13e300.ksuwebui >/dev/null 2>&1; then
        am start -n "io.github.a13e300.ksuwebui/.WebUIActivity" -e id "$MODID" >/dev/null 2>&1 && exit 0
    fi
    if pm path com.dergoogler.mmrl.wx >/dev/null 2>&1; then
        am start -n "com.dergoogler.mmrl.wx/.ui.activity.webui.WebUIActivity" -e MOD_ID "$MODID" >/dev/null 2>&1 && exit 0
    fi
fi

print_line() {
    if command -v ui_print >/dev/null 2>&1; then
        ui_print "$1"
    else
        printf '%s\n' "$1"
    fi
}

ensure_storage
load_config
load_runtime

ver=$(grep -m1 '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2- | tr -d '\r\n')
[ -z "$ver" ] && ver="v4.0.0"
mgr=$(detect_manager)
bat=$(get_battery_capacity)
temp_d=$(get_battery_temp)
temp_c="$((temp_d / 10)).$((temp_d % 10))"

print_line "DexForge ${ver} (${mgr})"
print_line "state    : ${RT_STATE} (${RT_DETAIL})"
print_line "profile  : ${CPU_PROFILE} (cpus: ${RT_CPU_MASK:-auto}, threads: ${RT_THREADS:-auto})"
print_line "filter   : ${COMPILER_FILTER} (scope: ${TARGET_SCOPE})"
print_line "battery  : ${bat}% | ${temp_c}C"
print_line "compiled : ${RT_COMPILED_SESSION} this boot (${RT_QUEUE_REMAINING} queued)"

if is_pid_running "$MANUAL_PID_FILE" "dexforge-ctl.sh"; then
    print_line "[!] Manual compilation already running."
else
    print_line "-> Triggering manual optimization batch..."
    sh "$MODDIR/scripts/dexforge-ctl.sh" run-now >/dev/null 2>&1 || true
    print_line "Tip: Open the DexForge WebUI button for live controls."
fi

if [ "$NO_WAIT" -eq 0 ]; then
    sleep 4
fi
