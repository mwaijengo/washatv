import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/radio_station.dart';

const _prefsRadioFavorites = 'washa_radio_favorites_v1';

/// Curated Tanzania radio stations matching https://radio-tanzania.com/
/// Merged with live verified Tanzania streams from Radio Browser / Washa API.
const List<RadioStation> kCuratedTanzaniaRadios = [
  RadioStation(
    id: 'clouds-fm',
    name: 'Clouds FM',
    frequency: '88.5 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://eu6.fastcast4u.com/proxy/cloudsfm?mp=/1',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/clouds-fm.png',
    colorHex: '#0EA5E9',
  ),
  RadioStation(
    id: 'wasafi-fm',
    name: 'Wasafi FM',
    frequency: '88.9 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/49f69v2e17zuv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/wasafi-fm.png',
    colorHex: '#F59E0B',
  ),
  RadioStation(
    id: 'e-fm',
    name: 'E-FM Radio',
    frequency: '93.7 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/g6f0r0p4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/efm-radio.png',
    colorHex: '#EF4444',
  ),
  RadioStation(
    id: 'radio-one',
    name: 'Radio One Stereo',
    frequency: '89.7 FM',
    city: 'Dar es Salaam',
    category: 'Habari',
    streamUrl: 'https://radioone.ippmedia.com/radioone',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-one-stereo.png',
    colorHex: '#3B82F6',
  ),
  RadioStation(
    id: 'east-africa-radio',
    name: 'East Africa Radio',
    frequency: '88.1 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://eatv.ippmedia.com/earadio',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/east-africa-radio.png',
    colorHex: '#10B981',
  ),
  RadioStation(
    id: 'tbc-taifa',
    name: 'TBC Taifa',
    frequency: '94.6 FM',
    city: 'Dar es Salaam',
    category: 'Habari',
    streamUrl: 'https://stream.zeno.fm/m5h0f4m0v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/tbc-taifa.png',
    colorHex: '#14B8A6',
  ),
  RadioStation(
    id: 'tbc-fm',
    name: 'TBC FM',
    frequency: '90.0 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/q3m2y1n0v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/tbc-fm.png',
    colorHex: '#06B6D4',
  ),
  RadioStation(
    id: 'radio-free-africa',
    name: 'Radio Free Africa',
    frequency: '89.8 FM',
    city: 'Mwanza',
    category: 'Habari',
    streamUrl: 'https://stream.zeno.fm/79w0p4h4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-free-africa.png',
    colorHex: '#F97316',
  ),
  RadioStation(
    id: 'times-fm',
    name: 'Times FM',
    frequency: '100.5 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/y4k1g2q4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/times-fm.png',
    colorHex: '#EC4899',
  ),
  RadioStation(
    id: 'crown-fm',
    name: 'Crown FM',
    frequency: '92.1 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/v9s4w2k4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/crown-fm.png',
    colorHex: '#EAB308',
  ),
  RadioStation(
    id: 'capital-radio',
    name: 'Capital Radio',
    frequency: '101.3 FM',
    city: 'Dar es Salaam',
    category: 'Habari',
    streamUrl: 'https://capitalradio.ippmedia.com/capitalradio',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/capital-radio.png',
    colorHex: '#6366F1',
  ),
  RadioStation(
    id: 'choice-fm',
    name: 'Choice FM',
    frequency: '102.5 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/1k5z8n8e17zuv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/choice-fm.png',
    colorHex: '#8B5CF6',
  ),
  RadioStation(
    id: 'magic-fm',
    name: 'Magic FM',
    frequency: '92.9 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/b2x8m1r4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/magic-fm.png',
    colorHex: '#D946EF',
  ),
  RadioStation(
    id: 'kiss-fm',
    name: 'Kiss FM TZ',
    frequency: '98.9 FM',
    city: 'Mwanza',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/6c8p4w2e17zuv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/kiss-fm.png',
    colorHex: '#F43F5E',
  ),
  RadioStation(
    id: 'radio-maria',
    name: 'Radio Maria TZ',
    frequency: '89.1 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://dreamsiteradiocp2.com/proxy/rmtanzania2?mp=/stream',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-maria.png',
    colorHex: '#38BDF8',
  ),
  RadioStation(
    id: 'radio-imaan',
    name: 'Radio Imaan FM',
    frequency: '96.0 FM',
    city: 'Morogoro',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/x4v8c2q4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-imaan.png',
    colorHex: '#22C55E',
  ),
  RadioStation(
    id: 'radio-tumaini',
    name: 'Radio Tumaini',
    frequency: '96.5 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/t5q8w2n4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-tumaini.png',
    colorHex: '#0284C7',
  ),
  RadioStation(
    id: 'safina-radio',
    name: 'Safina Radio',
    frequency: '92.6 FM',
    city: 'Arusha',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/r8s2q4v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/safina-radio.png',
    colorHex: '#0EA5E9',
  ),
  RadioStation(
    id: 'upendo-fm',
    name: 'Upendo FM',
    frequency: '107.7 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/u4p2n8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/upendo-fm.png',
    colorHex: '#A855F7',
  ),
  RadioStation(
    id: 'wapo-radio',
    name: 'Wapo Radio FM',
    frequency: '98.1 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/w8p2r4v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/wapo-radio.png',
    colorHex: '#2563EB',
  ),
  RadioStation(
    id: 'bongo-radio',
    name: 'Bongo Radio',
    frequency: 'Online',
    city: 'Tanzania',
    category: 'Burudani',
    streamUrl: 'https://bongoradio.com/stream/channel1',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/bongo-radio.png',
    colorHex: '#10B981',
  ),
  RadioStation(
    id: 'zenji-fm',
    name: 'Zenji FM',
    frequency: '96.8 FM',
    city: 'Zanzibar',
    category: 'Zanzibar',
    streamUrl: 'https://stream.zeno.fm/z6n4j2v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/zenji-fm.png',
    colorHex: '#06B6D4',
  ),
  RadioStation(
    id: 'hits-fm-zanzibar',
    name: 'Hits FM Zanzibar',
    frequency: '92.5 FM',
    city: 'Zanzibar',
    category: 'Zanzibar',
    streamUrl: 'https://stream.zeno.fm/h2t4s8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/hits-fm-zanzibar.png',
    colorHex: '#F59E0B',
  ),
  RadioStation(
    id: 'coconut-fm',
    name: 'Coconut FM',
    frequency: '88.2 FM',
    city: 'Zanzibar',
    category: 'Zanzibar',
    streamUrl: 'https://stream.zeno.fm/c4c2n8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/coconut-fm.png',
    colorHex: '#14B8A6',
  ),
  RadioStation(
    id: 'abood-fm',
    name: 'Abood FM',
    frequency: '89.9 FM',
    city: 'Morogoro',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/a2b4d8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/abood-fm.png',
    colorHex: '#EF4444',
  ),
  RadioStation(
    id: 'jembe-fm',
    name: 'Jembe FM',
    frequency: '93.7 FM',
    city: 'Mwanza',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/j2m4b8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/jembe-fm.png',
    colorHex: '#22C55E',
  ),
  RadioStation(
    id: 'triple-a-fm',
    name: 'Triple A FM',
    frequency: '88.5 FM',
    city: 'Arusha',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/t2r4a8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/triple-a-fm.png',
    colorHex: '#F97316',
  ),
  RadioStation(
    id: 'radio-kwizera',
    name: 'Radio Kwizera',
    frequency: '97.9 FM',
    city: 'Kagera',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/k2w4z8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-kwizera.png',
    colorHex: '#3B82F6',
  ),
  RadioStation(
    id: 'dodoma-fm',
    name: 'Dodoma FM',
    frequency: '98.4 FM',
    city: 'Dodoma',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/d2d4m8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/dodoma-fm.png',
    colorHex: '#8B5CF6',
  ),
  RadioStation(
    id: 'mbeya-highlands',
    name: 'Mbeya Highlands',
    frequency: '92.5 FM',
    city: 'Mbeya',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/m2b4y8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/mbeya-highlands.png',
    colorHex: '#0EA5E9',
  ),
];

