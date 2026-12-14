import { type StorageLike } from './storage.ts';

export type SubtitleSize = 'small' | 'medium' | 'large' | 'xlarge';
export type SubtitlePosition = 'bottom' | 'raised' | 'top';

export interface SubtitleStyle {
  size: SubtitleSize;
  bgOpacity: number;
  color: string;
  position: SubtitlePosition;
}

const STYLE_KEY = 'reel.subtitles.style.v1';
const VALID_SIZES: readonly SubtitleSize[] = ['small', 'medium', 'large', 'xlarge'];
const VALID_POSITIONS: readonly SubtitlePosition[] = ['bottom', 'raised', 'top'];
const VALID_COLORS = ['#ffffff', '#ffe97d', '#96e8cf'] as const;

export const DEFAULT_SUBTITLE_STYLE: Readonly<SubtitleStyle> = Object.freeze({
  size: 'medium',
  bgOpacity: 0.72,
  color: '#ffffff',
  position: 'bottom'
});

const SIZE_MAP: Record<SubtitleSize, string> = {
  small: '0.95rem',
  medium: '1.25rem',
  large: '1.6rem',
  xlarge: '2rem'
};

const POSITION_MAP: Record<SubtitlePosition, string> = {
  bottom: '10%',
  raised: '20%',
  top: '78%'
};

export function loadSubtitleStyle(storage: StorageLike): SubtitleStyle {
  try {
    const raw = storage.getItem(STYLE_KEY);
    if (!raw) return { ...DEFAULT_SUBTITLE_STYLE };
    const parsed = JSON.parse(raw) as Record<string, unknown>;
    const size = VALID_SIZES.includes(parsed.size as SubtitleSize) ? (parsed.size as SubtitleSize) : DEFAULT_SUBTITLE_STYLE.size;
    const bgOpacity = typeof parsed.bgOpacity === 'number' && Number.isFinite(parsed.bgOpacity)
      ? Math.max(0, Math.min(1, Math.round(parsed.bgOpacity * 100) / 100))
      : DEFAULT_SUBTITLE_STYLE.bgOpacity;
    const color = typeof parsed.color === 'string' && (VALID_COLORS as readonly string[]).includes(parsed.color)
      ? parsed.color
      : DEFAULT_SUBTITLE_STYLE.color;
    const position = VALID_POSITIONS.includes(parsed.position as SubtitlePosition)
      ? (parsed.position as SubtitlePosition)
      : DEFAULT_SUBTITLE_STYLE.position;
    return { size, bgOpacity, color, position };
  } catch {
    return { ...DEFAULT_SUBTITLE_STYLE };
  }
}

export function saveSubtitleStyle(storage: StorageLike, style: SubtitleStyle): void {
  try {
    storage.setItem(STYLE_KEY, JSON.stringify(style));
  } catch { /* Non-critical preference; keeps working for this session. */ }
}

export function applySubtitleStyle(playerElement: HTMLElement, style: SubtitleStyle): void {
  playerElement.style.setProperty('--cue-size', SIZE_MAP[style.size]);
  playerElement.style.setProperty('--cue-bg', `rgba(8, 8, 10, ${style.bgOpacity})`);
  playerElement.style.setProperty('--cue-color', style.color);
  playerElement.style.setProperty('--cue-bottom', POSITION_MAP[style.position]);
  playerElement.dataset.cuePosition = style.position;
}

export function clampSubtitleOffset(seconds: number): number {
  if (!Number.isFinite(seconds)) return 0;
  return Math.max(-10, Math.min(10, Math.round(seconds * 10) / 10));
}

export function formatSubtitleOffset(seconds: number): string {
  const clean = clampSubtitleOffset(seconds);
  if (clean === 0) return '0.0s';
  return (clean > 0 ? '+' : '') + clean.toFixed(1) + 's';
}

interface CueLike {
  startTime: number;
  endTime: number;
  text?: string;
  line?: number | 'auto';
}

interface TrackLike {
  kind?: string;
  mode: string;
  cues?: ArrayLike<CueLike> | null;
  activeCues?: ArrayLike<CueLike> | null;
  addEventListener?: (type: string, listener: () => void) => void;
  removeEventListener?: (type: string, listener: () => void) => void;
}

/**
 * Applies live ±0.1s timing shifts to loaded WebVTT/TextTrack cues without drift,
 * and keeps an accessible custom caption overlay synced for engines whose `::cue`
 * styling ignores CSS custom properties.
 */
export class SubtitleTimingController {
  private offset = 0;
  private originals = new WeakMap<object, { start: number; end: number }>();
  private boundTracks = new WeakSet<object>();
  private tracks = new Set<TrackLike>();
  private position: SubtitlePosition = 'bottom';
  private video?: HTMLVideoElement;
  private overlay?: HTMLElement;
  private onTrackAdded?: () => void;

  get currentOffset(): number { return this.offset; }

