import test from 'node:test';
import assert from 'node:assert/strict';
import { resolveBestEndpoint, ServerEndpointStore } from '../src/server-endpoints.ts';
import {
  SEERR_NETWORKS,
  SEERR_STUDIOS,
  seerrCanApproveOrDecline,
  seerrCanCreateIssues,
  seerrCanManageIssues,
  seerrCanManageRequests,
  seerrCanRequest4k,
  seerrCanRequestAdvanced,
  seerrCanRetry,
  seerrCertification,
  SeerrClient,
  seerrDownloadProgress,
  seerrIsAdmin,
  seerrOfficialTrailers,
  seerrPosterUrl,
  seerrPreferredJellyfinId,
  seerrReleaseCountdown,
  seerrRuntimeText,
  SeerrStore,
  seerrUnavailableSeasons,
  seerrYouTubeKey,
  seerrYouTubeWatchUrl
} from '../src/seerr.ts';
import { JellyfinAPI } from '../src/api.ts';
import { imdbId, tmdbId } from '../src/types.ts';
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

test('Seerr Studio helpers cover permissions, download progress, YouTube validation, countdown and metadata', async () => {
  const admin = { id: 1, permissions: 2 };
  const manager = { id: 2, permissions: 16 | 1_048_576 | 2_097_152 | 2048 };
  const basic = { id: 3, permissions: 32 };
  assert.equal(seerrIsAdmin(admin), true);
  assert.equal(seerrIsAdmin(manager), false);
  assert.equal(seerrCanManageRequests(manager), true);
  assert.equal(seerrCanCreateIssues(manager), true);
  assert.equal(seerrCanManageIssues(manager), false);
  assert.equal(seerrCanManageIssues(admin), true);
  assert.equal(seerrCanRequestAdvanced(manager), true);
  assert.equal(seerrCanRequest4k(manager, 'movie'), true);
  assert.equal(seerrCanRequest4k(basic, 'movie'), false);
  assert.equal(seerrCanApproveOrDecline(manager, { id: 10, status: 1 }), true);
  assert.equal(seerrCanApproveOrDecline(basic, { id: 10, status: 1 }), false);
  assert.equal(seerrCanRetry(manager, { id: 11, status: 4 }), true);
  assert.equal(seerrCanRetry(manager, { id: 11, status: 2 }), false);

  const dl = seerrDownloadProgress({ size: 10_000_000_000, sizeLeft: 3_200_000_000, timeLeft: '00:06:15', title: 'Test Movie' });
  assert.equal(dl.percent, 68);
  assert.equal(dl.remainingText, '3.2 GB left');
  assert.equal(dl.etaText, '6m left');
  assert.equal(dl.summary, '68% · 3.2 GB left · 6m left');

  const nowMs = Date.UTC(2026, 5, 1, 12, 0, 0);
  const etaDl = seerrDownloadProgress({ size: 2_000_000, sizeLeft: 1_000_000, estimatedCompletionTime: new Date(nowMs + 75 * 60_000).toISOString() }, nowMs);
  assert.equal(etaDl.etaText, '1h 15m left');

  assert.equal(seerrYouTubeKey({ key: 'dQw4w9WgXcQ' }), 'dQw4w9WgXcQ');
  assert.equal(seerrYouTubeKey({ url: 'https://www.youtube.com/watch?v=abcDEF123_-' }), 'abcDEF123_-');
  assert.equal(seerrYouTubeKey({ url: 'https://youtu.be/xyz987654' }), 'xyz987654');
  assert.equal(seerrYouTubeKey({ url: 'https://evil.example/watch?v=dQw4w9WgXcQ' }), undefined);
  assert.equal(seerrYouTubeKey({ key: '../bad' }), undefined);
  assert.equal(seerrYouTubeWatchUrl({ key: 'dQw4w9WgXcQ' }), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');

  const trailers = seerrOfficialTrailers({
    id: 1,
    relatedVideos: [
      { key: 'clip12345', type: 'Clip', name: 'Clip' },
      { key: 'trai12345', type: 'Trailer', name: 'Official Trailer' },
      { url: 'javascript:alert(1)', type: 'Trailer', name: 'Bad' },
      { key: 'teas12345', type: 'Teaser', name: 'Teaser' }
    ]
  });
  assert.deepEqual(trailers.map(t => t.ytKey), ['trai12345', 'teas12345', 'clip12345']);

  assert.equal(seerrReleaseCountdown({ id: 1, releaseDate: '2026-06-02' }, nowMs), 'Tomorrow');
  assert.equal(seerrReleaseCountdown({ id: 1, releaseDate: '2026-06-13' }, nowMs), 'In 12 days');
  assert.equal(seerrReleaseCountdown({ id: 1, releaseDate: '2027-05-10' }, nowMs), 'May 2027');
  assert.equal(seerrReleaseCountdown({ id: 1, releaseDate: '2025-01-01' }, nowMs), undefined);

  assert.equal(seerrCertification({ id: 1, releases: { results: [{ iso_3166_1: 'US', release_dates: [{ certification: 'PG-13' }] }] } }), 'PG-13');
  assert.equal(seerrCertification({ id: 2, contentRatings: { results: [{ iso_3166_1: 'US', rating: 'TV-MA' }] } }), 'TV-MA');
  assert.equal(seerrRuntimeText({ id: 1, runtime: 134 }), '2h 14m');
  assert.equal(seerrPreferredJellyfinId({ jellyfinMediaId: 'abc123def456' }), 'abc123def456');
  assert.equal(seerrPreferredJellyfinId({ jellyfinMediaId: '../escape' }), undefined);
  assert.equal(seerrPosterUrl('/bg.jpg', true), 'https://image.tmdb.org/t/p/w1280/bg.jpg');
  assert.ok(SEERR_NETWORKS.length >= 6 && SEERR_STUDIOS.length >= 6);

  const unavail = seerrUnavailableSeasons({
    id: 99,
    mediaInfo: {
      seasons: [{ seasonNumber: 1, status: 5 }],
      requests: [{ id: 1, status: 1, is4k: false, seasons: [{ seasonNumber: 2 }] }]
    }
  }, false);
  assert.deepEqual([...unavail].sort(), [1, 2]);
});

test('SeerrClient endpoints send expected paths, payloads, and preview write guards', async () => {
  const remotePreview = new SeerrClient('https://seerr.example.com', 'synthetic-key', true);
  await assert.rejects(remotePreview.loginLocal('a@example.com', 'pw'), /Protected preview/);
  await assert.rejects(remotePreview.approveRequest(5), /Protected preview/);
  await assert.rejects(remotePreview.declineRequest(5), /Protected preview/);
  await assert.rejects(remotePreview.retryRequest(5), /Protected preview/);
  await assert.rejects(remotePreview.createIssue({ mediaId: 9, issueType: 1, message: 'Bad video' }), /Protected preview/);
  await assert.rejects(remotePreview.commentIssue(9, 'Checking'), /Protected preview/);
  await assert.rejects(remotePreview.setIssueResolved(9, true), /Protected preview/);

  const seen: Array<{ url: string; method: string; body?: string }> = [];
  const oldFetch = globalThis.fetch;
  globalThis.fetch = async (input, init) => {
    const url = String(input);
    const method = init?.method ?? 'GET';
    seen.push({ url, method, body: typeof init?.body === 'string' ? init.body : undefined });
    if (url.includes('/discover/genreslider/')) return new Response(JSON.stringify([{ id: 28, name: 'Action', backdrops: ['/a.jpg'] }]), { status: 200 });
    if (url.includes('/ratingscombined')) return new Response(JSON.stringify({ rt: { criticsScore: 91 }, imdb: { criticsScore: 8.3 } }), { status: 200 });
    if (url.includes('/tv/42/ratings')) return new Response(JSON.stringify({ criticsScore: 88 }), { status: 200 });
    if (url.includes('/service/radarr/1')) return new Response(JSON.stringify({ profiles: [{ id: 4, name: 'HD-1080p' }], rootFolders: [{ path: '/movies' }] }), { status: 200 });
    if (url.includes('/service/radarr')) return new Response(JSON.stringify([{ id: 1, name: 'Radarr', isDefault: true }]), { status: 200 });
    if (url.includes('/collection/10')) return new Response(JSON.stringify({ id: 10, name: 'Trilogy', parts: [{ id: 100, title: 'Part 1' }] }), { status: 200 });
    if (url.includes('/person/7/combined_credits')) return new Response(JSON.stringify({ cast: [{ id: 100, mediaType: 'movie', title: 'Film' }], crew: [] }), { status: 200 });
    if (url.includes('/person/7')) return new Response(JSON.stringify({ id: 7, name: 'Actor' }), { status: 200 });
    if (url.includes('/request/count')) return new Response(JSON.stringify({ pending: 3, total: 9 }), { status: 200 });
    if (url.includes('/api/v1/issue')) return new Response(JSON.stringify({ id: 77, issueType: 2, status: 1, pageInfo: { results: 0 }, results: [] }), { status: 200 });
    return new Response(JSON.stringify({ page: 1, totalPages: 1, results: [{ id: 55, title: 'Solaris' }], id: 55, status: 1 }), { status: 200 });
  };
  try {
    const client = new SeerrClient('http://127.0.0.1:5055', 'synthetic-key', true);
    assert.equal(client.protected, false);
    const movies = await client.discoverMovies(1, { genreId: 28, minRating: 7.5, sortBy: 'vote_average.desc' });
    assert.equal(movies.results[0].mediaType, 'movie');
    assert.ok(seen.at(-1)!.url.includes('genre=28') && seen.at(-1)!.url.includes('voteAverageGte=7.5') && seen.at(-1)!.url.includes('sortBy=vote_average.desc'));

    await client.discoverUpcomingMovies(1);
    await client.discoverTV(1, { sortBy: 'primary_release_date.desc' });
    assert.ok(seen.at(-1)!.url.includes('sortBy=first_air_date.desc'));
    await client.discoverUpcomingTV(1);
    await client.discoverWatchlist(1);
    const sliders = await client.genreSliders('movie');
    assert.equal(sliders[0].name, 'Action');
    await client.discoverByGenre('tv', 18, 2);
    await client.discoverByStudio(41077, 1);
    await client.discoverByNetwork(2552, 1);
    const movieRatings = await client.ratings(55, 'movie');
    assert.equal(movieRatings.imdb?.criticsScore, 8.3);
    const tvRatings = await client.ratings(42, 'tv');
    assert.equal(tvRatings.rt?.criticsScore, 88);
    await client.recommendations(55, 'movie');
    await client.similar(55, 'movie');
    const col = await client.collection(10);
    assert.equal(col.parts?.[0].mediaType, 'movie');
    assert.equal((await client.person(7)).name, 'Actor');
    assert.equal((await client.personCredits(7)).cast?.length, 1);
    assert.equal((await client.requestCount()).pending, 3);
    await client.createRequest(55, 'movie', { is4k: true, serverId: 1, profileId: 4, rootFolder: '/movies', tags: [2] });
    assert.ok(seen.at(-1)!.body?.includes('"profileId":4'));
    await client.approveRequest(8);
    assert.ok(seen.at(-1)!.url.endsWith('/api/v1/request/8/approve'));
    await client.declineRequest(8);
    await client.retryRequest(8);
    await client.serviceServers('movie');
    await client.serviceDetail('movie', 1);
    await client.createIssue({ mediaId: 9, issueType: 2, message: 'Audio out of sync', problemSeason: 1, problemEpisode: 2 });
    assert.ok(seen.at(-1)!.body?.includes('"problemEpisode":2'));
    await client.commentIssue(77, 'Looking into it');
    await client.setIssueResolved(77, true);
    assert.ok(seen.at(-1)!.url.endsWith('/api/v1/issue/77/resolved'));
  } finally {
    globalThis.fetch = oldFetch;
  }
});

test('JellyfinAPI ProviderIds bridge extracts TMDB/IMDb IDs and resolves Seerr media', async () => {
  assert.equal(tmdbId({ Id: '1', Name: 'Film', ProviderIds: { Tmdb: '593', Imdb: 'tt0069293' } }), 593);
  assert.equal(imdbId({ Id: '1', Name: 'Film', ProviderIds: { Imdb: 'tt0069293' } }), 'tt0069293');
  assert.equal(tmdbId({ Id: '1', Name: 'Bad', ProviderIds: { Tmdb: 'not-a-number' } }), undefined);

  const urls: string[] = [];
  const oldFetch = globalThis.fetch;
  globalThis.fetch = async input => {
    const url = String(input);
    urls.push(url);
    if (url.includes('anyProviderIdEquals=tmdb.593')) {
      return new Response(JSON.stringify({ Items: [{ Id: 'jf-solaris', Name: 'Solaris', Type: 'Movie' }] }), { status: 200 });
    }
    return new Response(JSON.stringify({ Id: 'jf-direct', Name: 'Direct Hit', Type: 'Movie' }), { status: 200 });
  };
  try {
    const api = new JellyfinAPI({ id: 'a', server: 'http://127.0.0.1:8096', token: 'tok', userId: 'u1', name: 'Alex', serverName: 'Home', remember: false }, 'http://127.0.0.1:8096', 'dev1', false);
    const byTmdb = await api.findByTmdb(593, 'movie');
    assert.equal(byTmdb?.Id, 'jf-solaris');
    assert.ok(urls.some(u => u.includes('anyProviderIdEquals=tmdb.593') && u.includes('includeItemTypes=Movie')));
    const direct = await api.resolveSeerrMedia({ jellyfinMediaId: 'jf-direct' }, 593, 'movie');
    assert.equal(direct?.Id, 'jf-direct');
  } finally {
    globalThis.fetch = oldFetch;
  }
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

  // Optional Seerr Trending shelf is hidden when Seerr is off and reorderable/toggleable when connected.
  assert.deepEqual(store.getRows(true).map(r => r.id), ['continue', 'upNext', 'movies', 'episodes', 'series', 'seerrTrending']);
  store.moveRow('seerrTrending', -1, true);
  assert.deepEqual(store.getRows(true).map(r => r.id), ['continue', 'upNext', 'movies', 'episodes', 'seerrTrending', 'series']);
  store.toggleRow('seerrTrending', true);
  assert.equal(store.getRows(true).find(r => r.id === 'seerrTrending')?.hidden, true);
  assert.deepEqual(store.getRows(false).map(r => r.id), ['continue', 'upNext', 'movies', 'episodes', 'series']);
});