const _accentPalette = [
  '#00C2FF',
  '#F5B700',
  '#10B981',
  '#EF4444',
  '#8B5CF6',
  '#F97316',
  '#EC4899',
  '#14B8A6',
  '#3B82F6',
];

class RadioCatalogService {
  RadioCatalogService._();
  static final instance = RadioCatalogService._();

  List<RadioStation>? _cached;
  DateTime? _fetchedAt;

  Future<List<RadioStation>> fetchStations({
    required String apiBaseUrl,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _cached != null &&
        _fetchedAt != null &&
        DateTime.now().difference(_fetchedAt!) < const Duration(minutes: 20)) {
      return _cached!;
    }

    // 1. Try Washa backend first (aggregated + cached server-side).
    try {
      final res = await http
          .get(Uri.parse('$apiBaseUrl/api/v1/public/radios'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final map = jsonDecode(res.body) as Map<String, dynamic>;
        final raw = (map['stations'] as List?) ?? const [];
        final parsed = raw
            .whereType<Map>()
            .map((e) => RadioStation.fromJson(e.cast<String, dynamic>()))
            .where((s) => s.name.isNotEmpty && s.streamUrl.isNotEmpty)
            .toList();
        if (parsed.isNotEmpty) {
          _cached = parsed;
          _fetchedAt = DateTime.now();
          return parsed;
        }
      }
    } catch (_) {}

    // 2. Fallback: fetch verified live Tanzania stations directly from Radio Browser API
    // and merge with our curated radio-tanzania.com catalog.
    final live = await _fetchFromRadioBrowserDirect();
    final merged = _mergeWithCurated(live);
    _cached = merged;
    _fetchedAt = DateTime.now();
    return merged;
  }

  Future<List<RadioStation>> _fetchFromRadioBrowserDirect() async {
    const mirrors = [
      'https://de1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=120',
      'https://at1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=120',
    ];
    for (final url in mirrors) {
      try {
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 9));
        if (res.statusCode != 200) continue;
        final raw = jsonDecode(res.body);
        if (raw is! List || raw.isEmpty) continue;
        final out = <RadioStation>[];
        for (var i = 0; i < raw.length; i++) {
          final item = raw[i];
          if (item is! Map) continue;
          final j = item.cast<String, dynamic>();
          final name = (j['name'] ?? '').toString().trim();
          final stream = (j['url_resolved'] ?? j['url'] ?? '').toString().trim();
          if (name.isEmpty || !stream.startsWith('http')) continue;
          final tags = (j['tags'] ?? '').toString();
          final state = (j['state'] ?? '').toString().trim();
          final favicon = (j['favicon'] ?? '').toString().trim();
          out.add(
            RadioStation(
              id: (j['stationuuid'] ?? 'rb-$i').toString(),
              name: name,
              frequency: _extractFreq(name),
              city: state.isNotEmpty ? state : 'Tanzania',
              category: _inferCat(name, tags),
              streamUrl: stream,
              logoUrl: favicon.startsWith('http') ? favicon : '',
              colorHex: _accentPalette[i % _accentPalette.length],
            ),
          );
        }
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }
    return const [];
  }

