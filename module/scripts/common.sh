#!/system/bin/sh
# shellcheck disable=SC3043,SC2034,SC1091

MODID="DexForge"
MODDIR="${MODDIR:-${0%/*}}"

PERSISTENT_DIR="/data/adb/${MODID}"
LEGACY_CONFIG_DIR="/data/adb/modules_config/${MODID}"
CONFIG_FILE="${PERSISTENT_DIR}/config.env"
STATE_FILE="${PERSISTENT_DIR}/runtime.env"
SKIP_FILE="${PERSISTENT_DIR}/noprofile.list"
LOG_FILE="${PERSISTENT_DIR}/dexforge.log"
DESC_CACHE_FILE="${PERSISTENT_DIR}/last_desc"
DAEMON_PID_FILE="${PERSISTENT_DIR}/daemon.pid"
MANUAL_PID_FILE="${PERSISTENT_DIR}/manual.pid"
LOCK_DIR="${PERSISTENT_DIR}/run.lock"

RESETPROP_BIN=""
STORAGE_READY="0"
CR_CHAR=$(printf '\r')

# Config defaults
AUTO_ENABLED="1"
CPU_PROFILE="balanced"
COMPILER_FILTER="speed-profile"
TARGET_SCOPE="all"
MIN_BATTERY="50"
MAX_TEMP_C="38"
BATCH_SIZE="3"
AUTO_CLEANUP="1"

# Runtime telemetry defaults
RT_BOOT_ID=""
RT_STATE="idle"
RT_DETAIL="Waiting for idle window"
RT_CURRENT_PKG=""
RT_COMPILED_SESSION="0"
RT_QUEUE_REMAINING="0"
RT_LAST_RUN="never"
RT_CPU_MASK=""
RT_THREADS=""

detect_manager() {
    if [ "${KSU:-}" = "true" ] || [ -x /data/adb/ksu/bin/ksud ]; then
        echo "KernelSU"
    elif [ "${APATCH:-}" = "true" ] || [ -x /data/adb/ap/bin/apd ]; then
        echo "APatch"
    elif [ -n "${MAGISK_VER_CODE:-}" ] || [ -n "${MAGISK_VER:-}" ] || [ -d /data/adb/magisk ]; then
        echo "Magisk"
    else
        echo "Unknown"
    fi
}

strip_ctrl() {
    local val="${1%"$CR_CHAR"}"
    case "$val" in
        *[[:cntrl:]]*) printf '%s' "$val" | tr -d '\r\n[:cntrl:]' ;;
        *) printf '%s' "$val" ;;
    esac
}

get_prop_clean() {
    local val
    val=$(getprop "$1" 2>/dev/null)
    val="${val%"$CR_CHAR"}"
    case "$val" in
        *[[:cntrl:]]*) printf '%s' "$val" | tr -d '\r\n[:cntrl:]' ;;
        *) echo "$val" ;;
    esac
}

get_sdk_version() {
    local sdk
    sdk=$(get_prop_clean ro.build.version.sdk)
    case "$sdk" in
        ''|*[!0-9]*) sdk="34" ;;
    esac
    echo "$sdk"
}

resolve_resetprop() {
    [ -n "$RESETPROP_BIN" ] && return 0
    local p
    if command -v resetprop >/dev/null 2>&1; then
        RESETPROP_BIN="$(command -v resetprop)"
        return 0
    fi
    for p in \
        /data/adb/ksu/bin/resetprop \
        /data/adb/ap/bin/resetprop \
        /data/adb/magisk/resetprop \
        /sbin/resetprop \
        /debug_ramdisk/resetprop \
        /system/bin/resetprop; do
        if [ -x "$p" ]; then
            RESETPROP_BIN="$p"
            return 0
        fi
    done
    if command -v magisk >/dev/null 2>&1; then
        RESETPROP_BIN="magisk resetprop"
        return 0
    elif command -v ksud >/dev/null 2>&1; then
        RESETPROP_BIN="ksud resetprop"
        return 0
    fi
    return 1
}

resetprop_cmd() {
    resolve_resetprop || return 127
    # shellcheck disable=SC2086
    $RESETPROP_BIN "$@"
}

