import { type JellyfinAPI } from './api.ts';
import { type Markers } from './playback-extras.ts';
import { playbackTime } from './player-presentation.ts';
import { type MediaItem, type TrickplayInfo, TICKS } from './types.ts';

export interface TrickplaySpec {
  mediaSourceId: string;
  width: number;
  height: number;
  tileWidth: number;
  tileHeight: number;
  thumbnailCount: number;
  intervalMs: number;
}

export interface TrickplayTile {
  sheetIndex: number;
  col: number;
  row: number;
  x: number;
  y: number;
  sheetWidth: number;
  sheetHeight: number;
  tileWidth: number;
  tileHeight: number;
}

export interface TimelineSegment {
  kind: 'intro' | 'credits' | 'loop';
  leftPercent: number;
  widthPercent: number;
}

export interface TimelineChapterTick {
  name: string;
  seconds: number;
  leftPercent: number;
}

/** Picks the best Trickplay sprite specification for the active media source (preferring ~320px width). */
export function pickTrickplaySpec(item: MediaItem | undefined, mediaSourceId?: string): TrickplaySpec | undefined {
  const map = item?.Trickplay;
  if (!map || typeof map !== 'object') return undefined;
  const sourceKey = (mediaSourceId && Object.prototype.hasOwnProperty.call(map, mediaSourceId) ? mediaSourceId : Object.keys(map)[0]) ?? '';
  const resolutions = map[sourceKey];
  if (!resolutions || typeof resolutions !== 'object') return undefined;
  const candidates: Array<{ width: number; info: TrickplayInfo }> = [];
  for (const [key, info] of Object.entries(resolutions)) {
    if (!info || typeof info !== 'object') continue;
    const width = Number.isFinite(info.Width) && info.Width > 0 ? info.Width : Number(key);
    if (!Number.isFinite(width) || width <= 0 || !Number.isFinite(info.Height) || info.Height <= 0) continue;
    if (!Number.isFinite(info.TileWidth) || info.TileWidth <= 0 || !Number.isFinite(info.TileHeight) || info.TileHeight <= 0) continue;
    if (!Number.isFinite(info.ThumbnailCount) || info.ThumbnailCount <= 0 || !Number.isFinite(info.Interval) || info.Interval <= 0) continue;
    candidates.push({ width, info });
  }
  if (!candidates.length) return undefined;
  candidates.sort((a, b) => Math.abs(a.width - 320) - Math.abs(b.width - 320));
  const chosen = candidates[0];
  return {
    mediaSourceId: sourceKey,
    width: chosen.width,
    height: chosen.info.Height,
    tileWidth: chosen.info.TileWidth,
    tileHeight: chosen.info.TileHeight,
    thumbnailCount: chosen.info.ThumbnailCount,
    intervalMs: chosen.info.Interval
  };
}

/** Computes the exact sprite sheet index and crop coordinates for a given timestamp. */
export function trickplayTileForTime(spec: TrickplaySpec, seconds: number): TrickplayTile {
  const boundedSeconds = Number.isFinite(seconds) ? Math.max(0, seconds) : 0;
  const perSheet = Math.max(1, spec.tileWidth * spec.tileHeight);
  const rawIndex = Math.floor((boundedSeconds * 1000) / spec.intervalMs);
  const tileIndex = Math.max(0, Math.min(spec.thumbnailCount - 1, rawIndex));
  const sheetIndex = Math.floor(tileIndex / perSheet);
  const offset = tileIndex % perSheet;
  const col = offset % spec.tileWidth;
  const row = Math.floor(offset / spec.tileWidth);
  return {
    sheetIndex,
    col,
    row,
    x: col * spec.width,
    y: row * spec.height,
    sheetWidth: spec.tileWidth * spec.width,
    sheetHeight: spec.tileHeight * spec.height,
    tileWidth: spec.width,
    tileHeight: spec.height
  };
}

/** Finds the chapter title active at the given timestamp, if chapters are available. */
export function chapterAtTime(chapters: MediaItem['Chapters'], seconds: number): string | undefined {
  if (!Array.isArray(chapters) || !chapters.length || !Number.isFinite(seconds)) return undefined;
  const valid = chapters
    .filter(chapter => chapter && typeof chapter.StartPositionTicks === 'number' && Number.isFinite(chapter.StartPositionTicks) && chapter.StartPositionTicks >= 0)
    .sort((a, b) => a.StartPositionTicks - b.StartPositionTicks);
  let active: { Name?: string; StartPositionTicks: number } | undefined;
  for (const chapter of valid) {
    if (chapter.StartPositionTicks / TICKS <= seconds + 0.5) active = chapter;
    else break;
  }
  return active?.Name?.trim() || undefined;
}

/** Formats a signed scrub delta like "+1:24" or "-0:35". */
export function formatScrubDelta(deltaSeconds: number): string {
  if (!Number.isFinite(deltaSeconds) || Math.abs(deltaSeconds) < 0.5) return '+0:00';
  const sign = deltaSeconds >= 0 ? '+' : '-';
  return sign + playbackTime(Math.abs(deltaSeconds));
}

