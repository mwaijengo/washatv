import type { FastifyRequest } from 'fastify';
import type { Env } from '../../config/env.js';
import { resolvePlaybackSource, type ResolvedPlayback } from './resolve.js';
import { alignClearKeyToMpd } from './rewrite.js';
import { signPlaybackToken, tokenExpiry } from './token.js';
import { fetchUpstream, primeManifest } from './upstream.js';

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

/** Read the manifest kid once so the sealed key matches the stream ExoPlayer will open. */
async function alignDashClearKey(resolved: ResolvedPlayback, clearKey: string): Promise<string> {
  try {
    const res = await fetchUpstream(resolved.mediaUrl, resolved.referer, resolved.origin);
    if (!res.ok) {
      await res.body?.cancel().catch(() => undefined);
      return clearKey;
    }
    const text = await res.text();
    // The player asks for this same manifest a moment later; reuse it instead of a second download.
    primeManifest(resolved.mediaUrl, text);
    return alignClearKeyToMpd(text, clearKey);
  } catch {
    return clearKey;
  }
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
  /** Channel Referer / Origin typed in the admin app (optional). */
  referer?: string;
  origin?: string;
}): Promise<PresentedPlayback | null> {
  const resolved = await resolvePlaybackSource({
    streamUrl: input.streamUrl,
    drm: input.drm,
    clearKey: input.clearKey,
    referer: input.referer,
    origin: input.origin,
  });
  if (!resolved) return null;
  let clearKey = resolved.drm === 'clearkey' ? resolved.clearKey : '';
  if (resolved.kind === 'dash' && clearKey) {
    clearKey = await alignDashClearKey(resolved, clearKey);
  }
  const exp = tokenExpiry();
  // Keep the resolved CDN address here so the manifest request does not open
  // the gateway a second time. Segment links stay short on their own.
  const play = signPlaybackToken(input.secret, {
    typ: 'play',
    ch: input.channelId,
    exp,
    u: resolved.mediaUrl,
    k: resolved.kind,
    r: resolved.referer || undefined,
    o: resolved.origin || undefined,
    d: resolved.drm,
  });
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
    drm_clear_key: clearKey,
    license_url: licenseUrl,
  };
}
