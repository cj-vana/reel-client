import test from 'node:test';
import assert from 'node:assert/strict';
import { resolveBestEndpoint, ServerEndpointStore } from '../src/server-endpoints.ts';
import { SeerrClient, seerrPosterUrl, SeerrStore } from '../src/seerr.ts';
import { currentEpgForChannel, parseM3U, parseXMLTV, parseXmltvTime } from '../src/iptv.ts';
import { ExternalSourceStore, parseWebDAVPropfind } from '../src/sources.ts';
import { buildTraktScrobblePayload, TraktClient } from '../src/trakt.ts';
import { HomeCustomizationStore } from '../src/home-customize.ts';
import { defaultLibraryChoices } from '../src/library-query.ts';
import { memoryStorage } from '../src/desktop.ts';

test('Dual Local LAN + Remote URL auto-switching prefers reachable LAN and falls back to remote', async () => {
  const storage = memoryStorage();
  const store = new ServerEndpointStore(storage);
  store.setLocal('acct1', 'http://jellyfin.local:8096/');
  assert.equal(store.getLocal('acct1'), 'http://jellyfin.local:8096');

  const hit = await resolveBestEndpoint({ id: 'acct1', server: 'https://media.example.com' }, store.getLocal('acct1'), {
    probe: async url => url === 'http://jellyfin.local:8096'
  });
  assert.deepEqual(hit, { server: 'http://jellyfin.local:8096', mode: 'local' });

  const miss = await resolveBestEndpoint({ id: 'acct1', server: 'https://media.example.com' }, store.getLocal('acct1'), {
    probe: async () => false
  });
  assert.deepEqual(miss, { server: 'https://media.example.com', mode: 'remote' });
});

test('Seerr client enforces preview write guard and validates TMDB poster paths', async () => {
  assert.equal(seerrPosterUrl('/abc123.jpg'), 'https://image.tmdb.org/t/p/w500/abc123.jpg');
  assert.equal(seerrPosterUrl('//evil.example/x.jpg'), undefined);
  assert.equal(seerrPosterUrl('/../etc/passwd'), undefined);

  const remotePreview = new SeerrClient('https://seerr.example.com', 'synthetic-api-key', true);
  assert.equal(remotePreview.protected, true);
  await assert.rejects(remotePreview.createRequest(123, 'movie'), /Protected preview/);
  await assert.rejects(remotePreview.cancelRequest(42), /Protected preview/);

  const store = new SeerrStore(memoryStorage());
  store.save('acct1', { server: 'https://seerr.example.com/', apiKey: 'synthetic-key' });
  assert.equal(store.get('acct1')?.server, 'https://seerr.example.com');
  store.remove('acct1');
  assert.equal(store.get('acct1'), undefined);
});

test('M3U IPTV and XMLTV EPG parsers extract channels, ignore unsafe URLs and match active EPG', () => {
  const m3u = [
    '#EXTM3U',
    '#EXTINF:-1 tvg-id="news.1" tvg-logo="https://img.example.com/n.png" group-title="News",World News HD',
    'https://stream.example.com/news.m3u8',
    '#EXTINF:-1 group-title="Bad",Unsafe',
    'javascript:alert(1)',
    '#EXTINF:-1 tvg-id="sports.1" group-title="Sports",Sports One',
    'http://iptv.local/sports.m3u8'
  ].join('\n');
  const channels = parseM3U(m3u);
  assert.equal(channels.length, 2);
  assert.equal(channels[0].name, 'World News HD');
  assert.equal(channels[0].tvgId, 'news.1');
  assert.equal(channels[0].group, 'News');
  assert.equal(channels[1].name, 'Sports One');

  const xmltv = `<tv>
    <programme channel="news.1" start="20261214150000 +0000" stop="20261214160000 +0000"><title>Afternoon Brief</title></programme>
    <programme channel="news.1" start="20261214160000 +0000" stop="20261214170000 +0000"><title>Evening Report</title></programme>
  </tv>`;
  const programs = parseXMLTV(xmltv);
  assert.equal(programs.length, 2);
  const now = parseXmltvTime('20261214153000 +0000')!;
  const guide = currentEpgForChannel(programs, 'news.1', now);
  assert.equal(guide.current?.title, 'Afternoon Brief');
  assert.equal(guide.next?.title, 'Evening Report');
  assert.equal(guide.progressPercent, 50);
});