ensure_storage() {
    [ "$STORAGE_READY" = "1" ] && return 0
    if [ ! -d "$PERSISTENT_DIR" ]; then
        mkdir -p "$PERSISTENT_DIR" 2>/dev/null
        chmod 0700 "$PERSISTENT_DIR" 2>/dev/null
    fi
    # Migrate v3 logs from /data/adb/modules_config/DexForge once
    if [ -d "$LEGACY_CONFIG_DIR" ] && [ "$LEGACY_CONFIG_DIR" != "$PERSISTENT_DIR" ]; then
        if [ -f "${LEGACY_CONFIG_DIR}/DexForge.log" ] && [ ! -f "$LOG_FILE" ]; then
            cp -f "${LEGACY_CONFIG_DIR}/DexForge.log" "$LOG_FILE" 2>/dev/null || true
            chmod 0600 "$LOG_FILE" 2>/dev/null || true
        fi
        rm -rf "$LEGACY_CONFIG_DIR" 2>/dev/null || true
    fi
    STORAGE_READY="1"
}

get_uptime() {
    if [ -r /proc/uptime ]; then
        local up rest
        read -r up rest < /proc/uptime 2>/dev/null
        echo "${up%%.*}s"
    else
        date "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo '0s'
    fi
}

get_boot_id() {
    local bid=""
    if [ -r /proc/sys/kernel/random/boot_id ]; then
        read -r bid < /proc/sys/kernel/random/boot_id 2>/dev/null || bid=""
    fi
    bid="${bid%"$CR_CHAR"}"
    echo "$bid"
}

rotate_log() {
    [ -f "$LOG_FILE" ] || return 0
    local sz tmp
    sz=$(wc -c < "$LOG_FILE" 2>/dev/null)
    # shellcheck disable=SC2086
    set -- $sz
    sz="${1:-0}"
    case "$sz" in ''|*[!0-9]*) sz=0 ;; esac
    if [ "$sz" -gt 262144 ]; then
        tmp="${LOG_FILE}.tmp.$$"
        if tail -c 131072 "$LOG_FILE" > "$tmp" 2>/dev/null; then
            mv -f "$tmp" "$LOG_FILE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
        else
            rm -f "$tmp" 2>/dev/null || true
        fi
        chmod 0600 "$LOG_FILE" 2>/dev/null || true
    fi
}

log_msg() {
    local level="$1"
    shift
    ensure_storage
    rotate_log
    local ts msg kprio
    ts=$(get_uptime)
    msg="[${ts}][${MODID}][${level}]: $*"
    case "$level" in
        ERROR) kprio="<3>" ;;
        WARN)  kprio="<4>" ;;
        *)     kprio="<6>" ;;
    esac
    [ -w /dev/kmsg ] && printf '%s%s\n' "$kprio" "$msg" > /dev/kmsg 2>/dev/null
    if [ ! -f "$LOG_FILE" ]; then
        : > "$LOG_FILE" 2>/dev/null || true
        chmod 0600 "$LOG_FILE" 2>/dev/null || true
    fi
    printf '%s\n' "$msg" >> "$LOG_FILE" 2>/dev/null
}

log_info()  { log_msg "INFO"  "$@"; }
log_warn()  { log_msg "WARN"  "$@"; }
log_error() { log_msg "ERROR" "$@"; }

