import '@material/web/iconbutton/icon-button.js';
import '@material/web/ripple/ripple.js';
import '@material/web/switch/switch.js';
import './styles.css';

import {
  clearLogs,
  enqueueConfigSave,
  fetchLogs,
  fetchMonetSeed,
  fetchStatus,
  getCachedBootState,
  runArtCleanup,
  saveStatusCache,
  showToast,
  stopManualRun,
  triggerManualRun,
} from './bridge';
import { mountApp, patchDom } from './dom';
import { applyTheme, getSavedThemeMode, initMonetBridge, syncDevicePalette } from './monet';
import { initPager } from './pager';
import type { AppState, CompilerFilter, CpuProfile, DexForgeConfig, TargetScope, ThemeMode } from './types';

const cached = getCachedBootState();
const state: AppState = {
  status: cached.status,
  logs: cached.logs,
  activePage: 'home',
  themeMode: getSavedThemeMode(),
  isPreviewMode: false,
  isRefreshing: false,
  bannerMessage: null,
  bannerTone: 'info',
};

let bannerTimer = 0;
let pollTimer = 0;
let logsRefreshTimer = 0;

function render(): void {
  patchDom(state);
  const s = state.status;
  const active = Boolean(s && (s.manualRunning || s.state === 'compiling' || s.state === 'manual_compiling'));
  if (active && !pollTimer) {
    pollTimer = window.setInterval(() => {
      void refreshAll(true);
    }, 3000);
  } else if (!active && pollTimer) {
    window.clearInterval(pollTimer);
    pollTimer = 0;
  }
}

function setBanner(msg: string, tone: 'info' | 'warn' | 'error' = 'info'): void {
  window.clearTimeout(bannerTimer);
  state.bannerMessage = msg;
  state.bannerTone = tone;
  render();
  bannerTimer = window.setTimeout(() => {
    state.bannerMessage = null;
    render();
  }, 4500);
}

function currentConfig(): DexForgeConfig | null {
  const s = state.status;
  if (!s) return null;
  return {
    autoEnabled: s.cfgAutoEnabled,
    cpuProfile: s.cfgCpuProfile,
    compilerFilter: s.cfgCompilerFilter,
    targetScope: s.cfgTargetScope,
    minBattery: s.cfgMinBattery,
    maxTempC: s.cfgMaxTempC,
    batchSize: s.cfgBatchSize,
    autoCleanup: s.cfgAutoCleanup,
  };
}

function saveConfigPatch(patch: Partial<DexForgeConfig>): void {
  const base = currentConfig();
  if (!base || !state.status) return;
  const next: DexForgeConfig = { ...base, ...patch };
  if (
    next.autoEnabled === base.autoEnabled &&
    next.cpuProfile === base.cpuProfile &&
    next.compilerFilter === base.compilerFilter &&
    next.targetScope === base.targetScope &&
    next.minBattery === base.minBattery &&
    next.maxTempC === base.maxTempC &&
    next.batchSize === base.batchSize &&
    next.autoCleanup === base.autoCleanup
  ) {
    return;
  }
  const presetMap: Record<CpuProfile, string> = {
    eco: state.status.presetEco,
    balanced: state.status.presetBalanced,
    fast: state.status.presetFast,
  };
  const [optMask, optThreads] = (presetMap[next.cpuProfile] || '').split(' ');
  state.status = {
    ...state.status,
    liveCpuSet: optMask || state.status.liveCpuSet,
    liveThreads: optThreads || state.status.liveThreads,
    cfgAutoEnabled: next.autoEnabled,
    cfgCpuProfile: next.cpuProfile,
    cfgCompilerFilter: next.compilerFilter,
    cfgTargetScope: next.targetScope,
    cfgMinBattery: next.minBattery,
    cfgMaxTempC: next.maxTempC,
    cfgBatchSize: next.batchSize,
    cfgAutoCleanup: next.autoCleanup,
  };
  render();
  enqueueConfigSave(
    next,
    (applied) => {
      if (!state.status) return;
      state.status = {
        ...state.status,
        liveCpuSet: applied.liveCpuSet,
        liveThreads: applied.liveThreads,
      };
      saveStatusCache(state.status);
      render();
      showToast('Settings applied live');
    },
    (err) => {
      setBanner(err instanceof Error ? err.message : 'Failed to save config', 'error');
      void refreshAll(true);
    },
  );
}

async function refreshAll(silent = false): Promise<void> {
  if (!silent) {
    state.isRefreshing = true;
    render();
  }
  try {
    const [{ status, preview }, logs] = await Promise.all([fetchStatus(), fetchLogs()]);
    state.status = status;
    state.logs = logs;
    state.isPreviewMode = preview;
  } catch (err) {
    setBanner(err instanceof Error ? err.message : 'Failed to load status', 'error');
  } finally {
    state.isRefreshing = false;
    render();
  }
}

