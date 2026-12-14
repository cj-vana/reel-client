import { test } from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { APP_URL } from '../src/policy.mjs';
import { ALLOWED_PLAYERS, buildPlayerArgs, detectExternalPlayers, launchExternalPlayer, validExternalLaunchRequest } from '../src/external-player.mjs';
import { EXTERNAL_PLAYER_CHANNEL, installExternalPlayerBridge } from '../src/external-player-bridge.mjs';

const server = 'https://media.example.test/jellyfin';
const validReq = (extra = {}) => ({
  player: 'mpv',
  server,
  url: server + '/Videos/movie-1/stream?static=true',
  title: 'Example Film',
  ...extra
});

test('external player validation enforces strict player allowlist and same-origin subpath URLs', () => {
  assert.deepEqual(ALLOWED_PLAYERS, ['mpv', 'vlc', 'iina']);
  assert.equal(validExternalLaunchRequest(validReq()), true);
  for (const bad of [
    { player: 'bash' },
    { player: '/usr/bin/mpv' },
    { url: 'https://evil.example/stream.mp4' },
    { url: 'https://media.example.test/outside/stream.mp4' },
    { url: 'file:///etc/passwd' },
    { url: 'javascript:alert(1)' },
    { url: server + '/Videos/a b.mp4' },
    { url: server + '/Videos/a\nb.mp4' },
    { server: 'file:///tmp' },
    { title: 'bad\ntitle' }
  ]) {
    assert.equal(validExternalLaunchRequest(validReq(bad)), false, JSON.stringify(bad));
  }
  assert.equal(validExternalLaunchRequest({ ...validReq(), extra: true }), false);
});

test('external player arguments use fixed flags, strip leading dashes from titles, and place -- before URL', () => {
  const args = buildPlayerArgs('mpv', validReq().url, '--evil-flag');
  assert.deepEqual(args, ['--force-media-title=evil-flag', '--', validReq().url]);
  assert.deepEqual(buildPlayerArgs('vlc', validReq().url, 'My Film'), ['--meta-title=My Film', '--', validReq().url]);
  assert.deepEqual(buildPlayerArgs('iina', validReq().url, 'My Film'), ['--mpv-force-media-title=My Film', '--', validReq().url]);
});

test('launch spawns only installed allowlisted binaries with shell off and respects QA disableLaunch', async () => {
  const spawned = [];
  const isExecutable = async path => path === '/opt/homebrew/bin/mpv';
  const detected = await detectExternalPlayers({ platform: 'darwin', isExecutable });
  assert.deepEqual(detected, [{ id: 'mpv', binary: '/opt/homebrew/bin/mpv' }]);

  const ok = await launchExternalPlayer(validReq(), {
    platform: 'darwin',
    isExecutable,
    spawnProcess: (binary, args) => { spawned.push({ binary, args }); }
  });
  assert.deepEqual(ok, { ok: true, player: 'mpv' });
  assert.equal(spawned.length, 1);
  assert.equal(spawned[0].binary, '/opt/homebrew/bin/mpv');
  assert.equal(spawned[0].args.at(-2), '--');

  const missing = await launchExternalPlayer(validReq({ player: 'vlc' }), { platform: 'darwin', isExecutable });
  assert.deepEqual(missing, { ok: false, code: 'unavailable' });

  const blocked = await launchExternalPlayer(validReq(), { platform: 'darwin', isExecutable, allowServer: () => false });
  assert.deepEqual(blocked, { ok: false, code: 'invalid' });

  const qaSilent = await launchExternalPlayer(validReq(), {
    platform: 'darwin',
    isExecutable,
    disableLaunch: true,
    spawnProcess: () => { throw new Error('must not spawn in QA'); }
  });
  assert.deepEqual(qaSilent, { ok: true, player: 'mpv' });
});

test('external player IPC bridge accepts only owned APP_URL main frame requests', async () => {
  const window = new EventEmitter(), contents = new EventEmitter(), handlers = new Map();
  window.webContents = contents; window.isDestroyed = () => false; contents.isDestroyed = () => false;
  contents.mainFrame = { url: APP_URL };
  const ipc = { handle: (ch, fn) => handlers.set(ch, fn), removeHandler: ch => handlers.delete(ch) };
  installExternalPlayerBridge(window, ipc, {
    platform: 'darwin',
    isExecutable: async path => path === '/Applications/VLC.app/Contents/MacOS/VLC',
    disableLaunch: true
  });
  const invoke = (msg, event = { sender: contents, senderFrame: contents.mainFrame }) => handlers.get(EXTERNAL_PLAYER_CHANNEL)(event, msg);
  assert.deepEqual(await invoke({ operation: 'available' }), { ok: true, players: ['vlc'] });
  assert.deepEqual(await invoke({ operation: 'launch', request: validReq({ player: 'vlc' }) }), { ok: true, player: 'vlc' });
  assert.deepEqual(await invoke({ operation: 'available' }, { sender: contents, senderFrame: { url: 'https://foreign.invalid/' } }), { ok: false, code: 'invalid' });
  assert.deepEqual(await invoke({ operation: 'exec', cmd: 'id' }), { ok: false, code: 'invalid' });
  window.emit('closed');
  assert.equal(handlers.has(EXTERNAL_PLAYER_CHANNEL), false);
});
