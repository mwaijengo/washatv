import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_user_settings.dart';
import 'storage_service.dart';

/// Local viewer preferences — player, layout, quality.
class AppSettingsService extends ChangeNotifier {
  AppSettingsService._();
  static final AppSettingsService instance = AppSettingsService._();

  static const _qualityKey = 'washatvUserVideoQuality';
  static const _playerKey = 'washatvUserPlayerType';
  static const _zoomKey = 'washatvUserVideoZoom';
  static const _layoutKey = 'washatvChannelDisplay';
  static const _zoomFitDefaultMigratedKey = 'washatvUserVideoZoomFitDefaultV1';

  final _storage = StorageService();
  AppUserSettings _settings = AppUserSettings.defaults;
  bool _loaded = false;

  AppUserSettings get settings => _settings;
  bool get isLoaded => _loaded;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final dataSaver = await _storage.getDataSaverEnabled();
    // Old default was fill (crop/zoom). Migrate once to fit so streams show the full frame.
    if (p.getBool(_zoomFitDefaultMigratedKey) != true) {
      final rawZoom = p.getString(_zoomKey);
      if (rawZoom == null || rawZoom == VideoZoomPreference.fill.name) {
        await p.setString(_zoomKey, VideoZoomPreference.fit.name);
      }
      await p.setBool(_zoomFitDefaultMigratedKey, true);
    }
    _settings = AppUserSettings(
      videoQuality: VideoQualityPreference.fromStored(p.getString(_qualityKey)),
      playerType: PlayerTypePreference.fromStored(p.getString(_playerKey)),
      videoZoom: VideoZoomPreference.fromStored(p.getString(_zoomKey)),
      channelDisplay: ChannelDisplayStyle.fromStored(p.getString(_layoutKey)),
      dataSaver: dataSaver,
    );
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(AppUserSettings next) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_qualityKey, next.videoQuality.name);
    await p.setString(_playerKey, next.playerType.name);
    await p.setString(_zoomKey, next.videoZoom.name);
    await p.setString(_layoutKey, next.channelDisplay.name);
    await _storage.setDataSaverEnabled(next.dataSaver);
    _settings = next;
    notifyListeners();
  }

  Future<void> update({
    VideoQualityPreference? videoQuality,
    PlayerTypePreference? playerType,
    VideoZoomPreference? videoZoom,
    ChannelDisplayStyle? channelDisplay,
    bool? dataSaver,
  }) async {
    await save(
      _settings.copyWith(
        videoQuality: videoQuality,
        playerType: playerType,
        videoZoom: videoZoom,
        channelDisplay: channelDisplay,
        dataSaver: dataSaver,
      ),
    );
  }

  /// The viewer's Mipangilio choice. Auto plays the best picture the stream
  /// allows. A saved 240p–1080p is used as-is. Data saver stays on 360p.
  String resolvePlaybackQuality() {
    if (_settings.dataSaver) return '360p';
    if (_settings.videoQuality == VideoQualityPreference.auto) return 'AUTO';
    return _settings.videoQuality.apiValue;
  }

  String? resolvePlayerEngineOverride() {
    if (_settings.playerType == PlayerTypePreference.auto) return null;
    return _settings.playerType.engineValue;
  }
}