load_config() {
    AUTO_ENABLED="1"
    CPU_PROFILE="balanced"
    COMPILER_FILTER="speed-profile"
    TARGET_SCOPE="all"
    MIN_BATTERY="50"
    MAX_TEMP_C="38"
    BATCH_SIZE="3"
    AUTO_CLEANUP="1"
    [ -f "$CONFIG_FILE" ] || return 0
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%"$CR_CHAR"}"
        case "$line" in
            *[[:cntrl:]]*) line=$(printf '%s' "$line" | tr -d '\r\n[:cntrl:]') ;;
        esac
        case "$line" in
            AUTO_ENABLED=*)    AUTO_ENABLED="${line#*=}" ;;
            CPU_PROFILE=*)     CPU_PROFILE="${line#*=}" ;;
            COMPILER_FILTER=*) COMPILER_FILTER="${line#*=}" ;;
            TARGET_SCOPE=*)    TARGET_SCOPE="${line#*=}" ;;
            MIN_BATTERY=*)     MIN_BATTERY="${line#*=}" ;;
            MAX_TEMP_C=*)      MAX_TEMP_C="${line#*=}" ;;
            BATCH_SIZE=*)      BATCH_SIZE="${line#*=}" ;;
            AUTO_CLEANUP=*)    AUTO_CLEANUP="${line#*=}" ;;
        esac
    done < "$CONFIG_FILE"
    case "$AUTO_ENABLED" in 0|1) ;; *) AUTO_ENABLED="1" ;; esac
    case "$CPU_PROFILE" in eco|balanced|fast) ;; *) CPU_PROFILE="balanced" ;; esac
    case "$COMPILER_FILTER" in speed-profile|speed) ;; *) COMPILER_FILTER="speed-profile" ;; esac
    case "$TARGET_SCOPE" in user|all) ;; *) TARGET_SCOPE="all" ;; esac
    case "$MIN_BATTERY" in ''|*[!0-9]*) MIN_BATTERY="50" ;; esac
    [ "$MIN_BATTERY" -lt 20 ] && MIN_BATTERY="20"
    [ "$MIN_BATTERY" -gt 90 ] && MIN_BATTERY="90"
    case "$MAX_TEMP_C" in ''|*[!0-9]*) MAX_TEMP_C="38" ;; esac
    [ "$MAX_TEMP_C" -lt 34 ] && MAX_TEMP_C="34"
    [ "$MAX_TEMP_C" -gt 44 ] && MAX_TEMP_C="44"
    case "$BATCH_SIZE" in ''|*[!0-9]*) BATCH_SIZE="3" ;; esac
    [ "$BATCH_SIZE" -lt 1 ] && BATCH_SIZE="1"
    [ "$BATCH_SIZE" -gt 10 ] && BATCH_SIZE="10"
    case "$AUTO_CLEANUP" in 0|1) ;; *) AUTO_CLEANUP="1" ;; esac
}

save_config() {
    ensure_storage
    local tmp="${CONFIG_FILE}.tmp.$$"
    printf 'AUTO_ENABLED=%s\nCPU_PROFILE=%s\nCOMPILER_FILTER=%s\nTARGET_SCOPE=%s\nMIN_BATTERY=%s\nMAX_TEMP_C=%s\nBATCH_SIZE=%s\nAUTO_CLEANUP=%s\n' \
        "$AUTO_ENABLED" "$CPU_PROFILE" "$COMPILER_FILTER" "$TARGET_SCOPE" \
        "$MIN_BATTERY" "$MAX_TEMP_C" "$BATCH_SIZE" "$AUTO_CLEANUP" \
        > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
    chmod 0600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$CONFIG_FILE" 2>/dev/null
}

load_runtime() {
    RT_BOOT_ID=""
    RT_STATE="idle"
    RT_DETAIL="Waiting for idle window"
    RT_CURRENT_PKG=""
    RT_COMPILED_SESSION="0"
    RT_QUEUE_REMAINING="0"
    RT_LAST_RUN="never"
    RT_CPU_MASK=""
    RT_THREADS=""
    [ -f "$STATE_FILE" ] || return 0
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%"$CR_CHAR"}"
        case "$line" in
            *[[:cntrl:]]*) line=$(printf '%s' "$line" | tr -d '\r\n[:cntrl:]') ;;
        esac
        case "$line" in
            RT_BOOT_ID=*)          RT_BOOT_ID="${line#*=}" ;;
            RT_STATE=*)            RT_STATE="${line#*=}" ;;
            RT_DETAIL=*)           RT_DETAIL="${line#*=}" ;;
            RT_CURRENT_PKG=*)      RT_CURRENT_PKG="${line#*=}" ;;
            RT_COMPILED_SESSION=*) RT_COMPILED_SESSION="${line#*=}" ;;
            RT_QUEUE_REMAINING=*)  RT_QUEUE_REMAINING="${line#*=}" ;;
            RT_LAST_RUN=*)         RT_LAST_RUN="${line#*=}" ;;
            RT_CPU_MASK=*)         RT_CPU_MASK="${line#*=}" ;;
            RT_THREADS=*)          RT_THREADS="${line#*=}" ;;
        esac
    done < "$STATE_FILE"

    # Reset per-boot session counter cleanly after a cold reboot
    local cur_bid
    cur_bid=$(get_boot_id)
    if [ -n "$cur_bid" ] && [ "$RT_BOOT_ID" != "$cur_bid" ]; then
        RT_BOOT_ID="$cur_bid"
        RT_STATE="idle"
        RT_DETAIL="Waiting for idle window"
        RT_CURRENT_PKG=""
        RT_COMPILED_SESSION="0"
    fi
}

