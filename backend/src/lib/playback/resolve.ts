/**
 * Server-side gateway resolve. The phone never sees embed.php / player.php.
 * Fixes to this file ship with the API — installed apps keep playing play.mpd.
 */

const CHROME_UA =
  'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const EMBED_PACKAGE = 'com.washatv';
const SUCCESS_TTL_MS = 120_000;
const FAILURE_TTL_MS = 12_000;

export type MediaKind = 'dash' | 'hls' | 'file';
export type ResolvedPlayback = {
  mediaUrl: string;
  kind: MediaKind;
  drm: 'none' | 'clearkey' | 'widevine';
  clearKey: string;
  licenseUrl: string;
  nvAuth: string;
  referer: string;
  origin: string;
};

type FetchLike = typeof fetch;

const cache = new Map<string, { at: number; value: ResolvedPlayback | null }>();
const inflight = new Map<string, Promise<ResolvedPlayback | null>>();

function pathOf(url: string): string {
  return url.split('?')[0]?.split('#')[0]?.toLowerCase() ?? '';
}

export function mediaKind(url: string): MediaKind | null {
  const path = pathOf(url);
  if (path.endsWith('.mpd') || path.endsWith('manifest.php')) return 'dash';
  if (path.endsWith('.m3u8') || path.endsWith('.m3u') || path.endsWith('stream.php')) return 'hls';
  if (/\.(mp4|m4v|webm|mkv|mov|ts)$/.test(path)) return 'file';
  return null;
}

