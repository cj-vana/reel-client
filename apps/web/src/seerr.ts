import { ApiError, isLoopback, normalizeServer } from './api.ts';
import { type StorageLike } from './storage.ts';

export type SeerrMediaKind = 'movie' | 'tv';

export interface SeerrUser {
  id: number;
  username?: string;
  jellyfinUsername?: string;
  displayName?: string;
  permissions?: number;
}

export interface SeerrSeason {
  seasonNumber: number;
  name?: string;
  episodeCount?: number;
  status?: number;
  status4k?: number;
}

export interface SeerrRequest {
  id: number;
  status: number;
  type?: SeerrMediaKind;
  is4k?: boolean;
  media?: {
    id?: number;
    tmdbId?: number;
    mediaType?: SeerrMediaKind;
    status?: number;
    status4k?: number;
  };
  requestedBy?: SeerrUser;
  seasons?: SeerrSeason[];
  createdAt?: string;
}

export interface SeerrTitle {
  id: number;
  mediaType?: string;
  title?: string;
  name?: string;
  overview?: string;
  posterPath?: string;
  backdropPath?: string;
  releaseDate?: string;
  firstAirDate?: string;
  voteAverage?: number;
  seasons?: SeerrSeason[];
  mediaInfo?: {
    id?: number;
    tmdbId?: number;
    status?: number;
    status4k?: number;
    requests?: SeerrRequest[];
    seasons?: SeerrSeason[];
  };
}

export interface SeerrConfig {
  server: string;
  apiKey?: string;
  user?: SeerrUser;
}

const SEERR_KEY = 'reel.seerr.v1';

export function seerrDisplayTitle(item: SeerrTitle): string {
  return item.title || item.name || 'Untitled';
}

export function seerrYear(item: SeerrTitle): string {
  return (item.releaseDate || item.firstAirDate || '').slice(0, 4);
}

export function seerrPosterUrl(path: string | undefined): string | undefined {
  if (!path || !path.startsWith('/') || path.startsWith('//') || path.includes('..') || path.includes('?') || path.includes('#')) {
    return undefined;
  }
  return 'https://image.tmdb.org/t/p/w500' + path;
}

export function seerrMediaStatusLabel(status: number | undefined): string {
  switch (status) {
    case 2: return 'Requested';
    case 3: return 'Processing';
    case 4: return 'Partly available';
    case 5: return 'Available';
    case 6: return 'Unavailable';
    case 7: return 'Removed';
    default: return 'Not in library';
  }
}

export function seerrRequestStatusLabel(req: SeerrRequest): string {
  switch (req.status) {
    case 1: return 'Awaiting approval';
    case 2: return (req.is4k ? req.media?.status4k : req.media?.status) === 5 ? 'Available' : 'Approved';
    case 3: return 'Declined';
    case 4: return 'Failed';
    case 5: return 'Completed';
    default: return 'Pending';
  }
}

export function seerrCanCancel(user: SeerrUser | undefined, req: SeerrRequest): boolean {
  if (!user || req.status !== 1) return false;
  const perms = user.permissions ?? 0;
  return req.requestedBy?.id === user.id || (perms & 2) !== 0 || (perms & 16) !== 0;
}

export class SeerrStore {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  private readAll(): Record<string, SeerrConfig> {
    try {
      const raw = this.storage.getItem(SEERR_KEY);
      if (!raw) return {};
      const parsed = JSON.parse(raw) as Record<string, unknown>;
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
      const out: Record<string, SeerrConfig> = {};
      for (const [k, v] of Object.entries(parsed)) {
        if (!v || typeof v !== 'object') continue;
        const entry = v as Record<string, unknown>;
        if (typeof entry.server !== 'string') continue;
        try {
          const server = normalizeServer(entry.server);
          out[k] = {
            server,
            ...(typeof entry.apiKey === 'string' && entry.apiKey ? { apiKey: entry.apiKey } : {}),
            ...(entry.user && typeof entry.user === 'object' ? { user: entry.user as SeerrUser } : {})
          };
        } catch { /* ignore invalid */ }
      }
      return out;
    } catch { return {}; }
  }

  private writeAll(map: Record<string, SeerrConfig>): void {
    try { this.storage.setItem(SEERR_KEY, JSON.stringify(map)); } catch { /* ignore */ }
  }

  get(accountId: string | undefined): SeerrConfig | undefined {
    return accountId ? this.readAll()[accountId] : undefined;
  }

  save(accountId: string, config: SeerrConfig): void {
    const map = this.readAll();
    map[accountId] = { ...config, server: normalizeServer(config.server) };
    this.writeAll(map);
  }

  remove(accountId: string): void {
    const map = this.readAll();
    if (Object.prototype.hasOwnProperty.call(map, accountId)) {
      delete map[accountId];
      this.writeAll(map);
    }
  }
}

/**
 * Jellyseerr / Overseerr API client with strict preview-mode write protection.
 */
