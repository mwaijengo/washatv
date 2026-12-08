import { Readable } from 'node:stream';

const CHROME_UA =
  'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const EXO_UA = 'ExoPlayer';
const EMBED_PACKAGE = 'com.washatv';
const MEDIA_TIMEOUT_MS = 20_000;
/** A live playlist that takes longer than this is stale anyway; fail fast so the player asks again. */
const PLAYLIST_TIMEOUT_MS = 10_000;

function playlistKind(url: string): 'dash' | 'hls' | null {
  const path = url.split('?')[0]?.split('#')[0]?.toLowerCase() ?? '';
  if (path.endsWith('.mpd') || path.endsWith('manifest.php')) return 'dash';
  if (path.endsWith('.m3u8') || path.endsWith('.m3u') || path.endsWith('stream.php')) return 'hls';
  return null;
}

function isPlaylist(url: string): boolean {
  return playlistKind(url) !== null;
}

async function isUsablePlaylist(url: string, res: Response): Promise<boolean> {
  const kind = playlistKind(url);
  const contentType = (res.headers.get('content-type') ?? '').toLowerCase();
  if (!kind) {
    if (contentType.includes('text/html') && !/\.html?(\?|#|$)/i.test(url)) {
      const head = (await res.clone().text()).trimStart().toLowerCase();
      if (head.startsWith('<!doctype') || head.startsWith('<html')) return false;
    }
    return true;
  }
  const body = await res.clone().text();
  if (kind === 'hls') return /^\uFEFF?\s*#EXTM3U/.test(body);
  return /<MPD(?:\s|>)/i.test(body);
}

const BARE_HOST_TTL_MS = 6 * 60 * 60 * 1000;

/** Hosts that 403 when Referer/Origin are present (cdn77 Azam). */
const bareHosts = new Map<string, number>();
/** The header set that last returned a real body for this host. */
const winningHeaders = new Map<string, { key: string; exp: number }>();

function hostOf(url: string): string {
  try {
    return new URL(url).host.toLowerCase();
  } catch {
    return '';
  }
}

function prefersBare(url: string): boolean {
  const key = hostOf(url);
  const exp = bareHosts.get(key);
  if (!exp) return false;
  if (exp <= Date.now()) {
    bareHosts.delete(key);
    return false;
  }
  return true;
}

function markBare(url: string) {
  const key = hostOf(url);
  if (key) bareHosts.set(key, Date.now() + BARE_HOST_TTL_MS);
}

/** Nagra/cdn token URLs carry the allowed Referer inside `tok_<jwt>`. */
function tokenReferer(rawUrl: string): { referer: string; origin: string } | null {
  const match = String(rawUrl || '').match(/\/tok_([^.]+)\.([^.]+)\.([^/]+)\//);
  if (!match) return null;
  try {
    const payload = JSON.parse(Buffer.from(match[2], 'base64url').toString('utf8')) as {
      url?: string;
      referer?: string;
      origin?: string;
    };
    const allowed = String(payload.url || payload.referer || payload.origin || '').trim();
    if (!allowed) return null;
    const uri = new URL(allowed);
    const origin = `${uri.protocol}//${uri.host}`;
    return { referer: origin.endsWith('/') ? origin : `${origin}/`, origin };
  } catch {
    return null;
  }
}

export type HeaderAttempt = { headers: Record<string, string>; bare: boolean };

/** The media host's own origin. Many CDNs only accept requests that look like they came from their own page. */
function selfReferer(url: string): { referer: string; origin: string } | null {
  try {
    const uri = new URL(url);
    if (uri.protocol !== 'http:' && uri.protocol !== 'https:') return null;
    const origin = `${uri.protocol}//${uri.host}`;
    return { referer: `${origin}/`, origin };
  } catch {
    return null;
  }
}

/**
 * Same order EaMax uses: full ExoPlayer, full browser, then the same pair
 * without Referer/Origin/`X-Requested-With`. Package header is only for `.php`.
 * When no Referer is known (plain .mpd/.m3u8 channels) or the known one is
 * rejected, the same pair is also tried with the media host as Referer/Origin.
 * `nv-authorizations` is never sent on media.
 */
export function mediaHeaderAttempts(
  url: string,
  referer: string,
  origin: string,
  range = '',
): HeaderAttempt[] {
  const token = tokenReferer(url);
  const ref = token?.referer || referer;
  const ori = token?.origin || origin;
  const own = selfReferer(url);
  const php = /\.php(\?|#|\/|$)/i.test(url);
  const build = (
    userAgent: string,
    bare: boolean,
    pair: { referer: string; origin: string } | null,
  ): Record<string, string> => {
    const headers: Record<string, string> = { 'User-Agent': userAgent, Accept: '*/*' };
    if (!bare) {
      if (pair?.referer) headers.Referer = pair.referer;
      if (pair?.origin) headers.Origin = pair.origin;
      if (php) headers['X-Requested-With'] = EMBED_PACKAGE;
    }
    if (range) headers.Range = range;
    return headers;
  };
  const known = ref || ori ? { referer: ref, origin: ori } : null;
  const plan: HeaderAttempt[] = [];
  if (known) {
    plan.push({ headers: build(EXO_UA, false, known), bare: false });
    plan.push({ headers: build(CHROME_UA, false, known), bare: false });
  }
  plan.push({ headers: build(EXO_UA, true, null), bare: true });
  plan.push({ headers: build(CHROME_UA, true, null), bare: true });
  if (own) {
    plan.push({ headers: build(EXO_UA, false, own), bare: false });
    plan.push({ headers: build(CHROME_UA, false, own), bare: false });
  }
  const seen = new Set<string>();
  const unique = plan.filter((item) => {
    const key = JSON.stringify(item.headers);
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
  if (prefersBare(url)) unique.sort((a, b) => Number(b.bare) - Number(a.bare));
  return unique;
}

export function mediaHeaders(referer: string, origin: string, userAgent = EXO_UA): Record<string, string> {
  const headers: Record<string, string> = { 'User-Agent': userAgent, Accept: '*/*' };
  if (referer) headers.Referer = referer;
  if (origin) headers.Origin = origin;
  return headers;
}

function attemptKey(attempt: HeaderAttempt): string {
  const h = attempt.headers;
  return `${attempt.bare ? 'bare' : 'full'}|${h['User-Agent']}|${h['X-Requested-With'] ?? ''}|${h.Referer ?? ''}|${h.Origin ?? ''}`;
}

function rememberedAttempt(url: string, attempts: HeaderAttempt[]): HeaderAttempt | null {
  const key = hostOf(url);
  const saved = winningHeaders.get(key);
  if (!saved || saved.exp <= Date.now()) {
    winningHeaders.delete(key);
    return null;
  }
  return attempts.find((attempt) => attemptKey(attempt) === saved.key) ?? null;
}

function rememberAttempt(url: string, attempt: HeaderAttempt) {
  const key = hostOf(url);
  if (!key) return;
  winningHeaders.set(key, { key: attemptKey(attempt), exp: Date.now() + BARE_HOST_TTL_MS });
  if (attempt.bare) markBare(url);
}

/**
 * Try every header set at once. A CDN that rejects Referer must not block the
 * set that works, or the edge returns 502 before the manifest is sent.
 * The set that wins is reused for the next segments.
 */
async function raceAttempts(url: string, attempts: HeaderAttempt[]): Promise<Response | null> {
  if (!attempts.length) return null;
  const controllers = attempts.map(() => new AbortController());
  const timer = setTimeout(() => {
    for (const controller of controllers) controller.abort();
  }, isPlaylist(url) ? PLAYLIST_TIMEOUT_MS : MEDIA_TIMEOUT_MS);
  let pending = attempts.length;
  let settled = false;
  let fallback: Response | null = null;
  try {
    return await new Promise<Response | null>((resolve) => {
      const finish = (value: Response | null) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        resolve(value);
      };
      attempts.forEach((attempt, index) => {
        fetch(url, {
          headers: attempt.headers,
          redirect: 'follow',
          signal: controllers[index].signal,
        })
          .then(async (res) => {
            if (settled) {
              await res.body?.cancel().catch(() => undefined);
              return;
            }
            if (res.status < 400 && (await isUsablePlaylist(url, res))) {
              rememberAttempt(url, attempt);
              for (let other = 0; other < controllers.length; other += 1) {
                if (other !== index) controllers[other].abort();
              }
              finish(res);
              return;
            }
            if (res.status >= 400) {
              if (!fallback) fallback = res;
              else await res.body?.cancel().catch(() => undefined);
            } else {
              await res.body?.cancel().catch(() => undefined);
            }
            pending -= 1;
            if (pending === 0) finish(fallback);
          })
          .catch(() => {
            pending -= 1;
            if (pending === 0) finish(fallback);
          });
      });
    });
  } finally {
    clearTimeout(timer);
  }
}

const PRIMED_TTL_MS = 8_000;
const primed = new Map<string, { text: string; exp: number }>();

/** Keep a just-downloaded manifest for a few seconds so the first player request skips the CDN. */
export function primeManifest(url: string, text: string) {
  const now = Date.now();
  for (const [key, item] of primed) if (item.exp <= now) primed.delete(key);
  if (primed.size > 200) primed.clear();
  primed.set(url, { text, exp: now + PRIMED_TTL_MS });
}

/** One-shot: the manifest is handed over once, so a live stream never reuses a stale copy. */
export function takePrimedManifest(url: string): string | null {
  const item = primed.get(url);
  if (!item) return null;
  primed.delete(url);
  return item.exp > Date.now() ? item.text : null;
}

export async function fetchUpstream(
  url: string,
  referer: string,
  origin: string,
  range = '',
): Promise<Response> {
  const attempts = mediaHeaderAttempts(url, referer, origin, range);
  const known = rememberedAttempt(url, attempts);
  if (known) {
    const hit = await raceAttempts(url, [known]);
    if (hit && hit.status < 400) return hit;
    await hit?.body?.cancel().catch(() => undefined);
    const host = hostOf(url);
    winningHeaders.delete(host);
    bareHosts.delete(host);
  }
  const raced = await raceAttempts(url, attempts);
  if (raced) return raced;
  throw new Error('upstream_unreachable');
}

/** Pipe an upstream body. A mid-stream error closes the client response instead of crashing the process. */
export function pipeUpstream(res: Response): Readable {
  if (!res.body) return Readable.from([]);
  const stream = Readable.fromWeb(res.body as import('stream/web').ReadableStream);
  stream.on('error', () => {
    stream.destroy();
  });
  return stream;
}
