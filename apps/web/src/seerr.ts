import { ApiError, isLoopback, normalizeServer, scopedURL } from './api.ts';
import { type StorageLike } from './storage.ts';

export type SeerrMediaKind = 'movie' | 'tv';

export interface SeerrUser {
  id: number;
  username?: string;
  jellyfinUsername?: string;
  displayName?: string;
  email?: string;
  avatar?: string;
  permissions?: number;
}

export interface SeerrSeason {
  seasonNumber: number;
  name?: string;
  overview?: string;
  airDate?: string;
  posterPath?: string;
  episodeCount?: number;
  status?: number;
  status4k?: number;
}

export interface SeerrDownloadEpisode {
  seasonNumber?: number;
  episodeNumber?: number;
  title?: string;
}

export interface SeerrDownloadStatus {
  externalId?: number;
  title?: string;
  status?: string;
  trackedDownloadStatus?: string;
  size?: number;
  sizeLeft?: number;
  estimatedCompletionTime?: string;
  timeLeft?: string;
  episode?: SeerrDownloadEpisode;
}

export interface SeerrDownloadProgress {
  percent?: number;
  remainingText?: string;
  etaText?: string;
  summary: string;
}

export type SeerrIssueType = 1 | 2 | 3 | 4;

export const SEERR_ISSUE_TYPE_LABELS: Record<SeerrIssueType, string> = {
  1: 'Video',
  2: 'Audio',
  3: 'Subtitles',
  4: 'Other'
};

export interface SeerrIssueComment {
  id: number;
  message: string;
  user?: SeerrUser;
  createdAt?: string;
}

export interface SeerrIssue {
  id: number;
  issueType: number;
  status: number;
  problemSeason?: number;
  problemEpisode?: number;
  createdAt?: string;
  updatedAt?: string;
  createdBy?: SeerrUser;
  modifiedBy?: SeerrUser;
  media?: SeerrMediaInfo;
  comments?: SeerrIssueComment[];
}

export interface SeerrIssueResults {
  pageInfo: { results: number; pages?: number };
  results: SeerrIssue[];
}

export interface SeerrMediaInfo {
  id?: number;
  tmdbId?: number;
  tvdbId?: number;
  imdbId?: string;
  mediaType?: SeerrMediaKind;
  status?: number;
  status4k?: number;
  jellyfinMediaId?: string;
  jellyfinMediaId4k?: string;
  requests?: SeerrRequest[];
  seasons?: SeerrSeason[];
  downloadStatus?: SeerrDownloadStatus[];
  downloadStatus4k?: SeerrDownloadStatus[];
  issues?: SeerrIssue[];
}

export interface SeerrRequest {
  id: number;
  status: number;
  type?: SeerrMediaKind;
  is4k?: boolean;
  media?: SeerrMediaInfo;
  requestedBy?: SeerrUser;
  modifiedBy?: SeerrUser;
  seasons?: SeerrSeason[];
  createdAt?: string;
  updatedAt?: string;
  serverId?: number;
  profileId?: number;
  rootFolder?: string;
}

export interface SeerrRequestResults {
  pageInfo: { results: number; pages?: number };
  results: SeerrRequest[];
}

export interface SeerrRequestCount {
  total?: number;
  movie?: number;
  tv?: number;
  pending?: number;
  approved?: number;
  declined?: number;
  processing?: number;
  available?: number;
}

export interface SeerrGenre {
  id: number;
  name: string;
}

export interface SeerrGenreSliderItem {
  id: number;
  name: string;
  backdrops?: string[];
}

export interface SeerrNamedEntity {
  id: number;
  name: string;
  logoPath?: string;
}

export interface SeerrCastMember {
  id: number;
  name: string;
  character?: string;
  profilePath?: string;
  order?: number;
}

export interface SeerrCrewMember {
  id: number;
  name: string;
  job?: string;
  department?: string;
  profilePath?: string;
}

export interface SeerrCredits {
  cast?: SeerrCastMember[];
  crew?: SeerrCrewMember[];
}

export interface SeerrCollectionRef {
  id: number;
  name: string;
  posterPath?: string;
  backdropPath?: string;
}

export interface SeerrCollectionDetail {
  id: number;
  name: string;
  overview?: string;
  posterPath?: string;
  backdropPath?: string;
  parts?: SeerrTitle[];
}

export interface SeerrRelatedVideo {
  url?: string;
  key?: string;
  name?: string;
  type?: string;
  site?: string;
}

export interface SeerrContentRatings {
  results?: Array<{ iso_3166_1?: string; rating?: string }>;
}

export interface SeerrReleases {
  results?: Array<{ iso_3166_1?: string; release_dates?: Array<{ certification?: string }> }>;
}

