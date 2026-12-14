import test from 'node:test';
import assert from 'node:assert/strict';
import { chapterAtTime, formatScrubDelta, pickTrickplaySpec, timelineMarkerGeometry, trickplayTileForTime } from '../src/player-trickplay.ts';
import { clampSubtitleOffset, DEFAULT_SUBTITLE_STYLE, formatSubtitleOffset, loadSubtitleStyle, saveSubtitleStyle, SubtitleTimingController } from '../src/player-subtitles.ts';
import { ABLoopController, formatStatsRows, frameStepSeconds, ShowIntroMemory } from '../src/player-pro.ts';
import { pickNextUnwatchedEpisodes, type OfflineEntry } from '../src/desktop-offline.ts';
import { memoryStorage } from '../src/desktop.ts';
import { TICKS, type MediaItem } from '../src/types.ts';

test('Trickplay spec selection and tile math compute exact sheet index and crop coordinates', () => {
  const item: MediaItem = {
    Id: 'm1', Name: 'Film',
    Trickplay: {
      src1: {
        '160': { Width: 160, Height: 90, TileWidth: 10, TileHeight: 10, ThumbnailCount: 250, Interval: 10000 },
        '320': { Width: 320, Height: 180, TileWidth: 5, TileHeight: 5, ThumbnailCount: 250, Interval: 10000 }
      }
    }
  };
  const spec = pickTrickplaySpec(item, 'src1');
  assert.ok(spec);
  assert.equal(spec.width, 320);
  const first = trickplayTileForTime(spec, 0);
  assert.deepEqual({ sheet: first.sheetIndex, col: first.col, row: first.row, x: first.x, y: first.y }, { sheet: 0, col: 0, row: 0, x: 0, y: 0 });
  // Tile 27 => sheet 1 (25 tiles per sheet), offset 2 => col 2, row 0
  const later = trickplayTileForTime(spec, 275);
  assert.equal(later.sheetIndex, 1);
  assert.equal(later.col, 2);
  assert.equal(later.row, 0);
  assert.equal(later.x, 640);
  assert.equal(later.y, 0);
});

test('chapterAtTime, formatScrubDelta and timelineMarkerGeometry handle chapters, intro, credits and A-B loop', () => {
  const chapters = [
    { Name: 'Opening', StartPositionTicks: 0 },
    { Name: 'Act One', StartPositionTicks: 60 * TICKS },
    { Name: 'Finale', StartPositionTicks: 180 * TICKS }
  ];
  assert.equal(chapterAtTime(chapters, 12), 'Opening');
  assert.equal(chapterAtTime(chapters, 75), 'Act One');
  assert.equal(chapterAtTime(chapters, 200), 'Finale');
  assert.equal(formatScrubDelta(75), '+1:15');
  assert.equal(formatScrubDelta(-35), '-0:35');
  assert.equal(formatScrubDelta(0.1), '+0:00');

  const geom = timelineMarkerGeometry(200, { intro: { start: 10, end: 30 }, credits: 180 }, chapters, { a: 50, b: 100 });
  assert.deepEqual(geom.segments.map(s => s.kind), ['intro', 'credits', 'loop']);
  assert.equal(geom.segments[0].leftPercent, 5);
  assert.equal(geom.segments[0].widthPercent, 10);
  assert.equal(geom.ticks.length, 2);
  assert.equal(geom.ticks[0].name, 'Act One');
});

test('Subtitle timing offset shifts cues without drift and subtitle style persists safely', () => {
  assert.equal(clampSubtitleOffset(25), 10);
  assert.equal(clampSubtitleOffset(-25), -10);
  assert.equal(formatSubtitleOffset(0.3), '+0.3s');
  assert.equal(formatSubtitleOffset(-0.2), '-0.2s');
  assert.equal(formatSubtitleOffset(0), '0.0s');

  const cue = { startTime: 5.0, endTime: 7.5, text: 'Hello' };
  const track = { kind: 'subtitles', mode: 'showing', cues: [cue], activeCues: [cue] };
  const timing = new SubtitleTimingController();
  timing.syncTrack(track);
  timing.nudge(0.1);
  timing.nudge(0.1);
  timing.nudge(0.1);
  assert.equal(cue.startTime, 5.3);
  assert.equal(cue.endTime, 7.8);
  timing.reset();
  assert.equal(cue.startTime, 5.0);
  assert.equal(cue.endTime, 7.5);

  const store = memoryStorage();
  assert.deepEqual(loadSubtitleStyle(store), DEFAULT_SUBTITLE_STYLE);
  saveSubtitleStyle(store, { size: 'large', bgOpacity: 0.9, color: '#ffe97d', position: 'raised' });
  assert.deepEqual(loadSubtitleStyle(store), { size: 'large', bgOpacity: 0.9, color: '#ffe97d', position: 'raised' });
});

