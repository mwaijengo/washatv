import 'dart:async';

import 'package:flutter/material.dart';

import '../models/radio_station.dart';
import '../services/radio_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_panel.dart';
import '../widgets/washa_app_bar.dart';

class RadioScreen extends StatefulWidget {
  const RadioScreen({
    super.key,
    required this.apiBaseUrl,
    required this.premium,
    required this.displayName,
  });

  final String apiBaseUrl;
  final bool premium;
  final String displayName;

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  final _catalog = RadioCatalogService.instance;
  final _audio = RadioAudioService.instance;
  final _searchCtrl = TextEditingController();

  List<RadioStation> _stations = kCuratedTanzaniaRadios;
  Set<String> _favorites = <String>{};
  String _selectedCategory = 'Zote';
  bool _loading = true;

  static const _categories = [
    'Zote',
    'Vipendwa',
    'Burudani',
    'Habari',
    'Michezo',
    'Dini',
    'Zanzibar',
    'Mikoani',
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final favs = await _catalog.loadFavorites();
    if (mounted) setState(() => _favorites = favs);
    try {
      final list = await _catalog.fetchStations(
        apiBaseUrl: widget.apiBaseUrl,
        forceRefresh: forceRefresh,
      );
      if (mounted) {
        setState(() {
          _stations = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toggleFavorite(String id) {
    setState(() {
      if (_favorites.contains(id)) {
        _favorites.remove(id);
      } else {
        _favorites.add(id);
      }
    });
    unawaited(_catalog.saveFavorites(_favorites));
  }

  List<RadioStation> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _stations.where((s) {
      if (_selectedCategory == 'Vipendwa' && !_favorites.contains(s.id)) {
        return false;
      } else if (_selectedCategory != 'Zote' &&
          _selectedCategory != 'Vipendwa' &&
          s.category.toLowerCase() != _selectedCategory.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) ||
          s.city.toLowerCase().contains(q) ||
          s.frequency.toLowerCase().contains(q) ||
          s.category.toLowerCase().contains(q);
    }).toList();
  }

  void _openNowPlayingSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _RadioNowPlayingSheet(
        audio: _audio,
        favorites: _favorites,
        onToggleFavorite: _toggleFavorite,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;

    return ListenableBuilder(
      listenable: _audio,
      builder: (context, _) {
        final active = _audio.currentStation;
        return Stack(
          children: [
            RefreshIndicator(
              color: AppTheme.cyan,
              backgroundColor: AppTheme.surfaceElevated,
              onRefresh: () => _load(forceRefresh: true),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    sliver: SliverToBoxAdapter(
                      child: WashaAppBar(
                        displayName: widget.displayName,
                        premium: widget.premium,
                        showAvatar: false,
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    sliver: SliverToBoxAdapter(child: _heroBanner(filtered.length)),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    sliver: SliverToBoxAdapter(child: _searchField()),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
                    sliver: SliverToBoxAdapter(child: _categoryChips()),
                  ),
                  if (_loading && _stations.isEmpty)
                    const SliverFillRemaining(
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (filtered.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 40, 20, 40),
                        child: GlassPanel(
                          radius: 20,
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            children: [
                              const Icon(
                                Icons.radio_rounded,
                                size: 42,
                                color: AppTheme.textMuted,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _selectedCategory == 'Vipendwa'
                                    ? 'Huna redio pendwa bado'
                                    : 'Redio haikupatikana',
                                style: AppTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _selectedCategory == 'Vipendwa'
                                    ? 'Bonyeza alama ya moyo kwenye redio yoyote ili kuihifadhi hapa.'
                                    : 'Jaribu kutafuta jina lingine au chagua "Zote".',
                                textAlign: TextAlign.center,
                                style: AppTheme.bodyMedium.copyWith(fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        6,
                        16,
                        active != null ? 102 : 24,
                      ),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.74,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) {
                            final station = filtered[i];
                            final isCurrent = active?.id == station.id;
                            return _RadioStationCard(
                              station: station,
                              isCurrent: isCurrent,
                              isPlaying: isCurrent && _audio.isPlaying,
                              isBuffering: isCurrent && _audio.isBuffering,
                              isFavorite: _favorites.contains(station.id),
                              onTap: () => _audio.playStation(
                                station,
                                playlist: filtered,
                              ),
                              onToggleFavorite: () => _toggleFavorite(station.id),
                            );
                          },
                          childCount: filtered.length,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Floating Mini-Player when listening to any radio
            if (active != null)
              Positioned(
                left: 12,
                right: 12,
                bottom: 8,
                child: _RadioMiniPlayer(
                  station: active,
                  isPlaying: _audio.isPlaying,
                  isBuffering: _audio.isBuffering,
                  error: _audio.errorMessage,
                  onTap: _openNowPlayingSheet,
                  onPrev: _audio.playPrevious,
                  onPlayPause: _audio.togglePlayPause,
                  onNext: _audio.playNext,
                  onClose: _audio.stop,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _heroBanner(int count) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0E293B), Color(0xFF131924)],
        ),
        border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppTheme.cyan.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.35)),
            ),
            child: const Icon(
              Icons.radio_rounded,
              color: AppTheme.cyan,
              size: 26,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Redio Tanzania',
                      style: AppTheme.titleLarge.copyWith(fontSize: 16.5),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.emerald.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppTheme.emerald.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        'BURE DAIMA',
                        style: AppTheme.labelSmall.copyWith(
                          fontSize: 9,
                          color: AppTheme.emerald,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'Sikiliza vituo $count vya FM Tanzania moja kwa moja bila malipo',
                  style: AppTheme.bodyMedium.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchField() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.white07),
      ),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        style: AppTheme.bodyMedium.copyWith(
          color: AppTheme.textPrimary,
          fontSize: 13.5,
        ),
        decoration: InputDecoration(
          hintText: 'Tafuta redio (Clouds, Wasafi, E-FM, TBC...)',
          hintStyle: AppTheme.bodyMedium.copyWith(
            color: AppTheme.textMuted,
            fontSize: 13,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: AppTheme.cyan,
            size: 20,
          ),
          suffixIcon: _searchCtrl.text.isNotEmpty
              ? IconButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() {});
                  },
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppTheme.textMuted,
                  ),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 12,
          ),
        ),
      ),
    );
  }

  Widget _categoryChips() {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _categories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final cat = _categories[i];
          final active = _selectedCategory == cat;
          return GestureDetector(
            onTap: () => setState(() => _selectedCategory = cat),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: active ? AppTheme.cyan : AppTheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: active ? AppTheme.cyan : AppTheme.white07,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (cat == 'Vipendwa') ...[
                    Icon(
                      Icons.favorite_rounded,
                      size: 13,
                      color: active ? AppTheme.background : AppTheme.danger,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    cat,
                    style: AppTheme.labelSmall.copyWith(
                      fontSize: 11.5,
                      color: active ? AppTheme.background : AppTheme.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RadioStationCard extends StatelessWidget {
  const _RadioStationCard({
    required this.station,
    required this.isCurrent,
    required this.isPlaying,
    required this.isBuffering,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final RadioStation station;
  final bool isCurrent;
  final bool isPlaying;
  final bool isBuffering;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final accent = station.accentColor;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.fromLTRB(7, 7, 7, 8),
        decoration: BoxDecoration(
          color: isCurrent
              ? Color.lerp(AppTheme.surfaceElevated, accent, 0.14)
              : AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isCurrent ? accent : AppTheme.white07,
            width: isCurrent ? 1.6 : 1,
          ),
          boxShadow: isCurrent
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.25),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Column(
          children: [
            // Top micro bar: FREE pill + Heart
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: (isPlaying ? AppTheme.live : AppTheme.emerald)
                        .withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isPlaying ? 'LIVE' : 'BURE',
                    style: TextStyle(
                      fontSize: 7.5,
                      fontWeight: FontWeight.w900,
                      color: isPlaying ? AppTheme.live : AppTheme.emerald,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: onToggleFavorite,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      isFavorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: 14,
                      color: isFavorite ? AppTheme.danger : AppTheme.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const Spacer(),

            // Station Logo / Branded Emblem
            Stack(
              alignment: Alignment.center,
              children: [
                _RadioArtwork(station: station, size: 50),
                if (isBuffering)
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: const Color(0xAA0B0F17),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.cyan,
                      ),
                    ),
                  )
                else if (isPlaying)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppTheme.surface, width: 2),
                      ),
                      child: const Icon(
                        Icons.graphic_eq_rounded,
                        size: 11,
                        color: AppTheme.background,
                      ),
                    ),
                  ),
              ],
            ),
            const Spacer(),

            // Name & Frequency
            Text(
              station.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.titleMedium.copyWith(
                fontSize: 11,
                height: 1.15,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              station.frequency,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.labelSmall.copyWith(
                fontSize: 8.5,
                color: isCurrent ? accent : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RadioArtwork extends StatelessWidget {
  const _RadioArtwork({required this.station, required this.size});

  final RadioStation station;
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = station.accentColor;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.9),
            accent.withValues(alpha: 0.45),
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Center(
        child: Text(
          station.monogram,
          style: TextStyle(
            fontSize: size * 0.34,
            fontWeight: FontWeight.w900,
            color: Colors.white,
            letterSpacing: -0.4,
          ),
        ),
      ),
    );

    if (station.logoUrl.isEmpty) return fallback;

    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: Container(
        width: size,
        height: size,
        color: AppTheme.surfaceElevated,
        child: Image.network(
          station.logoUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        ),
      ),
    );
  }
}

class _RadioMiniPlayer extends StatelessWidget {
  const _RadioMiniPlayer({
    required this.station,
    required this.isPlaying,
    required this.isBuffering,
    required this.error,
    required this.onTap,
    required this.onPrev,
    required this.onPlayPause,
    required this.onNext,
    required this.onClose,
  });

  final RadioStation station;
  final bool isPlaying;
  final bool isBuffering;
  final String? error;
  final VoidCallback onTap;
  final VoidCallback onPrev;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final accent = station.accentColor;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: accent.withValues(alpha: 0.55)),
          boxShadow: const [
            BoxShadow(
              color: Color(0xAA000000),
              blurRadius: 20,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            _RadioArtwork(station: station, size: 42),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    station.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.titleMedium.copyWith(fontSize: 13.5),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    error != null
                        ? error!
                        : isBuffering
                            ? 'Inaunganisha redio...'
                            : isPlaying
                                ? '${station.frequency} · Inasikika Live'
                                : '${station.frequency} · Imesimamishwa',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.bodyMedium.copyWith(
                      fontSize: 11,
                      color: error != null
                          ? AppTheme.danger
                          : isPlaying
                              ? AppTheme.emerald
                              : AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: onPrev,
              icon: const Icon(Icons.skip_previous_rounded, size: 22),
            ),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
              ),
              child: IconButton(
                padding: EdgeInsets.zero,
                onPressed: onPlayPause,
                icon: isBuffering
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.background,
                        ),
                      )
                    : Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: AppTheme.background,
                        size: 22,
                      ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: onNext,
              icon: const Icon(Icons.skip_next_rounded, size: 22),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: onClose,
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RadioNowPlayingSheet extends StatelessWidget {
  const _RadioNowPlayingSheet({
    required this.audio,
    required this.favorites,
    required this.onToggleFavorite,
  });

  final RadioAudioService audio;
  final Set<String> favorites;
  final ValueChanged<String> onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        final station = audio.currentStation;
        if (station == null) {
          return const SizedBox.shrink();
        }
        final accent = station.accentColor;
        final isFav = favorites.contains(station.id);
        final sleep = audio.sleepRemaining;

        return Container(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: AppTheme.white10),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.white20,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.emerald.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'REDIO YA BURE · LIVE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.emerald,
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => onToggleFavorite(station.id),
                      icon: Icon(
                        isFav
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: isFav ? AppTheme.danger : AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _RadioArtwork(station: station, size: 112),
                const SizedBox(height: 16),
                Text(
                  station.name,
                  textAlign: TextAlign.center,
                  style: AppTheme.displayMedium.copyWith(fontSize: 22),
                ),
                const SizedBox(height: 4),
                Text(
                  '${station.frequency} · ${station.city} · ${station.category}',
                  style: AppTheme.bodyMedium.copyWith(fontSize: 13),
                ),
                if (audio.errorMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    audio.errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.danger, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      iconSize: 34,
                      onPressed: audio.playPrevious,
                      icon: const Icon(Icons.skip_previous_rounded),
                    ),
                    const SizedBox(width: 18),
                    GestureDetector(
                      onTap: audio.togglePlayPause,
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.4),
                              blurRadius: 20,
                            ),
                          ],
                        ),
                        child: audio.isBuffering
                            ? const Padding(
                                padding: EdgeInsets.all(20),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: AppTheme.background,
                                ),
                              )
                            : Icon(
                                audio.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 38,
                                color: AppTheme.background,
                              ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    IconButton(
                      iconSize: 34,
                      onPressed: audio.playNext,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Icon(
                      Icons.volume_down_rounded,
                      color: AppTheme.textSecondary,
                      size: 20,
                    ),
                    Expanded(
                      child: Slider(
                        value: audio.volume,
                        activeColor: accent,
                        inactiveColor: AppTheme.white14,
                        onChanged: audio.setVolume,
                      ),
                    ),
                    const Icon(
                      Icons.volume_up_rounded,
                      color: AppTheme.textSecondary,
                      size: 20,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.bedtime_outlined,
                      size: 16,
                      color: AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      sleep != null
                          ? 'Kipima usingizi: dak ${sleep.inMinutes + 1}'
                          : 'Kipima usingizi (Sleep timer)',
                      style: AppTheme.labelSmall.copyWith(
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final mins in [0, 15, 30, 60])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: OutlinedButton(
                            onPressed: () => audio.setSleepTimer(
                              mins == 0 ? null : Duration(minutes: mins),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              side: const BorderSide(color: AppTheme.white10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              mins == 0 ? 'Zima' : '${mins}m',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
