#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

SCRIPT_DIR="${0%/*}"
MODDIR="${SCRIPT_DIR%/*}"
. "$SCRIPT_DIR/common.sh"

ensure_storage
rm -f "${STATE_FILE}.tmp."* 2>/dev/null || true

# Single-instance guard
if is_pid_running "$DAEMON_PID_FILE" "daemon.sh"; then
    exit 0
fi
printf '%s\n' "$$" > "$DAEMON_PID_FILE"
chmod 0600 "$DAEMON_PID_FILE" 2>/dev/null || true

DAEMON_LOCK_OWNED=0
cleanup_daemon() {
    rm -f "$DAEMON_PID_FILE" /data/local/tmp/dexforge_d_* 2>/dev/null || true
    [ "$DAEMON_LOCK_OWNED" = "1" ] && rmdir "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup_daemon EXIT
trap 'stop_dex2oat_workers; exit 143' INT TERM

compile_one_pkg() {
    local pkg="$1" filter="$2" max_abort_t="$3" require_idle="$4"
    local sdk cpid abort_flag=0 cur_t rc
    sdk=$(get_sdk_version)

    if [ "$sdk" -ge 34 ]; then
        cmd package compile -m "$filter" -r bg-dexopt -p PRIORITY_BACKGROUND --primary-dex --include-dependencies "$pkg" >/dev/null 2>&1 &
        cpid=$!
    else
        cmd package compile -m "$filter" -r bg-dexopt "$pkg" >/dev/null 2>&1 &
        cpid=$!
    fi

    # 2s active watchdog ONLY while dex2oat is running
    while kill -0 "$cpid" 2>/dev/null; do
        sleep 2
        if [ "$require_idle" = "1" ]; then
            if ! is_screen_off || ! is_charging; then
                abort_flag=1
                break
            fi
        fi
        cur_t=$(get_battery_temp)
        if [ "$cur_t" -ge "$max_abort_t" ]; then
            abort_flag=1
            break
        fi
    done

    if [ "$abort_flag" -eq 1 ]; then
        kill -TERM "$cpid" 2>/dev/null || true
        stop_dex2oat_workers
        wait "$cpid" 2>/dev/null || true
        return 2
    fi

    wait "$cpid" 2>/dev/null
    rc=$?
    if [ "$rc" -eq 0 ] && [ "$filter" = "speed-profile" ] && [ "$sdk" -ge 34 ]; then
        # Detect profile-less packages that remain verify so we don't spin on them
        local post_st
        post_st=$(pm art dump "$pkg" 2>/dev/null | awk '/^  path:/{p=1; next} /^  known secondary/{exit} p && /\[status=/{print; exit}')
        case "$post_st" in
            *"[status=verify]"*|*"[status=run-from-apk]"*)
                mark_noprofile_skip "$pkg"
                ;;
        esac
    fi
    return "$rc"
}

run_idle_batch() {
    load_config
    local max_start_t=$((MAX_TEMP_C * 10))
    local max_abort_t=$((MAX_TEMP_C * 10 + 10))
    local queue_file="/data/local/tmp/dexforge_d_queue.$$"

    # Acquire mutex so daemon and manual trigger never collide
    mkdir "$LOCK_DIR" 2>/dev/null || return 0
    DAEMON_LOCK_OWNED=1

    scan_queue "$queue_file" "$COMPILER_FILTER" "$TARGET_SCOPE" 1
    local total=0 l
    while IFS= read -r l || [ -n "$l" ]; do
        [ -n "$l" ] && total=$((total + 1))
    done < "$queue_file"

    if [ "$total" -eq 0 ]; then
        rm -f "$queue_file" 2>/dev/null || true
        if [ "$AUTO_CLEANUP" = "1" ] && [ "$(get_sdk_version)" -ge 34 ]; then
            pm art cleanup >/dev/null 2>&1 || true
        fi
        rmdir "$LOCK_DIR" 2>/dev/null || true
        DAEMON_LOCK_OWNED=0
        local cap
        cap=$(get_battery_capacity)
        load_runtime
        RT_STATE="complete"
        RT_DETAIL="All target apps optimized (${COMPILER_FILTER})"
        RT_CURRENT_PKG=""
        RT_QUEUE_REMAINING="0"
        save_runtime
        update_card_description "Complete • ${COMPILER_FILTER} • ${CPU_PROFILE} (${RT_CPU_MASK})"
        return 3
    fi

    local done_cnt=0 interrupted=0 pkg rc rem temp_d t_c
    while IFS= read -r pkg || [ -n "$pkg" ]; do
        [ -n "$pkg" ] || continue
        [ "$done_cnt" -ge "$BATCH_SIZE" ] && break

        if ! is_screen_off || ! is_charging; then
            interrupted=1
            break
        fi
        if [ "$(get_battery_capacity)" -lt "$MIN_BATTERY" ]; then
            interrupted=1
            break
        fi
        if [ "$(get_battery_temp)" -ge "$max_start_t" ]; then
            interrupted=1
            break
        fi
        if ! check_disk_space_mb 1024; then
            interrupted=1
            log_warn "Skipped batch: <1024MB free on /data."
            break
        fi

        temp_d=$(get_battery_temp)
        t_c="$((temp_d / 10)).$((temp_d % 10))"
        load_runtime
        RT_STATE="compiling"
        RT_DETAIL="Compiling ${pkg} (${t_c}C)"
        RT_CURRENT_PKG="$pkg"
        RT_QUEUE_REMAINING="$((total - done_cnt))"
        save_runtime
        update_card_description "Compiling ${pkg} ($((done_cnt + 1))/${total}) • ${t_c}C"

        compile_one_pkg "$pkg" "$COMPILER_FILTER" "$max_abort_t" "1"
        rc=$?
        if [ "$rc" -eq 2 ]; then
            interrupted=1
            log_info "Yielded during ${pkg} (screen active, unplugged, or thermal ceiling)."
            break
        elif [ "$rc" -eq 0 ]; then
            done_cnt=$((done_cnt + 1))
            load_runtime
            RT_COMPILED_SESSION=$((RT_COMPILED_SESSION + 1))
            RT_LAST_RUN="$(date '+%H:%M' 2>/dev/null || get_uptime)"
            save_runtime
        else
            log_warn "Compile failed for ${pkg} (rc=${rc})."
            done_cnt=$((done_cnt + 1))
        fi
    done < "$queue_file"

    rm -f "$queue_file" 2>/dev/null || true
    rmdir "$LOCK_DIR" 2>/dev/null || true
    DAEMON_LOCK_OWNED=0

    rem=$((total - done_cnt))
    [ "$rem" -lt 0 ] && rem=0

    load_runtime
    RT_CURRENT_PKG=""
    RT_QUEUE_REMAINING="$rem"
    if [ "$interrupted" -eq 1 ]; then
        RT_STATE="paused"
        RT_DETAIL="Yielded to user activity or thermals"
        save_runtime
        update_card_description "Paused • Yielded • ${rem} queued"
        return 1
    fi

    RT_STATE="idle"
    RT_DETAIL="Batch done (${done_cnt} apps, ${rem} remaining)"
    save_runtime
    log_info "Idle batch completed: ${done_cnt} apps (${COMPILER_FILTER}), ${rem} remaining."
    update_card_description "Idle • ${RT_COMPILED_SESSION} compiled • ${rem} queued"
    return 0
}