save_runtime() {
    ensure_storage
    [ -n "$RT_BOOT_ID" ] || RT_BOOT_ID=$(get_boot_id)
    local tmp="${STATE_FILE}.tmp.$$"
    printf 'RT_BOOT_ID=%s\nRT_STATE=%s\nRT_DETAIL=%s\nRT_CURRENT_PKG=%s\nRT_COMPILED_SESSION=%s\nRT_QUEUE_REMAINING=%s\nRT_LAST_RUN=%s\nRT_CPU_MASK=%s\nRT_THREADS=%s\n' \
        "$RT_BOOT_ID" "$RT_STATE" "$RT_DETAIL" "$RT_CURRENT_PKG" \
        "$RT_COMPILED_SESSION" "$RT_QUEUE_REMAINING" "$RT_LAST_RUN" \
        "$RT_CPU_MASK" "$RT_THREADS" \
        > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
    chmod 0600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$STATE_FILE" 2>/dev/null
}

# Diff-only card status writer: zero disk writes when description is unchanged
update_card_description() {
    local new_desc="$1"
    [ -n "$new_desc" ] || return 0
    ensure_storage
    local prev=""
    if [ -r "$DESC_CACHE_FILE" ]; then
        IFS= read -r prev < "$DESC_CACHE_FILE" 2>/dev/null || true
    fi
    [ "$prev" = "$new_desc" ] && return 0

    local ksu_bin=""
    if [ -x /data/adb/ksu/bin/ksud ]; then
        ksu_bin="/data/adb/ksu/bin/ksud"
    elif command -v ksud >/dev/null 2>&1; then
        ksu_bin="$(command -v ksud)"
    fi

    if [ -n "$ksu_bin" ]; then
        if KSU_MODULE="$MODID" "$ksu_bin" module config set override.description "$new_desc" >/dev/null 2>&1; then
            printf '%s\n' "$new_desc" > "$DESC_CACHE_FILE" 2>/dev/null || true
            chmod 0600 "$DESC_CACHE_FILE" 2>/dev/null || true
            return 0
        fi
    fi

    local prop_file="${MODDIR}/module.prop"
    [ -f "$prop_file" ] || return 1
    local tmp_file="${prop_file}.tmp.$$"
    if grep -v '^description=' "$prop_file" > "$tmp_file" 2>/dev/null; then
        printf 'description=%s\n' "$new_desc" >> "$tmp_file"
        chmod 0644 "$tmp_file" 2>/dev/null || true
        chcon --reference="$prop_file" "$tmp_file" 2>/dev/null || true
        if mv -f "$tmp_file" "$prop_file" 2>/dev/null; then
            printf '%s\n' "$new_desc" > "$DESC_CACHE_FILE" 2>/dev/null || true
            chmod 0600 "$DESC_CACHE_FILE" 2>/dev/null || true
            return 0
        fi
    fi
    rm -f "$tmp_file" 2>/dev/null || true
    return 1
}

# Expand cpu list strings ("0-2", "0 1 2", "0,1,2", "0-2,4") into EXPANDED_CPUS
expand_cpu_list_var() {
    local raw="$1"
    local out="" token start end curr old_ifs
    old_ifs="$IFS"
    IFS=', '
    for token in $raw; do
        case "$token" in
            *-*)
                start="${token%-*}"
                end="${token#*-}"
                case "$start" in ''|*[!0-9]*) continue ;; esac
                case "$end" in ''|*[!0-9]*) continue ;; esac
                curr="$start"
                while [ "$curr" -le "$end" ]; do
                    out="${out:+$out }$curr"
                    curr=$((curr + 1))
                done
                ;;
            [0-9]*)
                case "$token" in *[!0-9]*) continue ;; esac
                out="${out:+$out }$token"
                ;;
        esac
    done
    IFS="$old_ifs"
    EXPANDED_CPUS="$out"
}

expand_cpu_list() {
    local EXPANDED_CPUS=""
    expand_cpu_list_var "$1"
    echo "$EXPANDED_CPUS"
}

format_cpu_preset() {
    local selected="$1" max_threads="$2"
    local mask="" count=0 c threads
    for c in $selected; do
        mask="${mask:+$mask,}$c"
        count=$((count + 1))
    done
    threads="$count"
    [ "$threads" -gt "$max_threads" ] && threads="$max_threads"
    [ "$threads" -lt 2 ] && threads=2
    [ "$threads" -gt "$count" ] && threads="$count"
    CPU_PRESET_OUT="${mask} ${threads}"
}

