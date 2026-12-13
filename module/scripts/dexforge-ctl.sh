#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

SCRIPT_DIR="${0%/*}"
MODDIR="${SCRIPT_DIR%/*}"
. "$SCRIPT_DIR/common.sh"

json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g'
}

read_prop_field() {
    local key="$1" file="${MODDIR}/module.prop" line=""
    [ -f "$file" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "${key}="*)
                strip_ctrl "${line#*=}"
                return 0
                ;;
        esac
    done < "$file"
}

emit_status_json() {
    ensure_storage
    load_config
    load_runtime

    local ver vc mgr model soc sdk android_rel
    ver=$(read_prop_field "version")
    vc=$(read_prop_field "versionCode")
    [ -z "$ver" ] && ver="v4.0.0"
    case "$vc" in ''|*[!0-9]*) vc="400" ;; esac
    mgr=$(detect_manager)

    model=$(get_prop_clean ro.product.model)
    soc=$(get_prop_clean ro.soc.model)
    [ -z "$soc" ] && soc=$(get_prop_clean ro.board.platform)
    [ -z "$soc" ] && soc=$(get_prop_clean ro.hardware)
    [ -z "$soc" ] && soc="unknown"
    sdk=$(get_sdk_version)
    android_rel=$(get_prop_clean ro.build.version.release)

    local live_cpuset live_threads resolved_eco resolved_bal resolved_fast
    live_cpuset=$(strip_ctrl "$(resetprop_cmd dalvik.vm.background-dex2oat-cpu-set 2>/dev/null || get_prop_clean dalvik.vm.background-dex2oat-cpu-set)")
    live_threads=$(strip_ctrl "$(resetprop_cmd dalvik.vm.background-dex2oat-threads 2>/dev/null || get_prop_clean dalvik.vm.background-dex2oat-threads)")
    resolved_eco=$(resolve_cpu_profile "eco")
    resolved_bal=$(resolve_cpu_profile "balanced")
    resolved_fast=$(resolve_cpu_profile "fast")

    local bat_cap bat_temp charging_bool="false" daemon_running="false" manual_running="false"
    bat_cap=$(get_battery_capacity)
    bat_temp=$(get_battery_temp)
    is_charging && charging_bool="true"
    is_pid_running "$DAEMON_PID_FILE" "daemon.sh" && daemon_running="true"
    is_pid_running "$MANUAL_PID_FILE" "dexforge-ctl.sh" && manual_running="true"

    local free_mb=0 df_line avail_kb
    df_line=$(df -k /data 2>/dev/null | tail -n 1)
    # shellcheck disable=SC2086
    set -- $df_line
    avail_kb="${4:-0}"
    case "$avail_kb" in ''|*[!0-9]*) avail_kb=0 ;; esac
    free_mb=$((avail_kb / 1024))

    local compiled_num="$RT_COMPILED_SESSION" queue_num="$RT_QUEUE_REMAINING"
    case "$compiled_num" in ''|*[!0-9]*) compiled_num="0" ;; esac
    case "$queue_num" in ''|*[!0-9]*) queue_num="0" ;; esac

    printf '{'
    printf '"version":"%s",' "$(json_escape "$ver")"
    printf '"versionCode":%s,' "$vc"
    printf '"manager":"%s",' "$(json_escape "$mgr")"
    printf '"deviceModel":"%s",' "$(json_escape "$model")"
    printf '"soc":"%s",' "$(json_escape "$soc")"
    printf '"sdk":%s,' "$sdk"
    printf '"androidRelease":"%s",' "$(json_escape "$android_rel")"
    printf '"daemonRunning":%s,' "$daemon_running"
    printf '"manualRunning":%s,' "$manual_running"
    printf '"liveCpuSet":"%s",' "$(json_escape "${live_cpuset:-default}")"
    printf '"liveThreads":"%s",' "$(json_escape "${live_threads:-default}")"
    printf '"presetEco":"%s",' "$(json_escape "$resolved_eco")"
    printf '"presetBalanced":"%s",' "$(json_escape "$resolved_bal")"
    printf '"presetFast":"%s",' "$(json_escape "$resolved_fast")"
    printf '"batteryCapacity":%s,' "$bat_cap"
    printf '"batteryTempDeciC":%s,' "$bat_temp"
    printf '"charging":%s,' "$charging_bool"
    printf '"freeDataMb":%s,' "$free_mb"
    printf '"state":"%s",' "$(json_escape "$RT_STATE")"
    printf '"detail":"%s",' "$(json_escape "$RT_DETAIL")"
    printf '"currentPkg":"%s",' "$(json_escape "$RT_CURRENT_PKG")"
    printf '"compiledSession":%s,' "$compiled_num"
    printf '"queueRemaining":%s,' "$queue_num"
    printf '"lastRun":"%s",' "$(json_escape "$RT_LAST_RUN")"
    printf '"cfgAutoEnabled":%s,' "$AUTO_ENABLED"
    printf '"cfgCpuProfile":"%s",' "$(json_escape "$CPU_PROFILE")"
    printf '"cfgCompilerFilter":"%s",' "$(json_escape "$COMPILER_FILTER")"
    printf '"cfgTargetScope":"%s",' "$(json_escape "$TARGET_SCOPE")"
    printf '"cfgMinBattery":%s,' "$MIN_BATTERY"
    printf '"cfgMaxTempC":%s,' "$MAX_TEMP_C"
    printf '"cfgBatchSize":%s,' "$BATCH_SIZE"
    printf '"cfgAutoCleanup":%s' "$AUTO_CLEANUP"
    printf '}\n'
}