log_info "DexForge v4 daemon started (pid=$$)."

settle_sec=0
while true; do
    [ -f "$MODDIR/disable" ] && exit 0
    load_config

    if [ "$AUTO_ENABLED" != "1" ]; then
        settle_sec=0
        load_runtime
        if [ "$RT_STATE" != "manual_compiling" ]; then
            RT_STATE="manual"
            RT_DETAIL="Auto-idle disabled (manual trigger only)"
            RT_CURRENT_PKG=""
            save_runtime
            update_card_description "Manual mode • ${CPU_PROFILE} (${RT_CPU_MASK:-auto})"
        fi
        sleep 60
        continue
    fi

    # Skip check while a manual WebUI run owns the lock
    if [ -d "$LOCK_DIR" ]; then
        sleep 10
        continue
    fi

    max_start_t=$((MAX_TEMP_C * 10))
    screen_ok=0
    chg_ok=0
    bat_ok=0
    temp_ok=0

    is_screen_off && screen_ok=1
    is_charging && chg_ok=1
    [ "$(get_battery_capacity)" -ge "$MIN_BATTERY" ] && bat_ok=1
    [ "$(get_battery_temp)" -lt "$max_start_t" ] && temp_ok=1

    if [ "$screen_ok" -eq 1 ] && [ "$chg_ok" -eq 1 ] && [ "$bat_ok" -eq 1 ] && [ "$temp_ok" -eq 1 ]; then
        if [ "$settle_sec" -lt 120 ]; then
            settle_sec=$((settle_sec + 15))
            load_runtime
            RT_STATE="settling"
            RT_DETAIL="Deep idle settle (${settle_sec}s / 120s)"
            save_runtime
            update_card_description "Settling • ${CPU_PROFILE} • ${COMPILER_FILTER}"
            sleep 15
            continue
        fi

        if ! check_disk_space_mb 1024; then
            load_runtime
            RT_STATE="paused"
            RT_DETAIL="Low storage (<1024MB free on /data)"
            save_runtime
            update_card_description "Paused • Low storage (<1GB free)"
            sleep 120
            continue
        fi

        run_idle_batch
        brc=$?
        if [ "$brc" -eq 3 ]; then
            # Queue empty: long sleep to minimize wakeups
            sleep 300
        elif [ "$brc" -eq 0 ]; then
            # Cooldown between micro-batches
            sleep 20
        else
            settle_sec=0
            sleep 30
        fi
    else
        settle_sec=0
        load_runtime
        if [ "$RT_STATE" != "manual_compiling" ]; then
            RT_STATE="idle"
            RT_CURRENT_PKG=""
            if [ "$screen_ok" -eq 0 ]; then
                RT_DETAIL="Waiting for screen off"
            elif [ "$chg_ok" -eq 0 ]; then
                RT_DETAIL="Waiting for charger"
            elif [ "$bat_ok" -eq 0 ]; then
                RT_DETAIL="Waiting for battery >= ${MIN_BATTERY}%"
            else
                RT_DETAIL="Cooling down (temp >= ${MAX_TEMP_C}C)"
            fi
            save_runtime
            update_card_description "Idle • ${CPU_PROFILE} (${RT_CPU_MASK:-auto}) • ${COMPILER_FILTER}"
        fi
        # Adaptive 60s backoff when active/discharging (12x fewer wakeups than v3)
        sleep 60
    fi
done
