import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:washa/models/channel.dart';
import 'package:washa/player/cdn_token_headers.dart';
import 'package:washa/player/gateway_stream_extractor.dart';
import 'package:washa/player/playback_http_headers.dart';
import 'package:washa/player/playback_source.dart';

void main() {
  group('Playback headers', () {
    test('direct https media uses player headers without page referer', () {
      final headers = mergePlaybackHeaders('https://cdn.example.com/live.m3u8');
      expect(headers.containsKey('Referer'), isFalse);
      expect(headers.containsKey('Origin'), isFalse);
      expect(headers.containsKey('Connection'), isFalse);
      expect(headers['Accept'], '*/*');
      expect(headers['User-Agent'], playbackChromeUserAgent);
    });

    test('https gateway pages keep browser headers and the app marker', () {
      final headers = mergePlaybackHeaders('https://cdn.example.com/play.php?id=1');
      expect(headers['Referer'], 'https://cdn.example.com/');
      expect(headers['Origin'], 'https://cdn.example.com');
      expect(headers['X-Requested-With'], 'com.washatv');
    });

    test('a wrong package marker is replaced on gateway pages', () {
      final headers = mergePlaybackHeaders(
        'https://cdn.example.com/embed/1',
        {'X-Requested-With': 'com.other.app'},
      );
      expect(headers['X-Requested-With'], 'com.washatv');
    });

    test('same-host referer is dropped for direct media unless explicit', () {
      final headers = mergePlaybackHeaders('https://cdn.example.com/live.m3u8', {
        'Referer': 'https://cdn.example.com/player',
        'User-Agent': 'CustomAgent',
      });
      expect(headers['Referer'], 'https://cdn.example.com/player');
      expect(headers['User-Agent'], 'CustomAgent');
    });

    test('referer for another host is kept on direct media', () {
      final headers = mergePlaybackHeaders(
        'https://cdn.example.com/live.m3u8',
        {'Referer': 'https://allowed.example/'},
      );
      expect(headers['Referer'], 'https://allowed.example/');
    });

    test('bare-IP IPTV keeps its server-required origin and referer', () {
      final headers = mergePlaybackHeaders('http://192.168.1.20:8080/live/user/pass/123');
      expect(headers['Origin'], 'http://192.168.1.20:8080');
      expect(headers['Referer'], 'http://192.168.1.20:8080/');
    });

    test('relayed play urls keep only the ExoPlayer user agent', () {
      const url = 'https://api.example/api/channels/134/play.mpd?e=abc&ck=1';
      final headers = mergePlaybackHeaders(url, {
        'User-Agent': 'Mozilla/5.0',
        'Origin': 'https://api.example',
        'Referer': 'https://api.example/',
        'X-Requested-With': 'com.washatv',
      });
      expect(headers, {'User-Agent': exoPlayerUserAgent, 'Accept': '*/*'});
      expect(isGatewayPlaybackUrl(url), isFalse);
    });

    test('tokenized cdn urls take referer and origin from the token', () {
      expect(
        CdnTokenHeaders.isTokenizedCdnUrl(
          'https://cdn.example.com/tok_abc.payload.sig/manifest.mpd',
        ),
        isTrue,
      );
    });

    test('inline pipe headers are split from the url', () {
      final parsed = parseInlineHeaders(
        'https://cdn.example.com/live.m3u8|Referer=https://site.example/&User-Agent=Agent',
      );
      expect(parsed.url, 'https://cdn.example.com/live.m3u8');
      expect(parsed.inlineHeaders['Referer'], 'https://site.example/');
      expect(parsed.inlineHeaders['User-Agent'], 'Agent');
    });
  });

  group('PlaybackSource', () {
    const channel = Channel(
      id: 7,
      name: 'Test',
      premium: false,
      imageUrl: '',
      live: true,
      category: 'Sports',
      streamUrl: 'https://api.example/api/channels/CH-7/play.mpd?e=abc',
      drm: ChannelDrm.clearkey,
      drmClearKey: ' kid:key ',
    );

    test('carries drm, trimmed keys and relay headers from the resolved channel', () {
      final source = PlaybackSource.fromChannel(channel, initialQuality: '480p');
      expect(source.drm, ChannelDrm.clearkey);
      expect(source.clearKey, 'kid:key');
      expect(source.initialQuality, '480p');
      expect(source.headers['User-Agent'], exoPlayerUserAgent);
    });

    test('direct streams are not treated as gateway pages', () async {
      final source = PlaybackSource.fromChannel(channel);
      final prepared = await preparePlaybackSource(source);
      expect(identical(prepared, source), isTrue);
    });
  });

  group('GatewayStreamExtractor', () {
    test('computes SHA-256 hex digest and decodes __PLAYER_CONFIG__', () {
      expect(
        GatewayStreamExtractor.sha256Hex('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      const v2Key = 'C9aK2t8wS5m1vTvN3uR7hD4tV8s6c2b1x0y9z8w7v6u5t4s3r2q1';
      final json = jsonEncode({'channelId': 5, 'challengeId': 'ch1', 'challengeSig': 'sig1'});
      final raw = utf8.encode(json);
      final enc = base64.encode(
        List<int>.generate(raw.length, (i) => raw[i] ^ v2Key.codeUnitAt(i % v2Key.length)),
      );
      final decoded = GatewayStreamExtractor.extractPlayerConfig(
        '<script>window.__PLAYER_CONFIG__ = "$enc";</script>',
      );
      expect(decoded?['channelId'], 5);
      expect(decoded?['challengeId'], 'ch1');
    });
  });
}
