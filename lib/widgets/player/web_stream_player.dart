// The embed-page helpers below (CORS proxy, captcha/forbidden detection, JS
// injection) are kept for gateway pages that need them.
// ignore_for_file: unused_element

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:washa/player/playback_http_headers.dart';
import 'package:washa/player/playback_source.dart';

typedef StreamStateCallback = void Function({
  bool? playing,
  bool? buffering,
  double? position,
  double? duration,
});

class WebStreamController {
  static const _native = MethodChannel('washatv/native_player');

  InAppWebViewController? _web;
  bool useNative = false;

  /// `kamili` shows the whole frame, `tanua` fills the screen (crops edges).
  final ValueNotifier<String> fitMode = ValueNotifier<String>('kamili');

  Future<int?> openNative({
    required String url,
    required Map<String, String> headers,
    required String drm,
    required String clearKey,
    required String licenseUrl,
    String quality = '360p',
    String language = 'sw',
  }) async {
    final id = await _native.invokeMethod<int>('open', {
      'url': url,
      'headers': headers,
      'drm': drm,
      'clearKey': clearKey,
      'licenseUrl': licenseUrl,
      'quality': quality,
      'language': language,
    });
    return id;
  }

  Future<void> disposeNative(int textureId) async {
    try {
      await _native.invokeMethod<void>('dispose', {'textureId': textureId});
    } catch (_) {}
  }

  Future<void> play() {
    if (useNative) return _nativeCall('play');
    return _run('window.leotenaPlayer&&window.leotenaPlayer.play&&window.leotenaPlayer.play()');
  }

  Future<void> pause() {
    if (useNative) return _nativeCall('pause');
    return _run('window.leotenaPlayer&&window.leotenaPlayer.pause&&window.leotenaPlayer.pause()');
  }

  Future<void> seek(double seconds) {
    if (useNative) {
      return _nativeCall('seek', {'seconds': seconds.isFinite ? seconds : 0});
    }
    return _run(
      'window.leotenaPlayer&&window.leotenaPlayer.seek&&window.leotenaPlayer.seek(${seconds.isFinite ? seconds : 0})',
    );
  }

  Future<void> setQuality(String quality) {
    if (useNative) return _nativeCall('setQuality', {'quality': quality});
    return _run(
      'window.leotenaPlayer&&window.leotenaPlayer.setQuality&&window.leotenaPlayer.setQuality(${jsonEncode(quality)})',
    );
  }

  Future<void> setFit(String mode) {
    final fit = mode == 'tanua' ? 'tanua' : 'kamili';
    fitMode.value = fit;
    if (useNative) return Future<void>.value();
    return _run(
      'window.leotenaSetFit&&window.leotenaSetFit(${jsonEncode(fit)})',
    );
  }

  Future<void> setZoom(double scale, String fit) {
    if (useNative) return _nativeCall('setZoom', {'scale': scale, 'fit': fit});
    return _run('window.leotenaSetZoom&&window.leotenaSetZoom($scale, ${jsonEncode(fit)})');
  }

  Future<void> toggleFullscreen(bool enter) {
    if (useNative) return _nativeCall('toggleFullscreen', {'enter': enter});
    return _run('window.leotenaToggleFullscreen&&window.leotenaToggleFullscreen($enter)');
  }

  Future<void> setMuted(bool muted) {
    if (useNative) return _nativeCall('setMuted', {'muted': muted});
    return _run(
      'window.leotenaPlayer&&window.leotenaPlayer.setMuted&&window.leotenaPlayer.setMuted($muted)',
    );
  }

  Future<void> setPlaybackRate(double rate) {
    if (useNative) return _nativeCall('setSpeed', {'rate': rate});
    return _run(
      'window.leotenaPlayer&&window.leotenaPlayer.setPlaybackRate&&window.leotenaPlayer.setPlaybackRate($rate)',
    );
  }

  Future<void> setLanguage(String language) {
    if (useNative) return _nativeCall('setLanguage', {'language': language});
    return _run(
      'window.leotenaPlayer&&window.leotenaPlayer.setLanguage&&window.leotenaPlayer.setLanguage(${jsonEncode(language)})',
    );
  }

  Future<void> _nativeCall(String method, [Map<String, Object?>? args]) async {
    try {
      await _native.invokeMethod<void>(method, args);
    } catch (_) {}
  }

  Future<void> _run(String source) async {
    try {
      await _web?.evaluateJavascript(source: source);
    } catch (_) {
      // The view may be closing or reloading; the next state event reconciles UI.
    }
  }

  void dispose() {
    fitMode.dispose();
  }
}

/// Plays channel/movie URLs inside a WebView.
///
/// - Direct media (`.m3u8` / `.mpd` / `.mp4` …) → Shaka Player with a real
///   page origin so CORS is not blocked by `about:blank`.
/// - HTML embed / `player.php` pages → loaded as the WebView document itself
///   (these are not manifests; Shaka cannot play them).
class WebStreamPlayer extends StatefulWidget {
  final PlaybackSource source;
  final WebStreamController controller;
  final StreamStateCallback onState;
  final ValueChanged<List<String>> onQualities;
  final ValueChanged<List<String>> onLanguages;
  final ValueChanged<String> onQualityChanged;
  final ValueChanged<String> onLanguageChanged;
  final ValueChanged<String> onError;
  /// True while a bot-check / reCAPTCHA page is showing — host UI must not
  /// cover the WebView or steal taps.
  final ValueChanged<bool> onHumanCheck;
  final bool controlsVisible;
  final VoidCallback? onToggleControls;

  const WebStreamPlayer({
    super.key,
    required this.source,
    required this.controller,
    required this.onState,
    required this.onQualities,
    required this.onLanguages,
    required this.onQualityChanged,
    required this.onLanguageChanged,
    required this.onError,
    required this.onHumanCheck,
    this.controlsVisible = true,
    this.onToggleControls,
  });

  @override
  State<WebStreamPlayer> createState() => _WebStreamPlayerState();
}

