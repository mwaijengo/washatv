import { createHmac, timingSafeEqual } from 'node:crypto';

/** How long a play URL and the segment tokens inside it stay valid. */
export const PLAYBACK_TOKEN_TTL_SEC = 18 * 3600;

export type PlaybackToken =
  | {
      typ: 'play';
      ch: string;
      exp: number;
      /** Resolved media URL. Manifest requests play this and do not open the gateway again. */
      u?: string;
      k?: 'dash' | 'hls' | 'file';
      r?: string;
      o?: string;
      d?: 'none' | 'clearkey' | 'widevine';
    }
  | { typ: 'relay'; u: string; r?: string; o?: string; exp: number }
  | { typ: 'dash'; b: string; r?: string; o?: string; exp: number }
  | { typ: 'lic'; u: string; nv?: string; exp: number };

function signBody(secret: string, body: Buffer): string {
  return createHmac('sha256', secret).update(body).digest('base64url');
}

export function signPlaybackToken(secret: string, payload: PlaybackToken): string {
  const body = Buffer.from(JSON.stringify(payload));
  return `${body.toString('base64url')}.${signBody(secret, body)}`;
}

export function verifyPlaybackToken(secret: string, token: string): PlaybackToken | null {
  const dot = token.indexOf('.');
  if (dot <= 0) return null;
  const raw = Buffer.from(token.slice(0, dot), 'base64url');
  const got = Buffer.from(token.slice(dot + 1), 'base64url');
  const expect = Buffer.from(signBody(secret, raw), 'base64url');
  if (got.length !== expect.length || !timingSafeEqual(got, expect)) return null;
  try {
    const parsed = JSON.parse(raw.toString('utf8')) as PlaybackToken;
    if (!parsed || typeof parsed.exp !== 'number' || parsed.exp * 1000 < Date.now()) return null;
    if (parsed.typ !== 'play' && parsed.typ !== 'relay' && parsed.typ !== 'dash' && parsed.typ !== 'lic') {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

export function tokenExpiry(fromMs = Date.now()): number {
  return Math.floor(fromMs / 1000) + PLAYBACK_TOKEN_TTL_SEC;
}
