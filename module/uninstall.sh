#!/system/bin/sh

if [ -f /data/adb/DexForge/daemon.pid ]; then
    pid=$(cat /data/adb/DexForge/daemon.pid 2>/dev/null)
    [ -n "$pid" ] && kill -TERM "$pid" 2>/dev/null || true
fi
if [ -x /data/adb/ksu/bin/ksud ]; then
    KSU_MODULE="DexForge" /data/adb/ksu/bin/ksud module config clear >/dev/null 2>&1 || true
elif command -v ksud >/dev/null 2>&1; then
    KSU_MODULE="DexForge" ksud module config clear >/dev/null 2>&1 || true
fi
rm -rf /data/adb/DexForge /data/adb/modules_config/DexForge /data/local/tmp/dexforge_*
