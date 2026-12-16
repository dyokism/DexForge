import { exec as ksuExec, toast as ksuToast } from 'kernelsu';
import { isManagerWebView } from './monet';
import type { DexForgeConfig, DexForgeStatus } from './types';

const CTL_PATH = '/data/adb/modules/DexForge/scripts/dexforge-ctl.sh';
const STATUS_CACHE_KEY = 'dexforge_status_cache';
const LOGS_CACHE_KEY = 'dexforge_logs_cache';

const PREVIEW_STATUS: DexForgeStatus = {
  version: 'v4.0.1',
  versionCode: 401,
  manager: 'KernelSU',
  deviceModel: 'SM-S911B',
  soc: 'SM8550',
  sdk: 37,
  androidRelease: '17',
  daemonRunning: true,
  manualRunning: false,
  liveCpuSet: '0,1,2,3,4,5,6',
  liveThreads: '4',
  presetEco: '0,1,2 3',
  presetBalanced: '0,1,2,3,4,5,6 4',
  presetFast: '0,1,2,3,4,5,6,7 6',
  batteryCapacity: 62,
  batteryTempDeciC: 324,
  charging: true,
  freeDataMb: 48200,
  state: 'idle',
  detail: 'Waiting for screen off',
  currentPkg: '',
  compiledSession: 4,
  queueRemaining: 12,
  lastRun: '10:42',
  cfgAutoEnabled: 1,
  cfgCpuProfile: 'balanced',
  cfgCompilerFilter: 'speed-profile',
  cfgTargetScope: 'all',
  cfgMinBattery: 50,
  cfgMaxTempC: 38,
  cfgBatchSize: 3,
  cfgAutoCleanup: 1,
};

let previewState: DexForgeStatus = { ...PREVIEW_STATUS };
let previewLogs = [
  '[12s][DexForge][INFO]: Applied ART bg-dexopt tuning: profile=balanced cpus=0,1,2,3,4,5,6 threads=4',
  '[14s][DexForge][INFO]: DexForge v4 daemon started (pid=4102).',
  '[420s][DexForge][INFO]: Idle batch completed: 3 apps (speed-profile), 12 remaining.',
].join('\n');

let pendingCfg: DexForgeConfig | null = null;
let cfgQueueRunning = false;
let cfgSaveTimer = 0;

export function getCachedBootState(): { status: DexForgeStatus | null; logs: string } {
  try {
    const rawStatus = localStorage.getItem(STATUS_CACHE_KEY);
    const rawLogs = localStorage.getItem(LOGS_CACHE_KEY) || '';
    return {
      status: rawStatus ? (JSON.parse(rawStatus) as DexForgeStatus) : null,
      logs: rawLogs,
    };
  } catch {
    return { status: null, logs: '' };
  }
}

export function saveStatusCache(status: DexForgeStatus): void {
  try {
    localStorage.setItem(STATUS_CACHE_KEY, JSON.stringify(status));
  } catch {
    // Ignore storage error
  }
}

function saveLogsCache(logs: string): void {
  try {
    localStorage.setItem(LOGS_CACHE_KEY, logs);
  } catch {
    // Ignore storage error
  }
}

async function runCtl(args: string): Promise<string> {
  const { errno, stdout, stderr } = await ksuExec(`sh "${CTL_PATH}" ${args}`);
  if (errno !== 0) {
    throw new Error((stderr || stdout || `exit ${errno}`).trim());
  }
  return stdout.trim();
}

export function showToast(message: string): void {
  if (!isManagerWebView()) return;
  try {
    ksuToast(message);
  } catch {
    // No-op if toast bridge unavailable
  }
}

export async function fetchStatus(): Promise<{ status: DexForgeStatus; preview: boolean }> {
  if (!isManagerWebView()) {
    return { status: { ...previewState }, preview: true };
  }
  const raw = await runCtl('status');
  const parsed = JSON.parse(raw) as DexForgeStatus;
  saveStatusCache(parsed);
  return { status: parsed, preview: false };
}