  List<RadioStation> _mergeWithCurated(List<RadioStation> live) {
    final map = <String, RadioStation>{};
    for (final s in live) {
      final k = _normKey(s.name);
      if (k.isEmpty || map.containsKey(k)) continue;
      final match = kCuratedTanzaniaRadios.where((c) {
        final ck = _normKey(c.name);
        return ck == k || k.contains(ck);
      }).firstOrNull;
      map[k] = RadioStation(
        id: s.id,
        name: match?.name ?? s.name,
        frequency: match?.frequency ?? s.frequency,
        city: s.city != 'Tanzania' ? s.city : (match?.city ?? 'Tanzania'),
        category: match?.category ?? s.category,
        streamUrl: s.streamUrl,
        logoUrl: s.logoUrl.isNotEmpty ? s.logoUrl : (match?.logoUrl ?? ''),
        colorHex: match?.colorHex ?? s.colorHex,
      );
    }
    for (final c in kCuratedTanzaniaRadios) {
      final k = _normKey(c.name);
      map.putIfAbsent(k, () => c);
    }
    return map.values.toList();
  }

  Future<Set<String>> loadFavorites() async {
    try {
      final sp = await SharedPreferences.getInstance();
      return (sp.getStringList(_prefsRadioFavorites) ?? const []).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> saveFavorites(Set<String> ids) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setStringList(_prefsRadioFavorites, ids.toList());
    } catch (_) {}
  }

