import { ApiError, normalizeServer } from './api.ts';
import { type StorageLike } from './storage.ts';

export type ExternalSourceKind = 'emby' | 'plex' | 'webdav';

export interface ExternalSourceConfig {
  id: string;
  kind: ExternalSourceKind;
  name: string;
  server: string;
  token?: string;
  username?: string;
  password?: string;
}

export interface ExternalMediaEntry {
  id: string;
  title: string;
  subtitle?: string;
  isFolder: boolean;
  path?: string;
  streamUrl?: string;
  thumbUrl?: string;
  sizeBytes?: number;
}

const SOURCES_KEY = 'reel.sources.v1';
const MEDIA_EXTENSIONS = new Set(['mp4', 'm4v', 'mkv', 'webm', 'mov', 'avi', 'ts', 'm3u8', 'mp3', 'm4a', 'flac', 'aac', 'ogg', 'wav']);

export function isPlayableFilename(name: string): boolean {
  const dot = name.lastIndexOf('.');
  if (dot < 0) return false;
  return MEDIA_EXTENSIONS.has(name.slice(dot + 1).toLowerCase());
}

export class ExternalSourceStore {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  list(): ExternalSourceConfig[] {
    try {
      const raw = this.storage.getItem(SOURCES_KEY);
      if (!raw) return [];
      const parsed = JSON.parse(raw) as unknown;
      if (!Array.isArray(parsed)) return [];
      return parsed.filter((item): item is ExternalSourceConfig => Boolean(
        item && typeof item === 'object'
        && ['emby', 'plex', 'webdav'].includes((item as ExternalSourceConfig).kind)
        && typeof (item as ExternalSourceConfig).id === 'string'
        && typeof (item as ExternalSourceConfig).server === 'string'
      )).slice(0, 24);
    } catch { return []; }
  }

  add(source: Omit<ExternalSourceConfig, 'id'>): ExternalSourceConfig {
    const normalized = normalizeServer(source.server);
    const created: ExternalSourceConfig = {
      ...source,
      id: `${source.kind}|${normalized}|${Date.now().toString(36)}`,
      server: normalized,
      name: source.name.trim() || new URL(normalized).host
    };
    const next = this.list().filter(s => !(s.kind === created.kind && s.server === created.server)).concat(created);
    try { this.storage.setItem(SOURCES_KEY, JSON.stringify(next.slice(0, 24))); } catch { /* ignore */ }
    return created;
  }

  remove(id: string): void {
    const next = this.list().filter(s => s.id !== id);
    try { this.storage.setItem(SOURCES_KEY, JSON.stringify(next)); } catch { /* ignore */ }
  }
}

/**
 * Plex Media Server adapter: fetches library sections and items using `X-Plex-Token`.
 */
export async function fetchPlexEntries(source: ExternalSourceConfig, sectionKey?: string, signal?: AbortSignal): Promise<ExternalMediaEntry[]> {
  const base = normalizeServer(source.server);
  const token = (source.token ?? '').replace(/[\x00-\x1f\x7f]/g, '');
  if (!token) throw new ApiError('Enter your Plex token to browse this server.');
  const path = sectionKey ? `/library/sections/${encodeURIComponent(sectionKey)}/all` : '/library/sections';
  const res = await fetch(`${base}${path}`, {
    method: 'GET',
    headers: { Accept: 'application/json', 'X-Plex-Token': token },
    credentials: 'omit',
    redirect: 'error',
    cache: 'no-store',
    referrerPolicy: 'no-referrer',
    signal
  });
  if (!res.ok) throw new ApiError(res.status === 401 ? 'Plex rejected this token.' : `Plex returned ${res.status}.`, res.status);
  const data = await res.json() as { MediaContainer?: { Directory?: Array<Record<string, unknown>>; Metadata?: Array<Record<string, unknown>> } };
  const container = data?.MediaContainer;
  if (!sectionKey) {
    const dirs = Array.isArray(container?.Directory) ? container.Directory : [];
    return dirs.map(dir => ({
      id: String(dir.key ?? ''),
      title: String(dir.title ?? 'Library'),
      subtitle: typeof dir.type === 'string' ? dir.type.charAt(0).toUpperCase() + dir.type.slice(1) : undefined,
      isFolder: true,
      path: String(dir.key ?? '')
    })).filter(entry => !!entry.id);
  }
  const items = Array.isArray(container?.Metadata) ? container.Metadata : [];
  return items.map(item => {
    const media = Array.isArray(item.Media) ? item.Media[0] as Record<string, unknown> | undefined : undefined;
    const part = Array.isArray(media?.Part) ? media.Part[0] as Record<string, unknown> | undefined : undefined;
    const partKey = typeof part?.key === 'string' ? part.key : undefined;
    const streamUrl = partKey && partKey.startsWith('/') ? `${base}${partKey}?X-Plex-Token=${encodeURIComponent(token)}` : undefined;
    const thumb = typeof item.thumb === 'string' && item.thumb.startsWith('/') ? `${base}${item.thumb}?X-Plex-Token=${encodeURIComponent(token)}` : undefined;
    return {
      id: String(item.ratingKey ?? item.key ?? ''),
      title: String(item.title ?? 'Untitled'),
      subtitle: item.year ? String(item.year) : typeof item.type === 'string' ? item.type : undefined,
      isFolder: !streamUrl && (item.type === 'show' || item.type === 'season'),
      streamUrl,
      thumbUrl: thumb
    };
  }).filter(entry => !!entry.id);
}

