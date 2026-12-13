export type PageId = 'home' | 'engine' | 'logs';
export type ThemeMode = 'auto' | 'dark' | 'light';
export type CpuProfile = 'eco' | 'balanced' | 'fast';
export type CompilerFilter = 'speed-profile' | 'speed';
export type TargetScope = 'all' | 'user';

export interface DexForgeConfig {
  autoEnabled: 0 | 1;
  cpuProfile: CpuProfile;
  compilerFilter: CompilerFilter;
  targetScope: TargetScope;
  minBattery: number;
  maxTempC: number;
  batchSize: number;
  autoCleanup: 0 | 1;
}

export interface DexForgeStatus {
  version: string;
  versionCode: number;
  manager: string;
  deviceModel: string;
  soc: string;
  sdk: number;
  androidRelease: string;
  daemonRunning: boolean;
  manualRunning: boolean;
  liveCpuSet: string;
  liveThreads: string;
  presetEco: string;
  presetBalanced: string;
  presetFast: string;
  batteryCapacity: number;
  batteryTempDeciC: number;
  charging: boolean;
  freeDataMb: number;
  state: string;
  detail: string;
  currentPkg: string;
  compiledSession: number;
  queueRemaining: number;
  lastRun: string;
  cfgAutoEnabled: 0 | 1;
  cfgCpuProfile: CpuProfile;
  cfgCompilerFilter: CompilerFilter;
  cfgTargetScope: TargetScope;
  cfgMinBattery: number;
  cfgMaxTempC: number;
  cfgBatchSize: number;
  cfgAutoCleanup: 0 | 1;
}

export interface AppState {
  status: DexForgeStatus | null;
  logs: string;
  activePage: PageId;
  themeMode: ThemeMode;
  isPreviewMode: boolean;
  isRefreshing: boolean;
  bannerMessage: string | null;
  bannerTone: 'info' | 'warn' | 'error';
}
