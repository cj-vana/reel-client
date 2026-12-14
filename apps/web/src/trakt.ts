import { ApiError } from './api.ts';
import { type StorageLike } from './storage.ts';
import { type MediaItem } from './types.ts';

export interface TraktConfig {
  enabled: boolean;
  clientId: string;
  accessToken: string;
  username?: string;
}

export interface TraktWatchlistItem {
  type: 'movie' | 'show';
  title: string;
  year?: number;
  imdb?: string;
  tmdb?: number;
  listedAt?: string;
}

const TRAKT_KEY = 'reel.trakt.v1';
const TRAKT_API = 'https://api.trakt.tv';

export class TraktStore {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  load(): TraktConfig | undefined {
    try {
      const raw = this.storage.getItem(TRAKT_KEY);
      if (!raw) return undefined;
      const parsed = JSON.parse(raw) as Record<string, unknown>;
      if (!parsed || typeof parsed !== 'object') return undefined;
      if (typeof parsed.clientId !== 'string' || !parsed.clientId || typeof parsed.accessToken !== 'string' || !parsed.accessToken) return undefined;
      return {
        enabled: parsed.enabled !== false,
        clientId: parsed.clientId,
        accessToken: parsed.accessToken,
        username: typeof parsed.username === 'string' ? parsed.username : undefined
      };
    } catch { return undefined; }
  }

  save(config: TraktConfig): void {
    try { this.storage.setItem(TRAKT_KEY, JSON.stringify(config)); } catch { /* ignore */ }
  }

  clear(): void {
    try { this.storage.removeItem(TRAKT_KEY); } catch { /* ignore */ }
  }
}

export function buildTraktScrobblePayload(item: MediaItem, progressPercent: number): Record<string, unknown> | undefined {
  const progress = Math.max(0, Math.min(100, Math.round(progressPercent * 10) / 10));
  const ids: Record<string, string | number> = {};
  if (item.ProviderIds?.Imdb) ids.imdb = item.ProviderIds.Imdb;
  if (item.ProviderIds?.Tmdb && /^\d+$/.test(item.ProviderIds.Tmdb)) ids.tmdb = Number(item.ProviderIds.Tmdb);
  if (item.ProviderIds?.Tvdb && /^\d+$/.test(item.ProviderIds.Tvdb)) ids.tvdb = Number(item.ProviderIds.Tvdb);

  if (item.Type === 'Movie') {
    return {
      movie: {
        title: item.Name,
        ...(item.ProductionYear ? { year: item.ProductionYear } : {}),
        ...(Object.keys(ids).length ? { ids } : {})
      },
      progress
    };
  }
  if (item.Type === 'Episode') {
    const hasNumbers = Number.isSafeInteger(item.ParentIndexNumber) && Number.isSafeInteger(item.IndexNumber);
    if (!hasNumbers && !Object.keys(ids).length) return undefined;
    return {
      show: { title: item.SeriesName ?? item.Name },
      episode: {
        ...(hasNumbers ? { season: item.ParentIndexNumber, number: item.IndexNumber } : {}),
        title: item.Name,
        ...(Object.keys(ids).length ? { ids } : {})
      },
      progress
    };
  }
  return undefined;
}

/**
 * Opt-in Trakt.tv Scrobbling & Watchlist client.
 * Strictly refuses all network writes when Private Viewing is active OR Protected Preview is on.
 */
export class TraktClient {
  private readonly config: TraktConfig;
  constructor(config: TraktConfig) { this.config = config; }

  private headers(): Record<string, string> {
    return {
      'Content-Type': 'application/json',
      Accept: 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': this.config.clientId.replace(/[\x00-\x1f\x7f]/g, ''),
      Authorization: `Bearer ${this.config.accessToken.replace(/[\x00-\x1f\x7f]/g, '')}`
    };
  }

