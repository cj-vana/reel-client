export type ExternalPlayerId = 'mpv' | 'vlc' | 'iina';

export interface ExternalPlayerRequest {
  player: ExternalPlayerId;
  url: string;
  server: string;
  title: string;
}

export interface ExternalPlayerBridge {
  available(): Promise<{ ok: boolean; players?: ExternalPlayerId[] }>;
  launch(request: ExternalPlayerRequest): Promise<{ ok: boolean; player?: ExternalPlayerId; code?: string }>;
}

declare global {
  interface Window {
    ReelExternalPlayer?: ExternalPlayerBridge;
  }
}

export const EXTERNAL_PLAYER_LABELS: Record<ExternalPlayerId, string> = {
  mpv: 'MPV',
  vlc: 'VLC',
  iina: 'IINA'
};

export function externalPlayerBridge(value: unknown): ExternalPlayerBridge | undefined {
  if (!value || typeof value !== 'object') return undefined;
  const bridge = value as Record<string, unknown>;
  return typeof bridge.available === 'function' && typeof bridge.launch === 'function'
    ? value as ExternalPlayerBridge
    : undefined;
}