String? _extractYouTubeVideoId(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (!host.contains('youtube.com') && !host.contains('youtu.be')) return null;
  String? videoId;
  if (uri.pathSegments.contains('live')) {
    final idx = uri.pathSegments.indexOf('live');
    if (idx + 1 < uri.pathSegments.length) {
      videoId = uri.pathSegments[idx + 1];
    }
  } else if (uri.queryParameters.containsKey('v')) {
    videoId = uri.queryParameters['v'];
  } else if (uri.pathSegments.contains('embed')) {
    final idx = uri.pathSegments.indexOf('embed');
    if (idx + 1 < uri.pathSegments.length) {
      videoId = uri.pathSegments[idx + 1];
    }
  } else if (uri.pathSegments.contains('shorts')) {
    final idx = uri.pathSegments.indexOf('shorts');
    if (idx + 1 < uri.pathSegments.length) {
      videoId = uri.pathSegments[idx + 1];
    }
  } else if (host.contains('youtu.be') && uri.pathSegments.isNotEmpty) {
    videoId = uri.pathSegments.first;
  }
  if (videoId != null && videoId.isNotEmpty) {
    return videoId.split('?').first.split('&').first;
  }
  return null;
}

String _youtubeEmbedHtml(String videoId) {
  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <style>
    * { margin:0; padding:0; box-sizing:border-box; }
    html, body { width:100%; height:100%; background:#000; overflow:hidden; }
    iframe { width:100%; height:100%; border:none; display:block; }
  </style>
</head>
<body>
  <iframe
    id="ytplayer"
    type="text/html"
    width="100%"
    height="100%"
    src="https://www.youtube.com/embed/$videoId?autoplay=1&playsinline=1&controls=1&rel=0&modestbranding=1&enablejsapi=1"
    frameborder="0"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
</body>
</html>''';
}

String _resolveUniversalEmbedUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;
  final ytId = _extractYouTubeVideoId(trimmed);
  if (ytId != null && ytId.isNotEmpty) {
    return 'https://www.youtube.com/embed/$ytId?autoplay=1&playsinline=1&controls=1&rel=0';
  }
  return trimmed;
}

bool _isPublicEmbedService(String targetUrl) {
  final lower = targetUrl.toLowerCase();
  return lower.contains('youtube.com') ||
      lower.contains('youtu.be') ||
      lower.contains('vimeo.com') ||
      lower.contains('dailymotion.com');
}

class _WebStreamPlayerState extends State<WebStreamPlayer> {
  bool get _isMediaStream =>
      widget.source.playerEngine != 'webview' &&
      _looksLikeMediaUrl(widget.source.url);
  Widget? _cachedView;
  String? _cachedUrl;
  final Dio _streamProxy = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: true,
      validateStatus: (code) => code != null && code < 500,
    ),
  );

  // Stable callback slots so the platform WebView is not rebuilt on every
  // parent setState (that rebuild cycle causes Huawei jank / "scratches").
  late StreamStateCallback _onState = widget.onState;
  late ValueChanged<List<String>> _onQualities = widget.onQualities;
  late ValueChanged<List<String>> _onLanguages = widget.onLanguages;
  late ValueChanged<String> _onQualityChanged = widget.onQualityChanged;
  late ValueChanged<String> _onLanguageChanged = widget.onLanguageChanged;
  late ValueChanged<String> _onError = widget.onError;
  late ValueChanged<bool> _onHumanCheck = widget.onHumanCheck;

  @override
  void initState() {
    super.initState();
    widget.controller.useNative = false;
  }

  @override
  void didUpdateWidget(covariant WebStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _onState = widget.onState;
    _onQualities = widget.onQualities;
    _onLanguages = widget.onLanguages;
    _onQualityChanged = widget.onQualityChanged;
    _onLanguageChanged = widget.onLanguageChanged;
    _onError = widget.onError;
    _onHumanCheck = widget.onHumanCheck;
    if (oldWidget.source.url.trim() != widget.source.url.trim() ||
        oldWidget.source.clearKey != widget.source.clearKey) {
      _cachedView = null;
      _cachedUrl = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.source.url.trim();
    if (url.isEmpty) {
      return const _PlayerMessage(
        icon: Icons.link_off_rounded,
        message: 'Kituo hiki hakina URL ya video.',
      );
    }

    // Desktop Linux uses a stub plugin (no WPE). Use Android / Chrome for video.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      return const _PlayerMessage(
        icon: Icons.desktop_windows_rounded,
        message:
            'Video player inafanya kazi kwenye Android, iOS na Chrome.\nJaribu: flutter run -d chrome',
      );
    }

    if (_cachedView != null && _cachedUrl == url) {
      return _cachedView!;
    }
    _cachedUrl = url;
    _cachedView = RepaintBoundary(child: _buildWebView(url));
    return _cachedView!;
  }

  Widget _buildWebView(String url) {
    // Hybrid composition is required for video frames on many Huawei devices.
    // Texture/VirtualDisplay often yields audio-only (blank picture).
    const hybrid = true;
    final resolvedUrl = _resolveUniversalEmbedUrl(url);
    final headers = widget.source.headers.isNotEmpty
        ? widget.source.headers
        : mergePlaybackHeaders(resolvedUrl);
    final targetUri = resolvedUrl;
    final userAgent = _headerValue(headers, 'User-Agent') ?? playbackChromeUserAgent;

    final settings = InAppWebViewSettings(
      javaScriptEnabled: true,
      mediaPlaybackRequiresUserGesture: false,
      allowsInlineMediaPlayback: true,
      transparentBackground: false,
      disableContextMenu: true,
      supportZoom: false,
      useHybridComposition: hybrid,
      allowsBackForwardNavigationGestures: false,
      iframeAllow: 'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen',
      iframeAllowFullscreen: true,
      allowsLinkPreview: false,
      isInspectable: kDebugMode,
      mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
      allowContentAccess: true,
      allowFileAccess: true,
      domStorageEnabled: true,
      databaseEnabled: true,
      thirdPartyCookiesEnabled: true,
      hardwareAcceleration: true,
      preferredContentMode: UserPreferredContentMode.MOBILE,
      cacheEnabled: true,
      userAgent: userAgent,
      useShouldInterceptRequest: false,
    );

    final ytVideoId = _extractYouTubeVideoId(url);
    final isYouTube = ytVideoId != null;

    final webView = InAppWebView(
      key: ValueKey('${_isMediaStream ? 'media' : isYouTube ? 'youtube' : 'embed'}|$url'),
      initialUrlRequest: (kIsWeb || (!_isMediaStream && !isYouTube))
          ? URLRequest(
              url: WebUri(targetUri),
              headers: kIsWeb ? null : _webViewLoadHeaders(headers, targetUri),
            )
          : null,
      initialData: (!kIsWeb && isYouTube)
          ? InAppWebViewInitialData(
              data: _youtubeEmbedHtml(ytVideoId),
              baseUrl: WebUri('https://www.youtube.com'),
              historyUrl: WebUri('https://www.youtube.com'),
              mimeType: 'text/html',
              encoding: 'utf-8',
            )
          : (!kIsWeb && _isMediaStream)
              ? InAppWebViewInitialData(
                  data: _shakaHtml(widget.source, headers),
                  baseUrl: WebUri(_documentBase(url, headers)),
                  historyUrl: WebUri(_documentBase(url, headers)),
                  mimeType: 'text/html',
                  encoding: 'utf-8',
                )
              : null,
      initialSettings: settings,
      initialUserScripts: null,
      onWebViewCreated: (controller) {
        widget.controller._web = controller;
        _bindHandlers(controller);
      },
      onEnterFullscreen: (controller) async {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      },
      onExitFullscreen: (controller) async {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
      shouldInterceptRequest: null,
      onLoadStart: (_, _) {
        _onState(playing: false, buffering: true);
      },
      onLoadStop: (controller, loadedUrl) async {
        _onState(playing: true, buffering: false);
        _onHumanCheck(false);
      },
      onReceivedError: (_, request, error) {
        final isMain = request.isForMainFrame ?? true;
        if (isMain && !_isMediaStream) {
          _onError(error.description);
        }
      },
        onReceivedHttpError: (_, request, response) {
          final isMain = request.isForMainFrame ?? true;
          if (!isMain) return;
          final code = response.statusCode ?? 0;
          if (code == 403) {
            _onError(
              'Seva ya stream imezuia ufikiaji (403). '
              'Weka URL halisi ya .m3u8/.mpd kwenye Admin.',
            );
            return;
          }
          if (_isMediaStream && code >= 400) {
            _onError('HTTP $code — stream haipatikani.');
          }
        },
        onConsoleMessage: (_, msg) {
          if (kDebugMode && msg.messageLevel == ConsoleMessageLevel.ERROR) {
            final text = msg.message;
            if (text.contains('grecaptcha') || text.contains('requestStorageAccess')) return;
            debugPrint('WebPlayer: $text');
          }
        },
      );

    return ColoredBox(
      color: Colors.black,
      child: kIsWeb
          ? IgnorePointer(
              ignoring: widget.controlsVisible,
              child: webView,
            )
          : webView,
    );
  }

  /// The channel page fetches the live playlist from another host. That host
  /// sends no CORS header, so the WebView blocks it and the decoder resets.
  /// Load the bytes here and hand them back with the page's origin allowed.
  Future<WebResourceResponse?> _proxyBlockedStream(
    WebResourceRequest request,
    String pageOrigin,
    String userAgent,
  ) async {
    final wrapped = _leotenaProxyTarget(request.url);
    final Uri? target;
    if (wrapped != null) {
      target = wrapped;
    } else {
      if (request.isForMainFrame == true) return null;
      final uri = request.url;
      if (uri.scheme != 'http' && uri.scheme != 'https') return null;
      final page = Uri.tryParse(pageOrigin);
      if (page != null && uri.host == page.host) return null;
      if (!_isCrossOriginStream(uri)) return null;
      target = uri;
    }

    final origin = _requestHeader(request.headers, 'origin') ?? pageOrigin;
    final allowOrigin = origin.isEmpty ? pageOrigin : origin;
    final method = (request.method ?? 'GET').toUpperCase();
    if (method == 'OPTIONS') {
      return _corsBytes(
        statusCode: 204,
        reasonPhrase: 'No Content',
        mime: 'text/plain',
        bytes: Uint8List(0),
        allowOrigin: allowOrigin,
        extra: const {
          'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
          'Access-Control-Allow-Headers': '*',
          'Access-Control-Max-Age': '600',
        },
      );
    }

    final headers = <String, dynamic>{
      'User-Agent': userAgent,
      'Accept': _requestHeader(request.headers, 'accept') ?? '*/*',
      'Referer': _requestHeader(request.headers, 'referer') ?? '$pageOrigin/',
      'X-Requested-With': playbackAppPackageMarker,
    };
    if (allowOrigin.isNotEmpty) headers['Origin'] = allowOrigin;
    final range = _requestHeader(request.headers, 'range');
    if (range != null) headers['Range'] = range;

    try {
      final response = await _streamProxy.get<List<int>>(
        target.toString(),
        options: Options(responseType: ResponseType.bytes, headers: headers),
      );
      final bytes = Uint8List.fromList(response.data ?? const <int>[]);
      final rawType = response.headers.value('content-type') ?? 'application/octet-stream';
      final mime = _streamMime(bytes, rawType.split(';').first.trim());
      final status = response.statusCode ?? 200;
      if ((status >= 300 && status < 400) || status < 100 || status > 599) {
        if (wrapped == null) return null;
        return _corsBytes(
          statusCode: 502,
          reasonPhrase: 'Bad Gateway',
          mime: 'text/plain',
          bytes: Uint8List(0),
          allowOrigin: allowOrigin,
        );
      }
      final extra = <String, String>{};
      final contentRange = response.headers.value('content-range');
      if (contentRange != null) extra['Content-Range'] = contentRange;
      final acceptRanges = response.headers.value('accept-ranges');
      if (acceptRanges != null) extra['Accept-Ranges'] = acceptRanges;
      if (kDebugMode) {
        debugPrint('WebPlayer: proxy ${target.host} $status ${bytes.length}b');
      }
      return _corsBytes(
        statusCode: status == 0 ? 200 : status,
        reasonPhrase: status == 206 ? 'Partial Content' : 'OK',
        mime: mime,
        bytes: bytes,
        allowOrigin: allowOrigin,
        extra: extra,
      );
    } catch (error) {
      if (kDebugMode) debugPrint('WebPlayer: proxy fail ${target.host} $error');
      if (wrapped == null) return null;
      return _corsBytes(
        statusCode: 502,
        reasonPhrase: 'Bad Gateway',
        mime: 'text/plain',
        bytes: Uint8List(0),
        allowOrigin: allowOrigin,
      );
    }
  }

  void _bindHandlers(InAppWebViewController controller) {
    controller.addJavaScriptHandler(
      handlerName: 'playerState',
      callback: (args) {
        if (args.isEmpty || args.first is! Map) return null;
        final data = Map<String, dynamic>.from(args.first as Map);
        final isPlaying = data['playing'] as bool? ?? false;
        final isBuffering = isPlaying ? false : (data['buffering'] as bool? ?? false);
        _onState(
          playing: isPlaying,
          buffering: isBuffering,
          position: (data['position'] as num?)?.toDouble(),
          duration: (data['duration'] as num?)?.toDouble(),
        );
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'playerTracks',
      callback: (args) {
        if (args.isEmpty || args.first is! Map) return null;
        final data = Map<String, dynamic>.from(args.first as Map);
        final qualities = (data['qualities'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        final languages = (data['languages'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        _onQualities(qualities);
        _onLanguages(languages);
        final quality = data['activeQuality'] as String?;
        final language = data['activeLanguage'] as String?;
        if (quality != null) _onQualityChanged(quality);
        if (language != null && language.isNotEmpty) {
          _onLanguageChanged(language);
        }
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'playerError',
      callback: (args) {
        _onError(args.isEmpty ? 'Video haikuweza kuchezwa.' : args.first.toString());
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'toggleControls',
      callback: (args) {
        widget.onToggleControls?.call();
        return null;
      },
    );
  }

  /// Classifies remote HTML documents so we do not treat 403 pages as video.
  Future<_EmbedPage> _classifyEmbedPage(InAppWebViewController controller) async {
    try {
      final result = await controller.evaluateJavascript(source: r'''
(function () {
  var title = (document.title || '').toLowerCase();
  var body = (document.body && (document.body.innerText || document.body.textContent) || '').toLowerCase();
  var html = (document.documentElement && document.documentElement.innerHTML || '').toLowerCase();
  if (html.indexOf('bot verification') !== -1 || html.indexOf('lsrecaptcha') !== -1) return 'captcha';
  if (title.indexOf('403') !== -1 || title.indexOf('forbidden') !== -1) return 'forbidden';
  if (body.indexOf('access to this resource on the server is denied') !== -1) return 'forbidden';
  if (body.indexOf('403') !== -1 && body.indexOf('forbidden') !== -1) return 'forbidden';
  if (!document.querySelector('video,iframe,player,.player,#player,.video-js,source')) {
    if (body.length < 400 && (body.indexOf('denied') !== -1 || body.indexOf('forbidden') !== -1)) {
      return 'forbidden';
    }
  }
  return 'ok';
})();
''');
      switch (result?.toString()) {
        case 'forbidden':
          return _EmbedPage.forbidden;
        case 'captcha':
          return _EmbedPage.captcha;
        default:
          return _EmbedPage.ok;
      }
    } catch (_) {
      return _EmbedPage.ok;
    }
  }

  /// Make the LiteSpeed reCAPTCHA checkbox usable inside a landscape WebView.
  Future<void> _prepareCaptchaPage(InAppWebViewController controller) async {
    try {
      await controller.evaluateJavascript(source: r'''
(function () {
  if (window.__leotenaCaptchaReady) return;
  window.__leotenaCaptchaReady = true;

  // Host page calls execute() on a normal checkbox captcha — neutralize it.
  if (window.grecaptcha && grecaptcha.execute && !grecaptcha.__leotenaPatched) {
    var ex = grecaptcha.execute.bind(grecaptcha);
    grecaptcha.execute = function () {
      try { return ex.apply(grecaptcha, arguments); }
      catch (e) { return undefined; }
    };
    grecaptcha.__leotenaPatched = true;
  }

  var css = document.createElement('style');
  css.textContent = [
    'html,body{margin:0!important;padding:0!important;width:100%!important;height:100%!important;overflow:auto!important;background:#f5f7fa!important}',
    '.panel{position:relative!important;z-index:2147483000!important;margin:3vh auto!important;max-width:min(440px,94vw)!important;background:#fff!important;box-shadow:0 8px 28px rgba(0,0,0,.18)!important}',
    '.title{color:#222!important}',
    '.recaptcha-center{margin-left:auto!important;margin-right:auto!important;display:flex!important;justify-content:center!important}',
    'iframe[src*="recaptcha"],div[class*="g-recaptcha"],#recaptchadiv{position:relative!important;z-index:2147483646!important;pointer-events:auto!important}',
    /* Google challenge popup iframe */
    'iframe[src*="bframe"],iframe[title*="recaptcha"],iframe[title*="challenge"]{z-index:2147483647!important;pointer-events:auto!important}'
  ].join('');
  document.documentElement.appendChild(css);

  window.leotenaPlayer = {
    play: function () {},
    pause: function () {},
    seek: function () {},
    setQuality: function () {},
    setLanguage: function () {}
  };
})();
''');
    } catch (_) {}
  }

  /// Make remote HTML players fill the screen and wire play/quality/language.
  Future<void> _injectEmbedHelpers(InAppWebViewController controller) async {
    try {
      await controller.evaluateJavascript(source: r'''
(function () {
  if (window.__leotenaEmbedReady) return;
  var t = (document.title || '').toLowerCase();
  var h = (document.documentElement && document.documentElement.innerHTML || '').toLowerCase();
  if (t.indexOf('forbidden') !== -1 || t.indexOf('403') !== -1) return;
  if (h.indexOf('lsrecaptcha') !== -1 || h.indexOf('bot verification') !== -1) return;

  window.__leotenaEmbedReady = true;

  var css = document.createElement('style');
  css.textContent = [
    'html,body{margin:0!important;padding:0!important;width:100%!important;height:100%!important;overflow:hidden!important;background:#000!important}',
    'iframe,video,.video-js,player,.player,#player,#vjs_video_3,canvas{position:fixed!important;inset:0!important;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;border:0!important;background:#000!important;z-index:1!important;opacity:1!important;visibility:visible!important}',
    'video,canvas{object-fit:contain!important;object-position:center center!important;transform:none!important}',
    'video{pointer-events:none!important}',
    'header,nav,footer,.ads,.ad,.banner,.navbar,.top-bar,.bottom-bar,#chat,#chatframe,ytd-live-chat-frame,.ytp-pause-overlay,#comments{display:none!important}'
  ].join('');
  document.documentElement.appendChild(css);

  window.leotenaSetFit = function (mode) {
    var fit = mode === 'tanua' ? 'cover' : 'contain';
    var tag = document.getElementById('leotena-fit');
    if (!tag) {
      tag = document.createElement('style');
      tag.id = 'leotena-fit';
      document.documentElement.appendChild(tag);
    }
    tag.textContent = 'video,canvas,.video-js{object-fit:' + fit + '!important;object-position:center center!important;transform:none!important}';
  };
  window.leotenaSetFit('kamili');

  function pickVideo() {
    return document.querySelector('video');
  }

  function languageCode(value) {
    return (value || 'und').toLowerCase().split('-')[0];
  }

  function getShaka() {
    if (window.__leotenaShaka && typeof window.__leotenaShaka.getVariantTracks === 'function') {
      return window.__leotenaShaka;
    }
    if (window.__leotenaShakas && window.__leotenaShakas.length) {
      for (var i = window.__leotenaShakas.length - 1; i >= 0; i--) {
        var p = window.__leotenaShakas[i];
        if (p && typeof p.getVariantTracks === 'function') return p;
      }
    }
    var names = ['player', 'shakaPlayer', 'Player', 'videoPlayer', 'splayer', 'tvPlayer'];
    for (var n = 0; n < names.length; n++) {
      var cand = window[names[n]];
      if (cand && typeof cand.getVariantTracks === 'function') return cand;
    }
    return null;
  }

  function trackHeight(track) {
    if (track && track.height) return track.height;
    var bw = track && track.bandwidth ? track.bandwidth : 0;
    if (bw <= 0) return 0;
    if (bw < 900000) return 360;
    if (bw < 1800000) return 480;
    if (bw < 3500000) return 720;
    return 1080;
  }

  function pickClosest(tracks, target) {
    if (!tracks || !tracks.length) return null;
    var best = null, bestDiff = 1e9;
    for (var i = 0; i < tracks.length; i++) {
      var d = Math.abs(trackHeight(tracks[i]) - target);
      if (d < bestDiff) { bestDiff = d; best = tracks[i]; }
    }
    return best;
  }

  function emitTracks(activeQuality, activeLanguage) {
    try {
      var player = getShaka();
      var qualities = ['360p','480p','720p','1080p','Auto'];
      var quality = activeQuality || '360p';
      var lang = activeLanguage || 'sw';
      if (player) {
        var tracks = player.getVariantTracks() || [];
        var heights = [];
        tracks.forEach(function (tr) {
          var ht = trackHeight(tr);
          if (ht && heights.indexOf(ht) === -1) heights.push(ht);
        });
        heights.sort(function (a,b) { return a - b; });
        if (heights.length) {
          qualities = heights.map(function (x) { return x + 'p'; }).concat(['Auto']);
        }
        var abr = false;
        try { abr = !!(player.getConfiguration().abr && player.getConfiguration().abr.enabled); } catch (_) {}
        var active = tracks.filter(function (tr) { return tr.active; })[0];
        if (abr) quality = 'Auto';
        else if (active) quality = trackHeight(active) + 'p';
      }
      if (window.flutter_inappwebview) {
        window.flutter_inappwebview.callHandler('playerTracks', {
          qualities: qualities,
          languages: ['sw','en'],
          activeQuality: quality,
          activeLanguage: lang
        });
      }
    } catch (_) {}
  }

  function applyShakaQuality(value, clearBuffer) {
    var player = getShaka();
    if (!player) return false;
    try {
      if (value === 'Auto') {
        player.configure({ abr: { enabled: true, restrictions: { maxHeight: 1080 } } });
        emitTracks('Auto');
        return true;
      }
      var target = parseInt(value, 10) || 480;
      var tracks = player.getVariantTracks() || [];
      var chosen = pickClosest(tracks, target);
      if (!chosen) return false;
      var active = tracks.filter(function (tr) { return tr.active; })[0];
      player.configure({ abr: { enabled: false, restrictions: { maxHeight: target, maxBandwidth: target <= 480 ? 1600000 : 8000000 } } });
      if (active && Math.abs(trackHeight(active) - trackHeight(chosen)) <= 40) {
        emitTracks(trackHeight(active) + 'p');
        return true;
      }
      try { player.selectVariantTrack(chosen, false); }
      catch (_) { try { player.selectVariantTrack(chosen, false); } catch (__) {} }
      emitTracks(trackHeight(chosen) + 'p');
      return true;
    } catch (_) {
      return false;
    }
  }

  function applyHlsQuality(value) {
    try {
      if (!window.hls || !window.hls.levels || !window.hls.levels.length) return false;
      if (value === 'Auto') { window.hls.currentLevel = -1; emitTracks('Auto'); return true; }
      var target = parseInt(value, 10) || 360;
      var best = 0, bestDiff = 1e9;
      window.hls.levels.forEach(function (lvl, i) {
        var d = Math.abs((lvl.height || 0) - target);
        if (d < bestDiff) { bestDiff = d; best = i; }
      });
      // Ask HLS to move on the next segment instead of flushing the current
      // frame, which avoids a visible flash during a quality switch.
      window.hls.nextLevel = best;
      var h = window.hls.levels[best] && window.hls.levels[best].height;
      emitTracks((h || target) + 'p');
      return true;
    } catch (_) {
      return false;
    }
  }

  function applyLanguage(value) {
    var code = (value === 'en') ? 'en' : 'sw';
    var player = getShaka();
    if (player) {
      try { player.selectAudioLanguage(code); } catch (_) {}
      emitTracks(null, code);
      return;
    }
    try {
      var v = pickVideo();
      if (!v || !v.audioTracks) return;
      for (var i = 0; i < v.audioTracks.length; i++) {
        var at = v.audioTracks[i];
        var lang = (at.language || at.label || '').toLowerCase();
        at.enabled = lang.indexOf(code) === 0 || (code === 'sw' && (lang.indexOf('sw') === 0 || lang.indexOf('swa') === 0));
      }
      emitTracks(null, code);
    } catch (_) {}
  }

  window.leotenaPlayer = {
    play: function () {
      var v = pickVideo();
      if (v) { try { v.muted = false; v.play(); } catch (_) {} }
    },
    pause: function () {
      var v = pickVideo();
      if (v) { try { v.pause(); } catch (_) {} }
    },
    seek: function () {},
    setQuality: function (value) {
      userChoseQuality = true;
      if (applyShakaQuality(value)) return;
      if (applyHlsQuality(value)) return;
      setTimeout(function () {
        if (!applyShakaQuality(value)) applyHlsQuality(value);
      }, 400);
    },
    setLanguage: function (value) {
      applyLanguage(value);
    }
  };

  function emit(force) {
    var v = pickVideo();
    try {
      if (window.flutter_inappwebview) {
        window.flutter_inappwebview.callHandler('playerState', {
          playing: v ? (!v.paused && !v.ended) : true,
          buffering: v ? (v.readyState < 2) : false,
          position: v && isFinite(v.currentTime) ? v.currentTime : 0,
          duration: v && isFinite(v.duration) ? v.duration : 0
        });
      }
    } catch (_) {}
  }

  emitTracks('360p', 'sw');

  var userChoseQuality = false;
  var lockTries = 0;
  var lockTimer = setInterval(function () {
    if (userChoseQuality || ++lockTries > 12) {
      clearInterval(lockTimer);
      return;
    }
    if (applyShakaQuality('360p') || applyHlsQuality('360p')) {
      clearInterval(lockTimer);
    }
  }, 700);

  var v = pickVideo();
  if (v) {
    ['play','pause','playing','waiting','stalled','timeupdate','ended'].forEach(function (n) {
      v.addEventListener(n, function () { emit(n !== 'timeupdate'); });
    });
    try { v.muted = false; var p = v.play(); if (p && p.catch) p.catch(function(){}); } catch (_) {}
  }
  emit(true);
  setInterval(function () { emit(false); }, 2500);
})();
''');
    } catch (_) {}
  }

  String _shakaHtml(PlaybackSource source, Map<String, String> headers) {
    var rawStreamUrl = source.url.trim();

    final sourceJson = jsonEncode(rawStreamUrl);
    final headersJson = jsonEncode(headers);
    final clearKeys = <String, String>{};
    void addKey(String rawKid, String rawK) {
      final kid = rawKid.trim().replaceAll('-', '').toLowerCase();
      final key = rawK.trim().replaceAll('-', '').toLowerCase();
      if (kid.isNotEmpty && key.isNotEmpty) {
        clearKeys[kid] = key;
      }
    }

    final rawKeys = source.clearKey.trim();
    if (rawKeys.isNotEmpty) {
      if (rawKeys.startsWith('{') || rawKeys.startsWith('[')) {
        try {
          final decoded = jsonDecode(rawKeys);
          if (decoded is Map && decoded['keys'] is List) {
            for (final item in decoded['keys'] as List) {
              if (item is Map) {
                addKey(item['kid']?.toString() ?? '', item['k']?.toString() ?? '');
              }
            }
          } else if (decoded is Map) {
            decoded.forEach((k, v) => addKey(k.toString(), v.toString()));
          }
        } catch (_) {}
      }
      if (clearKeys.isEmpty) {
        final pairs = rawKeys.split(RegExp(r'[;,|]'));
        for (final pair in pairs) {
          final p = pair.trim();
          if (p.isEmpty) continue;
          final parts = p.split(':');
          if (parts.length == 2) {
            addKey(parts[0], parts[1]);
          }
        }
      }
    }
    final clearKeysJson = jsonEncode(clearKeys);

    return '''
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="referrer" content="no-referrer">
  <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
  <style>
    html,body{margin:0;width:100%;height:100%;overflow:hidden;background:#000}
    video{position:fixed;inset:0;width:100vw;height:100vh;object-fit:contain;object-position:center;background:#000;pointer-events:none}
  </style>
  <script src="https://cdnjs.cloudflare.com/ajax/libs/mux.js/6.0.1/mux.min.js"></script>
  <script src="https://cdn.jsdelivr.net/npm/shaka-player@4.16.12/dist/shaka-player.compiled.js"></script>
</head>
<body>
  <video id="video" autoplay playsinline webkit-playsinline muted poster=""></video>
  <script>
    const video = document.getElementById('video');
    let player = null;
    let lastStateAt = 0;
    let started = false;
    let preferredLang = 'sw';
    let preferredQuality = '360p';
    let isBuffering = true;
    const requestHeaders = $headersJson;

    function call(name, payload) {
      try {
        if (window.flutter_inappwebview) {
          window.flutter_inappwebview.callHandler(name, payload);
        }
      } catch (_) {}
    }
    window.leotenaSetFit = function (mode) {
      video.style.objectFit = mode === 'tanua' ? 'cover' : 'contain';
    };
    function errorText(error) {
      if (!error) return 'Video haikuweza kuchezwa.';
      if (error.detail) error = error.detail;
      return error.message || ('Shaka error ' + (error.code || 'unknown'));
    }
    function emitState(force) {
      const now = Date.now();
      if (!force && now - lastStateAt < 800) return;
      lastStateAt = now;
      call('playerState', {
        playing: !video.paused && !video.ended,
        buffering: isBuffering,
        position: Number.isFinite(video.currentTime) ? video.currentTime : 0,
        duration: Number.isFinite(video.duration) ? video.duration : 0
      });
    }
    function languageCode(value) {
      return (value || 'und').toLowerCase().split('-')[0];
    }
    function trackHeight(track) {
      if (track && track.height) return track.height;
      const bw = track && track.bandwidth ? track.bandwidth : 0;
      if (bw <= 0) return 0;
      if (bw < 900000) return 360;
      if (bw < 1800000) return 480;
      if (bw < 3500000) return 720;
      return 1080;
    }
    function pickClosestTrack(tracks, targetHeight) {
      if (!tracks.length) return null;
      let exact = tracks.find(t => trackHeight(t) === targetHeight);
      if (exact) return exact;
      return tracks.slice().sort((a, b) =>
        Math.abs(trackHeight(a) - targetHeight) - Math.abs(trackHeight(b) - targetHeight)
      )[0];
    }
    function tracksForLang(lang) {
      const all = player.getVariantTracks();
      const code = languageCode(lang);
      const matched = all.filter(t => languageCode(t.language) === code);
      return matched.length ? matched : all;
    }
    function emitTracks() {
      if (!player) return;
      const tracks = player.getVariantTracks();
      const heights = [...new Set(tracks.map(t => trackHeight(t)).filter(Boolean))].sort((a,b) => a-b);
      const base = [360, 480, 720, 1080];
      const merged = [...new Set([...base, ...heights])].sort((a,b) => a-b);
      const qualities = [...merged.map(h => h + 'p'), 'Auto'];
      const active = tracks.find(t => t.active);
      const abr = player.getConfiguration().abr.enabled;
      const activeHeight = active ? trackHeight(active) + 'p' : preferredQuality;
      call('playerTracks', {
        qualities,
        languages: ['sw', 'en'],
        activeQuality: abr ? 'Auto' : activeHeight,
        activeLanguage: preferredLang
      });
    }
    async function unmutePlay() {
      try {
        video.muted = false;
        await video.play();
      } catch (_) {
        try { await video.play(); } catch (__) {}
      }
    }
    function applyQuality(value, clearBuffer) {
      if (!player) return false;
      preferredQuality = value || 'Auto';
      if (preferredQuality === 'Auto') {
        player.configure({
          abr: {
            enabled: true,
            switchInterval: 8,
            bandwidthUpgradeTarget: 0.85,
            bandwidthDowngradeTarget: 0.70,
            restrictions: { maxHeight: 1080, maxBandwidth: 8000000 }
          }
        });
        return true;
      }
      const target = parseInt(preferredQuality, 10) || 360;
      player.configure({
        abr: { enabled: false, restrictions: { maxHeight: target, maxBandwidth: target <= 360 ? 900000 : (target <= 480 ? 1600000 : 8000000) } }
      });
      const pool = tracksForLang(preferredLang);
      const chosen = pickClosestTrack(pool, target);
      if (!chosen) return false;
      const active = (player.getVariantTracks() || []).find(track => track.active);
      if (active && Math.abs(trackHeight(active) - trackHeight(chosen)) <= 40) {
        preferredQuality = trackHeight(active) + 'p';
        return true;
      }
      try {
        player.selectVariantTrack(chosen, !!clearBuffer);
      } catch (_) {
        return false;
      }
      preferredQuality = trackHeight(chosen) + 'p';
      return true;
    }
    function applyLanguage(value) {
      if (!player) return;
      preferredLang = (value === 'en') ? 'en' : 'sw';
      try { player.selectAudioLanguage(preferredLang); } catch (_) {}
    }

    window.leotenaPlayer = {
      play: () => unmutePlay(),
      pause: () => video.pause(),
      seek: value => {
        if (Number.isFinite(value) && Number.isFinite(video.duration)) video.currentTime = value;
      },
      setQuality: value => {
        applyQuality(value, true);
        setTimeout(emitTracks, 150);
      },
      setLanguage: value => {
        applyLanguage(value);
        setTimeout(emitTracks, 180);
      }
    };

    video.addEventListener('waiting', () => { isBuffering = true; emitState(true); });
    video.addEventListener('playing', () => { isBuffering = false; emitState(true); });
    video.addEventListener('canplay', () => { isBuffering = false; emitState(true); });
    ['play','pause','seeking','seeked','timeupdate','durationchange','ended']
      .forEach(name => video.addEventListener(name, () => emitState(name !== 'timeupdate')));

    function isAdaptiveUrl(url) {
      var u = String(url || '').toLowerCase().split('?')[0].split('#')[0];
      return u.endsWith('.m3u8') || u.endsWith('.m3u') || u.endsWith('.mpd') || u.indexOf('m3u8') !== -1;
    }

    async function loadNative() {
      video.removeAttribute('src');
      video.src = $sourceJson;
      video.load();
      await unmutePlay();
      emitState(true);
      started = true;
      call('playerTracks', {
        qualities: ['360p','480p','720p','1080p','Auto'],
        languages: ['sw','en'],
        activeQuality: 'Auto',
        activeLanguage: 'sw'
      });
    }

    async function init() {
      if (started) return;
      try {
        if (typeof shaka === 'undefined') throw new Error('Shaka haikupakiwa');
        shaka.polyfill.installAll();
        if (!shaka.Player.isBrowserSupported()) throw new Error('Kifaa hiki hakitumii Shaka Player.');
        player = new shaka.Player();
        await player.attach(video);
        player.getNetworkingEngine().registerRequestFilter(function(type, request) {
          var isLicense = type === shaka.net.NetworkingEngine.RequestType.LICENSE;
          var blocked = {
            'user-agent': true,
            'connection': true,
            'keep-alive': true,
            'referer': true,
            'origin': true,
            'accept-language': true,
            'x-requested-with': true
          };
          Object.keys(requestHeaders || {}).forEach(function(key) {
            var lower = String(key).toLowerCase();
            if (blocked[lower]) return;
            if (lower === 'nv-authorizations' && !isLicense) return;
            var value = requestHeaders[key];
            if (value == null || value === '') return;
            try { request.headers[key] = String(value); } catch (e) {}
          });
          if (type === shaka.net.NetworkingEngine.RequestType.MANIFEST && !request.headers['Accept']) {
            request.headers['Accept'] = 'application/dash+xml,application/vnd.apple.mpegurl,*/*';
          }
        });
        player.addEventListener('error', event => {
          var detail = event && event.detail ? event.detail : event;
          var fatal = !detail || detail.severity === 2;
          if (!started && !isAdaptiveUrl($sourceJson)) {
            loadNative().catch(() => call('playerError', errorText(event)));
            return;
          }
          if (fatal) call('playerError', errorText(event));
        });
        player.addEventListener('trackschanged', emitTracks);
        player.addEventListener('variantchanged', emitTracks);
        player.addEventListener('adaptation', emitTracks);
        player.addEventListener('buffering', event => {
          isBuffering = !!event.buffering;
          call('playerState', {
            playing: !video.paused,
            buffering: isBuffering,
            position: video.currentTime || 0,
            duration: Number.isFinite(video.duration) ? video.duration : 0
          });
        });
        player.configure({
          abr: {
            enabled: false,
            restrictions: { maxHeight: 360, maxBandwidth: 900000 }
          },
          preferredAudioLanguage: 'sw',
          preferredTextLanguage: 'sw',
          streaming: {
            bufferingGoal: 25,
            rebufferingGoal: 1,
            bufferBehind: 20,
            stallEnabled: true,
            stallThreshold: 0.3,
            gapDetectionThreshold: 0.5,
            retryParameters: { maxAttempts: 8, baseDelay: 300, backoffFactor: 1.3, timeout: 15000 }
          },
          manifest: {
            retryParameters: { maxAttempts: 8, baseDelay: 400, backoffFactor: 1.5, timeout: 15000 }
          },
          drm: { clearKeys: $clearKeysJson }
        });
        await player.load($sourceJson);
        started = true;
        isBuffering = false;
        applyQuality('360p', false);
        emitTracks();
        emitState(true);
        await unmutePlay();
      } catch (error) {
        if (isAdaptiveUrl($sourceJson)) {
          call('playerError', errorText(error));
          return;
        }
        try {
          if (player) { try { await player.destroy(); } catch (_) {} player = null; }
          await loadNative();
        } catch (_) {
          call('playerError', errorText(error));
        }
      }
    }
    document.addEventListener('flutterInAppWebViewPlatformReady', init, {once:true});
    setTimeout(() => { if (!started) init(); }, 400);
  </script>
</body>
</html>
''';
  }
}

enum _EmbedPage { ok, forbidden, captcha }

bool _looksLikeMediaUrl(String raw) {
  final url = raw.trim().toLowerCase();
  if (url.isEmpty) return false;

  // Explicit HTML/embed player endpoints must never go through Shaka.
  if (url.contains('player.php') ||
      url.contains('/embed/') ||
      url.contains('embed.php') ||
      (url.contains('/player/') && url.contains('.php'))) {
    return false;
  }

  final uri = Uri.tryParse(raw.trim());
  final path = (uri?.path ?? url).toLowerCase();
  if (path.endsWith('.m3u8') ||
      path.endsWith('.mpd') ||
      path.endsWith('.mp4') ||
      path.endsWith('.webm') ||
      path.endsWith('.mkv') ||
      path.endsWith('.ts') ||
      path.endsWith('.m4v')) {
    return true;
  }

  if (url.contains('m3u8') ||
      url.contains('mpd') ||
      url.contains('format=mp4') ||
      url.contains('type=hls') ||
      url.contains('type=dash')) {
    return true;
  }

  // Unknown non-media URL (often a hosted HTML player) → load as page.
  return false;
}

String _pageOrigin(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return '';
  }
  return '${uri.scheme}://${uri.host}/';
}

String? _headerValue(Map<String, String> headers, String name) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase() && entry.value.trim().isNotEmpty) {
      return entry.value.trim();
    }
  }
  return null;
}

/// WebView rejects several default headers, including Origin. User-Agent is
/// set on the WebView. Referer is sent with the gateway page request.
Map<String, String> _webViewLoadHeaders(Map<String, String> headers, [String targetUri = '']) {
  const drop = {
    'connection',
    'user-agent',
    'host',
    'content-length',
    'accept-encoding',
    'keep-alive',
    'origin',
  };
  final result = <String, String>{
    for (final entry in headers.entries)
      if (!drop.contains(entry.key.toLowerCase()) && entry.value.trim().isNotEmpty)
        entry.key: entry.value,
  };
  if (!_isPublicEmbedService(targetUri)) {
    result.putIfAbsent('X-Requested-With', () => playbackAppPackageMarker);
  }
  return result;
}

/// Same-origin stand-in created by the page script: `/__leotena_proxy?src=`.
Uri? _leotenaProxyTarget(Uri uri) {
  if (!uri.path.contains('__leotena_proxy')) return null;
  final src = uri.queryParameters['src'];
  if (src == null || src.isEmpty) return null;
  final target = Uri.tryParse(src);
  if (target == null) return null;
  if (target.scheme != 'http' && target.scheme != 'https') return null;
  if (target.host.isEmpty) return null;
  return target;
}

String _streamMime(Uint8List bytes, String serverMime) {
  final sample = bytes.length < 24 ? bytes.length : 24;
  if (sample > 0) {
    final head = utf8.decode(bytes.sublist(0, sample), allowMalformed: true).trimLeft();
    if (head.startsWith('#EXTM3U') || head.startsWith('#EXT')) {
      return 'application/vnd.apple.mpegurl';
    }
  }
  if (bytes.isNotEmpty && bytes[0] == 0x47) return 'video/mp2t';
  if (serverMime.isEmpty) return 'application/octet-stream';
  return serverMime;
}

bool _isCrossOriginStream(Uri uri) {
  final path = uri.path.toLowerCase();
  const extensions = [
    '.m3u8',
    '.m3u',
    '.mpd',
    '.ts',
    '.mp4',
    '.m4v',
    '.mkv',
    '.webm',
    '.aac',
  ];
  for (final extension in extensions) {
    if (path.endsWith(extension)) return true;
  }
  return RegExp(r'/\d{6,}/\d{6,}/').hasMatch(uri.path);
}

String? _requestHeader(Map<String, String>? headers, String name) {
  if (headers == null) return null;
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name && entry.value.trim().isNotEmpty) {
      return entry.value;
    }
  }
  return null;
}

WebResourceResponse _corsBytes({
  required int statusCode,
  required String reasonPhrase,
  required String mime,
  required Uint8List bytes,
  required String allowOrigin,
  Map<String, String> extra = const {},
}) {
  return WebResourceResponse(
    contentType: mime,
    contentEncoding: null,
    data: bytes,
    statusCode: statusCode,
    reasonPhrase: reasonPhrase,
    headers: {
      'Access-Control-Allow-Origin': allowOrigin,
      'Access-Control-Allow-Credentials': 'true',
      ...extra,
    },
  );
}

String _documentBase(String url, Map<String, String> headers) {
  final origin = _headerValue(headers, 'Origin');
  if (origin != null) {
    final parsed = Uri.tryParse(origin);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return origin.endsWith('/') ? origin : '$origin/';
    }
  }
  return _pageOrigin(url);
}


class _PlayerMessage extends StatelessWidget {
  final IconData icon;
  final String message;

  const _PlayerMessage({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white54, size: 44),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
