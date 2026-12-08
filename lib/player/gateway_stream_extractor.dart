import 'dart:convert';
import 'dart:typed_data';

/// Decrypted stream payload from PHP / HTML gateway pages (mirrors Kotlin [PhpGatewayExtractor]).
class GatewayExtracted {
  const GatewayExtracted({
    required this.streamUrl,
    this.isHls = false,
    this.licenseUrl = '',
    this.authToken = '',
    this.clearKeyRaw = '',
  });

  final String streamUrl;
  final bool isHls;
  final String licenseUrl;
  final String authToken;
  final String clearKeyRaw;
}

/// Port of Android [PhpGatewayExtractor] for Flutter Web / mobile WebView fetch path.
class GatewayStreamExtractor {
  static const _streamFields = [
    'encryptedMpd',
    'encryptedStream',
    'encryptedUrl',
    'encryptedHls',
    'encryptedDash',
    'encryptedManifest',
    'encryptedPayload',
  ];
  static const _licenseFields = [
    'encryptedLicense',
    'encryptedLicence',
    'encryptedDrm',
    'encryptedWidevine',
    'encryptedLicenseUrl',
  ];
  static const _tokenFields = [
    'encryptedToken',
    'encryptedAuth',
    'encryptedAuthToken',
  ];
  static const _keyFields = ['keyPart', 'key', 'xorKey', 'decryptKey'];
  static const _clearKeyFields = [
    'encryptedClearKey',
    'encryptedClearKeys',
    'encryptedKeys',
  ];

  static const _v2Key = 'C9aK2t8wS5m1vTvN3uR7hD4tV8s6c2b1x0y9z8w7v6u5t4s3r2q1';

  /// Decodes `window.__PLAYER_CONFIG__` when present on v2/k2 gateway pages.
  static Map<String, dynamic>? extractPlayerConfig(String html) {
    final match = RegExp(
      r'''(?:window\.)?__PLAYER_CONFIG__\s*=\s*["']([^"']+)["']''',
    ).firstMatch(html);
    final payload = match?.group(1);
    if (payload == null || payload.isEmpty) return null;
    final decrypted = _xorDecrypt(payload, _v2Key);
    if (decrypted.isEmpty) return null;
    try {
      final decoded = jsonDecode(decrypted);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  static String xorDecrypt(String encoded, String key) => _xorDecrypt(encoded, key);

  /// Lowercase SHA-256 hex digest for k2 gateway handshake proofs.
  static String sha256Hex(String input) {
    const k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    final bytes = utf8.encode(input);
    final bitLen = bytes.length * 8;
    final padLen = ((bytes.length + 8) ~/ 64 + 1) * 64;
    final padded = Uint8List(padLen)..setAll(0, bytes);
    padded[bytes.length] = 0x80;
    final bd = ByteData.sublistView(padded);
    bd.setUint32(padLen - 8, (bitLen ~/ 0x100000000) & 0xffffffff);
    bd.setUint32(padLen - 4, bitLen & 0xffffffff);

    var h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
    var h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;
    final w = Uint32List(64);
    int rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;

    for (var offset = 0; offset < padLen; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = bd.getUint32(offset + i * 4);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (var i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;
        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }
      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }
    return [h0, h1, h2, h3, h4, h5, h6, h7]
        .map((v) => v.toRadixString(16).padLeft(8, '0'))
        .join();
  }

  static GatewayExtracted? extract(String html) {
    if (html.isEmpty) return null;
    final blocked = html.trim().toLowerCase() == 'blocked' ||
        (html.length < 200 && html.toLowerCase().contains('blocked'));
    if (blocked) return null;

    final config = extractPlayerConfig(html);
    if (config != null) {
      final keyPart = config['keyPart'] as String? ?? '';
      final payloadEnc = config['payload'] as String? ?? '';
      final keysEnc = config['keys'] as String? ?? '';
      final licenseEnc = config['licenseUrl'] as String? ?? '';
      final tokenEnc = config['authToken'] as String? ?? '';
      final streamUrl = (payloadEnc.isNotEmpty && keyPart.isNotEmpty)
          ? _xorDecrypt(payloadEnc, keyPart)
          : '';
      final clearKeyRaw = (keysEnc.isNotEmpty && keyPart.isNotEmpty)
          ? _xorDecrypt(keysEnc, keyPart)
          : '';
      final licenseUrl = (licenseEnc.isNotEmpty && keyPart.isNotEmpty)
          ? _xorDecrypt(licenseEnc, keyPart)
          : '';
      final authToken = (tokenEnc.isNotEmpty && keyPart.isNotEmpty)
          ? _xorDecrypt(tokenEnc, keyPart)
          : '';
      if (streamUrl.isNotEmpty) {
        return GatewayExtracted(
          streamUrl: streamUrl,
          isHls: streamUrl.toLowerCase().contains('.m3u8'),
          licenseUrl: licenseUrl,
          authToken: authToken,
          clearKeyRaw: clearKeyRaw,
        );
      }
    }

    final fields = _parseFields(html, requireStream: true);
    if (fields != null) return _toExtracted(fields);

    final inline = _extractInlineDrm(html);
    if (inline != null && inline.streamUrl.isNotEmpty) return inline;

    return null;
  }

  /// License / token when stream URL is already known (network intercept path).
  static GatewayExtracted? extractDrmFromHtml(String html, {String fallbackStreamUrl = ''}) {
    final fields = _parseFields(html, requireStream: false);
    if (fields != null &&
        (fields.licenseUrl.isNotEmpty ||
            fields.authToken.isNotEmpty ||
            fields.clearKeyRaw.isNotEmpty)) {
      final stream = fields.streamUrl.isNotEmpty ? fields.streamUrl : fallbackStreamUrl;
      if (stream.isEmpty) return null;
      return GatewayExtracted(
        streamUrl: stream,
        isHls: stream.toLowerCase().contains('.m3u8'),
        licenseUrl: fields.licenseUrl,
        authToken: fields.authToken,
        clearKeyRaw: fields.clearKeyRaw,
      );
    }
    return _extractInlineDrm(html, fallbackStreamUrl: fallbackStreamUrl);
  }

  static GatewayExtracted? extractFromHtml(String html, String fallbackStreamUrl) {
    return extract(html) ??
        extractDrmFromHtml(html, fallbackStreamUrl: fallbackStreamUrl);
  }

  static GatewayExtracted _toExtracted(_ParsedFields fields) {
    return GatewayExtracted(
      streamUrl: fields.streamUrl,
      isHls: fields.streamUrl.toLowerCase().contains('.m3u8'),
      licenseUrl: fields.licenseUrl,
      authToken: fields.authToken,
      clearKeyRaw: fields.clearKeyRaw,
    );
  }

  static _ParsedFields? _parseFields(String html, {required bool requireStream}) {
    final keyPart = _pickQuoted(html, _keyFields);
    if (keyPart == null || keyPart.isEmpty) return null;

    String streamUrl = '';
    for (final name in _streamFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        streamUrl = _xorDecrypt(enc, keyPart);
        if (streamUrl.isNotEmpty) break;
      }
    }

    if (requireStream && (streamUrl.isEmpty || !streamUrl.toLowerCase().startsWith('http'))) {
      return null;
    }

    var licenseUrl = '';
    for (final name in _licenseFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        licenseUrl = _xorDecrypt(enc, keyPart);
        if (licenseUrl.isNotEmpty) break;
      }
    }

    var authToken = '';
    for (final name in _tokenFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        authToken = _xorDecrypt(enc, keyPart);
        if (authToken.isNotEmpty) break;
      }
    }