/** Pages we must open ourselves. Direct files and playlists are not pages. */
export function isGatewayPage(url: string): boolean {
  if (mediaKind(url)) return false;
  const path = pathOf(url);
  if (/\.(php|html?|asp|aspx|cgi|jsp)$/.test(path)) return true;
  if (/\/(embed|player|gateway|watch|play)\//.test(path)) return true;
  if (/youtube\.com\/embed|youtube-nocookie\.com\/embed|player\.vimeo\.com|dailymotion\.com\/embed|facebook\.com\/plugins\/video/.test(url)) {
    return true;
  }
  try {
    const u = new URL(url);
    const segs = u.pathname.split('/').filter(Boolean);
    if (segs.length === 0) return true;
    if (segs.some((s) => /player|embed|watch|gateway/i.test(s))) return true;
    if (/:\d{2,5}$/.test(u.host)) return false;
    if (segs.length >= 3 && segs.every((s) => !s.includes('.'))) return false;
  } catch {
    return false;
  }
  return false;
}

/** Referer / Origin the admin typed for a channel. Either one may be left empty. */
export type HeaderHint = { referer?: string; origin?: string };

function cleanUrl(raw: string | undefined): URL | null {
  const text = String(raw ?? '').trim();
  if (!text) return null;
  try {
    const uri = new URL(/^[a-z][a-z0-9+.-]*:\/\//i.test(text) ? text : `https://${text}`);
    return uri.protocol === 'http:' || uri.protocol === 'https:' ? uri : null;
  } catch {
    return null;
  }
}

/**
 * Turn what the admin typed into a clean pair. A bare host such as `sokamax.live` is accepted.
 * Origin is only scheme + host. Referer is kept as typed (path included) so a CDN that checks
 * the exact page address still matches. One value alone fills in the other. Nothing typed → null.
 */
export function normalizeHeaderHint(hint: HeaderHint | undefined): { referer: string; origin: string } | null {
  const ref = cleanUrl(hint?.referer);
  const ori = cleanUrl(hint?.origin);
  if (!ref && !ori) return null;
  const base = ori ?? ref!;
  const origin = `${base.protocol}//${base.host}`;
  const referer = ref ? ref.toString() : `${origin}/`;
  return { referer, origin };
}

function originOf(url: string): { origin: string; referer: string } {
  const u = new URL(url);
  const origin = `${u.protocol}//${u.host}`;
  return { origin, referer: `${origin}/` };
}

function drmOf(raw: string, clearKey: string, licenseUrl: string): ResolvedPlayback['drm'] {
  if (clearKey.trim()) return 'clearkey';
  const d = raw.trim().toLowerCase().replace(/[\s_-]+/g, '');
  if (d === 'clearkey') return clearKey ? 'clearkey' : 'none';
  if (d.includes('widevine') && licenseUrl) return 'widevine';
  if (licenseUrl && !clearKey) return 'widevine';
  return 'none';
}

function direct(url: string, kind: MediaKind, drm: string, clearKey: string): ResolvedPlayback {
  return {
    mediaUrl: url,
    kind,
    drm: drmOf(drm, clearKey, ''),
    clearKey: clearKey.trim(),
    licenseUrl: '',
    nvAuth: '',
    referer: '',
    origin: '',
  };
}

function absolutize(baseUrl: string, ref: string): string {
  try {
    return new URL(ref, baseUrl).toString();
  } catch {
    return ref;
  }
}

function httpUrl(raw: string, baseUrl: string): string | null {
  try {
    const url = new URL(raw, baseUrl);
    return url.protocol === 'http:' || url.protocol === 'https:' ? url.toString() : null;
  } catch {
    return null;
  }
}

function unescapeUrl(raw: string): string {
  return raw.replace(/\\u0026/g, '&').replace(/\\\//g, '/');
}

async function readText(res: Response): Promise<string> {
  return res.text();
}

function storeCookies(jar: Map<string, string>, res: Response) {
  const lines = typeof res.headers.getSetCookie === 'function' ? res.headers.getSetCookie() : [];
  for (const line of lines) {
    const pair = line.split(';')[0] ?? '';
    const eq = pair.indexOf('=');
    if (eq <= 0) continue;
    jar.set(pair.slice(0, eq).trim(), pair.slice(eq + 1).trim());
  }
}

function cookieHeader(jar: Map<string, string>): string {
  return [...jar.entries()].map(([k, v]) => `${k}=${v}`).join('; ');
}

async function getText(
  fetchImpl: FetchLike,
  url: string,
  headers: Record<string, string>,
  jar: Map<string, string>,
): Promise<{ url: string; body: string } | null> {
  const cookie = cookieHeader(jar);
  const res = await fetchImpl(url, {
    headers: cookie ? { ...headers, Cookie: cookie } : headers,
    redirect: 'follow',
    signal: AbortSignal.timeout(12_000),
  });
  storeCookies(jar, res);
  if (!res.ok) return null;
  const body = await readText(res);
  if (/app haijatambuliwa/i.test(body)) return null;
  return { url: res.url || url, body };
}

function clearKeyFromJson(json: Record<string, unknown>): string {
  for (const key of ['clear_key', 'clearKey', 'drmClearKey', 'drm_clear_key', 'clearKeyHex']) {
    const value = json[key];
    if (typeof value === 'string' && value.trim()) return value.trim();
    if (value && typeof value === 'object') return JSON.stringify(value);
  }
  if (Array.isArray(json.keys)) return JSON.stringify({ keys: json.keys });
  return '';
}

function fromApiJson(body: string, pageUrl: string): ResolvedPlayback | null {
  let json: Record<string, unknown>;
  try {
    const parsed = JSON.parse(body) as unknown;
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
    json = parsed as Record<string, unknown>;
  } catch {
    return null;
  }
  const mediaRaw = String(
    json.mpdPath ?? json.mpd_path ?? json.stream_url ?? json.streamUrl ?? json.url ?? '',
  ).trim();
  const media = httpUrl(mediaRaw, pageUrl);
  if (!media) return null;
  const clearKey = clearKeyFromJson(json);
  const licenseUrl = String(json.licenseUrl ?? json.license_url ?? '').trim();
  const nv = String(json.authXmlToken ?? json.authToken ?? json['nv-authorizations'] ?? '').trim();
  const kind = mediaKind(media) ?? (media.toLowerCase().includes('.m3u8') ? 'hls' : 'dash');
  const { origin, referer } = originOf(pageUrl);
  const drm = drmOf(String(json.drmType ?? json.drm_type ?? ''), clearKey, licenseUrl);
  return {
    mediaUrl: media,
    kind,
    drm: drm === 'clearkey' && !clearKey ? 'none' : drm,
    clearKey,
    licenseUrl: drm === 'clearkey' ? '' : licenseUrl,
    nvAuth: drm === 'clearkey' ? '' : nv,
    referer,
    origin,
  };
}

function extractEmbedded(html: string, pageUrl: string): ResolvedPlayback | null {
  const clearKey =
    /["'](?:clear_?key|drmClearKey|drm_clear_key)["']\s*:\s*["']([^"']+)["']/i.exec(html)?.[1]?.trim() ??
    '';
  const mpd = /https?:\/\/[^"'\\\s>]+\.mpd(?:\?[^"'\\\s>]*)?/i.exec(html)?.[0];
  const hls = /https?:\/\/[^"'\\\s>]+\.m3u8(?:\?[^"'\\\s>]*)?/i.exec(html)?.[0];
  const media = unescapeUrl(mpd || hls || '');
  if (!media) return null;
  const { origin, referer } = originOf(pageUrl);
  return {
    mediaUrl: media,
    kind: mpd ? 'dash' : 'hls',
    drm: clearKey ? 'clearkey' : 'none',
    clearKey,
    licenseUrl: '',
    nvAuth: '',
    referer,
    origin,
  };
}

function extractJsObject(source: string, name: string): string | null {
  const marker = source.indexOf(name);
  if (marker < 0) return null;
  const start = source.indexOf('{', marker);
  if (start < 0) return null;
  let depth = 0;
  let inString = false;
  let escaped = false;
  for (let i = start; i < source.length; i++) {
    const c = source[i];
    if (inString) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === '"') inString = false;
      continue;
    }
    if (c === '"') inString = true;
    else if (c === '{') depth++;
    else if (c === '}') {
      depth--;
      if (depth === 0) return source.slice(start, i + 1);
    }
  }
  return null;
}

function findApiUrl(pageUrl: string, html: string): string | null {
  const inline = /API_URL\s*=\s*["']([^"']+)["']/i.exec(html)?.[1];
  if (inline) return absolutize(pageUrl, unescapeUrl(inline));
  const apiConst = /__API_URL__\s*=\s*["']([^"']+)["']/i.exec(html)?.[1];
  if (apiConst) return absolutize(pageUrl, unescapeUrl(apiConst));
  try {
    const base = new URL(pageUrl);
    const path = base.pathname.toLowerCase();
    if (path.includes('embed.php') || path.includes('player.php')) {
      const channel = base.searchParams.get('channel');
      if (channel) return pageUrl;
      const app = base.searchParams.get('app') ?? '';
      const key = base.searchParams.get('key') ?? '';
      if (app && key) {
        const next = new URL(pageUrl);
        next.pathname = base.pathname.replace(/embed\.php/i, 'player.php');
        next.search = '';
        next.searchParams.set('app', app);
        next.searchParams.set('key', key);
        next.searchParams.set('api', '1');
        return next.toString();
      }
    }
  } catch {
    return null;
  }
  const href = /(?:href|src)=["']([^"']*player\.php\?[^"']+)["']/i.exec(html)?.[1];
  if (!href) return null;
  const abs = absolutize(pageUrl, unescapeUrl(href));
  if (abs.includes('channel=') || abs.includes('api=')) return abs;
  const next = new URL(abs);
  next.searchParams.set('api', '1');
  return next.toString();
}

const embedHeaders = (url: string, hint?: HeaderHint): Record<string, string> => {
  const own = originOf(url);
  const set = normalizeHeaderHint(hint);
  const origin = set?.origin ?? own.origin;
  const referer = set?.referer ?? own.referer;
  return {
    'User-Agent': CHROME_UA,
    Accept: 'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
    'X-Requested-With': EMBED_PACKAGE,
    Referer: referer,
    Origin: origin,
  };
};

async function resolveGateway(
  pageUrl: string,
  fetchImpl: FetchLike,
  allowSibling: boolean,
  hint?: HeaderHint,
): Promise<ResolvedPlayback | null> {
  const jar = new Map<string, string>();
  const page = await getText(fetchImpl, pageUrl, embedHeaders(pageUrl, hint), jar);
  if (!page) return allowSibling ? sibling(pageUrl, fetchImpl, hint) : null;
  const trimmed = page.body.trim();
  if (trimmed.startsWith('{')) {
    const parsed = fromApiJson(trimmed, page.url);
    if (parsed) return parsed;
  }
  const bootstrap = extractJsObject(page.body, '__PLAYBACK_BOOTSTRAP__');
  if (bootstrap) {
    const parsed = fromApiJson(bootstrap, page.url);
    if (parsed) return parsed;
  }
  const streamAssign = /streamUrl\s*=\s*["'](https?:\/\/[^"']+)["']/i.exec(page.body)?.[1];
  if (streamAssign) {
    const media = unescapeUrl(streamAssign);
    const kind = mediaKind(media) ?? 'hls';
    const { origin, referer } = originOf(page.url);
    return {
      mediaUrl: media,
      kind,
      drm: 'none',
      clearKey: '',
      licenseUrl: '',
      nvAuth: '',
      referer,
      origin,
    };
  }
  const embedded = extractEmbedded(page.body, page.url);
  if (embedded?.clearKey || embedded?.drm === 'clearkey') return embedded;
  const api = findApiUrl(page.url, page.body);
  if (api && api !== page.url) {
    const headers = { ...embedHeaders(api, hint), Accept: 'application/json, text/plain, */*' };
    const body = await getText(fetchImpl, api, headers, jar);
    if (body) {
      const parsed = fromApiJson(body.body, body.url) ?? extractEmbedded(body.body, body.url);
      if (parsed) return parsed;
    }
  } else if (api) {
    const headers = { ...embedHeaders(api, hint), Accept: 'application/json, text/plain, */*' };
    const body = await getText(fetchImpl, api, headers, jar);
    if (body && body.body.trim().startsWith('{')) {
      const parsed = fromApiJson(body.body, body.url);
      if (parsed) return parsed;
    }
  }
  if (embedded) return embedded;
  return allowSibling ? sibling(pageUrl, fetchImpl, hint) : null;
}

async function sibling(url: string, fetchImpl: FetchLike, hint?: HeaderHint): Promise<ResolvedPlayback | null> {
  if (!url.includes('/v1/')) return null;
  const v2 = url.replace('/v1/', '/v2/');
  if (v2 === url) return null;
  return resolveGateway(v2, fetchImpl, false, hint);
}

/** Channel Referer / Origin win over whatever the gateway page implied. */
function withHint(resolved: ResolvedPlayback, hint: { referer: string; origin: string } | null): ResolvedPlayback {
  if (!hint) return resolved;
  resolved.referer = hint.referer;
  resolved.origin = hint.origin;
  return resolved;
}

export async function resolvePlaybackSource(
  input: { streamUrl: string; drm?: string; clearKey?: string; referer?: string; origin?: string },
  fetchImpl: FetchLike = fetch,
): Promise<ResolvedPlayback | null> {
  const streamUrl = input.streamUrl.trim();
  if (!streamUrl) return null;
  const dbDrm = input.drm ?? '';
  const dbKey = input.clearKey?.trim() ?? '';
  const hint = normalizeHeaderHint(input);
  const kind = mediaKind(streamUrl);
  if (kind && !isGatewayPage(streamUrl)) {
    const resolved = withHint(direct(streamUrl, kind, dbDrm, dbKey), hint);
    if (dbKey) resolved.drm = 'clearkey';
    return resolved;
  }
  if (!isGatewayPage(streamUrl)) {
    return withHint(direct(streamUrl, 'file', dbDrm, dbKey), hint);
  }

  const cacheKey = `${streamUrl}|${dbDrm}|${dbKey}|${hint?.referer ?? ''}|${hint?.origin ?? ''}`;
  const hit = cache.get(cacheKey);
  if (hit && Date.now() - hit.at < (hit.value ? SUCCESS_TTL_MS : FAILURE_TTL_MS)) return hit.value;
  const pending = inflight.get(cacheKey);
  if (pending) return pending;

  const job = (async () => {
    try {
      const resolved = await resolveGateway(streamUrl, fetchImpl, true, hint ?? undefined);
      if (!resolved) return null;
      withHint(resolved, hint);
      if (dbKey && !resolved.clearKey) {
        resolved.clearKey = dbKey;
        resolved.drm = 'clearkey';
        resolved.licenseUrl = '';
        resolved.nvAuth = '';
      } else if (resolved.clearKey) {
        resolved.drm = 'clearkey';
        resolved.licenseUrl = '';
        resolved.nvAuth = '';
      }
      return resolved;
    } catch {
      return null;
    }
  })();
  inflight.set(cacheKey, job);
  try {
    const value = await job;
    cache.set(cacheKey, { at: Date.now(), value });
    return value;
  } finally {
    inflight.delete(cacheKey);
  }
}
