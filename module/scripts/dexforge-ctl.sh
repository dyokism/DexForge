#!/system/bin/sh
# shellcheck disable=SC3043,SC1091

SCRIPT_DIR="${0%/*}"
MODDIR="${SCRIPT_DIR%/*}"
. "$SCRIPT_DIR/common.sh"

je_set() {
    JE="$1"
    case "$JE" in
        *\"*|*\\*|*'	'*) JE=$(printf '%s' "$JE" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g') ;;
    esac
}

read_prop_fields() {
    PROP_VER="v4.0.1"
    PROP_VC="401"
    local file="${MODDIR}/module.prop" line=""
    [ -f "$file" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%"$CR_CHAR"}"
        case "$line" in
            version=*) PROP_VER="${line#*=}" ;;
            versionCode=*) PROP_VC="${line#*=}" ;;
        esac
    done < "$file"
    [ -z "$PROP_VER" ] && PROP_VER="v4.0.1"
    case "$PROP_VC" in ''|*[!0-9]*) PROP_VC="401" ;; esac
}

emit_status_json() {
    ensure_storage
    load_config
    load_runtime
    resolve_resetprop 2>/dev/null || true

    local ver vc mgr model soc sdk android_rel
    read_prop_fields
    ver="$PROP_VER"
    vc="$PROP_VC"
    mgr=$(detect_manager)

    model=$(get_prop_clean ro.product.model)
    soc=$(get_prop_clean ro.soc.model)
    [ -z "$soc" ] && soc=$(get_prop_clean ro.board.platform)
    [ -z "$soc" ] && soc=$(get_prop_clean ro.hardware)
    [ -z "$soc" ] && soc="unknown"
    sdk=$(get_sdk_version)
    android_rel=$(get_prop_clean ro.build.version.release)

    local live_cpuset live_threads
    live_cpuset=$(resetprop_cmd dalvik.vm.background-dex2oat-cpu-set 2>/dev/null || getprop dalvik.vm.background-dex2oat-cpu-set 2>/dev/null)
    live_cpuset="${live_cpuset%"$CR_CHAR"}"
    live_threads=$(resetprop_cmd dalvik.vm.background-dex2oat-threads 2>/dev/null || getprop dalvik.vm.background-dex2oat-threads 2>/dev/null)
    live_threads="${live_threads%"$CR_CHAR"}"
    resolve_all_cpu_presets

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

    local JE="" e_ver e_mgr e_model e_soc e_rel e_lcpu e_lthr e_eco e_bal e_fast e_st e_det e_pkg e_last e_cpu e_flt e_scp
    je_set "$ver"; e_ver="$JE"
    je_set "$mgr"; e_mgr="$JE"
    je_set "$model"; e_model="$JE"
    je_set "$soc"; e_soc="$JE"
    je_set "$android_rel"; e_rel="$JE"
    je_set "${live_cpuset:-default}"; e_lcpu="$JE"
    je_set "${live_threads:-default}"; e_lthr="$JE"
    je_set "$PRESET_ECO"; e_eco="$JE"
    je_set "$PRESET_BALANCED"; e_bal="$JE"
    je_set "$PRESET_FAST"; e_fast="$JE"
    je_set "$RT_STATE"; e_st="$JE"
    je_set "$RT_DETAIL"; e_det="$JE"
    je_set "$RT_CURRENT_PKG"; e_pkg="$JE"
    je_set "$RT_LAST_RUN"; e_last="$JE"
    je_set "$CPU_PROFILE"; e_cpu="$JE"
    je_set "$COMPILER_FILTER"; e_flt="$JE"
    je_set "$TARGET_SCOPE"; e_scp="$JE"

    printf '{"version":"%s","versionCode":%s,"manager":"%s","deviceModel":"%s","soc":"%s","sdk":%s,"androidRelease":"%s","daemonRunning":%s,"manualRunning":%s,"liveCpuSet":"%s","liveThreads":"%s","presetEco":"%s","presetBalanced":"%s","presetFast":"%s","batteryCapacity":%s,"batteryTempDeciC":%s,"charging":%s,"freeDataMb":%s,"state":"%s","detail":"%s","currentPkg":"%s","compiledSession":%s,"queueRemaining":%s,"lastRun":"%s","cfgAutoEnabled":%s,"cfgCpuProfile":"%s","cfgCompilerFilter":"%s","cfgTargetScope":"%s","cfgMinBattery":%s,"cfgMaxTempC":%s,"cfgBatchSize":%s,"cfgAutoCleanup":%s}\n' \
        "$e_ver" "$vc" "$e_mgr" "$e_model" "$e_soc" "$sdk" "$e_rel" \
        "$daemon_running" "$manual_running" "$e_lcpu" "$e_lthr" \
        "$e_eco" "$e_bal" "$e_fast" "$bat_cap" "$bat_temp" "$charging_bool" "$free_mb" \
        "$e_st" "$e_det" "$e_pkg" "$compiled_num" "$queue_num" "$e_last" \
        "$AUTO_ENABLED" "$e_cpu" "$e_flt" "$e_scp" \
        "$MIN_BATTERY" "$MAX_TEMP_C" "$BATCH_SIZE" "$AUTO_CLEANUP"
}

