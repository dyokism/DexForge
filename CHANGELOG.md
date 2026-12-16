# Changelog

All notable changes to DexForge are tracked here.

## [v4.0.1]

### Changed
- Cut `dexforge-ctl.sh` status latency by ~7.8x on Android `mksh` by resolving all three DVFS CPU presets in a single sysfs pass, eliminating redundant `tr`/`sed`/`/system/bin/printf` forks, and emitting status JSON in one `printf` call.
- Switched `set-config` to return only the applied live CPU mask and thread count instead of re-querying full telemetry, and deferred WebUI config saves (`340ms`) until after toggle/stepper animations settle.
- Changed WebUI Logs tab entry to fetch logs only after the 320ms pager slide finishes instead of running a full status refresh mid-transition, and cached unchanged DOM icons.
- Read module version dynamically from `module.prop` in `customize.sh` and `hotinstall.sh`.

### Fixed
- Fixed premature `$LOCK_DIR` unlock race where a skipped manual run or daemon exit could remove an active compilation lock held by the other worker (`LOCK_OWNED` / `DAEMON_LOCK_OWNED`).
- Fixed `stop-run` vs manual worker race so stopping a batch doesn't get overwritten when `sleep` wakes up, and avoided removing a daemon-held lock on `stop-run`.
- Cleaned up stale `runtime.env.tmp.*` temp files on daemon startup.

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