export interface SeerrTitle {
  id: number;
  mediaType?: string;
  title?: string;
  name?: string;
  tagline?: string;
  overview?: string;
  status?: string;
  posterPath?: string;
  backdropPath?: string;
  releaseDate?: string;
  firstAirDate?: string;
  voteAverage?: number;
  runtime?: number;
  episodeRunTime?: number[];
  numberOfSeasons?: number;
  numberOfEpisodes?: number;
  genres?: SeerrGenre[];
  seasons?: SeerrSeason[];
  credits?: SeerrCredits;
  collection?: SeerrCollectionRef;
  relatedVideos?: SeerrRelatedVideo[];
  networks?: SeerrNamedEntity[];
  productionCompanies?: SeerrNamedEntity[];
  contentRatings?: SeerrContentRatings;
  releases?: SeerrReleases;
  mediaInfo?: SeerrMediaInfo;
  character?: string;
  job?: string;
}

export interface SeerrRottenTomatoesRating {
  title?: string;
  year?: number;
  criticsRating?: string;
  criticsScore?: number;
  audienceRating?: string;
  audienceScore?: number;
  url?: string;
}

export interface SeerrIMDbRating {
  title?: string;
  url?: string;
  criticsScore?: number;
}

export interface SeerrCombinedRatings {
  rt?: SeerrRottenTomatoesRating;
  imdb?: SeerrIMDbRating;
}

export interface SeerrPersonDetail {
  id: number;
  name: string;
  biography?: string;
  birthday?: string;
  deathday?: string;
  placeOfBirth?: string;
  profilePath?: string;
  knownForDepartment?: string;
}

export interface SeerrPersonCredits {
  cast?: SeerrTitle[];
  crew?: SeerrTitle[];
}

export interface SeerrServiceServer {
  id: number;
  name: string;
  is4k?: boolean;
  isDefault?: boolean;
  activeProfileId?: number;
  activeDirectory?: string;
}

export interface SeerrQualityProfile {
  id: number;
  name: string;
}

export interface SeerrRootFolder {
  id?: number;
  path: string;
  freeSpace?: number;
}

export interface SeerrServiceTag {
  id: number;
  label: string;
}

export interface SeerrServiceDetail {
  server?: SeerrServiceServer;
  profiles?: SeerrQualityProfile[];
  rootFolders?: SeerrRootFolder[];
  tags?: SeerrServiceTag[];
}

export type SeerrDiscoverSort = 'popularity.desc' | 'vote_average.desc' | 'primary_release_date.desc' | 'first_air_date.desc';

export interface SeerrDiscoverFilter {
  genreId?: number;
  minRating?: number;
  yearFrom?: number;
  sortBy?: SeerrDiscoverSort;
  hideAvailable?: boolean;
}

export interface SeerrCuratedHub {
  id: number;
  name: string;
  kind: SeerrMediaKind;
}

export const SEERR_NETWORKS: readonly SeerrCuratedHub[] = [
  { id: 2552, name: 'Apple TV+', kind: 'tv' },
  { id: 49, name: 'HBO', kind: 'tv' },
  { id: 213, name: 'Netflix', kind: 'tv' },
  { id: 88, name: 'FX', kind: 'tv' },
  { id: 2739, name: 'Disney+', kind: 'tv' },
  { id: 453, name: 'Hulu', kind: 'tv' },
  { id: 1024, name: 'Prime Video', kind: 'tv' },
  { id: 174, name: 'AMC', kind: 'tv' }
];

export const SEERR_STUDIOS: readonly SeerrCuratedHub[] = [
  { id: 41077, name: 'A24', kind: 'movie' },
  { id: 3, name: 'Pixar', kind: 'movie' },
  { id: 420, name: 'Marvel', kind: 'movie' },
  { id: 10342, name: 'Studio Ghibli', kind: 'movie' },
  { id: 174, name: 'Warner Bros.', kind: 'movie' },
  { id: 33, name: 'Universal', kind: 'movie' },
  { id: 4, name: 'Paramount', kind: 'movie' },
  { id: 5, name: 'Columbia', kind: 'movie' }
];

export interface SeerrConfig {
  server: string;
  apiKey?: string;
  user?: SeerrUser;
}

export interface SeerrResultsPage {
  page: number;
  totalPages: number;
  totalResults?: number;
  results: SeerrTitle[];
}

const SEERR_KEY = 'reel.seerr.v1';
const YOUTUBE_KEY_RE = /^[A-Za-z0-9_-]{6,24}$/;
const YOUTUBE_HOSTS = new Set([
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'youtu.be',
  'youtube-nocookie.com',
  'www.youtube-nocookie.com'
]);
const JELLYFIN_ID_RE = /^[0-9A-Za-z_-]{1,256}$/;
const REQUEST_FILTERS = new Set(['all', 'approved', 'available', 'pending', 'processing', 'unavailable', 'failed']);
const ISSUE_FILTERS = new Set(['all', 'open', 'resolved']);
const MONTH_NAMES = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

