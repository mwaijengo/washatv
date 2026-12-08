import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import type { Env } from '../config/env.js';
import type { DbPool } from '../db/pool.js';
import { publicBaseUrl } from '../lib/playback/present.js';
import { resolvePlaybackSource, type ResolvedPlayback } from '../lib/playback/resolve.js';
import { directoryOf, directoryUrl, rewriteHls, rewriteMpd } from '../lib/playback/rewrite.js';
import { isPublicMediaUrl, loadSlot, saveSlots, saveSlotsNonBlocking, shortRelative, slotId, type PlaybackSlot } from '../lib/playback/slots.js';
import { signPlaybackToken, tokenExpiry, verifyPlaybackToken } from '../lib/playback/token.js';
import { fetchUpstream, pipeUpstream, takePrimedManifest } from '../lib/playback/upstream.js';

type ChannelRow = {
  id: string;
  stream_url: string;
  drm: string;
  drm_clear_key: string;
  stream_referer: string;
  stream_origin: string;
};

function heightCap(drm: ResolvedPlayback['drm']): number {
  if (drm === 'widevine') return 720;
  return 10_000;
}

async function loadChannel(pool: DbPool, id: string): Promise<ChannelRow | null> {
  const ch = await pool.query(
    `SELECT id, stream_url, drm, drm_clear_key, stream_referer, stream_origin
     FROM channels WHERE id = $1 AND status = 'active' LIMIT 1`,
    [id],
  );
  if (!ch.rowCount) return null;
  return ch.rows[0] as ChannelRow;
}

function remember(
  secret: string,
  pending: PlaybackSlot[],
  kind: PlaybackSlot['kind'],
  url: string,
  referer: string,
  origin: string,
): string {
  const id = slotId(secret, kind, url, referer);
  pending.push({ id, kind, url, referer, origin });
  return id;
}