# Resolve all 3 DVFS profiles (PRESET_ECO, PRESET_BALANCED, PRESET_FAST) in one sysfs pass
resolve_all_cpu_presets() {
    local min_freq=999999999 max_freq=0 found=0
    local p rel freq cpus

    for p in /sys/devices/system/cpu/cpufreq/policy[0-9]*; do
        [ -d "$p" ] || continue
        [ -r "$p/related_cpus" ] || continue
        read -r rel < "$p/related_cpus" 2>/dev/null || continue
        [ -n "$rel" ] || continue
        freq=0
        if [ -r "$p/cpuinfo_max_freq" ]; then
            read -r freq < "$p/cpuinfo_max_freq" 2>/dev/null || freq=0
        fi
        case "$freq" in ''|*[!0-9]*) freq=0 ;; esac
        found=1
        [ "$freq" -lt "$min_freq" ] && min_freq="$freq"
        [ "$freq" -gt "$max_freq" ] && max_freq="$freq"
    done

    local all_cpus="" eco_cpus="" non_prime_cpus="" EXPANDED_CPUS=""
    if [ "$found" -eq 1 ]; then
        for p in /sys/devices/system/cpu/cpufreq/policy[0-9]*; do
            [ -d "$p" ] || continue
            [ -r "$p/related_cpus" ] || continue
            read -r rel < "$p/related_cpus" 2>/dev/null || continue
            expand_cpu_list_var "$rel"
            cpus="$EXPANDED_CPUS"
            [ -n "$cpus" ] || continue
            freq=0
            if [ -r "$p/cpuinfo_max_freq" ]; then
                read -r freq < "$p/cpuinfo_max_freq" 2>/dev/null || freq=0
            fi
            case "$freq" in ''|*[!0-9]*) freq=0 ;; esac
            all_cpus="${all_cpus:+$all_cpus }$cpus"
            if [ "$freq" -eq "$min_freq" ]; then
                eco_cpus="${eco_cpus:+$eco_cpus }$cpus"
            fi
            if [ "$freq" -lt "$max_freq" ]; then
                non_prime_cpus="${non_prime_cpus:+$non_prime_cpus }$cpus"
            fi
        done
    else
        local cdir cid
        for cdir in /sys/devices/system/cpu/cpu[0-9]*; do
            [ -d "$cdir" ] || continue
            cid="${cdir##*cpu}"
            case "$cid" in ''|*[!0-9]*) continue ;; esac
            all_cpus="${all_cpus:+$all_cpus }$cid"
        done
    fi

    [ -z "$all_cpus" ] && all_cpus="0 1 2 3"

    local CPU_PRESET_OUT=""
    if [ "$found" -eq 1 ] && [ "$min_freq" -lt "$max_freq" ]; then
        format_cpu_preset "${eco_cpus:-$all_cpus}" 4; PRESET_ECO="$CPU_PRESET_OUT"
        format_cpu_preset "${non_prime_cpus:-${eco_cpus:-$all_cpus}}" 4; PRESET_BALANCED="$CPU_PRESET_OUT"
        format_cpu_preset "$all_cpus" 6; PRESET_FAST="$CPU_PRESET_OUT"
    else
        local total=0 c eco_take bal_take eco_sel="" bal_sel="" idx=0
        for c in $all_cpus; do
            total=$((total + 1))
        done
        eco_take=$((total / 2)); [ "$eco_take" -lt 2 ] && eco_take=2
        bal_take=$(((total * 3) / 4)); [ "$bal_take" -lt 2 ] && bal_take=2
        for c in $all_cpus; do
            [ "$idx" -lt "$eco_take" ] && eco_sel="${eco_sel:+$eco_sel }$c"
            [ "$idx" -lt "$bal_take" ] && bal_sel="${bal_sel:+$bal_sel }$c"
            idx=$((idx + 1))
        done
        format_cpu_preset "$eco_sel" 2; PRESET_ECO="$CPU_PRESET_OUT"
        format_cpu_preset "$bal_sel" 4; PRESET_BALANCED="$CPU_PRESET_OUT"
        format_cpu_preset "$all_cpus" 6; PRESET_FAST="$CPU_PRESET_OUT"
    fi
}

