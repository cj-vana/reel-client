import { ApiError } from './api.ts';
import { type StorageLike } from './storage.ts';

export interface IptvChannel {
  id: string;
  name: string;
  url: string;
  tvgId?: string;
  logo?: string;
  group?: string;
}

export interface EpgProgram {
  channelId: string;
  title: string;
  description?: string;
  startMs: number;
  stopMs: number;
}

export interface IptvPlaylistConfig {
  id: string;
  name: string;
  m3uUrl?: string;
  xmltvUrl?: string;
  rawM3u?: string;
}

const IPTV_KEY = 'reel.iptv.playlists.v1';

/** Validates an IPTV stream or playlist URL (HTTP or HTTPS only, no credentials/control chars). */
export function validateStreamUrl(value: string): string {
  let parsed: URL;
  try { parsed = new URL(value.trim()); } catch { throw new ApiError('Enter a complete HTTP or HTTPS address.'); }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw new ApiError('Only HTTP and HTTPS stream addresses are supported.');
  }
  if (/[\x00-\x1f\x7f]/.test(value)) throw new ApiError('The stream address contains invalid characters.');
  return parsed.toString();
}

/**
 * Linear, ReDoS-safe attribute extractor for `#EXTINF` headers.
 * Parses key="value" pairs without nested quantifiers.
 */
function parseExtInfAttributes(header: string): Record<string, string> {
  const attrs: Record<string, string> = {};
  let i = 0;
  const len = header.length;
  while (i < len) {
    while (i < len && (header[i] === ' ' || header[i] === '\t')) i++;
    const keyStart = i;
    while (i < len && header[i] !== '=' && header[i] !== ' ' && header[i] !== ',') i++;
    if (i >= len || header[i] !== '=') {
      while (i < len && header[i] !== ' ' && header[i] !== ',') i++;
      if (header[i] === ',') break;
      continue;
    }
    const key = header.slice(keyStart, i).trim().toLowerCase();
    i++; // skip '='
    let val = '';
    if (i < len && header[i] === '"') {
      i++;
      const valStart = i;
      while (i < len && header[i] !== '"') i++;
      val = header.slice(valStart, i);
      if (i < len && header[i] === '"') i++;
    } else {
      const valStart = i;
      while (i < len && header[i] !== ' ' && header[i] !== ',') i++;
      val = header.slice(valStart, i);
    }
    if (key) attrs[key] = val.trim();
  }
  return attrs;
}

/**
 * Safe line-by-line M3U / M3U8 IPTV playlist parser (zero ReDoS, validates every stream URL).
 */
export function parseM3U(content: string): IptvChannel[] {
  const lines = content.split(/\r?\n/);
  const channels: IptvChannel[] = [];
  let pending: { name: string; tvgId?: string; logo?: string; group?: string } | undefined;

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;
    if (line.startsWith('#EXTINF:')) {
      const rest = line.slice(8);
      // Find the comma separating attributes from channel display title (outside quotes).
      let inQuotes = false;
      let commaIndex = -1;
      for (let idx = 0; idx < rest.length; idx++) {
        const ch = rest[idx];
        if (ch === '"') inQuotes = !inQuotes;
        else if (ch === ',' && !inQuotes) { commaIndex = idx; break; }
      }
      const metaPart = commaIndex >= 0 ? rest.slice(0, commaIndex) : rest;
      const titlePart = commaIndex >= 0 ? rest.slice(commaIndex + 1).trim() : '';
      const attrs = parseExtInfAttributes(metaPart);
      const name = titlePart || attrs['tvg-name'] || 'Channel';
      let logo: string | undefined;
      if (attrs['tvg-logo']) {
        try {
          const logoUrl = new URL(attrs['tvg-logo']);
          if (logoUrl.protocol === 'http:' || logoUrl.protocol === 'https:') logo = logoUrl.toString();
        } catch { /* ignore invalid logo URL */ }
      }
      pending = {
        name: name.slice(0, 160),
        tvgId: attrs['tvg-id'] || undefined,
        logo,
        group: attrs['group-title'] || undefined
      };
      continue;
    }
    if (line.startsWith('#')) continue;
    try {
      const url = validateStreamUrl(line);
      const index = channels.length;
      channels.push({
        id: `iptv-${index}-${pending?.tvgId ?? index}`,
        name: pending?.name || `Channel ${index + 1}`,
        url,
        tvgId: pending?.tvgId,
        logo: pending?.logo,
        group: pending?.group
      });
      if (channels.length >= 2000) break;
    } catch {
      // Skip non-HTTP(S) lines silently.
    }
    pending = undefined;
  }
  return channels;
}

