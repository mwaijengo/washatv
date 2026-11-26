import { Readable } from 'node:stream';

const CHROME_UA =
  'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const EXO_UA = 'ExoPlayer';
const MEDIA_TIMEOUT_MS = 120_000;

export function mediaHeaders(referer: string, origin: string, userAgent = EXO_UA): Record<string, string> {
  const headers: Record<string, string> = {
    'User-Agent': userAgent,
    Accept: '*/*',
  };
  if (referer) headers.Referer = referer;
  if (origin) headers.Origin = origin;
  return headers;
}

export async function fetchUpstream(
  url: string,
  referer: string,
  origin: string,
): Promise<Response> {
  const first = await fetch(url, {
    headers: mediaHeaders(referer, origin, EXO_UA),
    redirect: 'follow',
    signal: AbortSignal.timeout(MEDIA_TIMEOUT_MS),
  });
  if (first.status !== 403) return first;
  await first.body?.cancel().catch(() => undefined);
  return fetch(url, {
    headers: mediaHeaders(referer, origin, CHROME_UA),
    redirect: 'follow',
    signal: AbortSignal.timeout(MEDIA_TIMEOUT_MS),
  });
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