/** Computes timeline marker overlay geometry (percentages) for intro, credits, A-B loop, and chapters. */
export function timelineMarkerGeometry(
  duration: number,
  markers: Markers,
  chapters: MediaItem['Chapters'],
  loop?: { a?: number; b?: number }
): { segments: TimelineSegment[]; ticks: TimelineChapterTick[] } {
  if (!Number.isFinite(duration) || duration <= 0) return { segments: [], ticks: [] };
  const clamp = (value: number) => Math.max(0, Math.min(100, value));
  const segments: TimelineSegment[] = [];
  if (markers.intro && markers.intro.end > markers.intro.start && markers.intro.end <= duration) {
    const left = clamp((markers.intro.start / duration) * 100);
    const right = clamp((markers.intro.end / duration) * 100);
    if (right > left) segments.push({ kind: 'intro', leftPercent: left, widthPercent: right - left });
  }
  if (markers.credits !== undefined && markers.credits > 0 && markers.credits < duration) {
    const left = clamp((markers.credits / duration) * 100);
    segments.push({ kind: 'credits', leftPercent: left, widthPercent: clamp(100 - left) });
  }
  if (loop?.a !== undefined && loop?.b !== undefined && loop.b > loop.a) {
    const left = clamp((loop.a / duration) * 100);
    const right = clamp((loop.b / duration) * 100);
    if (right > left) segments.push({ kind: 'loop', leftPercent: left, widthPercent: right - left });
  }
  const ticks: TimelineChapterTick[] = [];
  if (Array.isArray(chapters)) {
    for (const [index, chapter] of chapters.entries()) {
      if (!chapter || typeof chapter.StartPositionTicks !== 'number' || !Number.isFinite(chapter.StartPositionTicks)) continue;
      const seconds = chapter.StartPositionTicks / TICKS;
      if (seconds <= 0.5 || seconds >= duration - 0.5) continue;
      ticks.push({
        name: chapter.Name?.trim() || `Chapter ${index + 1}`,
        seconds,
        leftPercent: clamp((seconds / duration) * 100)
      });
    }
  }
  return { segments, ticks };
}

/**
 * Manages Trickplay sprite sheet loading with an LRU blob cache, plus a `<canvas>`
 * frame fallback captured from the live `<video>` element when Trickplay is unavailable.
 */
export class TrickplayPreviewController {
  private sheets = new Map<string, string>();
  private pending = new Map<string, Promise<string>>();
  private frames = new Map<number, string>();
  private controller = new AbortController();
  private canvas: HTMLCanvasElement | null = null;
  private item?: MediaItem;
  private spec?: TrickplaySpec;
  private api?: JellyfinAPI;
  private readonly maxSheets = 12;
  private readonly maxFrames = 48;

  attach(api: JellyfinAPI | undefined, item: MediaItem | undefined, mediaSourceId?: string): void {
    this.clear();
    this.api = api;
    this.item = item;
    this.spec = pickTrickplaySpec(item, mediaSourceId);
  }

  get hasTrickplay(): boolean { return !!this.spec && !!this.api && !!this.item; }

  /** Captures a lightweight preview thumbnail from the active video element as a fallback cache. */
  captureFrame(video: HTMLVideoElement): void {
    if (this.hasTrickplay || !video.videoWidth || !video.videoHeight || video.readyState < 2) return;
    const bucket = Math.floor(Math.max(0, video.currentTime) / 5) * 5;
    if (this.frames.has(bucket)) return;
    const dataUrl = this.snapshotVideo(video);
    if (!dataUrl) return;
    this.frames.set(bucket, dataUrl);
    while (this.frames.size > this.maxFrames) {
      const oldest = this.frames.keys().next().value;
      if (oldest === undefined) break;
      this.frames.delete(oldest);
    }
  }

  private snapshotVideo(video: HTMLVideoElement): string | undefined {
    if (typeof document === 'undefined' || !video.videoWidth || !video.videoHeight) return undefined;
    try {
      if (!this.canvas) this.canvas = document.createElement('canvas');
      const w = 160;
      const h = Math.max(60, Math.min(120, Math.round((video.videoHeight / video.videoWidth) * w)));
      this.canvas.width = w;
      this.canvas.height = h;
      const ctx = this.canvas.getContext('2d');
      if (!ctx) return undefined;
      ctx.drawImage(video, 0, 0, w, h);
      return this.canvas.toDataURL('image/jpeg', 0.65);
    } catch {
      // Cross-origin streams without CORS headers taint the canvas; fall back cleanly.
      return undefined;
    }
  }

  private nearestCanvasFrame(video: HTMLVideoElement, seconds: number): string | undefined {
    if (this.frames.size) {
      let bestKey: number | undefined;
      let bestDist = Infinity;
      for (const bucket of this.frames.keys()) {
        const dist = Math.abs(bucket - seconds);
        if (dist < bestDist) { bestDist = dist; bestKey = bucket; }
      }
      if (bestKey !== undefined && bestDist <= 30) return this.frames.get(bestKey);
    }
    if (Math.abs((video.currentTime || 0) - seconds) <= 20) return this.snapshotVideo(video);
    return undefined;
  }

