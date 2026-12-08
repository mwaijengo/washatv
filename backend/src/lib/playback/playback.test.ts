/**
 * Run: npx tsx src/lib/playback/playback.test.ts
 */
import assert from 'node:assert/strict';
import { presentChannelPlayback } from './present.js';
import { normalizeHeaderHint, resolvePlaybackSource } from './resolve.js';
import { alignClearKeyToMpd, directoryUrl, rewriteHls, rewriteMpd } from './rewrite.js';
import { loadSlot, saveSlots, shortRelative, slotId } from './slots.js';
import { signPlaybackToken, verifyPlaybackToken } from './token.js';
import { fetchUpstream, mediaHeaderAttempts } from './upstream.js';

const secret = 'test-playback-secret-0123456789abcdef';

const play = signPlaybackToken(secret, { typ: 'play', ch: 'CH-1', exp: Math.floor(Date.now() / 1000) + 60 });
assert.equal(verifyPlaybackToken(secret, play)?.typ, 'play');
assert.equal(verifyPlaybackToken('other-secret-0123456789abcdef', play), null);
assert.equal(verifyPlaybackToken(secret, `${play}x`), null);

const mpd = `<?xml version="1.0"?>
<MPD><Period>
<AdaptationSet>
<ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"/>
<Representation id="1" bandwidth="1" width="1920" height="1080" media="https://cdn.test/hi.m4s"/>
<Representation id="2" bandwidth="1" width="1280" height="720" media="seg_$Number$.m4s" initialization="https://cdn.test/init.mp4"/>
</AdaptationSet>
</Period></MPD>`;
const rewritten = rewriteMpd(mpd, {
  baseUrl: 'https://api.test/api/playback/dash/tok/',
  relay: (url) => `https://api.test/relay?u=${encodeURIComponent(url)}`,
  drm: 'clearkey',
  maxHeight: 720,
});
assert.equal(rewritten.includes('height="1080"'), false);
assert.equal(rewritten.includes('edef8ba9'), false);
assert.equal(rewritten.includes('1077efec-c0b2-4d02-ace3-3c1e52e2fb4b'), true);
assert.match(rewritten, /<BaseURL>https:\/\/api\.test\/api\/playback\/dash\/tok\/<\/BaseURL>/);
assert.match(rewritten, /media="seg_\$Number\$\.m4s"/);
assert.match(rewritten, /initialization="https:\/\/api\.test\/relay\?u=/);
assert.equal(rewritten.includes('cdn.test/long'), false);

const templated = rewriteMpd(
  '<MPD><Period><BaseURL>https://cdn.test/long/?token=secret</BaseURL><SegmentTemplate initialization="init.mp4" media="seg_$Number$.m4s"/></Period></MPD>',
  {
    baseUrl: 'https://api.test/api/playback/m/dir/',
    mpdUrl: 'https://cdn.test/dash/a.mpd',
    relay: (url) => `SHORT:${url}`,
    drm: 'none',
    maxHeight: 10_000,
  },
);
assert.equal(templated.includes('cdn.test/long'), false);
assert.match(templated, /initialization="SHORT:https:\/\/cdn\.test\/dash\/init\.mp4"/);
assert.match(templated, /media="seg_\$Number\$\.m4s"/);
assert.match(templated, /<BaseURL>https:\/\/api\.test\/api\/playback\/m\/dir\/<\/BaseURL>/);

const dir = directoryUrl('https://cdn.test/live/a.mpd?token=LONG');
assert.equal(shortRelative(dir, 'https://cdn.test/live/init.mp4'), 'init.mp4');
assert.equal(shortRelative(dir, `https://cdn.test/live/init.mp4?${'x'.repeat(90)}`), null);
assert.equal(slotId(secret, 'dir', dir, '').length < 80, true);

const live = rewriteMpd(
  '<MPD type="dynamic" minimumUpdatePeriod="PT2S"><Period></Period></MPD>',
  { baseUrl: 'https://cdn.test/dash/', relay: (url) => url, drm: 'none', maxHeight: 10_000 },
);
assert.match(live, /suggestedPresentationDelay="PT15S"/);
assert.match(live, /minimumUpdatePeriod="PT4S"/);

const shortWindowLive = rewriteMpd(
  '<MPD type="dynamic" timeShiftBufferDepth="PT20S" minimumUpdatePeriod="PT6S"><Period></Period></MPD>',
  { baseUrl: 'https://cdn.test/dash/', relay: (url) => url, drm: 'none', maxHeight: 10_000 },
);
assert.match(shortWindowLive, /suggestedPresentationDelay="PT9S"/);
assert.match(shortWindowLive, /minimumUpdatePeriod="PT6S"/);

const hls = rewriteHls(
  '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhttps://cdn.test/a.m3u8\n',
  'https://cdn.test/master.m3u8',
  (url) => `https://api.test/relay?u=${encodeURIComponent(url)}`,
);
assert.equal(hls.includes('\nhttps://cdn.test/'), false);
assert.match(hls, /https:\/\/api\.test\/relay\?u=/);

const direct = await resolvePlaybackSource({
  streamUrl: 'https://cdn.test/live.m3u8',
  drm: 'none',
  clearKey: '',
});
assert.equal(direct?.kind, 'hls');
assert.equal(direct?.mediaUrl, 'https://cdn.test/live.m3u8');

const gateway = await resolvePlaybackSource(
  { streamUrl: 'https://nur.test/v2/player.php?channel=1', drm: 'widevine', clearKey: '' },
  (async () =>
    new Response(
      JSON.stringify({
        stream_url: 'https://cdn.test/AzamSport1.mpd',
        clear_key: '00112233445566778899aabbccddeeff:ffeeddccbbaa99887766554433221100',
        licenseUrl: 'https://license.test/wv',
      }),
      { status: 200, headers: { 'content-type': 'application/json' } },
    )) as typeof fetch,
);
assert.equal(gateway?.drm, 'clearkey');
assert.equal(gateway?.kind, 'dash');
assert.equal(gateway?.licenseUrl, '');
assert.match(gateway?.clearKey ?? '', /00112233/);

const presented = await presentChannelPlayback({
  baseUrl: 'https://api.test',
  secret,
  channelId: 'CH-prem',
  streamUrl: 'https://cdn.test/prem.mpd',
  drm: 'clearkey',
  clearKey: 'kid:key',
});
assert.match(presented?.stream_url ?? '', /\/api\/channels\/CH-prem\/play\.mpd\?e=/);
assert.equal(presented?.drm, 'clearkey');
assert.equal(presented?.drm_clear_key, 'kid:key');
assert.equal(presented?.stream_url.includes('cdn.test'), false);

assert.equal(
  alignClearKeyToMpd(
    '<ContentProtection cenc:default_KID="c31df160-0afc-3379-9eca-c543331803f2"/>',
    '00112233445566778899aabbccddeeff',
  ),
  'c31df160-0afc-3379-9eca-c543331803f2:00112233445566778899aabbccddeeff',
);
assert.equal(
  alignClearKeyToMpd(
    '<ContentProtection cenc:default_KID="c31df160-0afc-3379-9eca-c543331803f2"/>',
    'c31df160-0afc-3379-9eca-c543331803f2:aabb',
  ),
  'c31df160-0afc-3379-9eca-c543331803f2:aabb',
);

const bare = mediaHeaderAttempts('https://cdn.test/live.mpd', '', '');
assert.equal(bare[0].headers['User-Agent'], 'ExoPlayer');
assert.equal('Referer' in bare[0].headers, false);
assert.equal(bare[1].headers['User-Agent'].includes('Chrome'), true);
const withGateway = mediaHeaderAttempts('https://cdn.test/a.mpd', 'https://nur.test/', 'https://nur.test');
assert.equal(withGateway[0].headers['User-Agent'], 'ExoPlayer');
assert.equal(withGateway[0].headers.Referer, 'https://nur.test/');
assert.equal(withGateway.some((item) => item.bare && !('Referer' in item.headers)), true);
assert.equal(withGateway.some((item) => 'X-Requested-With' in item.headers || 'nv-authorizations' in item.headers), false);
const php = mediaHeaderAttempts('https://nur.test/stream.php', 'https://nur.test/', 'https://nur.test');
assert.equal(php[0].headers['X-Requested-With'], 'com.washatv');
assert.equal(php.some((item) => item.bare && !('X-Requested-With' in item.headers)), true);

// Plain CDN channel with no known Referer: bare first, then the CDN's own origin.
assert.equal(bare.length, 4);
const ownOrigin = bare.filter((item) => item.headers.Referer);
assert.equal(ownOrigin.length, 2);
assert.equal(ownOrigin[0].headers.Referer, 'https://cdn.test/');
assert.equal(ownOrigin[0].headers.Origin, 'https://cdn.test');
assert.equal(ownOrigin[0].headers['User-Agent'], 'ExoPlayer');
assert.equal(ownOrigin[1].headers['User-Agent'].includes('Chrome'), true);
// Gateway Referer is kept first and the CDN's own origin is added as another option.
assert.equal(withGateway.length, 6);
assert.equal(withGateway.some((item) => item.headers.Referer === 'https://cdn.test/'), true);
// When the gateway and the CDN share a host the pairs collapse instead of repeating.
const sameHost = mediaHeaderAttempts('https://nur.test/a.mpd', 'https://nur.test/', 'https://nur.test');
assert.equal(sameHost.length, 4);
// Ranged requests keep their Range and disable compression on every segment attempt.
assert.equal(
  mediaHeaderAttempts('https://cdn.test/a.m4s', '', '', 'bytes=0-9').every(
    (item) => item.headers.Range === 'bytes=0-9' && item.headers['Accept-Encoding'] === 'identity',
  ),
  true,
);

const originalFetch = globalThis.fetch;
const upstreamHeaders: Record<string, string>[] = [];
globalThis.fetch = (async (_input: string | URL | Request, init?: RequestInit) => {
  const headers = init?.headers as Record<string, string> | undefined;
  upstreamHeaders.push(headers ?? {});
  return new Response(
    headers?.['User-Agent'] === 'ExoPlayer'
      ? '<html>Access denied</html>'
      : '#EXTM3U\n#EXT-X-VERSION:3\n',
    { status: 200 },
  );
}) as typeof fetch;
try {
  const upstreamPlaylist = await fetchUpstream('https://header-probe.test/live.m3u8', '', '');
  assert.match(await upstreamPlaylist.text(), /^#EXTM3U/);
  assert.equal(upstreamHeaders.length >= 2, true);
} finally {
  globalThis.fetch = originalFetch;
}

// Channel Referer / Origin typed in the admin app.
assert.equal(normalizeHeaderHint({}), null);
assert.equal(normalizeHeaderHint({ referer: '  ', origin: '' }), null);
assert.deepEqual(normalizeHeaderHint({ referer: 'https://sokamax.live/embed/1?x=2' }), {
  referer: 'https://sokamax.live/embed/1?x=2',
  origin: 'https://sokamax.live',
});
assert.deepEqual(normalizeHeaderHint({ origin: 'https://sokamax.live/some/path' }), {
  referer: 'https://sokamax.live/',
  origin: 'https://sokamax.live',
});
assert.deepEqual(normalizeHeaderHint({ referer: 'sokamax.live' }), {
  referer: 'https://sokamax.live/',
  origin: 'https://sokamax.live',
});
assert.equal(normalizeHeaderHint({ referer: 'javascript:alert(1)' }), null);

const hinted = await resolvePlaybackSource({
  streamUrl: 'https://cdn.test/live.mpd',
  referer: 'https://sokamax.live/embed/1',
});
assert.equal(hinted?.referer, 'https://sokamax.live/embed/1');
assert.equal(hinted?.origin, 'https://sokamax.live');
const hintedAttempts = mediaHeaderAttempts('https://cdn.test/live.mpd', hinted!.referer, hinted!.origin);
assert.equal(hintedAttempts[0].headers.Referer, 'https://sokamax.live/embed/1');
assert.equal(hintedAttempts[0].headers.Origin, 'https://sokamax.live');

// The gateway page itself is opened with the typed Referer / Origin, and the result keeps them.
const seen: Record<string, string>[] = [];
const viaGateway = await resolvePlaybackSource(
  { streamUrl: 'https://nur.test/v2/player.php?channel=9', origin: 'https://sokamax.live' },
  (async (_url: string | URL | Request, init?: RequestInit) => {
    seen.push((init?.headers ?? {}) as Record<string, string>);
    return new Response(JSON.stringify({ stream_url: 'https://cdn.test/live9.m3u8' }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  }) as typeof fetch,
);
assert.equal(seen[0].Origin, 'https://sokamax.live');
assert.equal(seen[0].Referer, 'https://sokamax.live/');
assert.equal(viaGateway?.referer, 'https://sokamax.live/');
assert.equal(viaGateway?.mediaUrl, 'https://cdn.test/live9.m3u8');

const relativeGateway = await resolvePlaybackSource(
  { streamUrl: 'https://relative-gateway.test/v2/player.php?channel=relative' },
  (async () =>
    new Response(JSON.stringify({ stream_url: '../hls/live.m3u8?token=abc' }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    })) as typeof fetch,
);
assert.equal(relativeGateway?.kind, 'hls');
assert.equal(relativeGateway?.mediaUrl, 'https://relative-gateway.test/hls/live.m3u8?token=abc');

// Gateway pages that hide the stream behind a base64 XOR (encryptedMpd + keyPart).
const xor = (plain: string, key: string) =>
  Buffer.from(Buffer.from(plain).map((b, i) => b ^ key.charCodeAt(i % key.length))).toString('base64');
const encryptedPage = `<html><script>
const keyPart = "k3yPart99";
const encryptedMpd = "${xor('https://cdn.test/enc/live.mpd', 'k3yPart99')}";
const encryptedClearKey = "${xor('aabbccddeeff00112233445566778899:00112233445566778899aabbccddeeff', 'k3yPart99')}";
</script></html>`;
const viaEncrypted = await resolvePlaybackSource(
  { streamUrl: 'https://nur.test/v2/embed.php?app=a&key=b' },
  (async () => new Response(encryptedPage, { status: 200 })) as typeof fetch,
);
assert.equal(viaEncrypted?.mediaUrl, 'https://cdn.test/enc/live.mpd');
assert.equal(viaEncrypted?.kind, 'dash');
assert.equal(viaEncrypted?.drm, 'clearkey');
assert.equal(viaEncrypted?.clearKey, 'aabbccddeeff00112233445566778899:00112233445566778899aabbccddeeff');
assert.equal(viaEncrypted?.referer, 'https://nur.test/');

// Two-step k2 handshake gateway: window.__PLAYER_CONFIG__ -> POST api/stream_handshake.php -> XOR payload.
const v2Key = 'C9aK2t8wS5m1vTvN3uR7hD4tV8s6c2b1x0y9z8w7v6u5t4s3r2q1';
const hsConfig = xor(
  JSON.stringify({
    channelId: 5,
    packageName: 'com.washatv',
    challengeId: 'chal-1',
    challengeExp: 1796696765,
    challengeSig: 'sig-1',
    hsToken: 'hs-1',
  }),
  v2Key,
);
const hsHtml = `<html><script>window.__PLAYER_CONFIG__ = "${hsConfig}";
fetch('/v2/api/stream_handshake.php', { method: 'POST' });</script></html>`;
const viaHandshake = await resolvePlaybackSource(
  { streamUrl: 'https://nur.test/v2/player.php?channel=5' },
  (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    if (url.includes('stream_handshake.php')) {
      const body = JSON.parse(String(init?.body ?? '{}')) as Record<string, unknown>;
      assert.equal(body.channelId, 5);
      assert.equal(body.challengeId, 'chal-1');
      assert.equal(typeof body.proof, 'string');
      return new Response(
        JSON.stringify({
          success: true,
          keyPart: 'hsKey123',
          payload: xor('https://cdn.test/hs/manifest.mpd', 'hsKey123'),
          keys: xor('11223344556677889900aabbccddeeff:ffeeddccbbaa00998877665544332211', 'hsKey123'),
        }),
        { status: 200, headers: { 'content-type': 'application/json' } },
      );
    }
    return new Response(hsHtml, { status: 200 });
  }) as typeof fetch,
);
assert.equal(viaHandshake?.mediaUrl, 'https://cdn.test/hs/manifest.mpd');
assert.equal(viaHandshake?.kind, 'dash');
assert.equal(viaHandshake?.drm, 'clearkey');
assert.equal(viaHandshake?.clearKey, '11223344556677889900aabbccddeeff:ffeeddccbbaa00998877665544332211');

// Slots: a live playlist lists the same segments again and again. Only new ones may hit the database,
// and a segment request for a known slot must not query at all.
let dbCalls = 0;
const fakePool = {
  query: async (sql: string) => {
    dbCalls += 1;
    return { rowCount: 0, rows: [], command: sql.slice(0, 6) };
  },
} as unknown as Parameters<typeof saveSlots>[0];
const seg = (n: number) => ({
  id: slotId(secret, 'file', `https://cdn.test/seg${n}.ts`, ''),
  kind: 'file' as const,
  url: `https://cdn.test/seg${n}.ts`,
  referer: '',
  origin: '',
});
await saveSlots(fakePool, [seg(1), seg(2), seg(3)]);
const afterFirst = dbCalls;
assert.equal(afterFirst > 0, true);
await saveSlots(fakePool, [seg(1), seg(2), seg(3)]);
assert.equal(dbCalls, afterFirst);
await saveSlots(fakePool, [seg(2), seg(3), seg(4)]);
assert.equal(dbCalls, afterFirst + 1);
const before = dbCalls;
assert.equal((await loadSlot(fakePool, seg(4).id))?.url, 'https://cdn.test/seg4.ts');
assert.equal(dbCalls, before);
assert.equal(await loadSlot(fakePool, 'unknown-id'), null);

console.log('playback tests ok');
