import type { FastifyRequest } from 'fastify';
import type { Env } from '../../config/env.js';
import { resolvePlaybackSource, type ResolvedPlayback } from './resolve.js';
import { signPlaybackToken, tokenExpiry } from './token.js';

export type PresentedPlayback = {
  stream_url: string;
  drm: 'none' | 'clearkey' | 'widevine';
  drm_clear_key: string;
  license_url: string;
};

export function publicBaseUrl(req: FastifyRequest, env: Env): string {
  const configured = env.PUBLIC_BASE_URL?.trim().replace(/\/$/, '') ?? '';
  if (configured) return configured;
  const forwardedProto = String(req.headers['x-forwarded-proto'] ?? '').split(',')[0]?.trim() ?? '';
  const forwardedHost = String(req.headers['x-forwarded-host'] ?? req.headers.host ?? '')
    .split(',')[0]
    ?.trim();
  const proto = forwardedProto || req.protocol || 'https';
  return `${proto}://${forwardedHost || 'localhost'}`;
}

function extFor(kind: ResolvedPlayback['kind']): string {
  if (kind === 'hls') return 'm3u8';
  if (kind === 'file') return 'mp4';
  return 'mpd';
}

/** Absolute play.* URL plus DRM material. The app stores this and does not resolve gateways. */
export async function presentChannelPlayback(input: {
  baseUrl: string;
  secret: string;
  channelId: string;
  streamUrl: string;
  drm?: string;
  clearKey?: string;
}): Promise<PresentedPlayback | null> {
  const resolved = await resolvePlaybackSource({
    streamUrl: input.streamUrl,
    drm: input.drm,
    clearKey: input.clearKey,
  });
  if (!resolved) return null;
  const exp = tokenExpiry();
  const play = signPlaybackToken(input.secret, { typ: 'play', ch: input.channelId, exp });
  const ext = extFor(resolved.kind);
  const ck = resolved.drm === 'clearkey' ? '&ck=1' : '';
  const id = encodeURIComponent(input.channelId);
  let licenseUrl = '';
  if (resolved.drm === 'widevine' && resolved.licenseUrl) {
    licenseUrl = `${input.baseUrl}/api/playback/relay/license?e=${signPlaybackToken(input.secret, {
      typ: 'lic',
      u: resolved.licenseUrl,
      nv: resolved.nvAuth || undefined,
      exp,
    })}`;
  }
  return {
    stream_url: `${input.baseUrl}/api/channels/${id}/play.${ext}?e=${play}${ck}`,
    drm: resolved.drm,
    drm_clear_key: resolved.drm === 'clearkey' ? resolved.clearKey : '',
    license_url: licenseUrl,
  };
}