function hasPermission(user: SeerrUser | undefined, bit: number): boolean {
  if (!user) return false;
  const perms = user.permissions ?? 0;
  return (perms & 2) !== 0 || (perms & bit) !== 0;
}

export function seerrIsAdmin(user: SeerrUser | undefined): boolean {
  return hasPermission(user, 2);
}

export function seerrCanManageRequests(user: SeerrUser | undefined): boolean {
  return hasPermission(user, 16);
}

export function seerrCanCreateIssues(user: SeerrUser | undefined): boolean {
  return hasPermission(user, 1_048_576) || hasPermission(user, 4_194_304);
}

export function seerrCanManageIssues(user: SeerrUser | undefined): boolean {
  return hasPermission(user, 4_194_304);
}

export function seerrCanViewIssues(user: SeerrUser | undefined): boolean {
  return hasPermission(user, 4_194_304) || hasPermission(user, 8_388_608) || hasPermission(user, 1_048_576);
}

export function seerrCanRequestAdvanced(user: SeerrUser | undefined): boolean {
  return hasPermission(user, 2_097_152);
}

export function seerrCanRequest4k(user: SeerrUser | undefined, kind: SeerrMediaKind): boolean {
  return hasPermission(user, 1024) || hasPermission(user, kind === 'movie' ? 2048 : 4096);
}

export function seerrCanCancel(user: SeerrUser | undefined, req: SeerrRequest): boolean {
  if (!user || req.status !== 1) return false;
  const perms = user.permissions ?? 0;
  return req.requestedBy?.id === user.id || (perms & 2) !== 0 || (perms & 16) !== 0;
}

export function seerrCanApproveOrDecline(user: SeerrUser | undefined, req: SeerrRequest): boolean {
  return req.status === 1 && seerrCanManageRequests(user);
}

export function seerrCanRetry(user: SeerrUser | undefined, req: SeerrRequest): boolean {
  return req.status === 4 && seerrCanManageRequests(user);
}

export function seerrUserName(user: SeerrUser | undefined): string {
  return user?.displayName || user?.username || user?.jellyfinUsername || user?.email || 'Seerr member';
}

export function seerrDisplayTitle(item: SeerrTitle): string {
  return item.title || item.name || 'Untitled';
}

export function seerrYear(item: SeerrTitle): string {
  return (item.releaseDate || item.firstAirDate || '').slice(0, 4);
}

export function seerrPosterUrl(path: string | undefined, backdrop = false): string | undefined {
  if (!path || !path.startsWith('/') || path.startsWith('//') || path.includes('..') || path.includes('?') || path.includes('#') || !/^\/[A-Za-z0-9/_.-]+$/.test(path)) {
    return undefined;
  }
  return `https://image.tmdb.org/t/p/${backdrop ? 'w1280' : 'w500'}${path}`;
}

export function seerrYouTubeKey(video: SeerrRelatedVideo | undefined): string | undefined {
  if (!video) return undefined;
  let candidate = typeof video.key === 'string' ? video.key.trim() : '';
  if (!candidate && typeof video.url === 'string' && video.url.trim()) {
    try {
      const parsed = new URL(video.url.trim());
      if ((parsed.protocol === 'https:' || parsed.protocol === 'http:') && YOUTUBE_HOSTS.has(parsed.hostname.toLowerCase())) {
        if (parsed.hostname.toLowerCase() === 'youtu.be') {
          candidate = parsed.pathname.replace(/^\/+/, '').split('/')[0] ?? '';
        } else {
          candidate = parsed.searchParams.get('v')?.trim() ?? '';
        }
      }
    } catch {
      return undefined;
    }
  }
  return YOUTUBE_KEY_RE.test(candidate) ? candidate : undefined;
}

export function seerrYouTubeWatchUrl(video: SeerrRelatedVideo | undefined): string | undefined {
  const key = seerrYouTubeKey(video);
  return key ? `https://www.youtube.com/watch?v=${key}` : undefined;
}

export function seerrYouTubeThumbUrl(video: SeerrRelatedVideo | undefined): string | undefined {
  const key = seerrYouTubeKey(video);
  return key ? `https://img.youtube.com/vi/${key}/hqdefault.jpg` : undefined;
}