    var clearKeyRaw = '';
    for (final name in _clearKeyFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        clearKeyRaw = _xorDecrypt(enc, keyPart);
        if (clearKeyRaw.isNotEmpty) break;
      }
    }

    return _ParsedFields(
      streamUrl: streamUrl,
      licenseUrl: licenseUrl,
      authToken: authToken,
      clearKeyRaw: clearKeyRaw,
    );
  }

  static GatewayExtracted? _extractInlineDrm(String html, {String fallbackStreamUrl = ''}) {
    final licenseUrl = _extractInlineLicenseUrl(html);
    var authToken = '';
    for (final name in _tokenFields) {
      final v = _pickQuoted(html, [name]);
      if (v != null && v.isNotEmpty && !v.contains('=')) {
        authToken = v;
        break;
      }
    }
    if (licenseUrl.isEmpty && authToken.isEmpty) return null;
    final stream = fallbackStreamUrl;
    if (stream.isEmpty && licenseUrl.isEmpty) return null;
    return GatewayExtracted(
      streamUrl: stream,
      isHls: stream.toLowerCase().contains('.m3u8'),
      licenseUrl: licenseUrl,
      authToken: authToken,
    );
  }

  static String _extractInlineLicenseUrl(String html) {
    final patterns = [
      RegExp(r'''['"]com\.widevine\.alpha['"]\s*:\s*['"](https?://[^'"]+)['"]''', caseSensitive: false),
      RegExp(r'''['"]com\.widevine['"]\s*:\s*['"](https?://[^'"]+)['"]''', caseSensitive: false),
      RegExp(r'''licenseUrl\s*:\s*['"](https?://[^'"]+)['"]''', caseSensitive: false),
      RegExp(r'''Lic_?url\s*=\s*['"](https?://[^'"]+)['"]''', caseSensitive: false),
      RegExp(
        r'''(https?://[^\s"'<>]*(?:license|widevine|RightsManager|AcquireLicense|/wv/|/drm/)[^\s"'<>]*)''',
        caseSensitive: false,
      ),
    ];
    for (final re in patterns) {
      final url = re.firstMatch(html)?.group(1)?.trim() ?? '';
      if (url.toLowerCase().startsWith('http') &&
          !url.toLowerCase().contains('.js') &&
          !url.toLowerCase().contains('.css')) {
        return url;
      }
    }
    return '';
  }

  static String? _pickQuoted(String html, List<String> names) {
    for (final name in names) {
      final escaped = RegExp.escape(name);
      final patterns = [
        RegExp('$escaped[\\s=:]+"([^"]+)"', caseSensitive: false),
        RegExp("$escaped[\\s=:]+'([^']+)'", caseSensitive: false),
        RegExp('["\']$escaped["\']\\s*:\\s*"([^"]+)"', caseSensitive: false),
        RegExp('["\']$escaped["\']\\s*:\\s*\'([^\']+)\'', caseSensitive: false),
        RegExp('$escaped\\s*=\\s*`([^`]+)`', caseSensitive: false),
      ];
      for (final re in patterns) {
        final v = re.firstMatch(html)?.group(1)?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  static String _xorDecrypt(String enc, String key) {
    if (enc.isEmpty || key.isEmpty) return '';
    try {
      final raw = base64.decode(enc);
      final out = List<int>.generate(raw.length, (i) => raw[i] ^ key.codeUnitAt(i % key.length));
      return utf8.decode(out, allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }
}

class _ParsedFields {
  const _ParsedFields({
    this.streamUrl = '',
    this.licenseUrl = '',
    this.authToken = '',
    this.clearKeyRaw = '',
  });

  final String streamUrl;
  final String licenseUrl;
  final String authToken;
  final String clearKeyRaw;
}
