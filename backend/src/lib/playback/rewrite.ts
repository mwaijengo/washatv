const CLEARKEY_UUID = 'urn:uuid:1077efec-c0b2-4d02-ace3-3c1e52e2fb4b';
const WIDEVINE_UUID = 'urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed';

function xmlEscape(value: string): string {
  return value.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');
}

function schemeOf(block: string): string {
  return /schemeIdUri=["']([^"']+)["']/i.exec(block)?.[1]?.toLowerCase() ?? '';
}

/** Drop video representations above the DRM height cap (720 ClearKey, 480 Widevine). */
export function capMpdVideoHeight(xml: string, maxHeight: number): string {
  if (!Number.isFinite(maxHeight) || maxHeight <= 0 || maxHeight >= 10_000) return xml;
  const drop = (block: string, height: string) => (Number(height) > maxHeight ? '' : block);
  return xml
    .replace(/<Representation\b[^>]*\bheight=["'](\d+)["'][^>]*>[\s\S]*?<\/Representation>/gi, drop)
    .replace(/<Representation\b[^>]*\bheight=["'](\d+)["'][^>]*\/>/gi, drop);
}

function rewriteContentProtection(xml: string, drm: 'clearkey' | 'widevine' | 'none'): string {
  if (drm === 'none') return xml;
  const next = xml.replace(
    /<ContentProtection\b[^>]*\/>|<ContentProtection\b[\s\S]*?<\/ContentProtection>/gi,
    (block) => {
      const scheme = schemeOf(block);
      const clearKey = scheme.includes('1077efec');
      const widevine = scheme.includes('edef8ba9');
      const cenc = scheme.includes('mp4protection') || scheme.includes('cenc');
      if (drm === 'clearkey') return clearKey || cenc ? block : '';
      if (widevine || cenc) return block;
      return '';
    },
  );
  if (drm === 'clearkey' && !next.toLowerCase().includes('1077efec')) {
    const tag = `<ContentProtection schemeIdUri="${CLEARKEY_UUID}" value="ClearKey"/>`;
    if (/<AdaptationSet\b[^>]*>/i.test(next)) {
      return next.replace(/<AdaptationSet\b[^>]*>/gi, (open) => `${open}${tag}`);
    }
    return next.replace(/<Period\b[^>]*>/i, (open) => `${open}${tag}`);
  }
  if (drm === 'widevine' && !next.toLowerCase().includes('edef8ba9')) {
    const tag = `<ContentProtection schemeIdUri="${WIDEVINE_UUID}" value="Widevine"/>`;
    if (/<AdaptationSet\b[^>]*>/i.test(next)) {
      return next.replace(/<AdaptationSet\b[^>]*>/gi, (open) => `${open}${tag}`);
    }
  }
  return next;
}

function parseIsoDurationSeconds(raw: string | undefined): number | null {
  if (!raw) return null;
  const m = /^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?)?$/i.exec(raw.trim());
  if (!m) return null;
  const days = Number(m[1] ?? 0);
  const hours = Number(m[2] ?? 0);
  const mins = Number(m[3] ?? 0);
  const secs = Number(m[4] ?? 0);
  const total = days * 86400 + hours * 3600 + mins * 60 + secs;
  return Number.isFinite(total) && total > 0 ? total : null;
}

/**
 * Give live DASH streams a steady cushion behind the live edge without
 * exceeding the manifest's timeShiftBufferDepth or starving SegmentTimeline
 * refreshes (stretching minimumUpdatePeriod too far causes periodic pauses).
 */
function steadyLiveMpd(xml: string): string {
  if (!/type=["']dynamic["']/i.test(xml)) return xml;
  let out = xml;
  const depthRaw = /timeShiftBufferDepth=["']([^"']+)["']/i.exec(out)?.[1];
  const depthSec = parseIsoDurationSeconds(depthRaw);
  const targetDelay = depthSec
    ? Math.max(6, Math.min(15, Math.floor(depthSec * 0.45)))
    : 15;
  const delayAttr = `suggestedPresentationDelay="PT${targetDelay}S"`;
  if (/suggestedPresentationDelay=/i.test(out)) {
    out = out.replace(/suggestedPresentationDelay=["'][^"']*["']/i, delayAttr);
  } else {
    out = out.replace(/<MPD\b/i, `<MPD ${delayAttr}`);
  }
  const updateMatch = /minimumUpdatePeriod=["']([^"']+)["']/i.exec(out);
  if (updateMatch) {
    const updateSec = parseIsoDurationSeconds(updateMatch[1]);
    if (updateSec !== null && updateSec < 4) {
      out = out.replace(/minimumUpdatePeriod=["'][^"']*["']/i, 'minimumUpdatePeriod="PT4S"');
    }
  }
  return out;
}

export function rewriteMpd(
  xml: string,
  opts: {
    baseUrl: string;
    /** Manifest url. Relative refs are made absolute before `relay` sees them. */
    mpdUrl?: string;
    relay: (absolute: string) => string;
    drm: 'clearkey' | 'widevine' | 'none';
    maxHeight: number;
  },
): string {
  let out = steadyLiveMpd(capMpdVideoHeight(xml, opts.maxHeight));
  out = rewriteContentProtection(out, opts.drm);
  // Drop every CDN BaseURL. One short BaseURL below is what Exo resolves against.
  out = out.replace(/<(?:[A-Za-z0-9]+:)?BaseURL\b[^>]*>[\s\S]*?<\/(?:[A-Za-z0-9]+:)?BaseURL>/gi, '');
  out = out.replace(/<(?:[A-Za-z0-9]+:)?BaseURL\b[^>]*\/>/gi, '');
  out = out.replace(/\b(media|initialization|sourceURL|url)="([^"]+)"/gi, (all, attr: string, ref: string) => {
    const raw = ref.trim();
    if (!raw || raw.includes('$')) return all;
    const abs = /^https?:\/\//i.test(raw) || !opts.mpdUrl ? raw : resolveAgainst(opts.mpdUrl, raw);
    if (!/^https?:\/\//i.test(abs)) return all;
    return `${attr}="${xmlEscape(opts.relay(abs))}"`;
  });
  const base = xmlEscape(opts.baseUrl.endsWith('/') ? opts.baseUrl : `${opts.baseUrl}/`);
  const baseTag = `<BaseURL>${base}</BaseURL>`;
  if (/<([A-Za-z0-9]+:)?Period\b[^>]*>/i.test(out)) {
    out = out.replace(/<([A-Za-z0-9]+:)?Period\b[^>]*>/gi, (open) => `${open}${baseTag}`);
  } else if (/<([A-Za-z0-9]+:)?MPD\b[^>]*>/i.test(out)) {
    out = out.replace(/<([A-Za-z0-9]+:)?MPD\b[^>]*>/i, (open) => `${open}${baseTag}`);
  }
  return out;
}

export function resolveAgainst(base: string, ref: string): string {
  try {
    return new URL(ref, base).toString();
  } catch {
    return ref;
  }
}

export function rewriteHls(playlist: string, playlistUrl: string, relay: (absolute: string) => string): string {
  return playlist
    .split(/\r?\n/)
    .map((line) => {
      const trimmed = line.trim();
      if (!trimmed) return line;
      if (trimmed.startsWith('#')) {
        return line.replace(/URI=["']([^"']+)["']/gi, (_all, uri: string) => {
          return `URI="${relay(resolveAgainst(playlistUrl, uri))}"`;
        });
      }
      return relay(resolveAgainst(playlistUrl, trimmed));
    })
    .join('\n');
}

/**
 * Pair a bare content key with the manifest's `default_KID`.
 * A key whose kid does not match makes ExoPlayer wait forever instead of failing.
 */
export function alignClearKeyToMpd(xml: string, clearKey: string): string {
  const kid = /default_KID=["']([0-9a-fA-F-]{32,36})["']/i.exec(xml)?.[1];
  const raw = clearKey.trim();
  if (!kid || !raw || raw.startsWith('{') || raw.startsWith('[') || raw.includes(';') || raw.includes('|')) {
    return raw;
  }
  const compact = kid.replace(/-/g, '').toLowerCase();
  if (raw.toLowerCase().replace(/-/g, '').includes(compact)) return raw;
  const material = raw.includes(':') ? raw.slice(raw.indexOf(':') + 1).trim() : raw;
  if (!material) return raw;
  return `${kid}:${material}`;
}

export function directoryOf(url: string): string {
  const u = new URL(url);
  const path = u.pathname.endsWith('/') ? u.pathname : u.pathname.replace(/[^/]*$/, '');
  return `${u.origin}${path}`;
}

/** Directory of a manifest, keeping the signed query the CDN expects on each segment. */
export function directoryUrl(url: string): string {
  const u = new URL(url);
  const path = u.pathname.endsWith('/') ? u.pathname : u.pathname.replace(/[^/]*$/, '');
  u.pathname = path.endsWith('/') ? path : `${path}/`;
  return u.toString();
}
