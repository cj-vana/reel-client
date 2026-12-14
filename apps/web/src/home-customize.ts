import { type LibraryChoices, type LibraryScope } from './library-query.ts';
import { type StorageLike } from './storage.ts';

export type BuiltinHomeRowId = 'continue' | 'upNext' | 'movies' | 'episodes' | 'series' | 'seerrTrending';

export interface HomeRowConfig {
  id: string;
  hidden?: boolean;
}

export interface PinnedSmartFilter {
  id: string;
  name: string;
  scope: LibraryScope;
  choices: LibraryChoices;
  query: string;
}

export const DEFAULT_HOME_ROWS: ReadonlyArray<{ id: BuiltinHomeRowId; label: string }> = [
  { id: 'continue', label: 'Continue watching' },
  { id: 'upNext', label: 'Up next' },
  { id: 'movies', label: 'Recently added movies' },
  { id: 'episodes', label: 'New episodes' },
  { id: 'series', label: 'Recently added series' }
];

export const SEERR_HOME_ROW: { id: BuiltinHomeRowId; label: string } = {
  id: 'seerrTrending',
  label: 'Trending on Seerr'
};

export const ALL_HOME_ROWS: ReadonlyArray<{ id: BuiltinHomeRowId; label: string }> = [
  ...DEFAULT_HOME_ROWS,
  SEERR_HOME_ROW
];

const HOME_LAYOUT_KEY = 'reel.home.layout.v1';
const PINNED_KEY = 'reel.pinned.filters.v1';
let pinSequence = 0;

export class HomeCustomizationStore {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  private readStoredAll(): HomeRowConfig[] {
    const defaults: HomeRowConfig[] = ALL_HOME_ROWS.map(row => ({ id: row.id, hidden: false }));
    try {
      const raw = this.storage.getItem(HOME_LAYOUT_KEY);
      if (!raw) return defaults;
      const parsed = JSON.parse(raw) as unknown;
      if (!Array.isArray(parsed)) return defaults;
      const validIds = new Set<string>(ALL_HOME_ROWS.map(r => r.id));
      const result: HomeRowConfig[] = [];
      const seen = new Set<string>();
      for (const entry of parsed) {
        if (!entry || typeof entry !== 'object') continue;
        const id = (entry as HomeRowConfig).id;
        if (typeof id !== 'string' || !validIds.has(id) || seen.has(id)) continue;
        seen.add(id);
        result.push({ id, hidden: Boolean((entry as HomeRowConfig).hidden) });
      }
      for (const row of defaults) if (!seen.has(row.id)) result.push(row);
      return result;
    } catch { return defaults; }
  }

  getRows(includeSeerr = false): HomeRowConfig[] {
    const all = this.readStoredAll();
    return includeSeerr ? all : all.filter(row => row.id !== SEERR_HOME_ROW.id);
  }

  saveRows(rows: HomeRowConfig[]): void {
    try { this.storage.setItem(HOME_LAYOUT_KEY, JSON.stringify(rows)); } catch { /* ignore */ }
  }

  moveRow(id: string, delta: -1 | 1, includeSeerr = false): HomeRowConfig[] {
    const visible = this.getRows(includeSeerr);
    const index = visible.findIndex(r => r.id === id);
    const target = index + delta;
    if (index < 0 || target < 0 || target >= visible.length) return visible;
    const all = this.readStoredAll();
    const fromAll = all.findIndex(r => r.id === visible[index].id);
    const toAll = all.findIndex(r => r.id === visible[target].id);
    if (fromAll < 0 || toAll < 0) return visible;
    const [moved] = all.splice(fromAll, 1);
    all.splice(toAll, 0, moved);
    this.saveRows(all);
    return this.getRows(includeSeerr);
  }

  toggleRow(id: string, includeSeerr = false): HomeRowConfig[] {
    const all = this.readStoredAll().map(r => r.id === id ? { ...r, hidden: !r.hidden } : r);
    this.saveRows(all);
    return this.getRows(includeSeerr);
  }

  resetRows(includeSeerr = false): HomeRowConfig[] {
    try { this.storage.removeItem(HOME_LAYOUT_KEY); } catch { /* ignore */ }
    return this.getRows(includeSeerr);
  }

  getPinned(accountId: string | undefined): PinnedSmartFilter[] {
    if (!accountId) return [];
    try {
      const raw = this.storage.getItem(`${PINNED_KEY}.${accountId}`);
      if (!raw) return [];
      const parsed = JSON.parse(raw) as unknown;
      if (!Array.isArray(parsed)) return [];
      return parsed.filter((item): item is PinnedSmartFilter => Boolean(
        item && typeof item === 'object'
        && typeof (item as PinnedSmartFilter).id === 'string'
        && typeof (item as PinnedSmartFilter).name === 'string'
        && (item as PinnedSmartFilter).scope && typeof (item as PinnedSmartFilter).scope === 'object'
        && (item as PinnedSmartFilter).choices && typeof (item as PinnedSmartFilter).choices === 'object'
      )).slice(0, 12);
    } catch { return []; }
  }

  pinFilter(accountId: string, filter: Omit<PinnedSmartFilter, 'id'>): PinnedSmartFilter {
    const list = this.getPinned(accountId);
    pinSequence += 1;
    const id = 'pin-' + Date.now().toString(36) + '-' + pinSequence.toString(36);
    const entry: PinnedSmartFilter = {
      id,
      name: filter.name.trim().slice(0, 60) || 'Pinned filter',
      scope: { ...filter.scope },
      choices: { ...filter.choices },
      query: filter.query.trim().slice(0, 120)
    };
    const next = list.filter(existing => existing.name.toLowerCase() !== entry.name.toLowerCase()).concat(entry).slice(0, 12);
    try { this.storage.setItem(`${PINNED_KEY}.${accountId}`, JSON.stringify(next)); } catch { /* ignore */ }
    return entry;
  }

  unpinFilter(accountId: string, id: string): void {
    const next = this.getPinned(accountId).filter(item => item.id !== id);
    try { this.storage.setItem(`${PINNED_KEY}.${accountId}`, JSON.stringify(next)); } catch { /* ignore */ }
  }

  forget(accountId: string): void {
    try { this.storage.removeItem(`${PINNED_KEY}.${accountId}`); } catch { /* ignore */ }
  }
}