export function seerrOfficialTrailers(item: SeerrTitle): Array<SeerrRelatedVideo & { ytKey: string }> {
  const videos = Array.isArray(item.relatedVideos) ? item.relatedVideos : [];
  const valid: Array<SeerrRelatedVideo & { ytKey: string }> = [];
  const seen = new Set<string>();
  for (const video of videos) {
    const ytKey = seerrYouTubeKey(video);
    if (!ytKey || seen.has(ytKey)) continue;
    seen.add(ytKey);
    valid.push({ ...video, ytKey });
  }
  const rank = (type?: string): number => {
    const lower = (type ?? '').toLowerCase();
    if (lower === 'trailer') return 0;
    if (lower === 'teaser') return 1;
    return 2;
  };
  return valid.sort((a, b) => rank(a.type) - rank(b.type));
}

export function seerrCertification(item: SeerrTitle): string | undefined {
  const tvEntries = item.contentRatings?.results;
  if (Array.isArray(tvEntries)) {
    const us = tvEntries.find(entry => entry?.iso_3166_1 === 'US' && entry.rating?.trim())?.rating?.trim();
    if (us) return us;
    const any = tvEntries.find(entry => entry?.rating?.trim())?.rating?.trim();
    if (any) return any;
  }
  const movieEntries = item.releases?.results;
  if (Array.isArray(movieEntries)) {
    const usEntry = movieEntries.find(entry => entry?.iso_3166_1 === 'US');
    const usCert = usEntry?.release_dates?.find(d => d?.certification?.trim())?.certification?.trim();
    if (usCert) return usCert;
    for (const entry of movieEntries) {
      const cert = entry?.release_dates?.find(d => d?.certification?.trim())?.certification?.trim();
      if (cert) return cert;
    }
  }
  return undefined;
}

export function seerrRuntimeText(item: SeerrTitle): string | undefined {
  const minutes = typeof item.runtime === 'number' && item.runtime > 0
    ? Math.round(item.runtime)
    : Array.isArray(item.episodeRunTime) && typeof item.episodeRunTime[0] === 'number' && item.episodeRunTime[0] > 0
      ? Math.round(item.episodeRunTime[0])
      : undefined;
  if (!minutes) return undefined;
  if (minutes < 60) return `${minutes}m`;
  const hours = Math.floor(minutes / 60);
  const rem = minutes % 60;
  return rem === 0 ? `${hours}h` : `${hours}h ${rem}m`;
}

export function seerrReleaseCountdown(item: SeerrTitle, nowMs = Date.now()): string | undefined {
  const raw = (item.releaseDate || item.firstAirDate || '').slice(0, 10);
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(raw);
  if (!match) return undefined;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (month < 1 || month > 12 || day < 1 || day > 31) return undefined;
  const targetUtc = Date.UTC(year, month - 1, day);
  const nowDate = new Date(nowMs);
  const todayUtc = Date.UTC(nowDate.getUTCFullYear(), nowDate.getUTCMonth(), nowDate.getUTCDate());
  const days = Math.round((targetUtc - todayUtc) / 86_400_000);
  if (!Number.isFinite(days) || days <= 0) return undefined;
  if (days === 1) return 'Tomorrow';
  if (days <= 45) return `In ${days} days`;
  return `${MONTH_NAMES[month - 1]} ${year}`;
}

export function seerrUnavailableSeasons(item: SeerrTitle, is4k = false): Set<number> {
  const numbers = new Set<number>();
  for (const season of item.mediaInfo?.seasons ?? []) {
    const st = (is4k ? season.status4k : season.status) ?? 1;
    if (st >= 2 && st <= 5) numbers.add(season.seasonNumber);
  }
  for (const req of item.mediaInfo?.requests ?? []) {
    if (Boolean(req.is4k) === is4k && (req.status === 1 || req.status === 2 || req.status === 4)) {
      for (const season of req.seasons ?? []) numbers.add(season.seasonNumber);
    }
  }
  return numbers;
}

export function seerrPreferredJellyfinId(info: SeerrMediaInfo | undefined): string | undefined {
  if (!info) return undefined;
  for (const candidate of [info.jellyfinMediaId, info.jellyfinMediaId4k]) {
    if (typeof candidate !== 'string') continue;
    const trimmed = candidate.trim();
    if (trimmed && JELLYFIN_ID_RE.test(trimmed)) return trimmed;
  }
  return undefined;
}

export function seerrActiveDownloads(info: SeerrMediaInfo | undefined): SeerrDownloadStatus[] {
  if (!info) return [];
  return [...(info.downloadStatus ?? []), ...(info.downloadStatus4k ?? [])];
}

function formatBytes(bytes: number): string {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let value = Math.max(0, bytes);
  let idx = 0;
  while (value >= 1000 && idx < units.length - 1) {
    value /= 1000;
    idx++;
  }
  return idx === 0 ? `${Math.round(value)} B` : `${value.toFixed(value >= 10 ? 0 : 1)} ${units[idx]}`;
}