run_manual_worker() {
    ensure_storage
    load_config
    printf '%s\n' "$$" > "$MANUAL_PID_FILE"
    chmod 0600 "$MANUAL_PID_FILE" 2>/dev/null || true

    cleanup_manual() {
        rm -f "$MANUAL_PID_FILE" /data/local/tmp/dexforge_m_* 2>/dev/null || true
        rmdir "$LOCK_DIR" 2>/dev/null || true
    }
    trap cleanup_manual EXIT
    trap 'stop_dex2oat_workers; exit 143' INT TERM

    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        log_warn "Manual run skipped: another compilation is already active."
        exit 0
    fi

    if ! check_disk_space_mb 1024; then
        load_runtime
        RT_STATE="paused"
        RT_DETAIL="Low storage (<1024MB free on /data)"
        save_runtime
        log_warn "Manual run aborted: <1024MB free on /data."
        exit 0
    fi

    local sdk queue_file
    sdk=$(get_sdk_version)
    queue_file="/data/local/tmp/dexforge_m_queue.$$"

    load_runtime
    RT_STATE="manual_compiling"
    RT_DETAIL="Scanning packages..."
    RT_CURRENT_PKG=""
    save_runtime

    scan_queue "$queue_file" "$COMPILER_FILTER" "$TARGET_SCOPE" 0

    local total=0 l
    while IFS= read -r l || [ -n "$l" ]; do
        [ -n "$l" ] && total=$((total + 1))
    done < "$queue_file"

    if [ "$total" -eq 0 ]; then
        rm -f "$queue_file" 2>/dev/null || true
        load_runtime
        RT_STATE="complete"
        RT_DETAIL="All target apps already optimized (${COMPILER_FILTER})"
        RT_CURRENT_PKG=""
        RT_QUEUE_REMAINING="0"
        save_runtime
        update_card_description "Complete • ${COMPILER_FILTER} • ${CPU_PROFILE}"
        log_info "Manual run: 0 unoptimized packages."
        exit 0
    fi

    local max_abort_t=$((MAX_TEMP_C * 10 + 20))
    local done_cnt=0 pkg cpid abort_t=0 cur_t rc
    log_info "Manual batch started: limit=${BATCH_SIZE}, queued=${total}, filter=${COMPILER_FILTER}."

    while IFS= read -r pkg || [ -n "$pkg" ]; do
        [ -n "$pkg" ] || continue
        [ "$done_cnt" -ge "$BATCH_SIZE" ] && break

        cur_t=$(get_battery_temp)
        if [ "$cur_t" -ge "$max_abort_t" ]; then
            abort_t=1
            break
        fi

        load_runtime
        RT_STATE="manual_compiling"
        RT_DETAIL="Manual: ${pkg} ($((done_cnt + 1))/${BATCH_SIZE})"
        RT_CURRENT_PKG="$pkg"
        RT_QUEUE_REMAINING="$((total - done_cnt))"
        save_runtime
        update_card_description "Manual • ${pkg} ($((done_cnt + 1))/${BATCH_SIZE})"

        if [ "$sdk" -ge 34 ]; then
            cmd package compile -m "$COMPILER_FILTER" -r bg-dexopt -p PRIORITY_BACKGROUND --primary-dex --include-dependencies "$pkg" >/dev/null 2>&1 &
            cpid=$!
        else
            cmd package compile -m "$COMPILER_FILTER" -r bg-dexopt "$pkg" >/dev/null 2>&1 &
            cpid=$!
        fi

        while kill -0 "$cpid" 2>/dev/null; do
            sleep 2
            cur_t=$(get_battery_temp)
            if [ "$cur_t" -ge "$max_abort_t" ]; then
                abort_t=1
                kill -TERM "$cpid" 2>/dev/null || true
                stop_dex2oat_workers
                break
            fi
        done
        wait "$cpid" 2>/dev/null
        rc=$?
        [ "$abort_t" -eq 1 ] && break

        done_cnt=$((done_cnt + 1))
        if [ "$rc" -eq 0 ]; then
            load_runtime
            RT_COMPILED_SESSION=$((RT_COMPILED_SESSION + 1))
            RT_LAST_RUN="$(date '+%H:%M' 2>/dev/null || get_uptime)"
            save_runtime
        fi
    done < "$queue_file"

    rm -f "$queue_file" 2>/dev/null || true
    local rem=$((total - done_cnt))
    [ "$rem" -lt 0 ] && rem=0

    load_runtime
    RT_CURRENT_PKG=""
    RT_QUEUE_REMAINING="$rem"
    if [ "$abort_t" -eq 1 ]; then
        RT_STATE="paused"
        RT_DETAIL="Manual run paused (thermal ceiling)"
        save_runtime
        log_warn "Manual batch stopped by thermal guard."
    else
        RT_STATE="idle"
        RT_DETAIL="Manual batch finished (${done_cnt} apps, ${rem} left)"
        save_runtime
        log_info "Manual batch finished: ${done_cnt} apps compiled, ${rem} remaining."
    fi
    update_card_description "Idle • ${RT_COMPILED_SESSION} compiled • ${rem} queued"
}