  async scrobble(
    action: 'start' | 'pause' | 'stop',
    item: MediaItem,
    progressPercent: number,
    guards: { historyEnabled: boolean; previewProtected: boolean }
  ): Promise<boolean> {
    if (!this.config.enabled || !guards.historyEnabled || guards.previewProtected) return false;
    const payload = buildTraktScrobblePayload(item, progressPercent);
    if (!payload) return false;
    try {
      const res = await fetch(`${TRAKT_API}/scrobble/${action}`, {
        method: 'POST',
        headers: this.headers(),
        body: JSON.stringify(payload),
        credentials: 'omit',
        redirect: 'error',
        cache: 'no-store',
        referrerPolicy: 'no-referrer'
      });
      return res.ok;
    } catch {
      return false;
    }
  }

  async verifyProfile(signal?: AbortSignal): Promise<{ username: string }> {
    const res = await fetch(`${TRAKT_API}/users/settings`, {
      method: 'GET',
      headers: this.headers(),
      credentials: 'omit',
      redirect: 'error',
      cache: 'no-store',
      referrerPolicy: 'no-referrer',
      signal
    });
    if (!res.ok) throw new ApiError(res.status === 401 ? 'Trakt rejected this access token or client ID.' : `Trakt returned ${res.status}.`, res.status);
    const data = await res.json() as { user?: { username?: string } };
    return { username: data?.user?.username || 'Trakt member' };
  }

  async fetchWatchlist(signal?: AbortSignal): Promise<TraktWatchlistItem[]> {
    const res = await fetch(`${TRAKT_API}/sync/watchlist`, {
      method: 'GET',
      headers: this.headers(),
      credentials: 'omit',
      redirect: 'error',
      cache: 'no-store',
      referrerPolicy: 'no-referrer',
      signal
    });
    if (!res.ok) throw new ApiError(`Trakt watchlist could not load (${res.status}).`, res.status);
    const data = await res.json() as Array<Record<string, unknown>>;
    if (!Array.isArray(data)) return [];
    const items: TraktWatchlistItem[] = [];
    for (const row of data) {
      const type = row.type === 'movie' ? 'movie' : row.type === 'show' ? 'show' : undefined;
      const body = type ? row[type] as Record<string, unknown> | undefined : undefined;
      if (!type || !body || typeof body.title !== 'string') continue;
      const ids = body.ids as Record<string, unknown> | undefined;
      items.push({
        type,
        title: body.title,
        year: typeof body.year === 'number' ? body.year : undefined,
        imdb: typeof ids?.imdb === 'string' ? ids.imdb : undefined,
        tmdb: typeof ids?.tmdb === 'number' ? ids.tmdb : undefined,
        listedAt: typeof row.listed_at === 'string' ? row.listed_at : undefined
      });
    }
    return items;
  }

  async addToWatchlist(item: MediaItem, guards: { historyEnabled: boolean; previewProtected: boolean }): Promise<void> {
    if (!guards.historyEnabled || guards.previewProtected) {
      throw new ApiError('Trakt watchlist changes are off in Private viewing or view-only mode.');
    }
    const ids: Record<string, string | number> = {};
    if (item.ProviderIds?.Imdb) ids.imdb = item.ProviderIds.Imdb;
    if (item.ProviderIds?.Tmdb && /^\d+$/.test(item.ProviderIds.Tmdb)) ids.tmdb = Number(item.ProviderIds.Tmdb);
    const body = item.Type === 'Series'
      ? { shows: [{ title: item.Name, ...(item.ProductionYear ? { year: item.ProductionYear } : {}), ...(Object.keys(ids).length ? { ids } : {}) }] }
      : { movies: [{ title: item.Name, ...(item.ProductionYear ? { year: item.ProductionYear } : {}), ...(Object.keys(ids).length ? { ids } : {}) }] };
    const res = await fetch(`${TRAKT_API}/sync/watchlist`, {
      method: 'POST',
      headers: this.headers(),
      body: JSON.stringify(body),
      credentials: 'omit',
      redirect: 'error',
      cache: 'no-store',
      referrerPolicy: 'no-referrer'
    });
    if (!res.ok) throw new ApiError(`Trakt could not update your watchlist (${res.status}).`, res.status);
  }
}
