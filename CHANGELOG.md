# Changelog

All notable changes to DexForge are tracked here.

## [v4.0.0]

### Added
- Hybrid ART engine combining live `dalvik.vm.background-dex2oat-*` tuning with an adaptive idle optimizer and a manual batch trigger.
- Dynamic DVFS CPU cluster resolver (`Eco`, `Balanced`, `Fast`) that adapts to heterogeneous and All-Big SoCs without needing a reboot.
- Material You 3 WebUI with Monet colors, live telemetry, manual run/stop, ART cleanup, and adjustable filter, scope, battery, thermal, and batch limits.
- KernelSU rebootless hot-install (`hotinstall.sh`), `action.sh`, `boot-completed.sh`, and `ksud module config` live card status.
- GitHub Actions CI + tag-driven Releases (`releases/latest/download/update.json`) and `Makefile`.

### Fixed
- Replaced the 5-second polling loop and constant `module.prop` rewrites (~17k/day in v3) with 60-second idle backoff and diff-only status updates.
- Stopped pinning foreground `dalvik.vm.dex2oat-cpu-set` to LITTLE cores so app installs and OTA boot dexopt stay fast.
- Updated Android 14+ `pm art dump` parsing to ignore RRO overlays (`[status=unknown]`) and secondary dex entries, and cached profile-less apps by APK mtime so `speed-profile` doesn't loop on them.
- Reset per-boot compiled counts on new `boot_id` and deduplicated boot-time prop application across `service.sh` and `boot-completed.sh`.
- Moved persistent config and logs to `/data/adb/DexForge/` with automatic migration from `/data/adb/modules_config/DexForge/`.

## [v3.0.1]

### Fixed
- Refined CPU pinning and worker preemption in the legacy shell daemon.