# Resolve cross-device DVFS topology and output "<comma_cpu_mask> <threads>"
resolve_cpu_profile() {
    local profile="${1:-balanced}"
    resolve_all_cpu_presets
    case "$profile" in
        eco)  printf '%s\n' "$PRESET_ECO" ;;
        fast) printf '%s\n' "$PRESET_FAST" ;;
        *)    printf '%s\n' "$PRESET_BALANCED" ;;
    esac
}

# Only tunes background-dex2oat-* so foreground installs and OTA boot dexopt stay fast
apply_art_props() {
    load_config
    resolve_resetprop 2>/dev/null || true
    local resolved mask threads cur_mask cur_threads
    resolved=$(resolve_cpu_profile "$CPU_PROFILE")
    mask="${resolved%% *}"
    threads="${resolved#* }"
    APPLIED_CPU_MASK="$mask"
    APPLIED_THREADS="$threads"

    cur_mask=$(resetprop_cmd dalvik.vm.background-dex2oat-cpu-set 2>/dev/null || getprop dalvik.vm.background-dex2oat-cpu-set 2>/dev/null)
    cur_mask="${cur_mask%"$CR_CHAR"}"
    cur_threads=$(resetprop_cmd dalvik.vm.background-dex2oat-threads 2>/dev/null || getprop dalvik.vm.background-dex2oat-threads 2>/dev/null)
    cur_threads="${cur_threads%"$CR_CHAR"}"

    if [ "$cur_mask" = "$mask" ] && [ "$cur_threads" = "$threads" ]; then
        load_runtime
        if [ "$RT_CPU_MASK" != "$mask" ] || [ "$RT_THREADS" != "$threads" ]; then
            RT_CPU_MASK="$mask"
            RT_THREADS="$threads"
            save_runtime
        fi
        return 0
    fi

    resetprop_cmd -n dalvik.vm.background-dex2oat-cpu-set "$mask" 2>/dev/null || true
    resetprop_cmd -n dalvik.vm.background-dex2oat-threads "$threads" 2>/dev/null || true

    load_runtime
    RT_CPU_MASK="$mask"
    RT_THREADS="$threads"
    save_runtime
    log_info "Applied ART bg-dexopt tuning: profile=${CPU_PROFILE} cpus=${mask} threads=${threads}"
}

get_battery_capacity() {
    local cap=0 node
    for node in /sys/class/power_supply/battery/capacity /sys/class/power_supply/*/capacity; do
        if [ -r "$node" ]; then
            IFS= read -r cap < "$node" 2>/dev/null || cap=0
            [ -n "$cap" ] && break
        fi
    done
    case "$cap" in ''|*[!0-9]*) cap=0 ;; esac
    echo "$cap"
}

get_battery_temp() {
    local temp=0 node
    for node in /sys/class/power_supply/battery/temp /sys/class/power_supply/*/temp; do
        if [ -r "$node" ]; then
            IFS= read -r temp < "$node" 2>/dev/null || temp=0
            [ -n "$temp" ] && break
        fi
    done
    case "$temp" in ''|*[!0-9-]*) temp=0 ;; esac
    # Normalize millidegrees (36000) or whole degrees (36) to decidegrees (360)
    if [ "$temp" -ge 1000 ]; then
        temp=$((temp / 100))
    elif [ "$temp" -gt 0 ] && [ "$temp" -lt 100 ]; then
        temp=$((temp * 10))
    fi
    echo "$temp"
}

