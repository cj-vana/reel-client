import { isLoopback, normalizeServer } from './api.ts';
import { type StorageLike } from './storage.ts';
import { type Account } from './types.ts';

const LAN_KEY = 'reel.server.lan.v1';

/**
 * Dual Local LAN + Remote URL Auto-Switching per saved server connection.
 * Stored separately from credential snapshots so existing encrypted vaults
 * and connection recovery invariants stay completely untouched.
 */
export class ServerEndpointStore {
  private readonly storage: StorageLike;
  constructor(storage: StorageLike) { this.storage = storage; }

  private readAll(): Record<string, string> {
    try {
      const raw = this.storage.getItem(LAN_KEY);
      if (!raw) return {};
      const parsed = JSON.parse(raw) as Record<string, unknown>;
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
      const clean: Record<string, string> = {};
      for (const [id, url] of Object.entries(parsed)) {
        if (typeof url === 'string' && url) {
          try { clean[id] = normalizeServer(url); } catch { /* ignore invalid entry */ }
        }
      }
      return clean;
    } catch { return {}; }
  }

  private writeAll(map: Record<string, string>): void {
    try {
      this.storage.setItem(LAN_KEY, JSON.stringify(map));
    } catch { /* Non-critical preference. */ }
  }

  getLocal(accountId: string | undefined): string | undefined {
    if (!accountId) return undefined;
    return this.readAll()[accountId];
  }

  setLocal(accountId: string, localUrl: string): string | undefined {
    const trimmed = localUrl.trim();
    const map = this.readAll();
    if (!trimmed) {
      delete map[accountId];
      this.writeAll(map);
      return undefined;
    }
    const normalized = normalizeServer(trimmed);
    map[accountId] = normalized;
    this.writeAll(map);
    return normalized;
  }

  forget(accountId: string): void {
    const map = this.readAll();
    if (Object.prototype.hasOwnProperty.call(map, accountId)) {
      delete map[accountId];
      this.writeAll(map);
    }
  }
}

export interface EndpointResolution {
  server: string;
  mode: 'local' | 'remote';
}

/**
 * Probes the configured local LAN address first with a short timeout; if reachable,
 * switches transparently to LAN, otherwise falls back to the primary remote server URL.
 */
export async function resolveBestEndpoint(
  account: Pick<Account, 'id' | 'server'>,
  localUrl: string | undefined,
  options: { timeoutMs?: number; probe?: (url: string, signal: AbortSignal) => Promise<boolean>; signal?: AbortSignal } = {}
): Promise<EndpointResolution> {
  const remote = normalizeServer(account.server);
  if (!localUrl) return { server: remote, mode: isLocalAddress(remote) ? 'local' : 'remote' };
  let local: string;
  try { local = normalizeServer(localUrl); } catch { return { server: remote, mode: 'remote' }; }
  if (local === remote) return { server: remote, mode: isLocalAddress(remote) ? 'local' : 'remote' };

  const timeoutMs = options.timeoutMs ?? 1200;
  const controller = new AbortController();
  const onAbort = () => controller.abort();
  options.signal?.addEventListener('abort', onAbort, { once: true });
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const probe = options.probe ?? (async (url: string, signal: AbortSignal) => {
    const res = await fetch(`${url}/System/Info/Public`, {
      method: 'GET',
      redirect: 'error',
      credentials: 'omit',
      cache: 'no-store',
      referrerPolicy: 'no-referrer',
      signal
    });
    return res.ok;
  });

  try {
    const reachable = await probe(local, controller.signal);
    if (reachable && !options.signal?.aborted) return { server: local, mode: 'local' };
  } catch {
    // LAN unreachable; fall back cleanly to remote.
  } finally {
    clearTimeout(timer);
    options.signal?.removeEventListener('abort', onAbort);
  }
  return { server: remote, mode: 'remote' };
}

export function isLocalAddress(serverUrl: string): boolean {
  try {
    const host = new URL(serverUrl).hostname.toLowerCase();
    if (isLoopback(host) || host.endsWith('.local') || host.endsWith('.ts.net')) return true;
    const parts = host.split('.');
    if (parts.length !== 4 || !parts.every(p => /^\d{1,3}$/.test(p))) return false;
    const [a, b] = parts.map(Number);
    return a === 10 || a === 127 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31) || (a === 100 && b >= 64 && b <= 127);
  } catch { return false; }
}
