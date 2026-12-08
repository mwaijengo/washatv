import '../models/channel.dart';
import 'embed_api_resolver.dart';
import 'playback_http_headers.dart';

/// What is currently loaded into the player.
class PlaybackSource {
  const PlaybackSource({
    required this.title,
    required this.subtitle,
    this.channelId,
    this.imageUrl,
    this.url = '',
    this.drm = ChannelDrm.none,
    this.clearKey = '',
    this.licenseUrl = '',
    this.headers = const {},
    this.playerEngine = '',
    this.initialQuality = defaultQuality,
  });

  /// Start low so a channel opens fast; the viewer can raise it in the player.
  static const defaultQuality = '360p';

  final String title;
  final String subtitle;
  final int? channelId;
  final String? imageUrl;
  final String url;
  final ChannelDrm drm;
  final String clearKey;
  final String licenseUrl;
  final Map<String, String> headers;

  /// `exoplayer` forces the native player, `webview` forces the web player,
  /// empty picks by URL.
  final String playerEngine;
  final String initialQuality;

  PlaybackSource copyWith({
    String? url,
    ChannelDrm? drm,
    String? clearKey,
    String? licenseUrl,
    Map<String, String>? headers,
  }) {
    return PlaybackSource(
      title: title,
      subtitle: subtitle,
      channelId: channelId,
      imageUrl: imageUrl,
      url: url ?? this.url,
      drm: drm ?? this.drm,
      clearKey: clearKey ?? this.clearKey,
      licenseUrl: licenseUrl ?? this.licenseUrl,
      headers: headers ?? this.headers,
      playerEngine: playerEngine,
      initialQuality: initialQuality,
    );
  }

  /// [channel] must already carry the stream resolved by the playback API.
  factory PlaybackSource.fromChannel(
    Channel channel, {
    String playerEngine = '',
    String initialQuality = defaultQuality,
  }) {
    final parsed = parseInlineHeaders(channel.streamUrl);
    return PlaybackSource(
      title: channel.name,
      subtitle: channel.category,
      channelId: channel.id,
      imageUrl: channel.imageUrl.isEmpty ? null : channel.imageUrl,
      url: parsed.url,
      drm: channel.drm,
      clearKey: channel.drmClearKey?.trim() ?? '',
      licenseUrl: channel.licenseUrl?.trim() ?? '',
      headers: mergePlaybackHeaders(
        parsed.url,
        {...parsed.inlineHeaders, ...channel.headers},
      ),
      playerEngine: playerEngine,
      initialQuality: initialQuality,
    );
  }
}

/// Resolves gateway/embed pages into a direct stream (page warm + API + DRM)
/// so the native player can open them. Direct streams pass through untouched.
Future<PlaybackSource> preparePlaybackSource(PlaybackSource source) async {
  if (source.playerEngine == 'webview') return source;
  if (!EmbedApiResolver.isGatewayUrl(source.url)) return source;
  final resolved = await EmbedApiResolver.resolve(source.url, hint: source.headers);
  if (resolved == null) return source;
  final merged = <String, String>{...source.headers, ...resolved.headers};
  final drm = resolved.clearKey.isNotEmpty
      ? ChannelDrm.clearkey
      : (resolved.licenseUrl.isNotEmpty ? ChannelDrm.widevine : source.drm);
  final nextLicense = drm == ChannelDrm.clearkey
      ? ''
      : (resolved.licenseUrl.isNotEmpty ? resolved.licenseUrl : source.licenseUrl);
  return source.copyWith(
    url: resolved.streamUrl,
    licenseUrl: nextLicense,
    drm: drm,
    clearKey: resolved.clearKey.isNotEmpty ? resolved.clearKey : source.clearKey,
    headers: mergePlaybackHeaders(resolved.streamUrl, merged),
  );
}