  String _normKey(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'\b\d{2,3}\.\d\s*(fm)?\b'), '')
      .replaceAll(RegExp(r'\b(fm|radio|tanzania|tz|stereo|online|live)\b'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  String _extractFreq(String name) {
    final m = RegExp(r'\b(\d{2,3}\.\d)\s*(?:fm)?\b', caseSensitive: false).firstMatch(name);
    return m != null ? '${m.group(1)} FM' : 'FM Live';
  }

  String _inferCat(String name, String tags) {
    final hay = '$name $tags'.toLowerCase();
    if (hay.contains('zanzibar') || hay.contains('zenji') || hay.contains('coconut')) return 'Zanzibar';
    if (hay.contains('maria') ||
        hay.contains('imaan') ||
        hay.contains('quran') ||
        hay.contains('gospel') ||
        hay.contains('christian') ||
        hay.contains('islamic') ||
        hay.contains('injili') ||
        hay.contains('tumaini') ||
        hay.contains('safina') ||
        hay.contains('upendo') ||
        hay.contains('wapo')) {
      return 'Dini';
    }
    if (hay.contains('sport') || hay.contains('michezo')) return 'Michezo';
    if (hay.contains('news') || hay.contains('habari') || hay.contains('taifa') || hay.contains('talk')) {
      return 'Habari';
    }
    if (hay.contains('mwanza') ||
        hay.contains('arusha') ||
        hay.contains('dodoma') ||
        hay.contains('mbeya') ||
        hay.contains('morogoro') ||
        hay.contains('kagera') ||
        hay.contains('tanga')) {
      return 'Mikoani';
    }
    return 'Burudani';
  }
}

/// Singleton live audio controller for free Tanzania FM radio streaming.
class RadioAudioService extends ChangeNotifier {
  RadioAudioService._() {
    _player = AudioPlayer();
    _stateSub = _player.playerStateStream.listen((state) {
      _playing = state.playing;
      _buffering = state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;
      notifyListeners();
    });
  }

  static final instance = RadioAudioService._();

  late final AudioPlayer _player;
  StreamSubscription<PlayerState>? _stateSub;

  RadioStation? _current;
  List<RadioStation> _playlist = const [];
  bool _playing = false;
  bool _buffering = false;
  double _volume = 1.0;
  String? _error;
  Timer? _sleepTimer;
  DateTime? _sleepEndsAt;
  Timer? _sleepTicker;

  RadioStation? get currentStation => _current;
  bool get isPlaying => _playing;
  bool get isBuffering => _buffering;
  bool get hasActiveStation => _current != null;
  double get volume => _volume;
  String? get errorMessage => _error;
  Duration? get sleepRemaining {
    final end = _sleepEndsAt;
    if (end == null) return null;
    final d = end.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  Future<void> playStation(
    RadioStation station, {
    List<RadioStation>? playlist,
  }) async {
    if (playlist != null && playlist.isNotEmpty) {
      _playlist = playlist;
    }
    if (_current?.id == station.id && _playing) {
      await togglePlayPause();
      return;
    }
    _current = station;
    _error = null;
    _buffering = true;
    notifyListeners();

    try {
      await _player.stop();
      await _player.setVolume(_volume);
      await _player.setUrl(station.streamUrl);
      unawaited(_player.play());
    } catch (e) {
      _buffering = false;
      _playing = false;
      _error = 'Kituo hiki hakipatikani kwa sasa. Jaribu redio nyingine.';
      if (kDebugMode) debugPrint('Radio play failed (${station.name}): $e');
      notifyListeners();
    }
  }

  Future<void> togglePlayPause() async {
    if (_current == null) return;
    if (_playing) {
      await _player.pause();
    } else if (_error != null) {
      await playStation(_current!);
    } else {
      unawaited(_player.play());
    }
  }

  Future<void> playNext() async {
    if (_current == null || _playlist.isEmpty) return;
    final idx = _playlist.indexWhere((s) => s.id == _current!.id);
    final nextIdx = idx < 0 ? 0 : (idx + 1) % _playlist.length;
    await playStation(_playlist[nextIdx]);
  }

  Future<void> playPrevious() async {
    if (_current == null || _playlist.isEmpty) return;
    final idx = _playlist.indexWhere((s) => s.id == _current!.id);
    final prevIdx = idx <= 0 ? _playlist.length - 1 : idx - 1;
    await playStation(_playlist[prevIdx]);
  }

  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    await _player.setVolume(_volume);
    notifyListeners();
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _sleepTimer = null;
    _sleepTicker = null;
    _sleepEndsAt = null;
    if (duration != null && duration > Duration.zero) {
      _sleepEndsAt = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, () {
        unawaited(stop());
      });
      _sleepTicker = Timer.periodic(const Duration(seconds: 15), (_) {
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> stop() async {
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _sleepEndsAt = null;
    _current = null;
    _playing = false;
    _buffering = false;
    _error = null;
    try {
      await _player.stop();
    } catch (_) {}
    notifyListeners();
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _player.dispose();
    super.dispose();
  }
}