is_charging() {
    local st="Unknown" node online val cap
    for node in \
        /sys/class/power_supply/battery/status \
        /sys/devices/platform/google,battery/power_supply/battery/status \
        /sys/devices/platform/sec-battery/power_supply/battery/status \
        /sys/class/power_supply/*/status; do
        if [ -r "$node" ]; then
            IFS= read -r st < "$node" 2>/dev/null || st="Unknown"
            [ -n "$st" ] && break
        fi
    done
    case "$st" in
        Charging|Full|[cC]harging|[fF]ull)
            return 0
            ;;
        "Not charging"|[nN]ot\ [cC]harging)
            # Support OEM charge limit / bypass charging (Pixel 80%, Samsung Protect Battery, Asus Bypass)
            cap=$(get_battery_capacity)
            if [ "$cap" -ge 50 ]; then
                for online in /sys/class/power_supply/*/online; do
                    [ -r "$online" ] || continue
                    case "$online" in */battery/*|*/bms/*|*/otg/*) continue ;; esac
                    val=""
                    IFS= read -r val < "$online" 2>/dev/null || val=""
                    [ "$val" = "1" ] && return 0
                done
            fi
            return 1
            ;;
        *)
            return 1
            ;;
    esac
}

is_screen_off() {
    local max_br=0 max_scale=255 found=0 bl br bl_dir mbr
    for bl in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
        [ -r "$bl" ] || continue
        found=1
        br=""
        IFS= read -r br < "$bl" 2>/dev/null || continue
        case "$br" in ''|*[!0-9]*) continue ;; esac
        if [ "$br" -gt "$max_br" ]; then
            max_br="$br"
            bl_dir="${bl%/brightness}"
            if [ -r "$bl_dir/max_brightness" ]; then
                mbr=""
                IFS= read -r mbr < "$bl_dir/max_brightness" 2>/dev/null || mbr=""
                case "$mbr" in
                    ''|*[!0-9]*) ;;
                    *) [ "$mbr" -gt 0 ] && max_scale="$mbr" ;;
                esac
            fi
        fi
    done

    if [ "$found" -eq 1 ] && [ "$max_br" -eq 0 ]; then
        return 0
    fi

    local aod_thresh=$((max_scale * 8 / 100))
    [ "$aod_thresh" -lt 15 ] && aod_thresh=15
    if [ "$found" -eq 0 ] || [ "$max_br" -le "$aod_thresh" ]; then
        local wake
        wake=$(dumpsys power 2>/dev/null | grep -E -m 1 "mWakefulness=|Display Power: state=")
        case "$wake" in
            *Asleep*|*Dozing*|*state=OFF*|*state=DOZE*) return 0 ;;
        esac
    fi
    return 1
}

check_disk_space_mb() {
    local min_mb="${1:-1024}"
    local line avail_kb
    line=$(df -k /data 2>/dev/null | tail -n 1)
    # shellcheck disable=SC2086
    set -- $line
    avail_kb="${4:-0}"
    case "$avail_kb" in ''|*[!0-9]*) return 0 ;; esac
    [ "$avail_kb" -ge $((min_mb * 1024)) ]
}

is_pid_running() {
    local pf="$1" match="$2" pid
    [ -f "$pf" ] || return 1
    IFS= read -r pid < "$pf" 2>/dev/null || return 1
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -n "$match" ] && [ -r "/proc/$pid/cmdline" ]; then
        tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "$match" || return 1
    fi
    return 0
}

stop_dex2oat_workers() {
    local sdk comm_file cname tpid
    sdk=$(get_sdk_version)
    if [ "$sdk" -ge 34 ]; then
        cmd package bg-dexopt-job --cancel >/dev/null 2>&1 || true
    fi
    # Signal dex2oat* workers with SIGTERM so artd/installd performs RAII .tmp cleanup
    for comm_file in /proc/[0-9]*/comm; do
        [ -r "$comm_file" ] || continue
        IFS= read -r cname < "$comm_file" 2>/dev/null || continue
        case "$cname" in
            dex2oat|dex2oat32|dex2oat64)
                tpid="${comm_file#/proc/}"
                tpid="${tpid%/comm}"
                kill -TERM "$tpid" 2>/dev/null || true
                ;;
        esac
    done
}

start_daemon() {
    [ -f "$MODDIR/disable" ] && return 0
    if is_pid_running "$DAEMON_PID_FILE" "daemon.sh"; then
        return 0
    fi
    if command -v nohup >/dev/null 2>&1; then
        nohup sh "$MODDIR/scripts/daemon.sh" </dev/null >/dev/null 2>&1 &
    else
        sh "$MODDIR/scripts/daemon.sh" </dev/null >/dev/null 2>&1 &
    fi
}

stop_daemon() {
    if is_pid_running "$DAEMON_PID_FILE" "daemon.sh"; then
        local pid
        IFS= read -r pid < "$DAEMON_PID_FILE" 2>/dev/null || true
        kill -TERM "$pid" 2>/dev/null || true
        sleep 1
        # BusyBox ash defers SIGTERM while blocked in sleep; force-stop stale daemon on upgrade
        if kill -0 "$pid" 2>/dev/null; then
            kill -KILL "$pid" 2>/dev/null || true
        fi
    fi
    rm -f "$DAEMON_PID_FILE" 2>/dev/null || true
}