/** Parses an XMLTV timestamp like `20261214153000 +0000` into epoch milliseconds. */
export function parseXmltvTime(raw: string): number | undefined {
  const clean = raw.trim();
  if (clean.length < 14) return undefined;
  const digits = clean.slice(0, 14);
  if (!/^\d{14}$/.test(digits)) return undefined;
  const year = Number(digits.slice(0, 4));
  const month = Number(digits.slice(4, 6)) - 1;
  const day = Number(digits.slice(6, 8));
  const hour = Number(digits.slice(8, 10));
  const min = Number(digits.slice(10, 12));
  const sec = Number(digits.slice(12, 14));
  let offsetMinutes = 0;
  const tzPart = clean.slice(14).trim();
  if (/^[+-]\d{4}$/.test(tzPart)) {
    const sign = tzPart[0] === '-' ? -1 : 1;
    offsetMinutes = sign * (Number(tzPart.slice(1, 3)) * 60 + Number(tzPart.slice(3, 5)));
  }
  const utc = Date.UTC(year, month, day, hour, min, sec) - offsetMinutes * 60_000;
  return Number.isFinite(utc) ? utc : undefined;
}

function decodeXmlEntities(text: string): string {
  return text
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&amp;/g, '&');
}

/**
 * Parses XMLTV EPG documents cleanly using DOMParser in browsers, or a linear scanner
 * in Node tests (zero catastrophic regexes).
 */
export function parseXMLTV(xml: string): EpgProgram[] {
  const programs: EpgProgram[] = [];
  if (typeof DOMParser !== 'undefined') {
    const doc = new DOMParser().parseFromString(xml, 'application/xml');
    const nodes = doc.getElementsByTagName('programme');
    for (let i = 0; i < nodes.length && programs.length < 10_000; i++) {
      const node = nodes[i];
      const channelId = node.getAttribute('channel')?.trim();
      const startMs = parseXmltvTime(node.getAttribute('start') ?? '');
      const stopMs = parseXmltvTime(node.getAttribute('stop') ?? '');
      const title = node.getElementsByTagName('title')[0]?.textContent?.trim();
      const desc = node.getElementsByTagName('desc')[0]?.textContent?.trim();
      if (channelId && title && startMs !== undefined && stopMs !== undefined && stopMs > startMs) {
        programs.push({ channelId, title, description: desc || undefined, startMs, stopMs });
      }
    }
    return programs;
  }

  // Linear scan fallback for Node unit tests without DOMParser.
  let cursor = 0;
  while (cursor < xml.length && programs.length < 10_000) {
    const open = xml.indexOf('<programme', cursor);
    if (open < 0) break;
    const tagEnd = xml.indexOf('>', open);
    if (tagEnd < 0) break;
    const close = xml.indexOf('</programme>', tagEnd);
    if (close < 0) break;
    const attrsText = xml.slice(open + 10, tagEnd);
    const body = xml.slice(tagEnd + 1, close);
    cursor = close + 12;

    const attrs = parseExtInfAttributes(attrsText);
    const channelId = attrs.channel;
    const startMs = parseXmltvTime(attrs.start ?? '');
    const stopMs = parseXmltvTime(attrs.stop ?? '');
    const readTag = (tag: string): string | undefined => {
      const startIdx = body.indexOf('<' + tag);
      if (startIdx < 0) return undefined;
      const gt = body.indexOf('>', startIdx);
      const endIdx = body.indexOf('</' + tag + '>', gt);
      if (gt < 0 || endIdx < 0) return undefined;
      return decodeXmlEntities(body.slice(gt + 1, endIdx).trim()) || undefined;
    };
    const title = readTag('title');
    if (channelId && title && startMs !== undefined && stopMs !== undefined && stopMs > startMs) {
      programs.push({ channelId, title, description: readTag('desc'), startMs, stopMs });
    }
  }
  return programs;
}

/** Finds the current and next EPG programs for a channel at `nowMs`. */
export function currentEpgForChannel(
  programs: readonly EpgProgram[],
  channelId: string | undefined,
  nowMs = Date.now()
): { current?: EpgProgram; next?: EpgProgram; progressPercent?: number } {
  if (!channelId) return {};
  const matching = programs
    .filter(p => p.channelId === channelId && p.stopMs > nowMs)
    .sort((a, b) => a.startMs - b.startMs);
  const current = matching.find(p => p.startMs <= nowMs && p.stopMs > nowMs);
  const next = matching.find(p => p.startMs > nowMs);
  const progressPercent = current
    ? Math.max(0, Math.min(100, ((nowMs - current.startMs) / Math.max(1, current.stopMs - current.startMs)) * 100))
    : undefined;
  return { current, next, progressPercent };
}

export class IptvStore {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  list(accountId: string | undefined): IptvPlaylistConfig[] {
    if (!accountId) return [];
    try {
      const raw = this.storage.getItem(`${IPTV_KEY}.${accountId}`);
      if (!raw) return [];
      const parsed = JSON.parse(raw) as unknown;
      if (!Array.isArray(parsed)) return [];
      return parsed.filter((item): item is IptvPlaylistConfig => Boolean(item && typeof item === 'object' && typeof (item as IptvPlaylistConfig).id === 'string' && typeof (item as IptvPlaylistConfig).name === 'string')).slice(0, 20);
    } catch { return []; }
  }

  save(accountId: string, playlists: IptvPlaylistConfig[]): void {
    try {
      this.storage.setItem(`${IPTV_KEY}.${accountId}`, JSON.stringify(playlists.slice(0, 20)));
    } catch { /* ignore */ }
  }

  forget(accountId: string): void {
    try { this.storage.removeItem(`${IPTV_KEY}.${accountId}`); } catch { /* ignore */ }
  }
}
