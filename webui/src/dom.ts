import { icon } from './icons';
import type { AppState, CompilerFilter, CpuProfile, TargetScope, ThemeMode } from './types';

const CPU_IDX: Record<CpuProfile, number> = { eco: 0, balanced: 1, fast: 2 };
const FILTER_IDX: Record<CompilerFilter, number> = { 'speed-profile': 0, speed: 1 };
const SCOPE_IDX: Record<TargetScope, number> = { all: 0, user: 1 };

export function mountApp(root: HTMLElement): void {
  root.innerHTML = `
    <header class="app-top-bar" id="top-bar">
      <div class="app-top-bar-inner">
        <h1>DexForge</h1>
        <div class="top-actions">
          <span class="version-pill" id="header-badge">v4.0.1</span>
          <md-icon-button id="theme-btn" aria-label="Switch theme">${icon('themeAuto', 20)}</md-icon-button>
          <md-icon-button id="refresh-btn" aria-label="Refresh telemetry">${icon('refresh', 20)}</md-icon-button>
        </div>
      </div>
    </header>

    <div class="banner-wrap" id="banner-wrap" hidden>
      <div class="banner" id="status-banner" data-tone="info" role="status">
        <span id="banner-text"></span>
      </div>
    </div>

    <div class="pages-viewport" id="pages-viewport">
      <div id="pages">
        <section class="page-pane" id="page-home" aria-label="Home">
          <article class="md-card hero-card">
            <h2 id="hero-title">ART engine ready</h2>
            <p class="muted" id="hero-summary">Loading ART runtime telemetry...</p>
            <div class="hero-actions">
              <button class="btn btn-primary" id="hero-primary-btn" data-action="run-now">
                <md-ripple></md-ripple>
                <span id="hero-primary-icon">${icon('play', 18)}</span>
                <span id="hero-primary-label">Run batch now</span>
              </button>
              <button class="btn btn-tonal" data-action="cleanup">
                <md-ripple></md-ripple>
                <span>${icon('sweep', 18)}</span>
                <span>ART cleanup</span>
              </button>
            </div>
          </article>

          <article class="md-card">
            <div class="card-header">
              <h2>Runtime telemetry</h2>
              <span class="version-pill" id="device-pill">Android</span>
            </div>
            <div class="telemetry-grid">
              <div class="tile"><span class="tile-label">Background CPUs</span><span class="tile-value" id="t-cpus">-</span></div>
              <div class="tile"><span class="tile-label">Compiler Filter</span><span class="tile-value" id="t-filter">-</span></div>
              <div class="tile"><span class="tile-label">Battery &amp; Temp</span><span class="tile-value" id="t-battery">-</span></div>
              <div class="tile"><span class="tile-label">Free /data</span><span class="tile-value" id="t-storage">-</span></div>
              <div class="tile"><span class="tile-label">Session Progress</span><span class="tile-value" id="t-progress">-</span></div>
              <div class="tile"><span class="tile-label">Platform</span><span class="tile-value" id="t-platform">-</span></div>
            </div>
          </article>
        </section>

        <section class="page-pane page--suppressed" id="page-engine" aria-label="Engine">
          <article class="md-card">
            <h2>Compilation engine</h2>
            <div class="control-group">
              <h3>Background CPU pinning</h3>
              <p class="muted" id="cpu-hint">Applies live to dalvik.vm.background-dex2oat-* without rebooting.</p>
              <div class="segmented" id="cpu-seg" role="group" aria-label="CPU profile" style="--seg-idx:1;">
                <span class="seg-indicator" aria-hidden="true"></span>
                <button class="seg-btn" data-cpu="eco" aria-pressed="false"><md-ripple></md-ripple>Eco</button>
                <button class="seg-btn" data-cpu="balanced" aria-pressed="true"><md-ripple></md-ripple>Balanced</button>
                <button class="seg-btn" data-cpu="fast" aria-pressed="false"><md-ripple></md-ripple>Fast</button>
              </div>
            </div>

            <div class="control-group">
              <h3>Compiler filter</h3>
              <p class="muted">speed-profile compiles hot methods cleanly; speed compiles all bytecode AOT (uses more /data).</p>
              <div class="segmented segmented--2" id="filter-seg" role="group" aria-label="Compiler filter" style="--seg-idx:0;">
                <span class="seg-indicator" aria-hidden="true"></span>
                <button class="seg-btn" data-filter="speed-profile" aria-pressed="true"><md-ripple></md-ripple>speed-profile</button>
                <button class="seg-btn" data-filter="speed" aria-pressed="false"><md-ripple></md-ripple>speed (AOT)</button>
              </div>
            </div>

            <div class="control-group">
              <h3>Target scope</h3>
              <p class="muted">User apps are always prioritized first when All Apps is selected.</p>
              <div class="segmented segmented--2" id="scope-seg" role="group" aria-label="Target scope" style="--seg-idx:0;">
                <span class="seg-indicator" aria-hidden="true"></span>
                <button class="seg-btn" data-scope="all" aria-pressed="true"><md-ripple></md-ripple>All Apps</button>
                <button class="seg-btn" data-scope="user" aria-pressed="false"><md-ripple></md-ripple>User Only</button>
              </div>
            </div>

            <div class="switch-row">
              <div>
                <h3>Autonomous idle mode</h3>
                <p class="muted">Compile in micro-batches while charging with screen off.</p>
              </div>
              <md-switch icons id="auto-switch" aria-label="Autonomous idle mode"></md-switch>
            </div>

            <div class="switch-row">
              <div>
                <h3>Auto ART cleanup</h3>
                <p class="muted">Prune obsolete dexopt artifacts after completing a pass (Android 14+).</p>
              </div>
              <md-switch icons id="cleanup-switch" aria-label="Auto ART cleanup"></md-switch>
            </div>
          </article>

          <article class="md-card">
            <h2>Thermal &amp; batch guardrails</h2>
            <div class="stepper-row">
              <div>
                <h3>Minimum battery</h3>
                <p class="muted">Idle auto-runs pause below this level.</p>
              </div>
              <div class="stepper">
                <button class="btn btn-tonal btn-compact" data-step="minBattery:-5"><md-ripple></md-ripple>-</button>
                <span class="stepper-val" id="val-min-bat">50%</span>
                <button class="btn btn-tonal btn-compact" data-step="minBattery:5"><md-ripple></md-ripple>+</button>
              </div>
            </div>
            <div class="stepper-row">
              <div>
                <h3>Thermal ceiling</h3>
                <p class="muted">Pauses above ceiling; aborts active worker at +1°C.</p>
              </div>
              <div class="stepper">
                <button class="btn btn-tonal btn-compact" data-step="maxTempC:-1"><md-ripple></md-ripple>-</button>
                <span class="stepper-val" id="val-max-temp">38°C</span>
                <button class="btn btn-tonal btn-compact" data-step="maxTempC:1"><md-ripple></md-ripple>+</button>
              </div>
            </div>
            <div class="stepper-row">
              <div>
                <h3>Micro-batch size</h3>
                <p class="muted">Apps compiled per cycle before cooling down.</p>
              </div>
              <div class="stepper">
                <button class="btn btn-tonal btn-compact" data-step="batchSize:-1"><md-ripple></md-ripple>-</button>
                <span class="stepper-val" id="val-batch">3</span>
                <button class="btn btn-tonal btn-compact" data-step="batchSize:1"><md-ripple></md-ripple>+</button>
              </div>
            </div>
          </article>
        </section>

        <section class="page-pane page--suppressed" id="page-logs" aria-label="Logs">
          <article class="md-card">
            <div class="card-header">
              <h2>Runtime log</h2>
              <div class="hero-actions">
                <button class="btn btn-tonal" data-action="copy-logs"><md-ripple></md-ripple><span>${icon('copy', 18)}</span><span>Copy</span></button>
                <button class="btn btn-tonal" data-action="clear-logs"><md-ripple></md-ripple><span>${icon('delete', 18)}</span><span>Clear</span></button>
              </div>
            </div>
            <pre class="log-box" id="log-box" data-mono="true"><code id="log-code">Loading logs...</code></pre>
          </article>
        </section>
      </div>
    </div>

    <nav class="nav-bar" id="nav-bar" role="navigation" aria-label="Primary navigation">
      <div class="nav-indicator" id="nav-indicator" aria-hidden="true"></div>
      <button class="nav-tab nav-tab--active" data-page="home" aria-current="page">
        <md-ripple></md-ripple>${icon('home', 20)}<span class="nav-label">Home</span>
      </button>
      <button class="nav-tab" data-page="engine">
        <md-ripple></md-ripple>${icon('tune', 20)}<span class="nav-label">Engine</span>
      </button>
      <button class="nav-tab" data-page="logs">
        <md-ripple></md-ripple>${icon('terminal', 20)}<span class="nav-label">Logs</span>
      </button>
    </nav>
  `;
}

