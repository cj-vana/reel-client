import { spawn } from 'node:child_process';
import { access, constants } from 'node:fs/promises';
import { serverRoot } from './offline.mjs';

export const ALLOWED_PLAYERS = Object.freeze(['mpv', 'vlc', 'iina']);

const PLATFORM_BINARIES = Object.freeze({
  darwin: Object.freeze({
    iina: Object.freeze(['/Applications/IINA.app/Contents/MacOS/iina-cli']),
    vlc: Object.freeze(['/Applications/VLC.app/Contents/MacOS/VLC']),
    mpv: Object.freeze(['/opt/homebrew/bin/mpv', '/usr/local/bin/mpv', '/Applications/mpv.app/Contents/MacOS/mpv'])
  }),
  linux: Object.freeze({
    mpv: Object.freeze(['/usr/bin/mpv', '/usr/local/bin/mpv']),
    vlc: Object.freeze(['/usr/bin/vlc', '/usr/local/bin/vlc']),
    iina: Object.freeze([])
  }),
  win32: Object.freeze({
    vlc: Object.freeze(['C:\\Program Files\\VideoLAN\\VLC\\vlc.exe', 'C:\\Program Files (x86)\\VideoLAN\\VLC\\vlc.exe']),
    mpv: Object.freeze(['C:\\Program Files\\mpv\\mpv.exe']),
    iina: Object.freeze([])
  })
});

const CONTROL_CHARS = /[\x00-\x1f\x7f]/;
const CONTROL_CHARS_GLOBAL = /[\x00-\x1f\x7f]/g;

/** Validates an external player launch payload strictly before touching the OS. */
export function validExternalLaunchRequest(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const keys = ['player', 'url', 'server', 'title'];
  if (Object.keys(value).length !== keys.length || !keys.every(key => Object.hasOwn(value, key))) return false;
  if (!ALLOWED_PLAYERS.includes(value.player)) return false;
  if (typeof value.title !== 'string' || value.title.length > 300 || CONTROL_CHARS.test(value.title)) return false;
  if (typeof value.url !== 'string' || value.url.length === 0 || value.url.length > 4096 || CONTROL_CHARS.test(value.url) || /\s/.test(value.url)) return false;
  const root = serverRoot(value.server);
  if (!root) return false;
  let streamUrl, rootUrl;
  try {
    streamUrl = new URL(value.url);
    rootUrl = new URL(root);
  } catch { return false; }
  if (!['http:', 'https:'].includes(streamUrl.protocol) || streamUrl.username || streamUrl.password) return false;
  if (streamUrl.origin !== rootUrl.origin) return false;
  const rootPath = rootUrl.pathname.replace(/\/+$/, '');
  if (rootPath && streamUrl.pathname !== rootPath && !streamUrl.pathname.startsWith(rootPath + '/')) return false;
  return true;
}

/** Builds fixed argv elements with `--` separator and sanitized title so flags cannot be injected. */
export function buildPlayerArgs(player, url, title = '') {
  const cleanTitle = String(title ?? '').replace(CONTROL_CHARS_GLOBAL, '').replace(/^-+/, '').trim().slice(0, 200);
  if (player === 'mpv') {
    return [...(cleanTitle ? [`--force-media-title=${cleanTitle}`] : []), '--', url];
  }
  if (player === 'iina') {
    return [...(cleanTitle ? [`--mpv-force-media-title=${cleanTitle}`] : []), '--', url];
  }
  if (player === 'vlc') {
    return [...(cleanTitle ? [`--meta-title=${cleanTitle}`] : []), '--', url];
  }
  throw new Error('Unsupported player');
}

async function defaultIsExecutable(binaryPath) {
  try {
    await access(binaryPath, process.platform === 'win32' ? constants.F_OK : constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

/** Finds installed allowlisted player binaries on this operating system. */
export async function detectExternalPlayers({ platform = process.platform, isExecutable = defaultIsExecutable } = {}) {
  const table = PLATFORM_BINARIES[platform] ?? {};
  const found = [];
  for (const player of ALLOWED_PLAYERS) {
    const candidates = table[player] ?? [];
    for (const candidate of candidates) {
      if (await isExecutable(candidate)) {
        found.push({ id: player, binary: candidate });
        break;
      }
    }
  }
  return found;
}

/**
 * Safely spawns an allowlisted external player without a shell.
 * Validates the request, server allowlist, and binary existence before calling `spawn`.
 */
export async function launchExternalPlayer(request, {
  platform = process.platform,
  isExecutable = defaultIsExecutable,
  allowServer = () => true,
  spawnProcess = (binary, args) => {
    const child = spawn(binary, args, { shell: false, detached: true, stdio: 'ignore' });
    child.unref();
    return child;
  },
  disableLaunch = false
} = {}) {
  if (!validExternalLaunchRequest(request)) return { ok: false, code: 'invalid' };
  if (!allowServer(request.server)) return { ok: false, code: 'invalid' };
  const installed = await detectExternalPlayers({ platform, isExecutable });
  const chosen = installed.find(entry => entry.id === request.player);
  if (!chosen) return { ok: false, code: 'unavailable' };
  const args = buildPlayerArgs(request.player, request.url, request.title);
  if (!disableLaunch) {
    try { spawnProcess(chosen.binary, args); }
    catch { return { ok: false, code: 'io' }; }
  }
  return { ok: true, player: chosen.id };
}