export class SeerrClient {
  readonly server: string;
  readonly apiKey?: string;
  readonly preview: boolean;

  constructor(server: string, apiKey: string | undefined, preview = true) {
    this.server = normalizeServer(server);
    this.apiKey = apiKey?.trim() || undefined;
    this.preview = preview;
  }

  get protected(): boolean {
    return this.preview && !isLoopback(new URL(this.server).hostname);
  }

  private async call<T>(path: string, options: { method?: string; query?: Record<string, string>; body?: unknown; signal?: AbortSignal } = {}): Promise<T> {
    const method = options.method ?? 'GET';
    if (method !== 'GET' && method !== 'HEAD' && this.protected) {
      throw new ApiError('Protected preview is on. Requests cannot be changed on remote Seerr servers.');
    }
    const url = new URL(`${this.server}/api/v1/${path.replace(/^\/+/, '')}`);
    if (options.query) {
      for (const [k, v] of Object.entries(options.query)) url.searchParams.set(k, v);
    }
    const headers: Record<string, string> = { Accept: 'application/json' };
    if (this.apiKey) headers['X-Api-Key'] = this.apiKey.replace(/[\x00-\x1f\x7f]/g, '');
    if (options.body !== undefined) headers['Content-Type'] = 'application/json';
    const controller = new AbortController();
    const onAbort = () => controller.abort();
    options.signal?.addEventListener('abort', onAbort, { once: true });
    const timer = setTimeout(() => controller.abort(), 18000);
    try {
      const response = await fetch(url.toString(), {
        method,
        headers,
        body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
        credentials: this.apiKey ? 'omit' : 'include',
        redirect: 'error',
        cache: 'no-store',
        referrerPolicy: 'no-referrer',
        signal: controller.signal
      });
      if (response.status === 401 || response.status === 403) {
        throw new ApiError('Seerr didn’t accept this sign-in or API key. Check your credentials and permissions.', response.status);
      }
      if (response.status === 409) {
        throw new ApiError('This title has already been requested on Seerr.', 409);
      }
      if (!response.ok) {
        throw new ApiError(`Seerr returned ${response.status}. Check your server address and try again.`, response.status);
      }
      if (response.status === 204 || response.headers.get('content-length') === '0') return undefined as T;
      return await response.json() as T;
    } catch (error) {
      if (error instanceof ApiError) throw error;
      if (options.signal?.aborted) throw new DOMException('Cancelled', 'AbortError');
      throw new ApiError('Seerr could not be reached. Check the address, network, and CORS settings.');
    } finally {
      clearTimeout(timer);
      options.signal?.removeEventListener('abort', onAbort);
    }
  }

  currentUser(signal?: AbortSignal): Promise<SeerrUser> {
    return this.call<SeerrUser>('auth/me', { signal });
  }

  async loginWithJellyfin(username: string, password: string, signal?: AbortSignal): Promise<SeerrUser> {
    return this.call<SeerrUser>('auth/jellyfin', { method: 'POST', body: { username: username.trim(), password }, signal });
  }

  async discover(query = '', page = 1, signal?: AbortSignal): Promise<{ page: number; totalPages: number; results: SeerrTitle[] }> {
    const trimmed = query.trim();
    const path = trimmed ? 'search' : 'discover/trending';
    const data = await this.call<{ page?: number; totalPages?: number; results?: SeerrTitle[] }>(path, {
      query: trimmed ? { query: trimmed, page: String(Math.max(1, page)) } : { page: String(Math.max(1, page)) },
      signal
    });
    const results = Array.isArray(data?.results)
      ? data.results.filter(item => item && typeof item.id === 'number' && (item.mediaType === 'movie' || item.mediaType === 'tv'))
      : [];
    return { page: data?.page ?? 1, totalPages: data?.totalPages ?? 1, results };
  }

  async myRequests(userId: number, signal?: AbortSignal): Promise<SeerrRequest[]> {
    const data = await this.call<{ results?: SeerrRequest[] }>(`user/${Math.max(0, Math.round(userId))}/requests`, {
      query: { take: '25', skip: '0' },
      signal
    });
    return Array.isArray(data?.results) ? data.results : [];
  }

  async createRequest(mediaId: number, kind: SeerrMediaKind, options: { seasons?: number[] | 'all'; is4k?: boolean; signal?: AbortSignal } = {}): Promise<SeerrRequest> {
    const body: Record<string, unknown> = { mediaType: kind, mediaId, is4k: options.is4k === true };
    if (kind === 'tv') body.seasons = options.seasons ?? 'all';
    return this.call<SeerrRequest>('request', { method: 'POST', body, signal: options.signal });
  }

  async cancelRequest(requestId: number, signal?: AbortSignal): Promise<void> {
    await this.call<void>(`request/${Math.max(1, Math.round(requestId))}`, { method: 'DELETE', signal });
  }
}
