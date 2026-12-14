import { playbackTime } from './player-presentation.ts';
import { type StorageLike } from './storage.ts';
import { type MediaItem, type MediaSource } from './types.ts';

export type DialogueMode = 'off' | 'dialogue' | 'night';

export const DIALOGUE_MODE_LABELS: Record<DialogueMode, string> = {
  off: 'Off',
  dialogue: 'Dialogue boost',
  night: 'Night mode'
};

/**
 * Web Audio API Dialogue Boost & Night Mode enhancer.
 * Lazily initializes ONLY when switched on, and degrades cleanly if the browser,
 * TV engine, or CORS/MSE policy refuses MediaElementAudioSourceNode capture.
 */
export class DialogueEnhancer {
  private ctx?: AudioContext;
  private filter?: BiquadFilterNode;
  private compressor?: DynamicsCompressorNode;
  private gain?: GainNode;
  private mode: DialogueMode = 'off';
  private failed = false;
  private boundVideo?: HTMLVideoElement;

  get currentMode(): DialogueMode { return this.mode; }
  get isAvailable(): boolean { return !this.failed; }

  setMode(video: HTMLVideoElement, mode: DialogueMode): { applied: boolean; mode: DialogueMode; message?: string } {
    if (mode === 'off') {
      this.mode = 'off';
      this.applyNodes();
      return { applied: true, mode: 'off' };
    }
    if (this.failed) {
      this.mode = 'off';
      return { applied: false, mode: 'off', message: 'Dialogue boost isn’t available for this stream.' };
    }
    try {
      this.ensureGraph(video);
      if (this.ctx?.state === 'suspended') void this.ctx.resume().catch(() => undefined);
      this.mode = mode;
      this.applyNodes();
      return { applied: true, mode };
    } catch {
      this.failed = true;
      this.mode = 'off';
      return { applied: false, mode: 'off', message: 'Dialogue boost isn’t available for this stream.' };
    }
  }

  private ensureGraph(video: HTMLVideoElement): void {
    if (this.ctx && this.boundVideo === video) return;
    const AudioCtx = (typeof window !== 'undefined' && (window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext)) || undefined;
    if (!AudioCtx) throw new Error('AudioContext unavailable');
    const ctx = new AudioCtx();
    const source = ctx.createMediaElementSource(video);
    const filter = ctx.createBiquadFilter();
    filter.type = 'peaking';
    filter.frequency.value = 2800;
    filter.Q.value = 1.1;
    const compressor = ctx.createDynamicsCompressor();
    const gain = ctx.createGain();
    source.connect(filter);
    filter.connect(compressor);
    compressor.connect(gain);
    gain.connect(ctx.destination);
    this.ctx = ctx;
    this.filter = filter;
    this.compressor = compressor;
    this.gain = gain;
    this.boundVideo = video;
  }

  private applyNodes(): void {
    if (!this.filter || !this.compressor || !this.gain || !this.ctx) return;
    const now = this.ctx.currentTime;
    if (this.mode === 'off') {
      this.filter.gain.setTargetAtTime(0, now, 0.03);
      this.compressor.threshold.setTargetAtTime(0, now, 0.03);
      this.compressor.ratio.setTargetAtTime(1, now, 0.03);
      this.gain.gain.setTargetAtTime(1, now, 0.03);
    } else if (this.mode === 'dialogue') {
      this.filter.gain.setTargetAtTime(4.5, now, 0.03);
      this.compressor.threshold.setTargetAtTime(-18, now, 0.03);
      this.compressor.knee.setTargetAtTime(18, now, 0.03);
      this.compressor.ratio.setTargetAtTime(4, now, 0.03);
      this.compressor.attack.setTargetAtTime(0.01, now, 0.03);
      this.compressor.release.setTargetAtTime(0.2, now, 0.03);
      this.gain.gain.setTargetAtTime(1.12, now, 0.03);
    } else {
      // Night mode: stronger dynamic range compression to tame loud effects and keep whispers audible.
      this.filter.gain.setTargetAtTime(3.0, now, 0.03);
      this.compressor.threshold.setTargetAtTime(-28, now, 0.03);
      this.compressor.knee.setTargetAtTime(24, now, 0.03);
      this.compressor.ratio.setTargetAtTime(8, now, 0.03);
      this.compressor.attack.setTargetAtTime(0.005, now, 0.03);
      this.compressor.release.setTargetAtTime(0.25, now, 0.03);
      this.gain.gain.setTargetAtTime(1.25, now, 0.03);
    }
  }

