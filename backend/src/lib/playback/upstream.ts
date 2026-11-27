import { Readable } from 'node:stream';

const CHROME_UA =
  'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const EXO_UA = 'ExoPlayer';
const MEDIA_TIMEOUT_MS = 120_000;

function bare(userAgent: string): Record<string, string> {
  return { 'User-Agent': userAgent, Accept: '*/*' };
}

/**
 * Header attempts for a CDN fetch. Media never gets `X-Requested-With` or
 * `nv-authorizations`. Many CDNs reject a Referer on the first try and accept
 * ExoPlayer alone; others reject ExoPlayer until the gateway Referer is set.
 * The phone does not choose these. Installed apps only call this API.
 */
export function mediaHeaderAttempts(referer: string, origin: string): Record<string, string>[] {
  const withContext = (userAgent: string): Record<string, string> => {
    const headers = bare(userAgent);
    if (referer) headers.Referer = referer;
    if (origin) headers.Origin = origin;
    return headers;
  };
  const attempts = [bare(EXO_UA)];
  if (referer || origin) attempts.push(withContext(EXO_UA));
  attempts.push(withContext(CHROME_UA));
  if (referer || origin) attempts.push(bare(CHROME_UA));
  return attempts;
}

export function mediaHeaders(referer: string, origin: string, userAgent = EXO_UA): Record<string, string> {
  const headers = bare(userAgent);
  if (referer) headers.Referer = referer;
  if (origin) headers.Origin = origin;
  return headers;
}

export async function fetchUpstream(
  url: string,
  referer: string,
  origin: string,
): Promise<Response> {
  const attempts = mediaHeaderAttempts(referer, origin);
  let last: Response | null = null;
  for (const headers of attempts) {
    if (last) await last.body?.cancel().catch(() => undefined);
    last = await fetch(url, {
      headers,
      redirect: 'follow',
      signal: AbortSignal.timeout(MEDIA_TIMEOUT_MS),
    });
    if (last.status !== 401 && last.status !== 403) return last;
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