export function seerrDownloadProgress(dl: SeerrDownloadStatus, nowMs = Date.now()): SeerrDownloadProgress {
  let percent: number | undefined;
  if (typeof dl.size === 'number' && dl.size > 0 && typeof dl.sizeLeft === 'number' && dl.sizeLeft >= 0) {
    percent = Math.round(Math.min(100, Math.max(0, ((dl.size - dl.sizeLeft) / dl.size) * 100)));
  }
  const remainingText = typeof dl.sizeLeft === 'number' && dl.sizeLeft > 0 ? `${formatBytes(dl.sizeLeft)} left` : undefined;
  let etaText: string | undefined;
  if (typeof dl.timeLeft === 'string' && dl.timeLeft.trim() && dl.timeLeft.trim() !== '00:00:00') {
    const clean = dl.timeLeft.trim();
    let days = 0;
    let timePart = clean;
    if (clean.includes('.')) {
      const [dPart, rest] = clean.split('.');
      days = Number(dPart) || 0;
      timePart = rest ?? '';
    }
    const parts = timePart.split(':').map(Number);
    if (parts.length === 3 && parts.every(Number.isFinite)) {
      const totalHours = days * 24 + parts[0];
      const mins = parts[1];
      if (totalHours > 0) etaText = mins > 0 ? `${totalHours}h ${mins}m left` : `${totalHours}h left`;
      else if (mins > 0) etaText = `${mins}m left`;
      else etaText = '<1m left';
    }
  }
  if (!etaText && typeof dl.estimatedCompletionTime === 'string' && dl.estimatedCompletionTime.trim()) {
    const parsed = Date.parse(dl.estimatedCompletionTime);
    if (Number.isFinite(parsed)) {
      const seconds = Math.round((parsed - nowMs) / 1000);
      if (seconds <= 0) etaText = 'Finishing…';
      else {
        const minutes = Math.max(1, Math.floor(seconds / 60));
        if (minutes < 60) etaText = `${minutes}m left`;
        else {
          const hours = Math.floor(minutes / 60);
          const rem = minutes % 60;
          etaText = rem > 0 ? `${hours}h ${rem}m left` : `${hours}h left`;
        }
      }
    }
  }
  const parts = [percent !== undefined ? `${percent}%` : '', remainingText ?? '', etaText ?? ''].filter(Boolean);
  const summary = parts.length ? parts.join(' · ') : (dl.status ? dl.status.charAt(0).toUpperCase() + dl.status.slice(1) : 'Downloading');
  return { percent, remainingText, etaText, summary };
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

export function seerrMediaBadgeLabel(status: number | undefined): string | undefined {
  switch (status) {
    case 2: return 'Pending';
    case 3: return 'Processing';
    case 4: return 'Partial';
    case 5: return 'Available';
    default: return undefined;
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

export function seerrIssueTypeLabel(issueType: number): string {
  return SEERR_ISSUE_TYPE_LABELS[issueType as SeerrIssueType] ?? 'Other';
}

export function seerrIssueScopeLabel(issue: SeerrIssue): string | undefined {
  if (typeof issue.problemSeason === 'number' && issue.problemSeason > 0) {
    if (typeof issue.problemEpisode === 'number' && issue.problemEpisode > 0) {
      return `S${issue.problemSeason} E${issue.problemEpisode}`;
    }
    return `Season ${issue.problemSeason}`;
  }
  return undefined;
}

export function seerrSuggestedUrl(jellyfinServer: string | undefined): string {
  if (!jellyfinServer) return '';
  try {
    const parsed = new URL(jellyfinServer);
    const host = parsed.hostname.toLowerCase();
    const parts = host.split('.');
    const octets = parts.map(Number);
    const isIp = parts.length === 4 && parts.every(p => /^\d{1,3}$/.test(p)) && octets.every(p => p >= 0 && p <= 255);
    const isPrivate = isLoopback(host) || host.endsWith('.local') || host.endsWith('.ts.net')
      || (isIp && (octets[0] === 10 || octets[0] === 127 || (octets[0] === 192 && octets[1] === 168) || (octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31) || (octets[0] === 100 && octets[1] >= 64 && octets[1] <= 127)));
    if (isPrivate) return `${parsed.protocol}//${parsed.hostname}:5055`;
  } catch { /* ignore */ }
  return '';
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

function positiveInt(value: number, label = 'id'): number {
  const n = Math.round(value);
  if (!Number.isSafeInteger(n) || n < 1) throw new ApiError(`Invalid Seerr ${label}.`);
  return n;
}

function buildDiscoverQuery(kind: SeerrMediaKind, page: number, filter?: SeerrDiscoverFilter): Record<string, string> {
  const query: Record<string, string> = { page: String(Math.max(1, Math.round(page))) };
  if (filter?.genreId && Number.isSafeInteger(filter.genreId) && filter.genreId > 0) {
    query.genre = String(filter.genreId);
  }
  if (typeof filter?.minRating === 'number' && Number.isFinite(filter.minRating) && filter.minRating > 0) {
    query.voteAverageGte = filter.minRating.toFixed(1);
  }
  if (typeof filter?.yearFrom === 'number' && Number.isSafeInteger(filter.yearFrom) && filter.yearFrom >= 1900) {
    query[kind === 'movie' ? 'primaryReleaseDateGte' : 'firstAirDateGte'] = `${filter.yearFrom}-01-01`;
  }
  if (filter?.sortBy && filter.sortBy !== 'popularity.desc') {
    let sortBy: SeerrDiscoverSort = filter.sortBy;
    if (kind === 'tv' && sortBy === 'primary_release_date.desc') sortBy = 'first_air_date.desc';
    else if (kind === 'movie' && sortBy === 'first_air_date.desc') sortBy = 'primary_release_date.desc';
    query.sortBy = sortBy;
  }
  return query;
}

function normalizePage(data: { page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] } | undefined, forcedKind?: SeerrMediaKind): SeerrResultsPage {
  const raw = Array.isArray(data?.results) ? data.results : [];
  const results: SeerrTitle[] = [];
  for (const item of raw) {
    if (!item || typeof item.id !== 'number') continue;
    const mediaType = (item.mediaType === 'movie' || item.mediaType === 'tv' ? item.mediaType : undefined) ?? forcedKind;
    if (!mediaType) continue;
    results.push({ ...item, mediaType });
  }
  return {
    page: data?.page ?? 1,
    totalPages: data?.totalPages ?? 1,
    totalResults: data?.totalResults,
    results
  };
}

/**
 * Jellyseerr / Overseerr API client with strict same-origin and preview-mode write protection.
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
    const url = scopedURL(this.server, `api/v1/${path.replace(/^\/+/, '')}`);
    if (options.query) {
      for (const [k, v] of Object.entries(options.query)) url.searchParams.set(k, v);
    }
    const headers: Record<string, string> = { Accept: 'application/json' };
    if (this.apiKey) headers['X-Api-Key'] = this.apiKey.replace(/[\x00-\x1f\x7f]/g, '');
    if (options.body !== undefined) headers['Content-Type'] = 'application/json';
    const controller = new AbortController();
    const onAbort = () => controller.abort();
    if (options.signal?.aborted) controller.abort();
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
      if (response.status === 202) {
        throw new ApiError('These seasons are already available or requested on Seerr.', 202);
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

  // Auth
  currentUser(signal?: AbortSignal): Promise<SeerrUser> {
    return this.call<SeerrUser>('auth/me', { signal });
  }

  async loginWithJellyfin(username: string, password: string, signal?: AbortSignal): Promise<SeerrUser> {
    return this.call<SeerrUser>('auth/jellyfin', { method: 'POST', body: { username: username.trim(), password }, signal });
  }

  async loginLocal(email: string, password: string, signal?: AbortSignal): Promise<SeerrUser> {
    return this.call<SeerrUser>('auth/local', { method: 'POST', body: { email: email.trim(), password }, signal });
  }

  // Discovery & Search
  async discover(query = '', page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const trimmed = query.trim();
    const path = trimmed ? 'search' : 'discover/trending';
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>(path, {
      query: trimmed ? { query: trimmed, page: String(Math.max(1, Math.round(page))) } : { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data);
  }

  async discoverMovies(page = 1, filter?: SeerrDiscoverFilter, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>('discover/movies', {
      query: buildDiscoverQuery('movie', page, filter),
      signal
    });
    return normalizePage(data, 'movie');
  }

  async discoverUpcomingMovies(page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>('discover/movies/upcoming', {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, 'movie');
  }

  async discoverTV(page = 1, filter?: SeerrDiscoverFilter, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>('discover/tv', {
      query: buildDiscoverQuery('tv', page, filter),
      signal
    });
    return normalizePage(data, 'tv');
  }

  async discoverUpcomingTV(page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>('discover/tv/upcoming', {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, 'tv');
  }

  async discoverWatchlist(page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>('discover/watchlist', {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data);
  }

  async genreSliders(kind: SeerrMediaKind, signal?: AbortSignal): Promise<SeerrGenreSliderItem[]> {
    const data = await this.call<SeerrGenreSliderItem[]>(`discover/genreslider/${kind}`, { signal });
    return Array.isArray(data) ? data.filter(g => g && typeof g.id === 'number' && typeof g.name === 'string') : [];
  }

  async discoverByGenre(kind: SeerrMediaKind, genreId: number, page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const gid = positiveInt(genreId, 'genre');
    const path = kind === 'movie' ? `discover/movies/genre/${gid}` : `discover/tv/genre/${gid}`;
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>(path, {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, kind);
  }

  async discoverByStudio(studioId: number, page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const sid = positiveInt(studioId, 'studio');
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>(`discover/movies/studio/${sid}`, {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, 'movie');
  }

  async discoverByNetwork(networkId: number, page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const nid = positiveInt(networkId, 'network');
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>(`discover/tv/network/${nid}`, {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, 'tv');
  }

  // Rich Metadata, Ratings, Recommendations, Collections & People
  async detail(id: number, kind: SeerrMediaKind, signal?: AbortSignal): Promise<SeerrTitle> {
    const mid = positiveInt(id, 'media');
    const data = await this.call<SeerrTitle>(`${kind}/${mid}`, { signal });
    return { ...data, mediaType: kind };
  }

  async ratings(id: number, kind: SeerrMediaKind, signal?: AbortSignal): Promise<SeerrCombinedRatings> {
    const mid = positiveInt(id, 'media');
    if (kind === 'movie') {
      return await this.call<SeerrCombinedRatings>(`movie/${mid}/ratingscombined`, { signal });
    }
    const rt = await this.call<SeerrRottenTomatoesRating>(`tv/${mid}/ratings`, { signal });
    return { rt };
  }

  async recommendations(id: number, kind: SeerrMediaKind, page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const mid = positiveInt(id, 'media');
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>(`${kind}/${mid}/recommendations`, {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, kind);
  }

  async similar(id: number, kind: SeerrMediaKind, page = 1, signal?: AbortSignal): Promise<SeerrResultsPage> {
    const mid = positiveInt(id, 'media');
    const data = await this.call<{ page?: number; totalPages?: number; totalResults?: number; results?: SeerrTitle[] }>(`${kind}/${mid}/similar`, {
      query: { page: String(Math.max(1, Math.round(page))) },
      signal
    });
    return normalizePage(data, kind);
  }

  async collection(id: number, signal?: AbortSignal): Promise<SeerrCollectionDetail> {
    const cid = positiveInt(id, 'collection');
    const data = await this.call<SeerrCollectionDetail>(`collection/${cid}`, { signal });
    return {
      ...data,
      parts: Array.isArray(data?.parts) ? data.parts.map(p => ({ ...p, mediaType: 'movie' })) : []
    };
  }

  async person(id: number, signal?: AbortSignal): Promise<SeerrPersonDetail> {
    const pid = positiveInt(id, 'person');
    return this.call<SeerrPersonDetail>(`person/${pid}`, { signal });
  }

  async personCredits(id: number, signal?: AbortSignal): Promise<SeerrPersonCredits> {
    const pid = positiveInt(id, 'person');
    const data = await this.call<SeerrPersonCredits>(`person/${pid}/combined_credits`, { signal });
    const clean = (list: SeerrTitle[] | undefined) => Array.isArray(list)
      ? list.filter(item => item && typeof item.id === 'number' && (item.mediaType === 'movie' || item.mediaType === 'tv'))
      : [];
    return { cast: clean(data?.cast), crew: clean(data?.crew) };
  }

  // Requests, Admin Queue & Services
  async myRequests(userId: number, signal?: AbortSignal): Promise<SeerrRequest[]> {
    const data = await this.call<{ results?: SeerrRequest[] }>(`user/${Math.max(0, Math.round(userId))}/requests`, {
      query: { take: '25', skip: '0' },
      signal
    });
    return Array.isArray(data?.results) ? data.results : [];
  }

  async allRequests(filter = 'all', skip = 0, take = 25, signal?: AbortSignal): Promise<SeerrRequestResults> {
    const safeFilter = REQUEST_FILTERS.has(filter) ? filter : 'all';
    const data = await this.call<SeerrRequestResults>('request', {
      query: {
        filter: safeFilter,
        sort: 'added',
        take: String(Math.max(1, Math.min(50, Math.round(take)))),
        skip: String(Math.max(0, Math.round(skip)))
      },
      signal
    });
    return {
      pageInfo: data?.pageInfo ?? { results: 0 },
      results: Array.isArray(data?.results) ? data.results : []
    };
  }

  async requestCount(signal?: AbortSignal): Promise<SeerrRequestCount> {
    return this.call<SeerrRequestCount>('request/count', { signal });
  }

  async createRequest(
    mediaId: number,
    kind: SeerrMediaKind,
    options: {
      seasons?: number[] | 'all';
      is4k?: boolean;
      serverId?: number;
      profileId?: number;
      rootFolder?: string;
      tags?: number[];
      signal?: AbortSignal;
    } = {}
  ): Promise<SeerrRequest> {
    const mid = positiveInt(mediaId, 'media');
    const body: Record<string, unknown> = { mediaType: kind, mediaId: mid, is4k: options.is4k === true };
    if (kind === 'tv') body.seasons = options.seasons ?? 'all';
    if (typeof options.serverId === 'number' && Number.isSafeInteger(options.serverId)) body.serverId = options.serverId;
    if (typeof options.profileId === 'number' && Number.isSafeInteger(options.profileId)) body.profileId = options.profileId;
    if (typeof options.rootFolder === 'string' && options.rootFolder.trim()) body.rootFolder = options.rootFolder.trim();
    if (Array.isArray(options.tags) && options.tags.length) body.tags = options.tags.filter(t => Number.isSafeInteger(t));
    return this.call<SeerrRequest>('request', { method: 'POST', body, signal: options.signal });
  }

  async cancelRequest(requestId: number, signal?: AbortSignal): Promise<void> {
    await this.call<void>(`request/${positiveInt(requestId, 'request')}`, { method: 'DELETE', signal });
  }

  async approveRequest(requestId: number, signal?: AbortSignal): Promise<SeerrRequest> {
    return this.call<SeerrRequest>(`request/${positiveInt(requestId, 'request')}/approve`, { method: 'POST', signal });
  }

  async declineRequest(requestId: number, signal?: AbortSignal): Promise<SeerrRequest> {
    return this.call<SeerrRequest>(`request/${positiveInt(requestId, 'request')}/decline`, { method: 'POST', signal });
  }

  async retryRequest(requestId: number, signal?: AbortSignal): Promise<SeerrRequest> {
    return this.call<SeerrRequest>(`request/${positiveInt(requestId, 'request')}/retry`, { method: 'POST', signal });
  }

  async serviceServers(kind: SeerrMediaKind, signal?: AbortSignal): Promise<SeerrServiceServer[]> {
    const data = await this.call<SeerrServiceServer[]>(`service/${kind === 'movie' ? 'radarr' : 'sonarr'}`, { signal });
    return Array.isArray(data) ? data : [];
  }

  async serviceDetail(kind: SeerrMediaKind, serverId: number, signal?: AbortSignal): Promise<SeerrServiceDetail> {
    const sid = Math.max(0, Math.round(serverId));
    return this.call<SeerrServiceDetail>(`service/${kind === 'movie' ? 'radarr' : 'sonarr'}/${sid}`, { signal });
  }

  // Issues
  async issues(filter = 'open', skip = 0, take = 25, signal?: AbortSignal): Promise<SeerrIssueResults> {
    const safeFilter = ISSUE_FILTERS.has(filter) ? filter : 'open';
    const data = await this.call<SeerrIssueResults>('issue', {
      query: {
        filter: safeFilter,
        sort: 'added',
        take: String(Math.max(1, Math.min(50, Math.round(take)))),
        skip: String(Math.max(0, Math.round(skip)))
      },
      signal
    });
    return {
      pageInfo: data?.pageInfo ?? { results: 0 },
      results: Array.isArray(data?.results) ? data.results : []
    };
  }

  async createIssue(params: {
    mediaId: number;
    issueType: SeerrIssueType;
    message: string;
    problemSeason?: number;
    problemEpisode?: number;
    signal?: AbortSignal;
  }): Promise<SeerrIssue> {
    const mid = positiveInt(params.mediaId, 'media');
    const trimmed = params.message.trim();
    if (!trimmed) throw new ApiError('Describe the issue before sending it to Seerr.');
    const body = {
      mediaId: mid,
      issueType: params.issueType,
      message: trimmed,
      problemSeason: Math.max(0, Math.round(params.problemSeason ?? 0)),
      problemEpisode: Math.max(0, Math.round(params.problemEpisode ?? 0))
    };
    return this.call<SeerrIssue>('issue', { method: 'POST', body, signal: params.signal });
  }

  async commentIssue(issueId: number, message: string, signal?: AbortSignal): Promise<SeerrIssue> {
    const iid = positiveInt(issueId, 'issue');
    const trimmed = message.trim();
    if (!trimmed) throw new ApiError('Enter a comment before posting.');
    return this.call<SeerrIssue>(`issue/${iid}/comment`, { method: 'POST', body: { message: trimmed }, signal });
  }

  async setIssueResolved(issueId: number, resolved: boolean, signal?: AbortSignal): Promise<SeerrIssue> {
    const iid = positiveInt(issueId, 'issue');
    return this.call<SeerrIssue>(`issue/${iid}/${resolved ? 'resolved' : 'open'}`, { method: 'POST', signal });
  }
}