test('WebDAV PROPFIND parser keeps same-origin media/folders only and rejects escapes', () => {
  const xml = `<?xml version="1.0"?>
  <d:multistatus xmlns:d="DAV:">
    <d:response><d:href>/media/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
    <d:response><d:href>/media/Movies/</d:href><d:propstat><d:prop><d:displayname>Movies</d:displayname><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
    <d:response><d:href>/media/film.mp4</d:href><d:propstat><d:prop><d:displayname>Film.mp4</d:displayname><d:getcontentlength>5000000</d:getcontentlength></d:prop></d:propstat></d:response>
    <d:response><d:href>/media/notes.txt</d:href><d:propstat><d:prop><d:displayname>notes.txt</d:displayname></d:prop></d:propstat></d:response>
    <d:response><d:href>https://evil.example/bad.mp4</d:href><d:propstat><d:prop><d:displayname>bad.mp4</d:displayname></d:prop></d:propstat></d:response>
  </d:multistatus>`;
  const entries = parseWebDAVPropfind(xml, 'https://dav.example.com/media/');
  assert.deepEqual(entries.map(e => [e.title, e.isFolder]), [['Movies', true], ['Film.mp4', false]]);

  const store = new ExternalSourceStore(memoryStorage());
  const saved = store.add({ kind: 'webdav', name: 'NAS', server: 'https://dav.example.com/media/' });
  assert.equal(store.list().length, 1);
  store.remove(saved.id);
  assert.equal(store.list().length, 0);
});

test('Trakt scrobbling strictly respects Private Viewing and Protected Preview guards', async () => {
  const payload = buildTraktScrobblePayload({ Id: 'm1', Name: 'Solaris', Type: 'Movie', ProductionYear: 1972, ProviderIds: { Imdb: 'tt0069293', Tmdb: '593' } }, 45.2);
  assert.deepEqual(payload, { movie: { title: 'Solaris', year: 1972, ids: { imdb: 'tt0069293', tmdb: 593 } }, progress: 45.2 });

  let calls = 0;
  const oldFetch = globalThis.fetch;
  globalThis.fetch = async () => { calls++; return new Response('{}', { status: 201 }); };
  try {
    const client = new TraktClient({ enabled: true, clientId: 'synthetic-client', accessToken: 'synthetic-token' });
    const movie = { Id: 'm1', Name: 'Solaris', Type: 'Movie' };
    assert.equal(await client.scrobble('start', movie, 10, { historyEnabled: false, previewProtected: false }), false);
    assert.equal(await client.scrobble('start', movie, 10, { historyEnabled: true, previewProtected: true }), false);
    assert.equal(calls, 0);
    assert.equal(await client.scrobble('start', movie, 10, { historyEnabled: true, previewProtected: false }), true);
    assert.equal(calls, 1);
  } finally { globalThis.fetch = oldFetch; }
});

test('Home customization persists row ordering, visibility, reset and pinned smart filters', () => {
  const store = new HomeCustomizationStore(memoryStorage());
  assert.deepEqual(store.getRows().map(r => r.id), ['continue', 'upNext', 'movies', 'episodes', 'series']);
  store.moveRow('series', -1);
  assert.deepEqual(store.getRows().map(r => r.id), ['continue', 'upNext', 'movies', 'series', 'episodes']);
  store.toggleRow('upNext');
  assert.equal(store.getRows().find(r => r.id === 'upNext')?.hidden, true);
  store.resetRows();
  assert.deepEqual(store.getRows().map(r => [r.id, Boolean(r.hidden)]), [['continue', false], ['upNext', false], ['movies', false], ['episodes', false], ['series', false]]);

  const pinned = store.pinFilter('acct1', {
    name: 'Unwatched Movies',
    scope: { kind: 'library', category: 'Movies', libraryId: '', parentId: '', parentType: '' },
    choices: { ...defaultLibraryChoices(), watchStatus: 'Unwatched' },
    query: ''
  });
  assert.equal(store.getPinned('acct1').length, 1);
  store.unpinFilter('acct1', pinned.id);
  assert.equal(store.getPinned('acct1').length, 0);
});