  private loadSheet(sheetIndex: number): Promise<string> {
    if (!this.api || !this.item || !this.spec) return Promise.reject(new Error('No trickplay'));
    const key = `${this.item.Id}|${this.spec.mediaSourceId}|${this.spec.width}|${sheetIndex}`;
    const hit = this.sheets.get(key);
    if (hit) {
      this.sheets.delete(key);
      this.sheets.set(key, hit);
      return Promise.resolve(hit);
    }
    const existing = this.pending.get(key);
    if (existing) return existing;
    const signal = this.controller.signal;
    const task = this.api.trickplayImage(this.item.Id, this.spec.width, sheetIndex, this.spec.mediaSourceId, signal)
      .then(blob => {
        if (signal.aborted) throw new DOMException('Cancelled', 'AbortError');
        const url = URL.createObjectURL(blob);
        this.sheets.set(key, url);
        while (this.sheets.size > this.maxSheets) {
          const oldest = this.sheets.keys().next().value;
          if (!oldest) break;
          const oldUrl = this.sheets.get(oldest);
          if (oldUrl) URL.revokeObjectURL(oldUrl);
          this.sheets.delete(oldest);
        }
        return url;
      })
      .finally(() => { this.pending.delete(key); });
    this.pending.set(key, task);
    return task;
  }

  /** Renders or updates the floating scrub preview card at `targetSeconds` and horizontal fraction `0..1`. */
  renderPreview(
    card: HTMLElement,
    video: HTMLVideoElement,
    targetSeconds: number,
    fraction: number,
    anchorRect: { left: number; width: number },
    hostWidth: number
  ): void {
    const thumb = card.querySelector<HTMLElement>('.scrub-preview-thumb');
    const chapterEl = card.querySelector<HTMLElement>('.scrub-preview-chapter');
    const timeEl = card.querySelector<HTMLElement>('.scrub-preview-time');
    const deltaEl = card.querySelector<HTMLElement>('.scrub-preview-delta');
    if (!thumb || !chapterEl || !timeEl || !deltaEl) return;

    const current = Number.isFinite(video.currentTime) ? video.currentTime : 0;
    const chapter = chapterAtTime(this.item?.Chapters, targetSeconds);
    chapterEl.textContent = chapter ?? '';
    chapterEl.hidden = !chapter;
    timeEl.textContent = playbackTime(targetSeconds);
    deltaEl.textContent = formatScrubDelta(targetSeconds - current);

    const cardWidth = 176;
    const desiredCenter = anchorRect.left + anchorRect.width * Math.max(0, Math.min(1, fraction));
    const clampedLeft = Math.max(12, Math.min(Math.max(12, hostWidth - cardWidth - 12), desiredCenter - cardWidth / 2));
    card.style.left = Math.round(clampedLeft) + 'px';
    card.hidden = false;

    if (this.spec && this.api && this.item) {
      const tile = trickplayTileForTime(this.spec, targetSeconds);
      const scale = 160 / tile.tileWidth;
      const thumbHeight = Math.max(60, Math.min(112, Math.round(tile.tileHeight * scale)));
      thumb.style.width = '160px';
      thumb.style.height = thumbHeight + 'px';
      const token = `${tile.sheetIndex}:${tile.x}:${tile.y}`;
      thumb.dataset.previewToken = token;
      void this.loadSheet(tile.sheetIndex).then(url => {
        if (thumb.dataset.previewToken !== token || card.hidden) return;
        thumb.style.backgroundImage = `url("${url}")`;
        thumb.style.backgroundSize = `${Math.round(tile.sheetWidth * scale)}px ${Math.round(tile.sheetHeight * scale)}px`;
        thumb.style.backgroundPosition = `${-Math.round(tile.x * scale)}px ${-Math.round(tile.y * scale)}px`;
        thumb.classList.add('has-image');
      }).catch(() => {
        if (thumb.dataset.previewToken !== token) return;
        this.applyCanvasFallback(thumb, video, targetSeconds);
      });
    } else {
      this.applyCanvasFallback(thumb, video, targetSeconds);
    }
  }

  private applyCanvasFallback(thumb: HTMLElement, video: HTMLVideoElement, targetSeconds: number): void {
    const dataUrl = this.nearestCanvasFrame(video, targetSeconds);
    if (dataUrl) {
      thumb.style.width = '160px';
      thumb.style.height = '90px';
      thumb.style.backgroundImage = `url("${dataUrl}")`;
      thumb.style.backgroundSize = 'cover';
      thumb.style.backgroundPosition = 'center';
      thumb.classList.add('has-image');
    } else {
      thumb.style.backgroundImage = '';
      thumb.classList.remove('has-image');
    }
  }

  clear(): void {
    this.controller.abort();
    this.controller = new AbortController();
    for (const url of this.sheets.values()) URL.revokeObjectURL(url);
    this.sheets.clear();
    this.pending.clear();
    this.frames.clear();
    this.item = undefined;
    this.spec = undefined;
    this.api = undefined;
  }
}