  attach(video: HTMLVideoElement, overlay?: HTMLElement): void {
    this.detach();
    this.video = video;
    this.overlay = overlay;
    const sync = () => { this.syncAllTracks(); this.renderOverlay(); };
    this.onTrackAdded = sync;
    try {
      video.textTracks?.addEventListener?.('addtrack', sync);
      video.textTracks?.addEventListener?.('change', sync);
    } catch { /* Older engines may omit EventTarget methods on TextTrackList. */ }
    this.syncAllTracks();
    this.renderOverlay();
  }

  detach(): void {
    if (this.video && this.onTrackAdded) {
      try {
        this.video.textTracks?.removeEventListener?.('addtrack', this.onTrackAdded);
        this.video.textTracks?.removeEventListener?.('change', this.onTrackAdded);
      } catch { /* ignore */ }
    }
    this.video = undefined;
    this.onTrackAdded = undefined;
    this.tracks.clear();
    if (this.overlay) { this.overlay.textContent = ''; this.overlay.hidden = true; }
  }

  setOffset(seconds: number): number {
    this.offset = clampSubtitleOffset(seconds);
    this.syncAllTracks();
    this.renderOverlay();
    return this.offset;
  }

  nudge(delta: number): number {
    return this.setOffset(this.offset + delta);
  }

  reset(): number {
    return this.setOffset(0);
  }

  setPosition(position: SubtitlePosition): void {
    this.position = position;
    this.syncAllTracks();
    this.renderOverlay();
  }

  syncTrack(track: TrackLike): void {
    if (!track || (track.kind && track.kind !== 'subtitles' && track.kind !== 'captions')) return;
    this.tracks.add(track);
    if (!this.boundTracks.has(track)) {
      this.boundTracks.add(track);
      track.addEventListener?.('cuechange', () => {
        this.applyToTrackCues(track);
        this.renderOverlay();
      });
    }
    this.applyToTrackCues(track);
  }

  private applyToTrackCues(track: TrackLike): void {
    const cues = track.cues;
    if (!cues) return;
    for (let i = 0; i < cues.length; i++) {
      const cue = cues[i];
      if (!cue || typeof cue !== 'object') continue;
      let base = this.originals.get(cue);
      if (!base) {
        base = { start: cue.startTime, end: cue.endTime };
        this.originals.set(cue, base);
      }
      const nextStart = Math.max(0, Math.round((base.start + this.offset) * 1000) / 1000);
      const nextEnd = Math.max(nextStart + 0.05, Math.round((base.end + this.offset) * 1000) / 1000);
      if (Math.abs(cue.startTime - nextStart) > 0.001) cue.startTime = nextStart;
      if (Math.abs(cue.endTime - nextEnd) > 0.001) cue.endTime = nextEnd;
      if ('line' in cue) {
        try {
          cue.line = this.position === 'top' ? 2 : this.position === 'raised' ? -4 : 'auto';
        } catch { /* Read-only in some engines. */ }
      }
    }
  }

  syncAllTracks(): void {
    const list = this.video?.textTracks;
    if (list) {
      for (let i = 0; i < list.length; i++) {
        this.syncTrack(list[i] as unknown as TrackLike);
      }
    }
    for (const track of this.tracks) {
      this.applyToTrackCues(track);
    }
  }

  renderOverlay(): void {
    const overlay = this.overlay;
    const list = this.video?.textTracks;
    if (!overlay || !list) return;
    const lines: string[] = [];
    for (let i = 0; i < list.length; i++) {
      const track = list[i] as unknown as TrackLike;
      if (track.mode !== 'showing' || !track.activeCues) continue;
      for (let j = 0; j < track.activeCues.length; j++) {
        const text = track.activeCues[j]?.text?.trim();
        if (text) lines.push(stripCueMarkup(text));
      }
    }
    if (!lines.length || (this.offset === 0 && this.position === 'bottom')) {
      overlay.textContent = '';
      overlay.hidden = true;
      return;
    }
    overlay.textContent = lines.join('\n');
    overlay.hidden = false;
  }
}

function stripCueMarkup(input: string): string {
  let out = '';
  let inside = false;
  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    if (ch === '<') inside = true;
    else if (ch === '>') inside = false;
    else if (!inside) out += ch;
  }
  return out;
}

export const SUBTITLE_LANGUAGES: ReadonlyArray<{ code: string; label: string }> = [
  { code: 'eng', label: 'English' },
  { code: 'spa', label: 'Spanish' },
  { code: 'fra', label: 'French' },
  { code: 'deu', label: 'German' },
  { code: 'jpn', label: 'Japanese' },
  { code: 'por', label: 'Portuguese' },
  { code: 'ita', label: 'Italian' },
  { code: 'kor', label: 'Korean' },
  { code: 'zho', label: 'Chinese' },
  { code: 'nld', label: 'Dutch' },
  { code: 'pol', label: 'Polish' },
  { code: 'swe', label: 'Swedish' }
];