function relayLink(base: string, secret: string, absolute: string, resolved: ResolvedPlayback): string {
  const e = signPlaybackToken(secret, {
    typ: 'relay',
    u: absolute,
    r: resolved.referer || undefined,
    o: resolved.origin || undefined,
    exp: tokenExpiry(),
  });
  const suffix = /\.m3u8?(\?|#|$)/i.test(absolute) ? '&t=m3u8' : '';
  return `${base}/api/playback/relay?e=${e}${suffix}`;
}

function requestRange(req: FastifyRequest): string {
  const range = req.headers.range;
  return typeof range === 'string' ? range : '';
}

async function sendUpstream(reply: FastifyReply, res: Response, contentType: string) {
  if (!res.ok || !res.body) {
    await res.body?.cancel().catch(() => undefined);
    return reply.code(502).send({ error: 'upstream_unavailable' });
  }
  if (res.status === 206) reply.code(206);
  const contentRange = res.headers.get('content-range');
  if (contentRange) reply.header('Content-Range', contentRange);
  // fetch() already unzips the body, so a gzip/br Content-Length would be shorter than what we send
  // and the player would receive a cut-off segment (broken picture, scratchy sound).
  const length = res.headers.get('content-length');
  if (length && !res.headers.get('content-encoding')) reply.header('Content-Length', length);
  reply.header('Accept-Ranges', 'bytes');
  reply.header('Cache-Control', 'no-store');
  reply.type(contentType);
  const stream = pipeUpstream(res);
  reply.raw.on('close', () => stream.destroy());
  return reply.send(stream);
}

export async function registerPlaybackProxyRoutes(
  app: FastifyInstance,
  deps: { pool: DbPool; env: Env },
) {
  const { pool, env } = deps;
  const secret = env.APP_SIGNING_SECRET;

  if (!app.hasContentTypeParser('application/octet-stream')) {
    app.addContentTypeParser('application/octet-stream', { parseAs: 'buffer' }, (_req, body, done) => {
      done(null, body);
    });
  }

  async function openResolved(id: string, tokenRaw: string): Promise<ResolvedPlayback | null> {
    const token = verifyPlaybackToken(secret, tokenRaw);
    if (!token || token.typ !== 'play' || token.ch !== id) return null;
    if (token.u && (token.k === 'dash' || token.k === 'hls' || token.k === 'file')) {
      const drm = token.d === 'clearkey' || token.d === 'widevine' ? token.d : 'none';
      return {
        mediaUrl: token.u,
        kind: token.k,
        drm,
        clearKey: '',
        licenseUrl: '',
        nvAuth: '',
        referer: token.r ?? '',
        origin: token.o ?? '',
      };
    }
    const channel = await loadChannel(pool, id);
    if (!channel?.stream_url.trim()) return null;
    return resolvePlaybackSource({
      streamUrl: channel.stream_url,
      drm: channel.drm,
      clearKey: channel.drm_clear_key,
      referer: channel.stream_referer,
      origin: channel.stream_origin,
    });
  }

  app.get<{ Params: { id: string }; Querystring: { e?: string } }>(
    '/api/channels/:id/play.mpd',
    async (req, reply) => {
      const resolved = await openResolved(req.params.id, String(req.query.e ?? ''));
      if (!resolved || resolved.kind !== 'dash') return reply.code(404).send({ error: 'stream_unavailable' });
      return sendManifest(req, reply, req.params.id, resolved, 'dash');
    },
  );

  app.get<{ Params: { id: string }; Querystring: { e?: string } }>(
    '/api/channels/:id/play.m3u8',
    async (req, reply) => {
      const resolved = await openResolved(req.params.id, String(req.query.e ?? ''));
      if (!resolved || resolved.kind !== 'hls') return reply.code(404).send({ error: 'stream_unavailable' });
      return sendManifest(req, reply, req.params.id, resolved, 'hls');
    },
  );

  app.get<{ Params: { id: string }; Querystring: { e?: string } }>(
    '/api/channels/:id/play.mp4',
    async (req, reply) => {
      const resolved = await openResolved(req.params.id, String(req.query.e ?? ''));
      if (!resolved || resolved.kind !== 'file') return reply.code(404).send({ error: 'stream_unavailable' });
      try {
        const res = await fetchUpstream(resolved.mediaUrl, resolved.referer, resolved.origin, requestRange(req));
        return sendUpstream(reply, res, res.headers.get('content-type') || 'video/mp4');
      } catch (err) {
        req.log.warn({ err }, 'playback file');
        return reply.code(502).send({ error: 'upstream_unavailable' });
      }
    },
  );

  app.get<{ Params: { id: string; file: string }; Querystring: { e?: string } }>(
    '/api/channels/:id/:file',
    async (req, reply) => {
      if (!/\.(mp4|m4s|m4v|m4a|cmfv|cmfa|ts|aac)$/i.test(req.params.file)) {
        return reply.code(404).send({ error: 'not_found' });
      }
      if (req.params.file.includes('..')) return reply.code(400).send({ error: 'bad_path' });
      const resolved = await openResolved(req.params.id, String(req.query.e ?? ''));
      if (!resolved) return reply.code(404).send({ error: 'stream_unavailable' });
      const upstream = new URL(req.params.file, directoryOf(resolved.mediaUrl)).toString();
      try {
        const res = await fetchUpstream(upstream, resolved.referer, resolved.origin, requestRange(req));
        return sendUpstream(reply, res, res.headers.get('content-type') || 'application/octet-stream');
      } catch (err) {
        req.log.warn({ err }, 'playback segment');
        return reply.code(502).send({ error: 'upstream_unavailable' });
      }
    },
  );

  app.get<{ Params: { id: string } }>('/api/playback/m/:id', async (req, reply) => {
    return serveSlot(req, reply, false);
  });

  app.get<{ Params: { id: string } }>('/api/playback/m/:id/*', async (req, reply) => {
    return serveSlot(req, reply, true);
  });

  async function serveSlot(req: FastifyRequest<{ Params: { id: string } }>, reply: FastifyReply, nested: boolean) {
    const slot = await loadSlot(pool, req.params.id);
    if (!slot) return reply.code(404).send({ error: 'not_found' });
    let target = slot.url;
    if (slot.kind === 'dir') {
      const marker = `/api/playback/m/${req.params.id}/`;
      const raw = req.raw.url ?? req.url;
      const at = raw.indexOf(marker);
      const rel = at >= 0 ? raw.slice(at + marker.length) : '';
      if (!nested || !rel || rel.includes('..') || rel.includes('://') || rel.startsWith('/')) {
        return reply.code(400).send({ error: 'bad_path' });
      }
      const dir = new URL(slot.url);
      let next: URL;
      try {
        next = new URL(rel, slot.url);
      } catch {
        return reply.code(400).send({ error: 'bad_path' });
      }
      // new URL(rel, base) strips base.search; preserve signed CDN token queries on templated DASH segments.
      if (!next.search && dir.search) {
        next.search = dir.search;
      }
      const prefix = dir.pathname.endsWith('/') ? dir.pathname : `${dir.pathname}/`;
      if (next.origin !== dir.origin || !next.pathname.startsWith(prefix) || !isPublicMediaUrl(next.toString())) {
        return reply.code(400).send({ error: 'bad_path' });
      }
      target = next.toString();
    } else if (nested) {
      return reply.code(404).send({ error: 'not_found' });
    }
    try {
      const res = await fetchUpstream(target, slot.referer, slot.origin, requestRange(req));
      const type = res.headers.get('content-type') ?? '';
      if (!res.ok) return sendUpstream(reply, res, type || 'application/octet-stream');
      const effectiveTarget = res.url || target;
      if (effectiveTarget.includes('.m3u8') || target.includes('.m3u8') || type.includes('mpegurl')) {
        const text = await res.text();
        const pending: PlaybackSlot[] = [];
        const base = publicBaseUrl(req, env);
        const rewritten = rewriteHls(text, effectiveTarget, (absolute) => {
          const id = remember(secret, pending, 'file', absolute, slot.referer, slot.origin);
          const suffix = /\.m3u8?(\?|#|$)/i.test(absolute) ? '?t=m3u8' : '';
          return `${base}/api/playback/m/${id}${suffix}`;
        });
        // Memory cache is already populated; persist to Postgres without stalling live playlist refreshes.
        saveSlotsNonBlocking(pool, pending, (err) => req.log.warn({ err }, 'playback slot persist'));
        reply.header('Cache-Control', 'no-store');
        return reply.type('application/vnd.apple.mpegurl').send(rewritten);
      }
      return sendUpstream(reply, res, type || 'application/octet-stream');
    } catch (err) {
      req.log.warn({ err }, 'playback slot');
      return reply.code(502).send({ error: 'upstream_unavailable' });
    }
  }

  app.get<{ Params: { token: string; '*': string } }>('/api/playback/dash/:token/*', async (req, reply) => {
    const token = verifyPlaybackToken(secret, req.params.token);
    if (!token || token.typ !== 'dash') return reply.code(404).send({ error: 'not_found' });
    const rel = String(req.params['*'] ?? '');
    if (!rel || rel.includes('..')) return reply.code(400).send({ error: 'bad_path' });
    const baseDir = new URL(token.b);
    if (!baseDir.pathname.endsWith('/')) baseDir.pathname = `${baseDir.pathname}/`;
    const nextUrl = new URL(rel, baseDir.toString());
    if (!nextUrl.search && baseDir.search) nextUrl.search = baseDir.search;
    const upstream = nextUrl.toString();
    try {
      const res = await fetchUpstream(upstream, token.r ?? '', token.o ?? '', requestRange(req));
      return sendUpstream(reply, res, res.headers.get('content-type') || 'application/octet-stream');
    } catch (err) {
      req.log.warn({ err }, 'playback dash');
      return reply.code(502).send({ error: 'upstream_unavailable' });
    }
  });

  app.get<{ Querystring: { e?: string } }>('/api/playback/relay', async (req, reply) => {
    const token = verifyPlaybackToken(secret, String(req.query.e ?? ''));
    if (!token || token.typ !== 'relay' || !/^https?:\/\//i.test(token.u)) {
      return reply.code(404).send({ error: 'not_found' });
    }
    try {
      const res = await fetchUpstream(token.u, token.r ?? '', token.o ?? '', requestRange(req));
      const type = res.headers.get('content-type') ?? '';
      if (!res.ok) return sendUpstream(reply, res, type || 'application/octet-stream');
      const effectiveUrl = res.url || token.u;
      if (effectiveUrl.includes('.m3u8') || token.u.includes('.m3u8') || type.includes('mpegurl')) {
        const text = await res.text();
        const base = publicBaseUrl(req, env);
        const rewritten = rewriteHls(text, effectiveUrl, (absolute) =>
          relayLink(base, secret, absolute, {
            mediaUrl: effectiveUrl,
            kind: 'hls',
            drm: 'none',
            clearKey: '',
            licenseUrl: '',
            nvAuth: '',
            referer: token.r ?? '',
            origin: token.o ?? '',
          }),
        );
        reply.header('Cache-Control', 'no-store');
        return reply.type('application/vnd.apple.mpegurl').send(rewritten);
      }
      return sendUpstream(reply, res, type || 'application/octet-stream');
    } catch (err) {
      req.log.warn({ err }, 'playback relay');
      return reply.code(502).send({ error: 'upstream_unavailable' });
    }
  });

  app.post<{ Querystring: { e?: string } }>('/api/playback/relay/license', async (req, reply) => {
    const token = verifyPlaybackToken(secret, String(req.query.e ?? ''));
    if (!token || token.typ !== 'lic' || !/^https?:\/\//i.test(token.u)) {
      return reply.code(404).send({ error: 'not_found' });
    }
    const body = Buffer.isBuffer(req.body) ? req.body : Buffer.from([]);
    try {
      const headers: Record<string, string> = {
        'User-Agent': 'ExoPlayer',
        'Content-Type': String(req.headers['content-type'] || 'application/octet-stream'),
      };
      if (token.nv) headers['nv-authorizations'] = token.nv;
      const res = await fetch(token.u, {
        method: 'POST',
        headers,
        body,
        redirect: 'follow',
        signal: AbortSignal.timeout(20_000),
      });
      const out = Buffer.from(await res.arrayBuffer());
      reply.code(res.status);
      reply.header('Cache-Control', 'no-store');
      const type = res.headers.get('content-type');
      if (type) reply.type(type);
      return reply.send(out);
    } catch (err) {
      req.log.warn({ err }, 'playback license');
      return reply.code(502).send({ error: 'upstream_unavailable' });
    }
  });

  async function sendManifest(
    req: FastifyRequest,
    reply: FastifyReply,
    channelId: string,
    initialResolved: ResolvedPlayback,
    kind: 'dash' | 'hls',
  ) {
    try {
      let resolved = initialResolved;
      let effectiveUrl = resolved.mediaUrl;
      let text = takePrimedManifest(resolved.mediaUrl);
      if (text === null) {
        let res = await fetchUpstream(resolved.mediaUrl, resolved.referer, resolved.origin);
        if (!res.ok && (res.status === 401 || res.status === 403 || res.status === 404 || res.status === 410)) {
          await res.body?.cancel().catch(() => undefined);
          // Upstream signed token may have rotated/expired; re-resolve the channel once from DB.
          const channel = await loadChannel(pool, channelId);
          if (channel?.stream_url.trim()) {
            const refreshed = await resolvePlaybackSource({
              streamUrl: channel.stream_url,
              drm: channel.drm,
              clearKey: channel.drm_clear_key,
              referer: channel.stream_referer,
              origin: channel.stream_origin,
              forceRefresh: true,
            });
            if (refreshed && refreshed.kind === kind && refreshed.mediaUrl !== resolved.mediaUrl) {
              resolved = refreshed;
              effectiveUrl = resolved.mediaUrl;
              res = await fetchUpstream(resolved.mediaUrl, resolved.referer, resolved.origin);
            }
          }
        }
        if (!res.ok) {
          await res.body?.cancel().catch(() => undefined);
          return reply.code(502).send({ error: 'upstream_unavailable' });
        }
        effectiveUrl = res.url || resolved.mediaUrl;
        text = await res.text();
      }
      const base = publicBaseUrl(req, env);
      reply.header('Cache-Control', 'no-store');
      const pending: PlaybackSlot[] = [];
      const referer = resolved.referer;
      const origin = resolved.origin;
      if (kind === 'dash') {
        // One short id for the CDN directory. Segment templates stay relative,
        // so Exo requests /api/playback/m/<id>/init.mp4 instead of a signed URL.
        const dir = directoryUrl(effectiveUrl);
        const dirId = remember(secret, pending, 'dir', dir, referer, origin);
        const rewritten = rewriteMpd(text, {
          baseUrl: `${base}/api/playback/m/${dirId}/`,
          mpdUrl: effectiveUrl,
          relay: (absolute) => {
            const rel = shortRelative(dir, absolute);
            if (rel) return rel;
            const id = remember(secret, pending, 'file', absolute, referer, origin);
            return `${base}/api/playback/m/${id}`;
          },
          drm: resolved.drm,
          maxHeight: heightCap(resolved.drm),
        });
        try {
          await saveSlots(pool, pending);
        } catch (err) {
          req.log.warn({ err }, 'playback slots');
          const dash = signPlaybackToken(secret, {
            typ: 'dash',
            b: dir,
            r: referer || undefined,
            o: origin || undefined,
            exp: tokenExpiry(),
          });
          const fallback = rewriteMpd(text, {
            baseUrl: `${base}/api/playback/dash/${dash}/`,
            mpdUrl: effectiveUrl,
            relay: (absolute) => relayLink(base, secret, absolute, resolved),
            drm: resolved.drm,
            maxHeight: heightCap(resolved.drm),
          });
          return reply.type('application/dash+xml').send(fallback);
        }
        return reply.type('application/dash+xml').send(rewritten);
      }
      const rewritten = rewriteHls(text, effectiveUrl, (absolute) => {
        const id = remember(secret, pending, 'file', absolute, referer, origin);
        const suffix = /\.m3u8?(\?|#|$)/i.test(absolute) ? '?t=m3u8' : '';
        return `${base}/api/playback/m/${id}${suffix}`;
      });
      saveSlotsNonBlocking(pool, pending, (err) => req.log.warn({ err }, 'playback manifest slot persist'));
      return reply.type('application/vnd.apple.mpegurl').send(rewritten);
    } catch (err) {
      req.log.warn({ err }, 'playback manifest');
      return reply.code(502).send({ error: 'upstream_unavailable' });
    }
  }
}