test('A-B loop, per-show intro skip memory, frame stepping and Stats HUD rows', () => {
  const loop = new ABLoopController();
  assert.equal(loop.active, false);
  loop.setA(12);
  assert.equal(loop.setB(12.1), false);
  assert.equal(loop.setB(24), true);
  assert.equal(loop.active, true);
  assert.equal(loop.check(18), undefined);
  assert.equal(loop.check(24.1), 12);
  loop.clear();
  assert.equal(loop.active, false);

  const storage = memoryStorage();
  const introMem = new ShowIntroMemory(storage);
  assert.equal(introMem.effectiveAutoSkip(false, 'acct1', 'series1'), false);
  introMem.set('acct1', 'series1', 'always');
  assert.equal(introMem.effectiveAutoSkip(false, 'acct1', 'series1'), true);
  introMem.set('acct1', 'series1', 'never');
  assert.equal(introMem.effectiveAutoSkip(true, 'acct1', 'series1'), false);
  introMem.forget('acct1');
  assert.equal(introMem.effectiveAutoSkip(true, 'acct1', 'series1'), true);

  assert.ok(Math.abs(frameStepSeconds({ Id: '1', Name: 'A', MediaSources: [{ Id: 's', MediaStreams: [{ Index: 0, Type: 'Video', RealFrameRate: 60 }] }] }) - 1 / 60) < 1e-6);
  assert.ok(Math.abs(frameStepSeconds(undefined) - 1 / 24) < 1e-6);

  const rows = formatStatsRows({
    method: 'DirectPlay', videoWidth: 3840, videoHeight: 2160, hdrRange: 'HDR10',
    bufferAhead: 12.4, droppedFrames: 2, totalFrames: 1200, bitrate: 24_500_000,
    videoCodec: 'HEVC', audioCodec: 'EAC3', audioChannels: 6, container: 'MKV',
    playbackRate: 1.25, subtitleOffset: '+0.2s', dialogueMode: 'night', abLoop: '0:12 to 0:24'
  });
  assert.ok(rows.some(r => r.label === 'Resolution' && r.value === '3840x2160 HDR10'));
  assert.ok(rows.some(r => r.label === 'Audio' && r.value === 'Night mode'));
});

test('pickNextUnwatchedEpisodes selects up to 3 next unwatched episodes skipping already downloaded ones', () => {
  const makeEp = (id: string, played: boolean): MediaItem => ({
    Id: id, Name: id, Type: 'Episode', UserData: { Played: played }, MediaSources: [{ Id: id + '-src' }]
  });
  const eps = [makeEp('e1', true), makeEp('e2', false), makeEp('e3', false), makeEp('e4', false), makeEp('e5', false), makeEp('e6', false)];
  const existing: OfflineEntry[] = [
    { id: 'd1', itemId: 'e2', title: 'S', subtitle: 'E2', runtime: 100, size: 'standard', state: 'complete', progress: 1, bytes: 1000, position: 0, error: null, art: false, createdAt: 1 },
    { id: 'd2', itemId: 'e4', title: 'S', subtitle: 'E4', runtime: 100, size: 'standard', state: 'failed', progress: 0, bytes: 0, position: 0, error: 'err', art: false, createdAt: 2 }
  ];
  const picked = pickNextUnwatchedEpisodes(eps, existing, 3);
  assert.deepEqual(picked.map(e => e.Id), ['e3', 'e4', 'e5']);
});
