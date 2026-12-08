import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/channel.dart';
import '../player/playback_http_headers.dart';
import '../player/playback_source.dart';
import '../player/player_theme.dart';
import '../services/app_settings_service.dart';
import '../models/app_user_settings.dart';
import '../utils/player_orientation.dart';
import '../widgets/player/native_stream_player.dart';
import '../widgets/player/player_chrome.dart';
import '../widgets/player/player_sheets.dart';
import '../widgets/player/web_stream_player.dart';

typedef PlayerBackHandler = bool Function();

/// Full-screen live player: ExoPlayer texture on Android, WebView player for
/// gateway pages. Auto-hiding controls, quality / language pickers and an
/// in-player channel switcher that swaps streams without leaving the player.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.channel,
    required this.onBack,
    required this.channels,
    required this.resolveStream,
    this.resolveDirectStream,
    this.premium = false,
    this.onOpenSubscription,
    this.onBackHandlerChanged,
    this.onFullscreenChanged,
  });

  final Channel? channel;
  final VoidCallback onBack;
  final List<Channel> channels;
  final bool premium;
  final VoidCallback? onOpenSubscription;

  /// Fetches the playable stream from the server; returns null when access was denied (caller shows why).
  final Future<Channel?> Function(Channel channel) resolveStream;
  final Future<Channel?> Function(Channel channel)? resolveDirectStream;
  final ValueChanged<PlayerBackHandler?>? onBackHandlerChanged;
  final ValueChanged<bool>? onFullscreenChanged;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  static const _defaultLanguages = <String>['sw', 'en'];
  static const _baseQualities = <String>['360p', '480p', '720p', '1080p'];
  static const _langLabels = LanguagePickerSheet.labels;
  static const _loadTimeout = Duration(seconds: 20);

  final _streamController = WebStreamController();

  PlaybackSource? _source;
  Channel? _listed;
  bool _resolving = true;
  int _generation = 0;
  int _reloadToken = 0;
  bool _autoRetried = false;
  bool _triedDirectFallback = false;
  bool _triedWebFallback = false;
  bool _userPickedQuality = false;
  bool _userPickedLang = false;

  bool _controls = true;
  bool _playing = false;
  bool _userPaused = false;
  bool _buffering = true;
  double _position = 0;
  double _duration = 0;
  String _lang = 'sw';
  String _quality = PlaybackSource.defaultQuality;
  List<String> _languages = _defaultLanguages;
  List<String> _qualities = const [..._baseQualities, 'Auto'];
  String? _playerError;
  bool _humanCheck = false;
  bool _isExiting = false;
  bool _defaultsApplied = false;
  bool _isLocked = false;
  bool _isMuted = false;
  bool _isPortrait = true;
  double _playbackSpeed = 1.0;
  double _zoomLevel = 1.0;
  String _fitMode = 'kamili';
  DateTime _lastPosUi = DateTime.fromMillisecondsSinceEpoch(0);

  Timer? _hideTimer;
  Timer? _rebufferTimer;
  Timer? _surfaceTimer;
  Timer? _loadWatchdog;
  Future<void>? _orientationTask;

  Channel? get _currentOrNull =>
      _listed ?? widget.channel ?? (widget.channels.isEmpty ? null : widget.channels.first);

  Channel get _current => _currentOrNull!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.onBackHandlerChanged?.call(_handleSystemBack);
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
    // Parent setState is not allowed during the first build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onFullscreenChanged?.call(true);
      final channel = widget.channel ?? (widget.channels.isEmpty ? null : widget.channels.first);
      if (channel == null || !channel.hasStream) {
        widget.onBack();
        return;
      }
      unawaited(_open(channel, initial: true));
    });
    _scheduleHide();
  }

  @override
  void didUpdateWidget(covariant PlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.channel;
    if (next != null && next.id != oldWidget.channel?.id && next.id != _listed?.id) {
      unawaited(_open(next, initial: false));
    }
  }

  @override
  void dispose() {
    widget.onBackHandlerChanged?.call(null);
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _hideTimer?.cancel();
    _rebufferTimer?.cancel();
    _surfaceTimer?.cancel();
    _loadWatchdog?.cancel();
    _streamController.dispose();
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    unawaited(PlayerOrientation.exitFullscreenPlayer());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || _isExiting || _source == null) return;
    if (state == AppLifecycleState.paused) {
      unawaited(_streamController.pause());
    } else if (state == AppLifecycleState.resumed && !_userPaused) {
      unawaited(_streamController.play());
    }
  }

  @override
  void didChangeMetrics() {
    final src = _source;
    if (!mounted || _isExiting || src == null || _userPaused || _usesNative(src)) return;
    // Rotation recreates the WebView video surface; nudge the decoder afterwards.
    _surfaceTimer?.cancel();
    _surfaceTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted || _isExiting || _userPaused) return;
      unawaited(_streamController.play());
    });
  }

  bool _handleSystemBack() {
    unawaited(_exit());
    return true;
  }

  bool _alive(int generation) => mounted && !_isExiting && generation == _generation;

  // ── Loading ────────────────────────────────────────────────────────────

  /// Resolves a fresh stream for [listed] and starts it. [initial] leaves the
  /// player when access is denied; later calls keep whatever is playing.
  Future<void> _open(
    Channel listed, {
    required bool initial,
    bool preferDirect = false,
    String engineOverride = '',
  }) async {
    final generation = ++_generation;
    _listed = listed;
    _loadWatchdog?.cancel();
    setState(() {
      _resolving = true;
      _playerError = null;
      if (initial) {
        _source = null;
        _triedDirectFallback = false;
        _triedWebFallback = false;
      }
    });

    Channel? resolved;
    try {
      final resolver = (preferDirect && widget.resolveDirectStream != null)
          ? widget.resolveDirectStream!
          : widget.resolveStream;
      resolved = await resolver(listed);
    } catch (error) {
      if (!_alive(generation)) return;
      _showError('Imeshindikana kufungua chaneli. Angalia mtandao kisha jaribu tena.');
      return;
    }
    if (!_alive(generation)) return;
    if (resolved == null || resolved.streamUrl.trim().isEmpty) {
      // The caller already told the viewer why.
      if (initial) {
        _leave();
      } else {
        setState(() => _resolving = false);
      }
      return;
    }

    final settings = AppSettingsService.instance;
    var source = PlaybackSource.fromChannel(
      resolved,
      playerEngine: engineOverride,
      initialQuality: _qualityFor(settings),
    );
    try {
      source = await preparePlaybackSource(source);
    } catch (_) {
      // Keep the unresolved source; the web player can still load the page.
    }
    if (!_alive(generation)) return;

    _resetPlaybackUi(source, settings);
    setState(() {
      _source = source;
      _resolving = false;
      _reloadToken++;
    });
    _armWatchdog(generation);
  }

  static String _qualityFor(AppSettingsService settings) {
    final value = settings.resolvePlaybackQuality();
    return value.toUpperCase() == 'AUTO' ? 'Auto' : value;
  }

  void _resetPlaybackUi(PlaybackSource source, AppSettingsService settings) {
    _rebufferTimer?.cancel();
    _buffering = true;
    _playing = false;
    _userPaused = false;
    _humanCheck = false;
    _defaultsApplied = false;
    _userPickedQuality = false;
    _userPickedLang = false;
    _position = 0;
    _duration = 0;
    _lang = 'sw';
    _quality = source.initialQuality;
    _qualities = _mergeQualities(const [], initial: source.initialQuality);
    _languages = _defaultLanguages;
    _playerError = null;
    _fitMode = settings.settings.videoZoom == VideoZoomPreference.fit ? 'kamili' : 'tanua';
    _streamController.fitMode.value = _fitMode;
    _isMuted = false;
    _playbackSpeed = 1.0;
    _zoomLevel = 1.0;
    _scheduleHide();
  }

  void _armWatchdog(int generation) {
    _loadWatchdog?.cancel();
    _loadWatchdog = Timer(_loadTimeout, () {
      if (!_alive(generation) || _playing || _humanCheck || _playerError != null) return;
      _onPlayerError('Stream imechelewa kujibu.');
    });
  }

  void _leave() {
    if (_isExiting) return;
    _isExiting = true;
    widget.onBack();
  }

  Future<void> _retry() {
    final channel = _currentOrNull;
    if (channel == null) return Future<void>.value();
    _triedDirectFallback = false;
    _triedWebFallback = false;
    _autoRetried = false;
    return _open(channel, initial: false);
  }

  // ── Player callbacks ───────────────────────────────────────────────────

  void _onPlaybackState({
    bool? playing,
    bool? buffering,
    double? position,
    double? duration,
  }) {
    if (!mounted) return;
    final isNowPlaying = playing == true || (position != null && position > 0);
    bool? nextBuffering = buffering;
    if (isNowPlaying || buffering == false) {
      _rebufferTimer?.cancel();
      _rebufferTimer = null;
      nextBuffering = false;
    } else if (buffering == true && _playing && !_buffering) {
      // Short stalls should not flash the spinner.
      _rebufferTimer ??= Timer(const Duration(milliseconds: 1500), () {
        if (!mounted) return;
        setState(() => _buffering = true);
      });
      nextBuffering = null;
    }
    if (isNowPlaying) {
      _loadWatchdog?.cancel();
      _autoRetried = false;
    }

    final playChanged = (playing != null && playing != _playing) || (isNowPlaying && !_playing);
    final bufChanged = nextBuffering != null && nextBuffering != _buffering;
    final durChanged = duration != null && duration != _duration;
    final now = DateTime.now();
    final posDue = now.difference(_lastPosUi).inMilliseconds >= 800;
    final posChanged = position != null && posDue && (position - _position).abs() >= 0.5;

    if (!playChanged && !bufChanged && !durChanged && !posChanged) return;
    if (posChanged) _lastPosUi = now;

    setState(() {
      if (playing != null) _playing = playing;
      if (isNowPlaying) _playing = true;
      if (nextBuffering != null) _buffering = nextBuffering;
      if (position != null && (posChanged || playChanged)) _position = position;
      if (duration != null) _duration = duration;
    });
  }

  List<String> _mergeQualities(List<String> fromStream, {String? initial}) {
    final heights = <int>{};
    final start = initial ?? _source?.initialQuality ?? PlaybackSource.defaultQuality;
    for (final q in [..._baseQualities, start, ...fromStream]) {
      final n = int.tryParse(q.replaceAll(RegExp(r'[^0-9]'), ''));
      if (n != null && n > 0) heights.add(n);
    }
    final sorted = heights.toList()..sort();
    return [...sorted.map((h) => '${h}p'), 'Auto'];
  }

  Future<void> _applySmartDefaults() async {
    if (_defaultsApplied) return;
    _defaultsApplied = true;
    final src = _source;
    final isNative = src != null && _usesNative(src);
    // NativeStreamPlayer receives initial quality and language in open();
    // re-sending them right after tracks arrive causes an unnecessary decoder reset.
    if (!isNative) {
      if (!_userPickedQuality) {
        final initial = src?.initialQuality ?? PlaybackSource.defaultQuality;
        _quality = initial;
        await _streamController.setQuality(initial);
      }
      if (!_userPickedLang) {
        await _streamController.setLanguage('sw');
      }
    }
    if (_fitMode != 'kamili') await _streamController.setFit(_fitMode);
  }

  void _onQualities(List<String> items) {
    if (!mounted) return;
    final merged = _mergeQualities(items);
    if (!listEquals(merged, _qualities)) setState(() => _qualities = merged);
    unawaited(_applySmartDefaults());
  }

  void _onLanguages(List<String> items) {
    if (!mounted) return;
    if (!listEquals(_languages, _defaultLanguages)) {
      setState(() => _languages = _defaultLanguages);
    }
    unawaited(_applySmartDefaults());
  }

  void _onQualityChanged(String value) {
    if (!mounted || value.isEmpty || value == _quality) return;
    setState(() => _quality = value);
  }

  void _onLanguageChanged(String value) {
    if (!mounted) return;
    final code = value.toLowerCase().split('-').first;
    if ((code == 'sw' || code == 'en') && code != _lang) {
      setState(() => _lang = code);
    }
  }

  void _onPlayerError(String message) {
    if (!mounted || _isExiting) return;
    _loadWatchdog?.cancel();
    _rebufferTimer?.cancel();
    final src = _source;
    final channel = _currentOrNull;
    // If the server relay failed (e.g. CDN blocked datacenter IP), ask the API
    // for the direct stream so the phone opens it from its own IP.
    if (!_triedDirectFallback &&
        src != null &&
        channel != null &&
        isApiPlayUrl(src.url) &&
        widget.resolveDirectStream != null) {
      _triedDirectFallback = true;
      unawaited(_open(channel, initial: false, preferDirect: true));
      return;
    }
    // If native ExoPlayer failed on a direct/gateway stream, fall back once to WebView.
    if (!_triedWebFallback && src != null && channel != null && _usesNative(src) && !isApiPlayUrl(src.url)) {
      _triedWebFallback = true;
      unawaited(_open(channel, initial: false, preferDirect: _triedDirectFallback, engineOverride: 'webview'));
      return;
    }
    // Otherwise try once more with a freshly signed link.
    if (!_autoRetried && src != null && !_usesWebEmbed(src)) {
      _autoRetried = true;
      unawaited(_retry());
      return;
    }
    _showError(message);
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _resolving = false;
      _humanCheck = false;
      _buffering = false;
      _playing = false;
      _playerError = message;
    });
  }

  // ── Controls ───────────────────────────────────────────────────────────

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _showControls() {
    setState(() => _controls = true);
    _scheduleHide();
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  Future<void> _runOrientation(Future<void> Function() action) {
    final previous = _orientationTask ?? Future<void>.value();
    final next = previous.catchError((_) {}).then((_) => action());
    _orientationTask = next;
    return next;
  }

  Future<void> _toggleOrientation() async {
    final nextIsPortrait = !_isPortrait;
    setState(() => _isPortrait = nextIsPortrait);
    await _runOrientation(() async {
      if (nextIsPortrait) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
      } else {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });
    _scheduleHide();
  }

  Future<void> _exit() async {
    if (_isExiting) return;
    setState(() => _isExiting = true);
    _generation++;
    _hideTimer?.cancel();
    _surfaceTimer?.cancel();
    _loadWatchdog?.cancel();
    // Drop the player surface before rotating back so the phone is not left
    // stuck between landscape and portrait.
    await Future<void>.delayed(const Duration(milliseconds: 280));
    await _runOrientation(PlayerOrientation.exitFullscreenPlayer);
    if (mounted) widget.onBack();
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      _userPaused = true;
      await _streamController.pause();
    } else {
      _userPaused = false;
      await _streamController.play();
    }
    _scheduleHide();
  }

  void _seekRelative(double delta) {
    final next = (_position + delta).clamp(0.0, _duration > 0 ? _duration : 86400.0);
    setState(() => _position = next);
    unawaited(_streamController.seek(next));
    _scheduleHide();
  }

  void _toggleMute() {
    setState(() => _isMuted = !_isMuted);
    unawaited(_streamController.setMuted(_isMuted));
    _scheduleHide();
  }

  void _toggleSpeed() {
    const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
    final next = speeds[(speeds.indexOf(_playbackSpeed) + 1) % speeds.length];
    setState(() => _playbackSpeed = next);
    unawaited(_streamController.setPlaybackRate(next));
    _scheduleHide();
  }

  void _toggleLock() {
    setState(() {
      _isLocked = !_isLocked;
      if (_isLocked) _controls = false;
    });
  }

  void _cycleZoom() {
    const levels = [1.0, 1.25, 1.5, 2.0];
    final next = levels[(levels.indexOf(_zoomLevel) + 1) % levels.length];
    setState(() => _zoomLevel = next);
    final fit = next > 1.0 ? 'cover' : (_fitMode == 'tanua' ? 'fill' : 'contain');
    unawaited(_streamController.setZoom(next, fit));
    _scheduleHide();
  }

  void _setFit(String mode) {
    if (_fitMode == mode) return;
    setState(() => _fitMode = mode);
    unawaited(_streamController.setFit(mode));
    _scheduleHide();
  }

  Future<void> _openSwitcher() async {
    _hideTimer?.cancel();
    await ChannelSwitcherSheet.show(
      context,
      channels: widget.channels,
      currentId: _listed?.id,
      premium: widget.premium,
      onPick: _switchTo,
    );
    if (mounted) _scheduleHide();
  }

  void _switchTo(Channel channel) {
    if (channel.premium && !widget.premium) {
      widget.onOpenSubscription?.call();
      return;
    }
    if (!channel.hasStream) return;
    _autoRetried = false;
    _triedDirectFallback = false;
    _triedWebFallback = false;
    unawaited(_open(channel, initial: false));
  }

  void _switchChannelDelta(int delta) {
    final all = widget.channels.where((c) => c.hasStream).toList();
    if (all.length < 2) return;
    var index = all.indexWhere((c) => c.id == _listed?.id);
    if (index == -1) index = 0;
    for (var step = 1; step <= all.length; step++) {
      final candidate = all[(index + delta * step) % all.length];
      if (candidate.id == _listed?.id) return;
      if (candidate.premium && !widget.premium) continue;
      _switchTo(candidate);
      return;
    }
  }

  Future<void> _openLanguagePicker() async {
    _hideTimer?.cancel();
    final picked = await LanguagePickerSheet.show(
      context,
      languages: _languages.isEmpty ? _defaultLanguages : _languages,
      selected: _lang,
    );
    if (!mounted) return;
    if (picked != null && picked != _lang) {
      _userPickedLang = true;
      setState(() => _lang = picked);
      await _streamController.setLanguage(picked);
    }
    _scheduleHide();
  }

  Future<void> _openQualityPicker() async {
    _hideTimer?.cancel();
    final picked = await QualityPickerSheet.show(
      context,
      qualities: _qualities,
      selected: _quality,
      defaultQuality: _source?.initialQuality ?? PlaybackSource.defaultQuality,
    );
    if (!mounted) return;
    if (picked != null && picked != _quality) {
      _userPickedQuality = true;
      setState(() => _quality = picked);
      await _streamController.setQuality(picked);
    }
    _scheduleHide();
  }

  void _showStreamInfo(PlaybackSource src) {
    _hideTimer?.cancel();
    final native = _usesNative(src);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: PlayerColors.bg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.info_outline_rounded, color: PlayerColors.accent, size: 24),
              const SizedBox(width: 10),
              Text('Taarifa ya Chaneli & Player', style: PlayerTheme.heading(18)),
            ]),
            const SizedBox(height: 16),
            _infoRow('Jina la Chaneli', src.title),
            _infoRow('Aina ya Player', native ? 'ExoPlayer (Native)' : 'Web Player'),
            _infoRow('Muunganisho', src.url.startsWith('https') ? 'HTTPS (Salama)' : 'HTTP'),
            _infoRow('Ubora', _quality),
            _infoRow('Hali ya Video', _playing ? 'Inacheza (Live)' : (_buffering ? 'Inapakia...' : 'Imesimama')),
            const SizedBox(height: 16),
            Center(
              child: ElevatedButton.icon(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.check_rounded, color: PlayerColors.onAccent),
                label: const Text(
                  'Funga',
                  style: TextStyle(color: PlayerColors.onAccent, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(backgroundColor: PlayerColors.accent),
              ),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      if (mounted) _scheduleHide();
    });
  }

  // ── Engine selection ───────────────────────────────────────────────────

  static bool _usesWebEmbed(PlaybackSource src) =>
      src.playerEngine == 'webview' || isGatewayPlaybackUrl(src.url);

  static bool _usesNative(PlaybackSource src) =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      (src.playerEngine == 'exoplayer' || !_usesWebEmbed(src));

  // ── UI ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final src = _source;
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_exit());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _isExiting
            ? const SizedBox.expand()
            : (src == null ? _loadingView() : _playerView(src)),
      ),
    );
  }

  Widget _loadingView() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: _playerError != null
              ? const SizedBox.shrink()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 54,
                      height: 54,
                      child: CircularProgressIndicator(strokeWidth: 4, color: PlayerColors.accent),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      _currentOrNull?.name ?? '',
                      style: PlayerTheme.body(15, color: Colors.white, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Inafungua player...',
                      style: PlayerTheme.body(12, color: Colors.white60),
                    ),
                  ],
                ),
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: _circleBtn(Icons.chevron_left_rounded, _exit),
            ),
          ),
        ),
        if (_playerError != null) _errorOverlay(),
      ],
    );
  }

  Widget _playerView(PlaybackSource src) {
    final webEmbed = _usesWebEmbed(src);
    final native = _usesNative(src);
    final sourceKey = '${src.channelId ?? src.title}|${src.url}|$_reloadToken';

    return Stack(
      fit: StackFit.expand,
      children: [
        Transform.scale(
          scale: _zoomLevel,
          alignment: Alignment.center,
          child: native
              ? NativeStreamPlayer(
                  key: ValueKey('native|$sourceKey'),
                  source: src,
                  controller: _streamController,
                  onState: _onPlaybackState,
                  onQualities: _onQualities,
                  onLanguages: _onLanguages,
                  onQualityChanged: _onQualityChanged,
                  onLanguageChanged: _onLanguageChanged,
                  onError: _onPlayerError,
                )
              : WebStreamPlayer(
                  key: ValueKey('web|$sourceKey'),
                  source: src,
                  controller: _streamController,
                  onState: _onPlaybackState,
                  onQualities: _onQualities,
                  onLanguages: _onLanguages,
                  onQualityChanged: _onQualityChanged,
                  onLanguageChanged: _onLanguageChanged,
                  onHumanCheck: (needed) {
                    if (!mounted) return;
                    setState(() {
                      _humanCheck = needed;
                      if (needed) {
                        _controls = false;
                        _buffering = false;
                        _playerError = null;
                        _hideTimer?.cancel();
                      }
                    });
                  },
                  onError: _onPlayerError,
                  controlsVisible: _controls,
                  onToggleControls: _toggleControls,
                ),
        ),
        if (webEmbed) ..._webEmbedChrome() else ..._nativeChrome(src),
        if (_resolving)
          const IgnorePointer(
            child: Center(
              child: SizedBox(
                width: 54,
                height: 54,
                child: CircularProgressIndicator(strokeWidth: 4, color: PlayerColors.accent),
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _webEmbedChrome() {
    return [
      if (!_humanCheck && !_controls)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _showControls,
          ),
        ),
      if (_controls)
        SafeArea(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  _circleBtn(Icons.chevron_left_rounded, _exit),
                  const Spacer(),
                  _circleBtn(
                    _isPortrait ? Icons.screen_lock_landscape_rounded : Icons.screen_lock_portrait_rounded,
                    _toggleOrientation,
                  ),
                  const SizedBox(width: 8),
                  _circleBtn(Icons.refresh_rounded, _retry),
                ],
              ),
            ),
          ),
        ),
      if (_playerError != null && !_humanCheck) _errorOverlay(),
    ];
  }

  List<Widget> _nativeChrome(PlaybackSource src) {
    return [
      if (!_humanCheck && !_controls && !_isLocked)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _showControls,
          ),
        ),
      if (_isLocked && !_humanCheck && _playerError == null) _lockedChip(),
      if (_buffering && !_playing && _playerError == null && !_humanCheck && !_resolving)
        const IgnorePointer(
          child: Center(
            child: SizedBox(
              width: 54,
              height: 54,
              child: CircularProgressIndicator(strokeWidth: 4, color: PlayerColors.accent),
            ),
          ),
        ),
      if (_playerError != null && !_humanCheck) _errorOverlay(),
      if (_humanCheck)
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 8, 16, 0),
            child: _circleBtn(Icons.chevron_left_rounded, _exit),
          ),
        )
      else if (_controls && !_isLocked)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  PlayerColors.scrim.withValues(alpha: 0.7),
                  Colors.transparent,
                  Colors.transparent,
                  PlayerColors.scrim.withValues(alpha: 0.85),
                ],
                stops: const [0, 0.25, 0.65, 1],
              ),
            ),
            child: Stack(
              children: [
                _topBar(src),
                _centerTransport(),
                _bottomBar(),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _lockedChip() {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 16,
      left: 20,
      child: GestureDetector(
        onTap: _toggleLock,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xCC06122A),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: PlayerColors.accent, width: 1.5),
            boxShadow: PlayerColors.glow(PlayerColors.accent, blur: 10, opacity: 0.3),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_rounded, color: PlayerColors.accent, size: 18),
              const SizedBox(width: 8),
              Text(
                'Imefungwa · Gusa Kufungua',
                style: PlayerTheme.body(12, color: Colors.white, weight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(PlaybackSource src) {
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(10, MediaQuery.of(context).padding.top + 6, 10, 0),
        child: Row(
          children: [
            _circleBtn(Icons.chevron_left_rounded, _exit),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => _showStreamInfo(src),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: PlayerColors.section,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: PlayerColors.accent.withValues(alpha: 0.4), width: 1.2),
                ),
                child: ChannelArt(
                  channel: _current,
                  width: 36,
                  height: 36,
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          src.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PlayerTheme.body(14, color: Colors.white, weight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const LiveBadge('● LIVE'),
                    ],
                  ),
                  Text(
                    src.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PlayerTheme.body(10.5, color: Colors.white.withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            _circleBtn(Icons.info_outline_rounded, () => _showStreamInfo(src)),
            const SizedBox(width: 4),
            _circleBtn(
              _isPortrait ? Icons.screen_lock_landscape_rounded : Icons.screen_lock_portrait_rounded,
              _toggleOrientation,
            ),
            const SizedBox(width: 4),
            _circleBtn(Icons.refresh_rounded, _retry),
            const SizedBox(width: 4),
            _circleBtn(_isLocked ? Icons.lock_rounded : Icons.lock_open_rounded, _toggleLock),
          ],
        ),
      ),
    );
  }

  Widget _centerTransport() {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _transportBtn(Icons.skip_previous_rounded, 48, 28, () => _switchChannelDelta(-1)),
          const SizedBox(width: 18),
          _transportBtn(Icons.replay_10_rounded, 52, 30, () => _seekRelative(-10)),
          const SizedBox(width: 18),
          GestureDetector(
            onTap: _togglePlay,
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: PlayerColors.accent,
                shape: BoxShape.circle,
                boxShadow: PlayerColors.glow(PlayerColors.accent),
              ),
              child: Icon(
                _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: PlayerColors.onAccent,
                size: 44,
              ),
            ),
          ),
          const SizedBox(width: 18),
          _transportBtn(Icons.forward_10_rounded, 52, 30, () => _seekRelative(10)),
          const SizedBox(width: 18),
          _transportBtn(Icons.skip_next_rounded, 48, 28, () => _switchChannelDelta(1)),
        ],
      ),
    );
  }

  Widget _transportBtn(IconData icon, double box, double iconSize, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: box,
        height: box,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: iconSize),
      ),
    );
  }

  Widget _bottomBar() {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 14),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              _tool(
                _isPortrait ? Icons.screen_lock_landscape_rounded : Icons.screen_lock_portrait_rounded,
                _isPortrait ? 'Mlalo' : 'Wima',
                _toggleOrientation,
              ),
              _tool(
                _isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                _isMuted ? 'Washa Sauti' : 'Nyamazisha',
                _toggleMute,
              ),
              _tool(Icons.zoom_in_rounded, 'Zoom · ${_zoomLevel}x', _cycleZoom),
              _tool(Icons.speed_rounded, '${_playbackSpeed}x', _toggleSpeed),
              _tool(
                Icons.translate_rounded,
                'Lugha · ${_langLabels[_lang] ?? 'Kiswahili'}',
                _openLanguagePicker,
              ),
              _tool(Icons.high_quality_rounded, 'Ubora · $_quality', _openQualityPicker),
              _tool(
                Icons.fit_screen_rounded,
                _fitMode == 'tanua' ? 'Tanua' : 'Kamili',
                () => _setFit(_fitMode == 'tanua' ? 'kamili' : 'tanua'),
              ),
              _tool(Icons.live_tv_rounded, 'Badili Chaneli', _openSwitcher, accent: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String label, VoidCallback onTap, {bool accent = false}) {
    final fg = accent ? PlayerColors.onAccent : Colors.white;
    return Padding(
      padding: const EdgeInsets.only(right: 9),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: accent ? PlayerColors.accent : Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: fg, size: 16),
              const SizedBox(width: 6),
              Text(label, style: PlayerTheme.body(11.5, color: fg, weight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorOverlay() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 430),
        margin: const EdgeInsets.all(24),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xE61A2740),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, color: Colors.white, size: 42),
            const SizedBox(height: 10),
            Text(
              'Video haikuweza kuchezwa',
              style: PlayerTheme.body(16, color: Colors.white, weight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              _playerError ?? '',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: PlayerTheme.body(11.5, color: Colors.white70),
            ),
            const SizedBox(height: 14),
            TextButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh_rounded, color: PlayerColors.accent),
              label: Text(
                'Jaribu tena',
                style: PlayerTheme.body(13, color: Colors.white, weight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circleBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: PlayerTheme.body(12, color: PlayerColors.textHint, weight: FontWeight.w600)),
          Text(value, style: PlayerTheme.body(12.5, color: Colors.white, weight: FontWeight.w700)),
        ],
      ),
    );
  }
}
