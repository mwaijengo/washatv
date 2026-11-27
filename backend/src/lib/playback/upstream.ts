import { Readable } from 'node:stream';

const CHROME_UA =
  'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const EXO_UA = 'ExoPlayer';
const EMBED_PACKAGE = 'com.washatv';
const MEDIA_TIMEOUT_MS = 120_000;
const QUICK_TIMEOUT_MS = 12_000;
const BARE_HOST_TTL_MS = 6 * 60 * 60 * 1000;

/** Hosts that 403 when Referer/Origin are present (cdn77 Azam). */
const bareHosts = new Map<string, number>();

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

/**
 * Same order EaMax uses: full ExoPlayer, full browser, then the same pair
 * without Referer/Origin/`X-Requested-With`. Package header is only for `.php`.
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
  const php = /\.php(\?|#|\/|$)/i.test(url);
  const build = (userAgent: string, bare: boolean): Record<string, string> => {
    const headers: Record<string, string> = { 'User-Agent': userAgent, Accept: '*/*' };
    if (!bare) {
      if (ref) headers.Referer = ref;
      if (ori) headers.Origin = ori;
      if (php) headers['X-Requested-With'] = EMBED_PACKAGE;
    }
    if (range) headers.Range = range;
    return headers;
  };
  const plan: HeaderAttempt[] = [
    { headers: build(EXO_UA, false), bare: false },
    { headers: build(CHROME_UA, false), bare: false },
    { headers: build(EXO_UA, true), bare: true },
    { headers: build(CHROME_UA, true), bare: true },
  ];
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

export async function fetchUpstream(
  url: string,
  referer: string,
  origin: string,
  range = '',
): Promise<Response> {
  const attempts = mediaHeaderAttempts(url, referer, origin, range);
  let last: Response | null = null;
  for (let i = 0; i < attempts.length; i += 1) {
    const attempt = attempts[i];
    if (last) await last.body?.cancel().catch(() => undefined);
    try {
      last = await fetch(url, {
        headers: attempt.headers,
        redirect: 'follow',
        signal: AbortSignal.timeout(i < attempts.length - 1 ? QUICK_TIMEOUT_MS : MEDIA_TIMEOUT_MS),
      });
    } catch (err) {
      if (i === attempts.length - 1) throw err;
      continue;
    }
    if (last.status < 400) {
      if (attempt.bare) markBare(url);
      return last;
    }
  }
  return last as Response;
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