emit_monet_json() {
    local raw seed="" style="TONAL_SPOT"
    raw=$(settings get secure theme_customization_overlay_packages 2>/dev/null || true)
    if [ -n "$raw" ] && [ "$raw" != "null" ]; then
        seed=$(printf '%s' "$raw" | sed -n 's/.*"android\.theme\.customization\.system_palette":"\([^"]*\)".*/\1/p')
        [ -z "$seed" ] && seed=$(printf '%s' "$raw" | sed -n 's/.*"android\.theme\.customization\.accent_color":"\([^"]*\)".*/\1/p')
        local parsed_style
        parsed_style=$(printf '%s' "$raw" | sed -n 's/.*"android\.theme\.customization\.theme_style":"\([^"]*\)".*/\1/p')
        [ -n "$parsed_style" ] && style="$parsed_style"
    fi
    seed="${seed#\#}"
    if [ "${#seed}" -eq 8 ]; then
        seed="${seed#??}"
    fi
    case "$seed" in
        [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
        *) seed="" ;;
    esac
    printf '{"seed":"%s","style":"%s"}\n' "$(json_escape "$seed")" "$(json_escape "$style")"
}

cmd="${1:-status}"
case "$cmd" in
    status|--json)
        emit_status_json
        ;;
    set-config)
        new_auto="${2:-1}"
        new_cpu="${3:-balanced}"
        new_filter="${4:-speed-profile}"
        new_scope="${5:-all}"
        new_bat="${6:-50}"
        new_temp="${7:-38}"
        new_batch="${8:-3}"
        new_clean="${9:-1}"

        case "$new_auto" in 0|1) ;; *) printf '{"ok":false,"error":"invalid auto flag"}\n'; exit 1 ;; esac
        case "$new_cpu" in eco|balanced|fast) ;; *) printf '{"ok":false,"error":"invalid cpu profile"}\n'; exit 1 ;; esac
        case "$new_filter" in speed-profile|speed) ;; *) printf '{"ok":false,"error":"invalid compiler filter"}\n'; exit 1 ;; esac
        case "$new_scope" in user|all) ;; *) printf '{"ok":false,"error":"invalid target scope"}\n'; exit 1 ;; esac
        case "$new_bat" in ''|*[!0-9]*) printf '{"ok":false,"error":"invalid min battery"}\n'; exit 1 ;; esac
        case "$new_temp" in ''|*[!0-9]*) printf '{"ok":false,"error":"invalid max temp"}\n'; exit 1 ;; esac
        case "$new_batch" in ''|*[!0-9]*) printf '{"ok":false,"error":"invalid batch size"}\n'; exit 1 ;; esac
        case "$new_clean" in 0|1) ;; *) printf '{"ok":false,"error":"invalid cleanup flag"}\n'; exit 1 ;; esac

        ensure_storage
        AUTO_ENABLED="$new_auto"
        CPU_PROFILE="$new_cpu"
        COMPILER_FILTER="$new_filter"
        TARGET_SCOPE="$new_scope"
        MIN_BATTERY="$new_bat"
        MAX_TEMP_C="$new_temp"
        BATCH_SIZE="$new_batch"
        AUTO_CLEANUP="$new_clean"
        save_config
        # Apply background-dex2oat-* props live without reboot!
        apply_art_props
        # Clear noprofile cache if user switched to full speed
        [ "$COMPILER_FILTER" = "speed" ] && rm -f "$SKIP_FILE" 2>/dev/null || true
        log_info "Config updated: auto=${AUTO_ENABLED} cpu=${CPU_PROFILE} filter=${COMPILER_FILTER} scope=${TARGET_SCOPE} bat>=${MIN_BATTERY}% temp<=${MAX_TEMP_C}C batch=${BATCH_SIZE}"
        emit_status_json
        ;;
    run-now)
        if is_pid_running "$MANUAL_PID_FILE" "dexforge-ctl.sh"; then
            emit_status_json
            exit 0
        fi
        if command -v nohup >/dev/null 2>&1; then
            nohup sh "$SCRIPT_DIR/dexforge-ctl.sh" _manual_worker </dev/null >/dev/null 2>&1 &
        else
            sh "$SCRIPT_DIR/dexforge-ctl.sh" _manual_worker </dev/null >/dev/null 2>&1 &
        fi
        sleep 1
        emit_status_json
        ;;
    _manual_worker)
        run_manual_worker
        ;;
    stop-run)
        if is_pid_running "$MANUAL_PID_FILE" "dexforge-ctl.sh"; then
            mpid=""
            IFS= read -r mpid < "$MANUAL_PID_FILE" 2>/dev/null || true
            [ -n "$mpid" ] && kill -TERM "$mpid" 2>/dev/null || true
        fi
        stop_dex2oat_workers
        rm -f "$MANUAL_PID_FILE" 2>/dev/null || true
        rmdir "$LOCK_DIR" 2>/dev/null || true
        load_runtime
        RT_STATE="idle"
        RT_DETAIL="Stopped by user"
        RT_CURRENT_PKG=""
        save_runtime
        log_info "Active compilation stopped by user."
        emit_status_json
        ;;
    cleanup)
        ensure_storage
        rm -f "$SKIP_FILE" 2>/dev/null || true
        if [ "$(get_sdk_version)" -ge 34 ]; then
            out=$(pm art cleanup 2>&1 | tr '\n' ' ' | sed 's/[[:space:]]*$//')
            log_info "Manual ART cleanup: ${out:-done}"
            printf '{"ok":true,"message":"%s"}\n' "$(json_escape "${out:-ART cleanup complete}")"
        else
            printf '{"ok":true,"message":"Profile cache cleared (pm art cleanup requires Android 14+)"}\n'
        fi
        ;;
    logs)
        ensure_storage
        if [ -f "$LOG_FILE" ]; then
            tail -n 200 "$LOG_FILE" 2>/dev/null
        else
            printf '[DexForge] No runtime logs yet.\n'
        fi
        ;;
    clear-logs)
        ensure_storage
        : > "$LOG_FILE" 2>/dev/null || true
        chmod 0600 "$LOG_FILE" 2>/dev/null || true
        log_info "Runtime log cleared by user."
        printf '{"ok":true}\n'
        ;;
    monet)
        emit_monet_json
        ;;
    *)
        printf '{"ok":false,"error":"unknown command"}\n'
        exit 1
        ;;
esac