/**
 * Parses a WebDAV PROPFIND XML response safely using DOMParser (or linear tag scan in Node tests).
 */
export function parseWebDAVPropfind(xml: string, baseUrl: string): ExternalMediaEntry[] {
  const base = new URL(baseUrl);
  const normalizedBasePath = base.pathname.replace(/\/+$/, '');
  const entries: ExternalMediaEntry[] = [];

  const pushEntry = (href: string, displayName: string | undefined, isCollection: boolean, sizeText?: string) => {
    let resolved: URL;
    try { resolved = new URL(href, base); } catch { return; }
    if (resolved.origin !== base.origin) return;
    const path = resolved.pathname.replace(/\/+$/, '');
    if (path === normalizedBasePath) return; // skip self directory
    const segment = decodeURIComponent(path.split('/').filter(Boolean).pop() ?? '');
    const title = (displayName?.trim() || segment || 'Item').slice(0, 200);
    if (!isCollection && !isPlayableFilename(segment) && !isPlayableFilename(title)) return;
    const sizeBytes = sizeText && /^\d+$/.test(sizeText.trim()) ? Number(sizeText.trim()) : undefined;
    entries.push({
      id: resolved.pathname,
      title,
      subtitle: isCollection ? 'Folder' : sizeBytes ? `${Math.max(1, Math.round(sizeBytes / 1_000_000))} MB` : 'Media file',
      isFolder: isCollection,
      path: resolved.pathname,
      streamUrl: isCollection ? undefined : resolved.toString(),
      sizeBytes
    });
  };

  if (typeof DOMParser !== 'undefined') {
    const doc = new DOMParser().parseFromString(xml, 'application/xml');
    const all = Array.from(doc.getElementsByTagName('*'));
    const responses = all.filter(el => el.localName.toLowerCase() === 'response');
    for (const node of responses) {
      const descendants = Array.from(node.getElementsByTagName('*'));
      const findText = (local: string) => descendants.find(el => el.localName.toLowerCase() === local)?.textContent?.trim();
      const href = findText('href');
      if (!href) continue;
      const isCollection = descendants.some(el => el.localName.toLowerCase() === 'collection');
      pushEntry(href, findText('displayname'), isCollection, findText('getcontentlength'));
    }
    return entries.sort((a, b) => Number(b.isFolder) - Number(a.isFolder) || a.title.localeCompare(b.title));
  }

  // Linear fallback for Node unit tests.
  const lower = xml.toLowerCase();
  let pos = 0;
  while (pos < xml.length) {
    const startResp = lower.indexOf('response>', pos);
    if (startResp < 0) break;
    const open = xml.lastIndexOf('<', startResp);
    const closeTag = lower.indexOf('response>', startResp + 9);
    if (open < 0 || closeTag < 0) break;
    const block = xml.slice(open, closeTag + 9);
    pos = closeTag + 9;
    const readLocal = (name: string): string | undefined => {
      const lowBlock = block.toLowerCase();
      const idx = lowBlock.indexOf(name + '>');
      if (idx < 0) return undefined;
      const after = idx + name.length + 1;
      const end = lowBlock.indexOf('</', after);
      if (end < 0) return undefined;
      return block.slice(after, end).trim() || undefined;
    };
    const href = readLocal('href');
    if (!href) continue;
    const isCollection = block.toLowerCase().includes('collection');
    pushEntry(href, readLocal('displayname'), isCollection, readLocal('getcontentlength'));
  }
  return entries.sort((a, b) => Number(b.isFolder) - Number(a.isFolder) || a.title.localeCompare(b.title));
}

export async function fetchWebDAVEntries(source: ExternalSourceConfig, subPath?: string, signal?: AbortSignal): Promise<ExternalMediaEntry[]> {
  const base = normalizeServer(source.server);
  const root = new URL(base);
  const target = subPath ? new URL(subPath, root) : root;
  if (target.origin !== root.origin) throw new ApiError('WebDAV path escaped the configured server.');
  const headers: Record<string, string> = { Depth: '1', Accept: 'application/xml, text/xml' };
  if (source.username) {
    const raw = `${source.username}:${source.password ?? ''}`;
    headers.Authorization = 'Basic ' + btoa(unescape(encodeURIComponent(raw)));
  }
  const res = await fetch(target.toString(), {
    method: 'PROPFIND',
    headers,
    credentials: 'omit',
    redirect: 'error',
    cache: 'no-store',
    referrerPolicy: 'no-referrer',
    signal
  });
  if (!res.ok && res.status !== 207) {
    throw new ApiError(res.status === 401 ? 'WebDAV rejected your username or password.' : `WebDAV returned ${res.status}.`, res.status);
  }
  return parseWebDAVPropfind(await res.text(), target.toString());
}