run_manual_worker() {
    ensure_storage
    load_config
    LOCK_OWNED=0

    cleanup_manual() {
        rm -f "$MANUAL_PID_FILE" /data/local/tmp/dexforge_m_* 2>/dev/null || true
        [ "$LOCK_OWNED" = "1" ] && rmdir "$LOCK_DIR" 2>/dev/null || true
    }
    trap cleanup_manual EXIT
    trap 'stop_dex2oat_workers; exit 143' INT TERM

    if ! mkdir "$LOCK_DIR" 2>/dev/null; then
        log_warn "Manual run skipped: another compilation is already active."
        exit 0
    fi
    LOCK_OWNED=1

    printf '%s\n' "$$" > "$MANUAL_PID_FILE"
    chmod 0600 "$MANUAL_PID_FILE" 2>/dev/null || true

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
    # If stop-run already removed our PID file, exit cleanly without overwriting "Stopped by user"
    [ -f "$MANUAL_PID_FILE" ] || exit 0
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
    local JE="" esc_seed esc_style
    je_set "$seed"; esc_seed="$JE"
    je_set "$style"; esc_style="$JE"
    printf '{"seed":"%s","style":"%s"}\n' "$esc_seed" "$esc_style"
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
        APPLIED_CPU_MASK=""
        APPLIED_THREADS=""
        apply_art_props
        # Clear noprofile cache if user switched to full speed
        [ "$COMPILER_FILTER" = "speed" ] && rm -f "$SKIP_FILE" 2>/dev/null || true
        log_info "Config updated: auto=${AUTO_ENABLED} cpu=${CPU_PROFILE} filter=${COMPILER_FILTER} scope=${TARGET_SCOPE} bat>=${MIN_BATTERY}% temp<=${MAX_TEMP_C}C batch=${BATCH_SIZE}"
        printf '{"ok":true,"liveCpuSet":"%s","liveThreads":"%s"}\n' \
            "${APPLIED_CPU_MASK:-default}" "${APPLIED_THREADS:-default}"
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
        manual_was_running=0
        if is_pid_running "$MANUAL_PID_FILE" "dexforge-ctl.sh"; then
            manual_was_running=1
            mpid=""
            IFS= read -r mpid < "$MANUAL_PID_FILE" 2>/dev/null || true
            rm -f "$MANUAL_PID_FILE" 2>/dev/null || true
            [ -n "$mpid" ] && kill -TERM "$mpid" 2>/dev/null || true
        else
            rm -f "$MANUAL_PID_FILE" 2>/dev/null || true
        fi
        stop_dex2oat_workers
        if [ "$manual_was_running" -eq 1 ] && ! is_pid_running "$DAEMON_PID_FILE" "daemon.sh"; then
            rmdir "$LOCK_DIR" 2>/dev/null || true
        fi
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
            JE=""
            je_set "${out:-ART cleanup complete}"
            printf '{"ok":true,"message":"%s"}\n' "$JE"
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