get_apk_mtime() {
    local pkg="$1" apk mtime
    apk=$(pm path "$pkg" 2>/dev/null | head -n 1)
    apk="${apk#package:}"
    [ -n "$apk" ] && [ -e "$apk" ] || { printf '0\n'; return 0; }
    mtime=$(stat -c %Y "$apk" 2>/dev/null || echo 0)
    case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
    printf '%s\n' "$mtime"
}

is_noprofile_skipped() {
    local pkg="$1" cur_mtime entry
    [ -f "$SKIP_FILE" ] || return 1
    entry=$(grep "^${pkg}:" "$SKIP_FILE" 2>/dev/null | head -n 1)
    [ -n "$entry" ] || return 1
    cur_mtime=$(get_apk_mtime "$pkg")
    [ "${entry#*:}" = "$cur_mtime" ]
}

mark_noprofile_skip() {
    local pkg="$1" mtime tmp
    ensure_storage
    mtime=$(get_apk_mtime "$pkg")
    tmp="${SKIP_FILE}.tmp.$$"
    if [ -f "$SKIP_FILE" ]; then
        grep -v "^${pkg}:" "$SKIP_FILE" > "$tmp" 2>/dev/null || true
    fi
    printf '%s:%s\n' "$pkg" "$mtime" >> "$tmp"
    chmod 0600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$SKIP_FILE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
}

# Shared primary-APK dexopt queue builder (API 34+ pm art dump, API 29-33 dumpsys package dexopt)
# Usage: scan_queue <out_queue> <filter> <scope> <use_noprofile_skip:0|1>
scan_queue() {
    local out_queue="$1"
    local filter="$2"
    local scope="$3"
    local use_skip="${4:-1}"
    local sdk dump_file user_q sys_q user_pkgs
    sdk=$(get_sdk_version)
    dump_file="/data/local/tmp/dexforge_scan_dump.$$"
    user_q="/data/local/tmp/dexforge_scan_uq.$$"
    sys_q="/data/local/tmp/dexforge_scan_sq.$$"

    # Pipe through cat to prevent Binder 0x80000002 when redirecting command output
    if [ "$sdk" -ge 34 ]; then
        pm art dump 2>/dev/null | cat > "$dump_file"
    else
        dumpsys package dexopt 2>/dev/null | cat > "$dump_file"
    fi

    user_pkgs=" $(pm list packages -3 2>/dev/null | sed 's/^package://' | tr '\n' ' ') "
    : > "$user_q"
    : > "$sys_q"

    local curr_pkg="" in_primary=0 line trimmed tmp_pkg tmp_st st
    while IFS= read -r line || [ -n "$line" ]; do
        trimmed="${line#"${line%%[! 	]*}"}"
        case "$trimmed" in
            "["*.*"]")
                tmp_pkg="${trimmed#\[}"
                tmp_pkg="${tmp_pkg%%\]*}"
                case "$tmp_pkg" in
                    *" "*|*"/"*) ;;
                    *)
                        curr_pkg="$tmp_pkg"
                        in_primary=1
                        ;;
                esac
                ;;
            "known secondary dex files:"*)
                in_primary=0
                ;;
            *"[status="*)
                if [ -n "$curr_pkg" ] && [ "$in_primary" -eq 1 ]; then
                    tmp_st="${trimmed#*\[status=}"
                    st="${tmp_st%%\]*}"
                    case "$st" in
                        unknown|everything|speed)
                            curr_pkg=""
                            continue
                            ;;
                        speed-profile)
                            if [ "$filter" = "speed-profile" ]; then
                                curr_pkg=""
                                continue
                            fi
                            ;;
                    esac
                    if [ "$use_skip" = "1" ] && [ "$filter" = "speed-profile" ] && is_noprofile_skipped "$curr_pkg"; then
                        curr_pkg=""
                        continue
                    fi
                    case "$user_pkgs" in
                        *" $curr_pkg "*)
                            printf '%s\n' "$curr_pkg" >> "$user_q"
                            ;;
                        *)
                            if [ "$scope" = "all" ]; then
                                printf '%s\n' "$curr_pkg" >> "$sys_q"
                            fi
                            ;;
                    esac
                    curr_pkg=""
                fi
                ;;
        esac
    done < "$dump_file"

    cat "$user_q" "$sys_q" > "$out_queue" 2>/dev/null || true
    rm -f "$dump_file" "$user_q" "$sys_q" 2>/dev/null || true
}
