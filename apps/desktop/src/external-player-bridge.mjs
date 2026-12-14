import { APP_URL } from './policy.mjs';
import { detectExternalPlayers, launchExternalPlayer, validExternalLaunchRequest } from './external-player.mjs';

export const EXTERNAL_PLAYER_CHANNEL = 'reel:external-player:v1';

/**
 * Hardened IPC bridge for launching allowlisted external players (MPV, VLC, IINA).
 * Accepts calls only from the window's own main frame at APP_URL.
 */
export function installExternalPlayerBridge(window, ipcMain, { allowServer = () => true, disableLaunch = false, platform = process.platform, isExecutable, spawnProcess } = {}) {
  const contents = window.webContents;
  const validSender = event => {
    try { return !window.isDestroyed() && !contents.isDestroyed() && event.sender === contents && event.senderFrame === contents.mainFrame && event.senderFrame.url === APP_URL; }
    catch { return false; }
  };
  const exact = (message, keys) => Object.keys(message).length === keys.length && keys.every(key => Object.hasOwn(message, key));

  const handle = async (event, message) => {
    if (!validSender(event) || !message || typeof message !== 'object' || Array.isArray(message)) return { ok: false, code: 'invalid' };
    if (message.operation === 'available' && exact(message, ['operation'])) {
      const players = await detectExternalPlayers({ platform, ...(isExecutable ? { isExecutable } : {}) });
      return { ok: true, players: players.map(entry => entry.id) };
    }
    if (message.operation === 'launch' && exact(message, ['operation', 'request']) && validExternalLaunchRequest(message.request)) {
      return launchExternalPlayer(message.request, {
        platform,
        allowServer,
        disableLaunch,
        ...(isExecutable ? { isExecutable } : {}),
        ...(spawnProcess ? { spawnProcess } : {})
      });
    }
    return { ok: false, code: 'invalid' };
  };

  ipcMain.handle(EXTERNAL_PLAYER_CHANNEL, (event, message) => handle(event, message).catch(() => ({ ok: false, code: 'io' })));
  window.once('closed', () => { ipcMain.removeHandler(EXTERNAL_PLAYER_CHANNEL); });
}