  resetForNewStream(): void {
    // MediaElementAudioSourceNode stays bound to the single <video> element for its lifetime;
    // keep the user's mode synced cleanly.
    if (this.ctx?.state === 'suspended' && this.mode !== 'off') void this.ctx.resume().catch(() => undefined);
    this.applyNodes();
  }
}

/** A-B loop state machine for repeating a section of playback. */
export class ABLoopController {
  a?: number;
  b?: number;

  setA(seconds: number): void {
    if (!Number.isFinite(seconds) || seconds < 0) return;
    this.a = seconds;
    if (this.b !== undefined && this.b <= this.a + 0.25) this.b = undefined;
  }

  setB(seconds: number): boolean {
    if (!Number.isFinite(seconds) || seconds < 0) return false;
    if (this.a === undefined) {
      this.a = 0;
    }
    if (seconds < this.a) {
      const prevA = this.a;
      this.a = seconds;
      this.b = prevA;
    } else if (seconds - this.a < 0.25) {
      return false;
    } else {
      this.b = seconds;
    }
    return true;
  }

  clear(): void {
    this.a = undefined;
    this.b = undefined;
  }

  get active(): boolean {
    return this.a !== undefined && this.b !== undefined && this.b > this.a;
  }

  /** Returns the target seek time (point A) when playback crosses point B. */
  check(currentSeconds: number): number | undefined {
    if (!this.active || !Number.isFinite(currentSeconds)) return undefined;
    if (currentSeconds >= this.b! || currentSeconds < this.a! - 0.5) return this.a!;
    return undefined;
  }

  label(): string {
    if (this.a === undefined) return 'Off';
    if (this.b === undefined) return `A ${playbackTime(this.a)} to ...`;
    return `${playbackTime(this.a)} to ${playbackTime(this.b)}`;
  }
}

export type ShowIntroPreference = 'default' | 'always' | 'never';
const SHOW_SKIP_KEY = 'reel.show.autoskip.v1';

/** Per-show intro skip memory ("Always skip intro for this show"), scoped by account and series ID. */
export class ShowIntroMemory {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  private readAll(): Record<string, ShowIntroPreference> {
    try {
      const raw = this.storage.getItem(SHOW_SKIP_KEY);
      if (!raw) return {};
      const parsed = JSON.parse(raw) as Record<string, unknown>;
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
      const clean: Record<string, ShowIntroPreference> = {};
      for (const [k, v] of Object.entries(parsed)) {
        if (v === 'always' || v === 'never') clean[k] = v;
      }
      return clean;
    } catch { return {}; }
  }

  private writeAll(map: Record<string, ShowIntroPreference>): void {
    try {
      const entries = Object.entries(map).slice(-200);
      this.storage.setItem(SHOW_SKIP_KEY, JSON.stringify(Object.fromEntries(entries)));
    } catch { /* Non-critical preference. */ }
  }

  private key(accountId: string, seriesId: string): string {
    return `${accountId}|${seriesId}`;
  }

  get(accountId: string | undefined, seriesId: string | undefined): ShowIntroPreference {
    if (!accountId || !seriesId) return 'default';
    return this.readAll()[this.key(accountId, seriesId)] ?? 'default';
  }

