import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:washa/player/gateway_stream_extractor.dart';
import 'package:washa/player/playback_http_headers.dart';

/// Resolves PHP/embed gateway pages (Sokamax-style) into a direct DASH/HLS stream.
/// Mirrors Washa [GatewayEmbedResolver]: warm embed page → player.php?api=1 → MPD + DRM.
class EmbedApiResolved {
  const EmbedApiResolved({
    required this.streamUrl,
    required this.streamType,
    required this.licenseUrl,
    required this.headers,
    this.authToken = '',
    this.clearKey = '',
    this.drmType = '',
  });

  final String streamUrl;
  final String streamType;
  final String licenseUrl;
  final String authToken;
  final String clearKey;
  final String drmType;
  final Map<String, String> headers;
}

class EmbedApiResolver {
  EmbedApiResolver._();

  static const _package = playbackAppPackageMarker;
  static const _cacheTtl = Duration(seconds: 60);
  static final Map<String, ({EmbedApiResolved value, DateTime at})> _cache = {};
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: true,
      validateStatus: (code) => code != null && code < 500,
    ),
  );

  static bool isEmbedApiPlayer(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final path = uri.path.toLowerCase();
    if (path.contains('embed.php') || path.contains('player.php') || path.contains('/v2/player')) {
      return true;
    }
    return false;
  }

  static bool isGatewayUrl(String rawUrl) {
    if (isEmbedApiPlayer(rawUrl)) return true;
    return isGatewayPlaybackUrl(rawUrl);
  }

  static Future<EmbedApiResolved?> resolve(
    String rawUrl, {
    String packageName = playbackAppPackageMarker,
    Map<String, String> hint = const {},
  }) async {
    final url = rawUrl.trim();
    if (url.isEmpty) return null;

    final cached = _cache[url];
    if (cached != null && DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.value;
    }

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resolved = await _resolveOnce(url, packageName, hint);
        if (resolved != null) {
          _cache[url] = (value: resolved, at: DateTime.now());
          return resolved;
        }
      } catch (e) {
        lastError = e;
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
    }
    debugPrint('EmbedApiResolver failed: $lastError');
    return null;
  }

  static final _random = Random.secure();

  static void _storeCookies(Map<String, String> jar, Headers headers) {
    final setCookies = headers['set-cookie'];
    if (setCookies == null) return;
    for (final line in setCookies) {
      final pair = line.split(';').first;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      jar[pair.substring(0, eq).trim()] = pair.substring(eq + 1).trim();
    }
  }

  static String _cookieHeader(Map<String, String> jar) =>
      jar.entries.map((e) => '${e.key}=${e.value}').join('; ');

  static Future<EmbedApiResolved?> _resolveOnce(
    String url,
    String packageName,
    Map<String, String> hint,
  ) async {
    final headers = Map<String, String>.from(mergePlaybackHeaders(url, hint.isEmpty ? null : hint));
    headers['X-Requested-With'] = packageName;
    final jar = <String, String>{};

    // Warm cookies / app gate on the embed page (same as Washa).
    final pageResp = await _dio.get<String>(
      url,
      options: Options(
        headers: headers,
        responseType: ResponseType.plain,
      ),
    );
    _storeCookies(jar, pageResp.headers);
    final pageUrl = pageResp.realUri.toString().isNotEmpty ? pageResp.realUri.toString() : url;
    final pageHtml = pageResp.data ?? '';
    if (pageHtml.contains('App Haijatambuliwa')) {
      debugPrint('EmbedApiResolver: app not recognized');
      return null;
    }

    final trimmed = pageHtml.trimLeft();
    if (trimmed.startsWith('{')) {
      final parsed = _parseApiJson(trimmed, pageUrl, packageName, hint);
      if (parsed != null) return parsed;
    }

    final bootstrap = _extractJsObject(pageHtml, '__PLAYBACK_BOOTSTRAP__');
    if (bootstrap != null) {
      final parsed = _parseApiJson(bootstrap, pageUrl, packageName, hint);
      if (parsed != null) return parsed;
    }

    if (trimmed.startsWith('<?xml') || trimmed.startsWith('<MPD')) {
      final originUri = Uri.parse(pageUrl);
      final origin = '${originUri.scheme}://${originUri.authority}';
      return EmbedApiResolved(
        streamUrl: pageUrl,
        streamType: 'DASH',
        licenseUrl: '',
        headers: {
          'User-Agent': playbackChromeUserAgent,
          'Referer': hint['Referer'] ?? '$origin/',
          'Origin': hint['Origin'] ?? origin,
        },
      );
    }

    // Encrypted PHP HTML fields (XOR) — Washa gateway_stream_extractor.
    final extracted = GatewayStreamExtractor.extract(pageHtml);
    if (extracted != null && extracted.streamUrl.startsWith('http')) {
      return _fromExtracted(extracted, pageUrl, hint: hint);
    }

    final handshake = await _resolveHandshake(pageUrl, pageHtml, headers, jar, packageName, hint);
    if (handshake != null) return handshake;

    final streamAssign = RegExp(
      r'''streamUrl\s*=\s*["'](https?://[^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(pageHtml)?.group(1);
    if (streamAssign != null && streamAssign.isNotEmpty) {
      final media = _unescape(streamAssign);
      final originUri = Uri.parse(pageUrl);
      final origin = '${originUri.scheme}://${originUri.authority}';
      return EmbedApiResolved(
        streamUrl: media,
        streamType: media.toLowerCase().contains('.m3u8') ? 'HLS' : 'DASH',
        licenseUrl: '',
        headers: {
          'User-Agent': playbackChromeUserAgent,
          'Referer': hint['Referer'] ?? '$origin/',
          'Origin': hint['Origin'] ?? origin,
        },
      );
    }

    final apiUrl = _findApiUrl(pageUrl, pageHtml);
    if (apiUrl == null) return null;

    final cookie = _cookieHeader(jar);
    final apiHeaders = Map<String, String>.from(headers)
      ..['Accept'] = 'application/json, text/plain, */*'
      ..['X-Requested-With'] = packageName;
    if (cookie.isNotEmpty) apiHeaders['Cookie'] = cookie;

    final apiResp = await _dio.get<String>(
      apiUrl,
      options: Options(
        headers: apiHeaders,
        responseType: ResponseType.plain,
      ),
    );
    _storeCookies(jar, apiResp.headers);
    final apiBody = apiResp.data ?? '';
    final resolvedApiUrl = apiResp.realUri.toString().isNotEmpty ? apiResp.realUri.toString() : apiUrl;

    final parsedJson = _parseApiJson(apiBody, resolvedApiUrl, packageName, hint);
    if (parsedJson != null) return parsedJson;

    final apiExtracted = GatewayStreamExtractor.extract(apiBody);
    if (apiExtracted != null && apiExtracted.streamUrl.startsWith('http')) {
      return _fromExtracted(apiExtracted, resolvedApiUrl, hint: hint);
    }
    return null;
  }

  static Future<EmbedApiResolved?> _resolveHandshake(
    String pageUrl,
    String html,
    Map<String, String> baseHeaders,
    Map<String, String> jar,
    String packageName,
    Map<String, String> hint,
  ) async {
    final cfg = GatewayStreamExtractor.extractPlayerConfig(html);
    if (cfg == null) return null;
    final challengeId = cfg['challengeId']?.toString().trim() ?? '';
    final challengeSig = cfg['challengeSig']?.toString().trim() ?? '';
    final channelId = cfg['channelId'];
    if (challengeId.isEmpty || challengeSig.isEmpty || channelId == null) return null;

    final hsPath = RegExp(
          r'''fetch\s*\(\s*["']([^"']*stream_handshake[^"']*)["']''',
          caseSensitive: false,
        ).firstMatch(html)?.group(1)?.trim() ??
        'api/stream_handshake.php';
    final hsUrl = _absolutize(pageUrl, _unescape(hsPath));
    final didBytes = List<int>.generate(16, (_) => _random.nextInt(256));
    final did = 'k2d_${didBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
    final fp = GatewayStreamExtractor.sha256Hex('1080x1920x24|8|8|Linux|en-US|Africa/Dar_es_Salaam');
    final proof = GatewayStreamExtractor.sha256Hex('$challengeSig|$did|$fp');
    final pkg = (cfg['packageName']?.toString().trim().isNotEmpty == true)
        ? cfg['packageName'].toString().trim()
        : packageName;
    final originUri = Uri.parse(pageUrl);
    final origin = '${originUri.scheme}://${originUri.authority}';
    final cookieParts = <String>[
      if (jar.isNotEmpty) _cookieHeader(jar),
      'k2_device_id=${Uri.encodeComponent(did)}',
      'k2_fp=${Uri.encodeComponent(fp)}',
    ];
    final hsHeaders = Map<String, String>.from(baseHeaders)
      ..['Accept'] = 'application/json, text/plain, */*'
      ..['Content-Type'] = 'application/json'
      ..['X-Device-Id'] = did
      ..['X-Device-Fingerprint'] = fp
      ..['X-App-Package'] = pkg
      ..['X-Requested-With'] = pkg
      ..['Referer'] = pageUrl
      ..['Origin'] = origin
      ..['Cookie'] = cookieParts.join('; ');

    final resp = await _dio.post<String>(
      hsUrl,
      data: jsonEncode({
        'challengeId': challengeId,
        'challengeExp': cfg['challengeExp'] ?? 0,
        'challengeSig': challengeSig,
        'channelId': channelId,
        'packageName': pkg,
        'device_id': did,
        'fingerprint': fp,
        'hsToken': cfg['hsToken']?.toString() ?? '',
        'proof': proof,
      }),
      options: Options(headers: hsHeaders, responseType: ResponseType.plain),
    );
    _storeCookies(jar, resp.headers);
    if ((resp.statusCode ?? 500) >= 400) return null;
    try {
      final json = jsonDecode(resp.data ?? '');
      if (json is! Map) return null;
      final keyPart = json['keyPart']?.toString() ?? '';
      final payload = json['payload']?.toString() ?? '';
      final streamUrl = (keyPart.isNotEmpty && payload.isNotEmpty)
          ? GatewayStreamExtractor.xorDecrypt(payload, keyPart)
          : '';
      if (streamUrl.isEmpty) return null;
      final absStream = _absolutize(pageUrl, streamUrl);
      final keysEnc = json['keys']?.toString() ?? '';
      final licEnc = json['licenseUrl']?.toString() ?? '';
      final tokEnc = json['authToken']?.toString() ?? '';
      final clearKey = keysEnc.isNotEmpty ? GatewayStreamExtractor.xorDecrypt(keysEnc, keyPart) : '';
      final rawLic = licEnc.isNotEmpty ? GatewayStreamExtractor.xorDecrypt(licEnc, keyPart) : '';
      final lic = rawLic.isNotEmpty ? _absolutize(pageUrl, rawLic) : '';
      final authTok = tokEnc.isNotEmpty ? GatewayStreamExtractor.xorDecrypt(tokEnc, keyPart) : '';
      return _fromExtracted(
        GatewayExtracted(
          streamUrl: absStream,
          isHls: absStream.toLowerCase().contains('.m3u8'),
          licenseUrl: clearKey.isNotEmpty ? '' : lic,
          authToken: clearKey.isNotEmpty ? '' : authTok,
          clearKeyRaw: clearKey,
        ),
        pageUrl,
        hint: hint,
      );
    } catch (_) {
      return null;
    }
  }

  static EmbedApiResolved? _parseApiJson(
    String body,
    String pageUrl,
    String packageName,
    Map<String, String> hint,
  ) {
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
    if (data == null) return null;

    final rawMedia = (data['mpdPath'] ??
            data['mpd_path'] ??
            data['stream_url'] ??
            data['streamUrl'] ??
            data['url'] ??
            '')
        .toString()
        .trim();
    if (rawMedia.isEmpty) return null;
    final media = _absolutize(pageUrl, rawMedia);
    if (!media.startsWith('http://') && !media.startsWith('https://')) return null;

    var clearKey = '';
    for (final key in ['clear_key', 'clearKey', 'drmClearKey', 'drm_clear_key', 'clearKeyHex']) {
      final v = data[key];
      if (v is String && v.trim().isNotEmpty) {
        clearKey = v.trim();
        break;
      }
      if (v is Map) {
        clearKey = jsonEncode(v);
        break;
      }
    }
    if (clearKey.isEmpty && data['keys'] is List) {
      clearKey = jsonEncode({'keys': data['keys']});
    }

    final rawLic = (data['licenseUrl'] ?? data['license_url'] ?? '').toString().trim();
    final licenseUrl = clearKey.isEmpty && rawLic.isNotEmpty ? _absolutize(pageUrl, rawLic) : '';
    final authToken = clearKey.isEmpty
        ? (data['authXmlToken'] ?? data['authToken'] ?? data['nv-authorizations'] ?? '').toString().trim()
        : '';

    final originUri = Uri.parse(pageUrl);
    final origin = '${originUri.scheme}://${originUri.authority}';
    final isPhpMedia = media.split('?').first.split('#').first.toLowerCase().endsWith('.php');
    final outHeaders = <String, String>{
      'User-Agent': playbackChromeUserAgent,
      'Referer': hint['Referer'] ?? '$origin/',
      'Origin': hint['Origin'] ?? origin,
      if (isPhpMedia) 'X-Requested-With': packageName,
    };
    if (authToken.isNotEmpty) {
      outHeaders['nv-authorizations'] = authToken;
    }
    final drmType = clearKey.isNotEmpty
        ? 'CLEARKEY'
        : (licenseUrl.isNotEmpty ? 'WIDEVINE' : 'NONE');
    return EmbedApiResolved(
      streamUrl: media,
      streamType: media.toLowerCase().contains('.m3u8') ? 'HLS' : 'DASH',
      licenseUrl: licenseUrl,
      authToken: authToken,
      clearKey: clearKey,
      drmType: drmType,
      headers: outHeaders,
    );
  }

  static String? _extractJsObject(String source, String name) {
    final marker = source.indexOf(name);
    if (marker < 0) return null;
    final start = source.indexOf('{', marker);
    if (start < 0) return null;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < source.length; i++) {
      final c = source[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == '\\') {
          escaped = true;
        } else if (c == '"') {
          inString = false;
        }
        continue;
      }
      if (c == '"') {
        inString = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) return source.substring(start, i + 1);
      }
    }
    return null;
  }

  static EmbedApiResolved _fromExtracted(
    GatewayExtracted extracted,
    String gatewayUrl, {
    Map<String, String> hint = const {},
  }) {
    final originUri = Uri.parse(gatewayUrl);
    final origin = '${originUri.scheme}://${originUri.authority}';
    final isPhpMedia = extracted.streamUrl.split('?').first.split('#').first.toLowerCase().endsWith('.php');
    final headers = <String, String>{
      'User-Agent': playbackChromeUserAgent,
      'Referer': hint['Referer'] ?? '$origin/',
      'Origin': hint['Origin'] ?? origin,
      if (isPhpMedia) 'X-Requested-With': _package,
    };
    if (extracted.authToken.isNotEmpty) {
      headers['nv-authorizations'] = extracted.authToken;
    }
    return EmbedApiResolved(
      streamUrl: extracted.streamUrl,
      streamType: extracted.isHls ? 'HLS' : 'DASH',
      licenseUrl: extracted.clearKeyRaw.isNotEmpty ? '' : extracted.licenseUrl,
      authToken: extracted.clearKeyRaw.isNotEmpty ? '' : extracted.authToken,
      clearKey: extracted.clearKeyRaw,
      drmType: extracted.clearKeyRaw.isNotEmpty
          ? 'CLEARKEY'
          : (extracted.licenseUrl.isNotEmpty ? 'WIDEVINE' : 'NONE'),
      headers: headers,
    );
  }

  static String? _findApiUrl(String gatewayUrl, String html) {
    final inline = RegExp(
      r'''API_URL\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim();
    if (inline != null && inline.isNotEmpty) {
      return _absolutize(gatewayUrl, _unescape(inline));
    }

    final apiConst = RegExp(
      r'''__API_URL__\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim();
    if (apiConst != null && apiConst.isNotEmpty) {
      return _absolutize(gatewayUrl, _unescape(apiConst));
    }

    final base = Uri.parse(gatewayUrl);
    final path = base.path.toLowerCase();
    if (path.contains('embed.php') || path.contains('player.php')) {
      final channel = base.queryParameters['channel'] ?? '';
      if (channel.isNotEmpty) return gatewayUrl;
      final app = base.queryParameters['app'] ?? '';
      final key = base.queryParameters['key'] ?? '';
      if (app.isNotEmpty && key.isNotEmpty) {
        final playerPath = base.path.replaceFirst(
          RegExp(r'embed\.php', caseSensitive: false),
          'player.php',
        );
        return base.replace(
          path: playerPath,
          queryParameters: {
            'app': app,
            'key': key,
            'api': '1',
            't': DateTime.now().millisecondsSinceEpoch.toString(),
          },
        ).toString();
      }
    }

    final href = RegExp(
      r'''(?:href|src)=["']([^"']*player\.php\?[^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim();
    if (href != null && href.isNotEmpty) {
      final abs = _absolutize(gatewayUrl, href);
      if (abs.contains('api=')) return abs;
      final u = Uri.parse(abs);
      return u.replace(
        queryParameters: {
          ...u.queryParameters,
          'api': '1',
          't': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      ).toString();
    }
    return null;
  }

  static String _unescape(String raw) =>
      raw.replaceAll(r'\u0026', '&').replaceAll(r'\/', '/');

  static String _absolutize(String baseUrl, String maybeRelative) {
    final t = maybeRelative.trim();
    if (t.startsWith('http://') || t.startsWith('https://')) return t;
    final base = Uri.parse(baseUrl);
    if (t.startsWith('/')) return '${base.scheme}://${base.authority}$t';
    final parent = base.path.contains('/')
        ? base.path.substring(0, base.path.lastIndexOf('/'))
        : '';
    return '${base.scheme}://${base.authority}$parent/$t';
  }
}