export async function updateConfig(
  cfg: DexForgeConfig,
): Promise<{ liveCpuSet: string; liveThreads: string }> {
  if (!isManagerWebView()) {
    const presetMap = {
      eco: previewState.presetEco,
      balanced: previewState.presetBalanced,
      fast: previewState.presetFast,
    };
    const [mask, threads] = presetMap[cfg.cpuProfile].split(' ');
    previewState = {
      ...previewState,
      liveCpuSet: mask,
      liveThreads: threads,
      cfgAutoEnabled: cfg.autoEnabled,
      cfgCpuProfile: cfg.cpuProfile,
      cfgCompilerFilter: cfg.compilerFilter,
      cfgTargetScope: cfg.targetScope,
      cfgMinBattery: cfg.minBattery,
      cfgMaxTempC: cfg.maxTempC,
      cfgBatchSize: cfg.batchSize,
      cfgAutoCleanup: cfg.autoCleanup,
    };
    return { liveCpuSet: mask, liveThreads: threads };
  }
  const args = [
    'set-config',
    cfg.autoEnabled,
    cfg.cpuProfile,
    cfg.compilerFilter,
    cfg.targetScope,
    cfg.minBattery,
    cfg.maxTempC,
    cfg.batchSize,
    cfg.autoCleanup,
  ]
    .map((v) => `"${String(v)}"`)
    .join(' ');
  const raw = await runCtl(args);
  const parsed = JSON.parse(raw) as {
    ok?: boolean;
    error?: string;
    liveCpuSet?: string;
    liveThreads?: string;
  };
  if (parsed.ok === false) throw new Error(parsed.error || 'Config save failed');
  return {
    liveCpuSet: parsed.liveCpuSet || 'default',
    liveThreads: parsed.liveThreads || 'default',
  };
}

export function enqueueConfigSave(
  cfg: DexForgeConfig,
  onSynced: (applied: { liveCpuSet: string; liveThreads: string }) => void,
  onError: (err: unknown) => void,
): void {
  pendingCfg = cfg;
  if (cfgQueueRunning) return;
  window.clearTimeout(cfgSaveTimer);
  cfgSaveTimer = window.setTimeout(() => {
    cfgSaveTimer = 0;
    if (cfgQueueRunning || !pendingCfg) return;
    cfgQueueRunning = true;

    void (async () => {
      try {
        while (pendingCfg) {
          const next = pendingCfg;
          pendingCfg = null;
          const synced = await updateConfig(next);
          if (!pendingCfg) onSynced(synced);
        }
      } catch (err) {
        onError(err);
      } finally {
        cfgQueueRunning = false;
      }
    })();
  }, 340);
}

export async function triggerManualRun(): Promise<DexForgeStatus> {
  if (!isManagerWebView()) {
    previewState = {
      ...previewState,
      manualRunning: true,
      state: 'manual_compiling',
      detail: 'Manual: com.example.app (1/3)',
      currentPkg: 'com.example.app',
    };
    return { ...previewState };
  }
  const raw = await runCtl('run-now');
  const parsed = JSON.parse(raw) as DexForgeStatus;
  saveStatusCache(parsed);
  return parsed;
}

export async function stopManualRun(): Promise<DexForgeStatus> {
  if (!isManagerWebView()) {
    previewState = {
      ...previewState,
      manualRunning: false,
      state: 'idle',
      detail: 'Stopped by user',
      currentPkg: '',
    };
    return { ...previewState };
  }
  const raw = await runCtl('stop-run');
  const parsed = JSON.parse(raw) as DexForgeStatus;
  saveStatusCache(parsed);
  return parsed;
}

export async function runArtCleanup(): Promise<string> {
  if (!isManagerWebView()) return 'Freed obsolete ART artifacts (preview)';
  const raw = await runCtl('cleanup');
  const parsed = JSON.parse(raw) as { ok: boolean; message?: string; error?: string };
  if (!parsed.ok) throw new Error(parsed.error || 'Cleanup failed');
  return parsed.message || 'ART cleanup complete';
}

export async function fetchLogs(): Promise<string> {
  if (!isManagerWebView()) return previewLogs;
  const out = await runCtl('logs');
  saveLogsCache(out);
  return out;
}

export async function clearLogs(): Promise<void> {
  if (!isManagerWebView()) {
    previewLogs = '[0s][DexForge][INFO]: Runtime log cleared by user.';
    return;
  }
  await runCtl('clear-logs');
}

export async function fetchMonetSeed(): Promise<{ seed: string; style: string }> {
  if (!isManagerWebView()) {
    return { seed: '', style: 'TONAL_SPOT' };
  }
  const raw = await runCtl('monet');
  return JSON.parse(raw) as { seed: string; style: string };
}