  set(accountId: string | undefined, seriesId: string | undefined, pref: ShowIntroPreference): void {
    if (!accountId || !seriesId) return;
    const map = this.readAll();
    const k = this.key(accountId, seriesId);
    if (pref === 'default') delete map[k];
    else map[k] = pref;
    this.writeAll(map);
  }

  effectiveAutoSkip(globalAutoSkip: boolean, accountId: string | undefined, seriesId: string | undefined): boolean {
    const pref = this.get(accountId, seriesId);
    if (pref === 'always') return true;
    if (pref === 'never') return false;
    return globalAutoSkip;
  }

  forget(accountId: string): void {
    const prefix = `${accountId}|`;
    const map = this.readAll();
    let changed = false;
    for (const k of Object.keys(map)) {
      if (k.startsWith(prefix)) { delete map[k]; changed = true; }
    }
    if (changed) this.writeAll(map);
  }
}

/** Frame step duration in seconds, derived from the active video stream's RealFrameRate (defaults to 24 fps). */
export function frameStepSeconds(item?: MediaItem, source?: MediaSource): number {
  const streams = source?.MediaStreams ?? item?.MediaSources?.[0]?.MediaStreams ?? [];
  const video = streams.find(s => s.Type === 'Video');
  const fps = video?.RealFrameRate;
  if (typeof fps === 'number' && Number.isFinite(fps) && fps >= 15 && fps <= 120) {
    return 1 / fps;
  }
  return 1 / 24;
}

export interface StatsHudInput {
  method: string;
  videoWidth: number;
  videoHeight: number;
  bufferAhead: number;
  droppedFrames: number;
  totalFrames: number;
  bitrate?: number;
  videoCodec?: string;
  audioCodec?: string;
  audioChannels?: number;
  hdrRange?: string;
  container?: string;
  playbackRate: number;
  subtitleOffset: string;
  dialogueMode: DialogueMode;
  abLoop: string;
}

export function formatStatsRows(stats: StatsHudInput): Array<{ label: string; value: string }> {
  const methodLabel = stats.method === 'DirectPlay' ? 'Direct Play'
    : stats.method === 'Offline' ? 'Offline'
    : stats.method === 'DirectStream' ? 'Direct Stream'
    : 'Transcode (HLS)';
  const resolution = stats.videoWidth && stats.videoHeight ? `${stats.videoWidth}x${stats.videoHeight}${stats.hdrRange ? ' ' + stats.hdrRange : ''}` : 'Detecting...';
  const codecs = [stats.videoCodec, stats.audioCodec ? `${stats.audioCodec}${stats.audioChannels ? ' ' + stats.audioChannels + 'ch' : ''}` : undefined].filter(Boolean).join(' / ') || 'Unknown';
  const bitrate = stats.bitrate && Number.isFinite(stats.bitrate) ? `${(stats.bitrate / 1_000_000).toFixed(1)} Mbps` : 'Auto';
  const frames = stats.totalFrames > 0 ? `${stats.droppedFrames} / ${stats.totalFrames}` : String(stats.droppedFrames);
  const rows: Array<{ label: string; value: string }> = [
    { label: 'Play method', value: methodLabel },
    { label: 'Resolution', value: resolution },
    { label: 'Codecs', value: codecs },
    { label: 'Bitrate', value: bitrate },
    { label: 'Buffer ahead', value: `${stats.bufferAhead.toFixed(1)}s` },
    { label: 'Dropped frames', value: frames }
  ];
  if (stats.container) rows.push({ label: 'Container', value: stats.container });
  if (stats.playbackRate !== 1) rows.push({ label: 'Speed', value: `${stats.playbackRate}x` });
  if (stats.subtitleOffset !== '0.0s') rows.push({ label: 'Subtitle offset', value: stats.subtitleOffset });
  if (stats.dialogueMode !== 'off') rows.push({ label: 'Audio', value: DIALOGUE_MODE_LABELS[stats.dialogueMode] });
  if (stats.abLoop !== 'Off') rows.push({ label: 'A-B loop', value: stats.abLoop });
  return rows;
}