function bootstrap(): void {
  const root = document.getElementById('app');
  if (!root) return;

  initMonetBridge(() => render());
  mountApp(root);

  const viewport = document.getElementById('pages-viewport')!;
  const track = document.getElementById('pages')!;
  const navBar = document.getElementById('nav-bar')!;
  const navIndicator = document.getElementById('nav-indicator')!;
  const topBar = document.getElementById('top-bar')!;

  initPager(viewport, track, navBar, navIndicator, (page) => {
    state.activePage = page;
    window.clearTimeout(logsRefreshTimer);
    if (page === 'logs') {
      logsRefreshTimer = window.setTimeout(() => {
        if (state.activePage !== 'logs') return;
        void fetchLogs()
          .then((logs) => {
            state.logs = logs;
            render();
          })
          .catch(() => undefined);
      }, 360);
    }
  });

  window.addEventListener(
    'scroll',
    () => {
      topBar.classList.toggle('app-top-bar--scrolled', window.scrollY > 8);
    },
    { passive: true },
  );

  document.getElementById('theme-btn')?.addEventListener('click', () => {
    const order: ThemeMode[] = ['auto', 'dark', 'light'];
    const next = order[(order.indexOf(state.themeMode) + 1) % order.length];
    state.themeMode = next;
    applyTheme(next);
    render();
  });

  document.getElementById('refresh-btn')?.addEventListener('click', () => {
    void refreshAll(false);
  });

  document.getElementById('auto-switch')?.addEventListener('change', (e) => {
    const el = e.currentTarget as HTMLElement & { selected: boolean };
    saveConfigPatch({ autoEnabled: el.selected ? 1 : 0 });
  });

  document.getElementById('cleanup-switch')?.addEventListener('change', (e) => {
    const el = e.currentTarget as HTMLElement & { selected: boolean };
    saveConfigPatch({ autoCleanup: el.selected ? 1 : 0 });
  });

  root.addEventListener('click', (e) => {
    const target = (e.target as HTMLElement | null)?.closest<HTMLElement>(
      '[data-action],[data-cpu],[data-filter],[data-scope],[data-step]',
    );
    if (!target) return;

    if (target.dataset.cpu) {
      saveConfigPatch({ cpuProfile: target.dataset.cpu as CpuProfile });
      return;
    }
    if (target.dataset.filter) {
      saveConfigPatch({ compilerFilter: target.dataset.filter as CompilerFilter });
      return;
    }
    if (target.dataset.scope) {
      saveConfigPatch({ targetScope: target.dataset.scope as TargetScope });
      return;
    }
    if (target.dataset.step) {
      const [key, deltaStr] = target.dataset.step.split(':');
      const delta = Number(deltaStr);
      const base = currentConfig();
      if (!base) return;
      if (key === 'minBattery') {
        const next = Math.max(20, Math.min(90, base.minBattery + delta));
        if (next !== base.minBattery) saveConfigPatch({ minBattery: next });
      } else if (key === 'maxTempC') {
        const next = Math.max(34, Math.min(44, base.maxTempC + delta));
        if (next !== base.maxTempC) saveConfigPatch({ maxTempC: next });
      } else if (key === 'batchSize') {
        const next = Math.max(1, Math.min(10, base.batchSize + delta));
        if (next !== base.batchSize) saveConfigPatch({ batchSize: next });
      }
      return;
    }

    const action = target.dataset.action;
    if (action === 'run-now') {
      void triggerManualRun()
        .then((s) => {
          state.status = s;
          render();
          showToast('Manual batch started');
        })
        .catch((err) => setBanner(err instanceof Error ? err.message : 'Run failed', 'error'));
    } else if (action === 'stop-run') {
      void stopManualRun()
        .then((s) => {
          state.status = s;
          render();
          showToast('Compilation stopped');
        })
        .catch((err) => setBanner(err instanceof Error ? err.message : 'Stop failed', 'error'));
    } else if (action === 'cleanup') {
      void runArtCleanup()
        .then((msg) => {
          setBanner(msg, 'info');
          showToast('ART cleanup done');
          void refreshAll(true);
        })
        .catch((err) => setBanner(err instanceof Error ? err.message : 'Cleanup failed', 'error'));
    } else if (action === 'copy-logs') {
      void navigator.clipboard
        ?.writeText(state.logs)
        .then(() => showToast('Logs copied'))
        .catch(() => setBanner('Clipboard unavailable', 'warn'));
    } else if (action === 'clear-logs') {
      void clearLogs()
        .then(() => refreshAll(true))
        .then(() => showToast('Logs cleared'))
        .catch((err) => setBanner(err instanceof Error ? err.message : 'Clear failed', 'error'));
    }
  });

  render();
  void refreshAll(false);
  void syncDevicePalette(fetchMonetSeed);
}

bootstrap();