function setText(id: string, text: string): void {
  const el = document.getElementById(id);
  if (el && el.textContent !== text) el.textContent = text;
}

function themeIconName(mode: ThemeMode): 'themeAuto' | 'themeDark' | 'themeLight' {
  if (mode === 'dark') return 'themeDark';
  if (mode === 'light') return 'themeLight';
  return 'themeAuto';
}

function formatPreset(raw: string): string {
  const [mask, threads] = raw.split(' ');
  return mask && threads ? `${mask} (${threads}T)` : raw;
}

let lastThemeIcon = '';
let lastHeroIcon = '';

function setIconIfChanged(el: HTMLElement | null, name: Parameters<typeof icon>[0], size: number, prev: string): string {
  if (!el || prev === name) return prev;
  el.innerHTML = icon(name, size);
  return name;
}

export function patchDom(state: AppState): void {
  const themeBtn = document.getElementById('theme-btn');
  if (themeBtn) {
    lastThemeIcon = setIconIfChanged(themeBtn, themeIconName(state.themeMode), 20, lastThemeIcon);
    themeBtn.setAttribute('aria-label', `Theme: ${state.themeMode}`);
  }

  const refreshBtn = document.getElementById('refresh-btn');
  refreshBtn?.classList.toggle('is-spinning', state.isRefreshing);

  const bannerWrap = document.getElementById('banner-wrap');
  const banner = document.getElementById('status-banner');
  const msg =
    state.bannerMessage ||
    (state.isPreviewMode ? 'Browser preview mode: showing simulated Galaxy S23 telemetry.' : null);
  if (bannerWrap && banner) {
    bannerWrap.hidden = !msg;
    if (msg) {
      banner.dataset.tone = state.bannerMessage ? state.bannerTone : 'info';
      setText('banner-text', msg);
    }
  }

  setText('log-code', state.logs.trim() || 'No runtime logs recorded yet.');

  const s = state.status;
  if (!s) return;

  const tempC = (s.batteryTempDeciC / 10).toFixed(1);
  const freeGb = (s.freeDataMb / 1024).toFixed(1);

  setText('header-badge', `${s.version} · ${s.manager}`);
  setText('device-pill', s.deviceModel || 'Android');
  setText('t-cpus', `${s.liveCpuSet} (${s.liveThreads}T)`);
  setText('t-filter', `${s.cfgCompilerFilter} · ${s.cfgTargetScope}`);
  setText('t-battery', `${s.batteryCapacity}% · ${tempC}°C${s.charging ? ' · AC' : ''}`);
  setText('t-storage', `${freeGb} GB`);
  setText('t-progress', `${s.compiledSession} done · ${s.queueRemaining} left`);
  setText('t-platform', `${s.soc} (API ${s.sdk})`);

  const isCompiling = s.manualRunning || s.state === 'compiling' || s.state === 'manual_compiling';
  const heroBtn = document.getElementById('hero-primary-btn');
  const heroIcon = document.getElementById('hero-primary-icon');
  if (isCompiling) {
    setText('hero-title', s.currentPkg ? `Compiling ${s.currentPkg}` : 'Optimization running');
    setText('hero-summary', s.detail || 'Compiling bytecode on background CPU set...');
    if (heroBtn) {
      heroBtn.className = 'btn btn-danger';
      heroBtn.dataset.action = 'stop-run';
    }
    lastHeroIcon = setIconIfChanged(heroIcon, 'stop', 18, lastHeroIcon);
    setText('hero-primary-label', 'Stop batch');
  } else {
    const titleMap: Record<string, string> = {
      complete: 'All apps optimized',
      settling: 'Idle window settling',
      paused: 'Optimization paused',
      manual: 'Manual mode active',
      idle: 'ART engine ready',
    };
    setText('hero-title', titleMap[s.state] || 'ART engine ready');
    setText('hero-summary', `${s.detail} · Last run: ${s.lastRun}`);
    if (heroBtn) {
      heroBtn.className = 'btn btn-primary';
      heroBtn.dataset.action = 'run-now';
    }
    lastHeroIcon = setIconIfChanged(heroIcon, 'play', 18, lastHeroIcon);
    setText('hero-primary-label', 'Run batch now');
  }

  const cpuSeg = document.getElementById('cpu-seg');
  cpuSeg?.style.setProperty('--seg-idx', String(CPU_IDX[s.cfgCpuProfile]));
  cpuSeg?.querySelectorAll<HTMLButtonElement>('[data-cpu]').forEach((b) => {
    b.setAttribute('aria-pressed', String(b.dataset.cpu === s.cfgCpuProfile));
  });
  setText(
    'cpu-hint',
    `Eco ${formatPreset(s.presetEco)} · Balanced ${formatPreset(s.presetBalanced)} · Fast ${formatPreset(s.presetFast)}`,
  );

  const filterSeg = document.getElementById('filter-seg');
  filterSeg?.style.setProperty('--seg-idx', String(FILTER_IDX[s.cfgCompilerFilter]));
  filterSeg?.querySelectorAll<HTMLButtonElement>('[data-filter]').forEach((b) => {
    b.setAttribute('aria-pressed', String(b.dataset.filter === s.cfgCompilerFilter));
  });

  const scopeSeg = document.getElementById('scope-seg');
  scopeSeg?.style.setProperty('--seg-idx', String(SCOPE_IDX[s.cfgTargetScope]));
  scopeSeg?.querySelectorAll<HTMLButtonElement>('[data-scope]').forEach((b) => {
    b.setAttribute('aria-pressed', String(b.dataset.scope === s.cfgTargetScope));
  });

  const autoSwitch = document.getElementById('auto-switch') as (HTMLElement & { selected: boolean }) | null;
  if (autoSwitch && autoSwitch.selected !== (s.cfgAutoEnabled === 1)) {
    autoSwitch.selected = s.cfgAutoEnabled === 1;
  }

  const cleanupSwitch = document.getElementById('cleanup-switch') as (HTMLElement & { selected: boolean }) | null;
  if (cleanupSwitch && cleanupSwitch.selected !== (s.cfgAutoCleanup === 1)) {
    cleanupSwitch.selected = s.cfgAutoCleanup === 1;
  }

  setText('val-min-bat', `${s.cfgMinBattery}%`);
  setText('val-max-temp', `${s.cfgMaxTempC}°C`);
  setText('val-batch', String(s.cfgBatchSize));
}
