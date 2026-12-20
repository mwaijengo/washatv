import 'dart:async';

import 'package:flutter/material.dart';

import '../models/ratiba_match.dart';
import '../services/ratiba_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_panel.dart';
import '../widgets/washa_app_bar.dart';

enum _RatibaStatusFilter { all, live, upcoming, finished }

class RatibaScreen extends StatefulWidget {
  const RatibaScreen({
    super.key,
    required this.apiBaseUrl,
    required this.premium,
    required this.displayName,
    this.onWatchSportsChannels,
  });

  final String apiBaseUrl;
  final bool premium;
  final String displayName;
  final VoidCallback? onWatchSportsChannels;

  @override
  State<RatibaScreen> createState() => _RatibaScreenState();
}

class _RatibaScreenState extends State<RatibaScreen>
    with SingleTickerProviderStateMixin {
  final _service = RatibaService.instance;
  late DateTime _selectedDate;
  late final List<DateTime> _dateWindow;
  _RatibaStatusFilter _statusFilter = _RatibaStatusFilter.all;
  String _selectedRegion = 'all'; // all | tanzania | caf | europe
  String _selectedLeague = 'all';
  List<RatibaMatch> _matches = const [];
  List<RatibaMatch> _tanzaniaUpcoming = const [];
  final Set<String> _pinnedMatchIds = <String>{};
  bool _loading = true;
  bool _refreshing = false;
  Timer? _autoRefresh;
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _selectedDate = today;
    _dateWindow = List.generate(
      7,
      (i) => today.add(Duration(days: i - 1)),
    );
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )..repeat(reverse: true);
    unawaited(_load());
    _autoRefresh = Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(_load(silent: true, forceRefresh: true)),
    );
  }

  @override
  void dispose() {
    _autoRefresh?.cancel();
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false, bool forceRefresh = false}) async {
    if (!silent && mounted) {
      setState(() => _loading = true);
    } else if (mounted) {
      setState(() => _refreshing = true);
    }
    try {
      final bundle = await _service.fetchBundle(
        apiBaseUrl: widget.apiBaseUrl,
        date: _selectedDate,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _matches = bundle.matches;
        _tanzaniaUpcoming = bundle.tanzaniaUpcoming;
        _loading = false;
        _refreshing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  void _selectDate(DateTime d) {
    if (_sameDay(d, _selectedDate)) return;
    setState(() {
      _selectedDate = d;
      _selectedLeague = 'all';
    });
    unawaited(_load());
  }

  List<RatibaMatch> get _filteredMatches {
    // When user picks "Tanzania Ligi" and selected date has no TZ match (e.g. mid-season break),
    // automatically show the upcoming NBC Premier League fixtures!
    final baseList = (_selectedRegion == 'tanzania' &&
            _matches.where((m) => m.region == 'tanzania').isEmpty &&
            _tanzaniaUpcoming.isNotEmpty)
        ? _tanzaniaUpcoming
        : _matches;

    return baseList.where((m) {
      if (_selectedRegion != 'all' && m.region != _selectedRegion) {
        return false;
      }
      if (_selectedLeague != 'all' && m.leagueSlug != _selectedLeague) {
        return false;
      }
      return switch (_statusFilter) {
        _RatibaStatusFilter.all => true,
        _RatibaStatusFilter.live => m.isLive,
        _RatibaStatusFilter.upcoming => m.isUpcoming,
        _RatibaStatusFilter.finished => m.isFinished,
      };
    }).toList();
  }

  bool get _showingUpcomingTzFallback =>
      _selectedRegion == 'tanzania' &&
      _matches.where((m) => m.region == 'tanzania').isEmpty &&
      _tanzaniaUpcoming.isNotEmpty;

  List<RatibaMatch> get _liveMatches =>
      _matches.where((m) => m.isLive).toList();

  Map<String, List<RatibaMatch>> _groupByLeague(List<RatibaMatch> list) {
    final grouped = <String, List<RatibaMatch>>{};
    for (final m in list) {
      grouped.putIfAbsent(m.leagueSlug, () => <RatibaMatch>[]).add(m);
    }
    return grouped;
  }

  void _openMatchDetail(RatibaMatch match) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _MatchDetailSheet(
        match: match,
        onWatchSports: widget.onWatchSportsChannels,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final liveList = _liveMatches;
    final filtered = _filteredMatches;
    final grouped = _groupByLeague(filtered);
    final availableLeagues = _matches.map((m) => m.leagueSlug).toSet();

    return RefreshIndicator(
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

          // LiveScore Header Strip
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: _headerStrip(liveList.length),
            ),
          ),

          // Calendar Date Strip
          SliverPadding(
            padding: const EdgeInsets.only(top: 12),
            sliver: SliverToBoxAdapter(child: _dateStrip()),
          ),

          // Status Filter Bar (All / LIVE / Upcoming / Finished)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: _statusFilterBar(
                total: _matches.length,
                live: liveList.length,
                upcoming: _matches.where((m) => m.isUpcoming).length,
                finished: _matches.where((m) => m.isFinished).length,
              ),
            ),
          ),

          // Region Filter Pills (Tanzania Ligi, CAF, Ulaya)
          SliverPadding(
            padding: const EdgeInsets.only(top: 10),
            sliver: SliverToBoxAdapter(
              child: _regionPills(),
            ),
          ),

          // League Filter Pills
          if (availableLeagues.length > 1)
            SliverPadding(
              padding: const EdgeInsets.only(top: 8),
              sliver: SliverToBoxAdapter(
                child: _leaguePills(availableLeagues),
              ),
            ),

          // Featured LIVE Matches Carousel (when live games are on!)
          if (liveList.isNotEmpty &&
              (_statusFilter == _RatibaStatusFilter.all ||
                  _statusFilter == _RatibaStatusFilter.live))
            SliverPadding(
              padding: const EdgeInsets.only(top: 14),
              sliver: SliverToBoxAdapter(
                child: _featuredLiveCarousel(liveList),
              ),
            ),

          // Match list grouped by league
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(40),
                  child: CircularProgressIndicator(),
                ),
              ),
            )
          else if (filtered.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 28, 16, 40),
                child: GlassPanel(
                  radius: 20,
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: AppTheme.cyan.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.sports_soccer_rounded,
                          color: AppTheme.cyan,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _statusFilter == _RatibaStatusFilter.live
                            ? 'Hakuna mechi inayoendelea sasa hivi'
                            : 'Hakuna mechi kwa siku hii',
                        textAlign: TextAlign.center,
                        style: AppTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _statusFilter == _RatibaStatusFilter.live
                            ? 'Angalia "Zinazokuja" au chagua tarehe nyingine hapo juu.'
                            : 'Chagua tarehe nyingine kwenye kalenda hapo juu kuona ratiba ya mechi.',
                        textAlign: TextAlign.center,
                        style: AppTheme.bodyMedium.copyWith(fontSize: 12.5),
                      ),
                      if (_statusFilter != _RatibaStatusFilter.all) ...[
                        const SizedBox(height: 14),
                        FilledButton.tonal(
                          onPressed: () => setState(
                            () => _statusFilter = _RatibaStatusFilter.all,
                          ),
                          child: const Text('Onyesha Mechi Zote'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final showTzBanner = _selectedRegion == 'all' &&
                        _statusFilter != _RatibaStatusFilter.live &&
                        _statusFilter != _RatibaStatusFilter.finished &&
                        _matches.where((m) => m.region == 'tanzania').isEmpty &&
                        _tanzaniaUpcoming.isNotEmpty;
                    final keys = grouped.keys.toList();
                    if (index < keys.length) {
                      final slug = keys[index];
                      final leagueMatches = grouped[slug]!;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _leagueSection(
                          leagueMatches,
                          showDateUnderTime: _showingUpcomingTzFallback,
                        ),
                      );
                    }
                    if (showTzBanner) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _leagueSection(
                          _tanzaniaUpcoming.take(6).toList(),
                          titleOverride: 'NBC Premier League · Ratiba Inayokuja (TZ)',
                          showDateUnderTime: true,
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                  childCount: grouped.length +
                      (_selectedRegion == 'all' &&
                              _statusFilter != _RatibaStatusFilter.live &&
                              _statusFilter != _RatibaStatusFilter.finished &&
                              _matches.where((m) => m.region == 'tanzania').isEmpty &&
                              _tanzaniaUpcoming.isNotEmpty
                          ? 1
                          : 0),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _headerStrip(int liveCount) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppTheme.cyan.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.3)),
          ),
          child: const Icon(
            Icons.sports_soccer_rounded,
            color: AppTheme.cyan,
            size: 22,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ratiba & Matokeo',
                style: AppTheme.titleLarge.copyWith(fontSize: 18),
              ),
              Text(
                'Mechi live na zinazokuja · LiveScore',
                style: AppTheme.bodyMedium.copyWith(fontSize: 11.5),
              ),
            ],
          ),
        ),
        if (liveCount > 0)
          AnimatedBuilder(
            animation: _pulseCtrl,
            builder: (_, _) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.live.withValues(
                  alpha: 0.16 + (_pulseCtrl.value * 0.12),
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppTheme.live.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: AppTheme.live,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'LIVE $liveCount',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.live,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (_refreshing)
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          IconButton(
            onPressed: () => _load(forceRefresh: true),
            icon: const Icon(
              Icons.refresh_rounded,
              color: AppTheme.textSecondary,
              size: 20,
            ),
          ),
      ],
    );
  }

  Widget _dateStrip() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _dateWindow.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final d = _dateWindow[i];
          final selected = _sameDay(d, _selectedDate);
          final diffDays = d.difference(today).inDays;
          final dayLabel = switch (diffDays) {
            -1 => 'Jana',
            0 => 'Leo',
            1 => 'Kesho',
            _ => _swWeekday(d.weekday),
          };
          final dateNum = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

          return GestureDetector(
            onTap: () => _selectDate(d),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 170),
              width: 62,
              decoration: BoxDecoration(
                color: selected ? AppTheme.cyan : AppTheme.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? AppTheme.cyan : AppTheme.white07,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    dayLabel,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: selected
                          ? AppTheme.background
                          : (diffDays == 0
                              ? AppTheme.cyan
                              : AppTheme.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    dateNum,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      color: selected
                          ? AppTheme.background
                          : AppTheme.textPrimary,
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

  Widget _statusFilterBar({
    required int total,
    required int live,
    required int upcoming,
    required int finished,
  }) {
    final items = [
      (_RatibaStatusFilter.all, 'Zote', total, null),
      (_RatibaStatusFilter.live, 'LIVE', live, AppTheme.live),
      (_RatibaStatusFilter.upcoming, 'Zinazokuja', upcoming, AppTheme.cyan),
      (_RatibaStatusFilter.finished, 'Matokeo', finished, AppTheme.textSecondary),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.white07),
      ),
      child: Row(
        children: [
          for (final item in items)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _statusFilter = item.$1),
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                  decoration: BoxDecoration(
                    color: _statusFilter == item.$1
                        ? (item.$1 == _RatibaStatusFilter.live
                            ? AppTheme.live
                            : AppTheme.cyan)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (item.$1 == _RatibaStatusFilter.live && live > 0) ...[
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: _statusFilter == item.$1
                                ? Colors.white
                                : AppTheme.live,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          item.$3 > 0 && item.$1 != _RatibaStatusFilter.all
                              ? '${item.$2} (${item.$3})'
                              : item.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: _statusFilter == item.$1
                                ? (item.$1 == _RatibaStatusFilter.live
                                    ? Colors.white
                                    : AppTheme.background)
                                : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _regionPills() {
    final tzCount = _matches.where((m) => m.region == 'tanzania').length;
    final cafCount = _matches.where((m) => m.region == 'caf').length;
    final euCount = _matches.where((m) => m.region == 'europe').length;

    final regions = [
      ('all', 'Zote', Icons.public_rounded, _matches.length),
      ('tanzania', 'Tanzania Ligi', Icons.flag_rounded, tzCount > 0 ? tzCount : _tanzaniaUpcoming.length),
      ('caf', 'CAF Africa', Icons.emoji_events_rounded, cafCount),
      ('europe', 'Ulaya (Europe)', Icons.sports_soccer_rounded, euCount),
    ];

    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: regions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final r = regions[i];
          final active = _selectedRegion == r.$1;
          return GestureDetector(
            onTap: () => setState(() {
              _selectedRegion = r.$1;
              _selectedLeague = 'all';
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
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
                  Icon(
                    r.$3,
                    size: 13.5,
                    color: active ? AppTheme.background : AppTheme.cyan,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    r.$4 > 0 ? '${r.$2} (${r.$4})' : r.$2,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: active ? AppTheme.background : AppTheme.textPrimary,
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

  Widget _leaguePills(Set<String> availableSlugs) {
    final specs = kRatibaLeagues
        .where((l) =>
            availableSlugs.contains(l.slug) &&
            (_selectedRegion == 'all' || l.region == _selectedRegion))
        .toList();
    if (specs.length <= 1) return const SizedBox.shrink();
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: specs.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final isAll = i == 0;
          final slug = isAll ? 'all' : specs[i - 1].slug;
          final label = isAll ? 'Ligi Zote' : specs[i - 1].shortLabel;
          final active = _selectedLeague == slug;
          return GestureDetector(
            onTap: () => setState(() => _selectedLeague = slug),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.cyan.withValues(alpha: 0.18)
                    : AppTheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: active ? AppTheme.cyan : AppTheme.white07,
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: active ? AppTheme.cyan : AppTheme.textSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _featuredLiveCarousel(List<RatibaMatch> liveMatches) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              const Icon(Icons.bolt_rounded, color: AppTheme.live, size: 17),
              const SizedBox(width: 5),
              Text(
                'Mechi Zinazoendelea Sasa',
                style: AppTheme.titleMedium.copyWith(fontSize: 14),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 146,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: liveMatches.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final m = liveMatches[i];
              return GestureDetector(
                onTap: () => _openMatchDetail(m),
                child: Container(
                  width: 252,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF24131E), Color(0xFF131924)],
                    ),
                    border: Border.all(
                      color: AppTheme.live.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          if (m.leagueLogo.isNotEmpty) ...[
                            Image.network(
                              m.leagueLogo,
                              width: 16,
                              height: 16,
                              errorBuilder: (_, _, _) => const SizedBox.shrink(),
                            ),
                            const SizedBox(width: 5),
                          ],
                          Expanded(
                            child: Text(
                              m.leagueName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.labelSmall.copyWith(
                                fontSize: 10,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.live,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              m.clock.isNotEmpty ? m.clock : 'LIVE',
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              children: [
                                _TeamCrest(team: m.homeTeam, size: 38),
                                const SizedBox(height: 6),
                                Text(
                                  m.homeTeam.shortName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: AppTheme.titleMedium.copyWith(
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              '${m.homeTeam.score} - ${m.awayTeam.score}',
                              style: AppTheme.displayMedium.copyWith(
                                fontSize: 24,
                                color: Colors.white,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                _TeamCrest(team: m.awayTeam, size: 38),
                                const SizedBox(height: 6),
                                Text(
                                  m.awayTeam.shortName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: AppTheme.titleMedium.copyWith(
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _leagueSection(
    List<RatibaMatch> matches, {
    String? titleOverride,
    bool showDateUnderTime = false,
  }) {
    final first = matches.first;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.white07),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // League Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: const BoxDecoration(
              color: AppTheme.surfaceElevated,
              border: Border(bottom: BorderSide(color: AppTheme.white07)),
            ),
            child: Row(
              children: [
                _LeagueIcon(logoUrl: first.leagueLogo),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titleOverride ?? first.leagueName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.titleMedium.copyWith(fontSize: 13.5),
                      ),
                      if (first.country.isNotEmpty)
                        Text(
                          first.country,
                          style: AppTheme.labelSmall.copyWith(
                            fontSize: 10,
                            color: AppTheme.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.white07),
                  ),
                  child: Text(
                    '${matches.length}',
                    style: AppTheme.labelSmall.copyWith(
                      fontSize: 10.5,
                      color: AppTheme.cyan,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Matches
          for (var i = 0; i < matches.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppTheme.white07),
            _matchRow(matches[i], showDateUnderTime: showDateUnderTime),
          ],
        ],
      ),
    );
  }

  Widget _matchRow(RatibaMatch m, {bool showDateUnderTime = false}) {
    final isLive = m.isLive;
    final isPinned = _pinnedMatchIds.contains(m.id);
    final homeWinning = !m.isUpcoming && m.homeTeam.scoreInt > m.awayTeam.scoreInt;
    final awayWinning = !m.isUpcoming && m.awayTeam.scoreInt > m.homeTeam.scoreInt;

    return InkWell(
      onTap: () => _openMatchDetail(m),
      child: IntrinsicHeight(
        child: Row(
          children: [
            // Live red edge bar
            Container(
              width: 3.5,
              color: isLive ? AppTheme.live : Colors.transparent,
            ),
            // Time / Clock column
            SizedBox(
              width: 58,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (isLive) ...[
                      Text(
                        m.clock.isNotEmpty ? m.clock : 'LIVE',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.live,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        width: 18,
                        height: 2,
                        decoration: BoxDecoration(
                          color: AppTheme.live,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ] else if (m.isFinished)
                      Text(
                        m.statusDetail.isNotEmpty ? m.statusDetail : 'FT',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.labelSmall.copyWith(
                          fontSize: 11,
                          color: AppTheme.textMuted,
                        ),
                      )
                    else ...[
                      Text(
                        m.localKickoffTime,
                        textAlign: TextAlign.center,
                        style: AppTheme.titleMedium.copyWith(
                          fontSize: 12,
                          color: AppTheme.cyan,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (showDateUnderTime && m.localDateShort.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          m.localDateShort,
                          style: AppTheme.labelSmall.copyWith(
                            fontSize: 9.5,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),

            // Teams + Logos
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _teamLine(
                      team: m.homeTeam,
                      bold: homeWinning || isLive,
                      score: m.isUpcoming ? null : m.homeTeam.score,
                      isLive: isLive,
                      highlightScore: homeWinning,
                    ),
                    const SizedBox(height: 7),
                    _teamLine(
                      team: m.awayTeam,
                      bold: awayWinning || isLive,
                      score: m.isUpcoming ? null : m.awayTeam.score,
                      isLive: isLive,
                      highlightScore: awayWinning,
                    ),
                  ],
                ),
              ),
            ),

            // Favorite / Pin star
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() {
                  if (isPinned) {
                    _pinnedMatchIds.remove(m.id);
                  } else {
                    _pinnedMatchIds.add(m.id);
                  }
                });
              },
              icon: Icon(
                isPinned ? Icons.star_rounded : Icons.star_border_rounded,
                size: 19,
                color: isPinned ? AppTheme.gold : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _teamLine({
    required RatibaTeam team,
    required bool bold,
    required String? score,
    required bool isLive,
    required bool highlightScore,
  }) {
    return Row(
      children: [
        _TeamCrest(team: team, size: 22),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            team.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.bodyMedium.copyWith(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: bold ? AppTheme.textPrimary : AppTheme.textSecondary,
            ),
          ),
        ),
        if (score != null)
          Container(
            constraints: const BoxConstraints(minWidth: 26),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: isLive
                  ? AppTheme.live.withValues(alpha: 0.16)
                  : highlightScore
                      ? AppTheme.cyan.withValues(alpha: 0.14)
                      : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              score,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: isLive
                    ? AppTheme.live
                    : highlightScore
                        ? AppTheme.cyan
                        : AppTheme.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _swWeekday(int wd) => switch (wd) {
        DateTime.monday => 'Jtt',
        DateTime.tuesday => 'Jnn',
        DateTime.wednesday => 'Jtn',
        DateTime.thursday => 'Alh',
        DateTime.friday => 'Iju',
        DateTime.saturday => 'Jmo',
        _ => 'Jpi',
      };
}

class _TeamCrest extends StatelessWidget {
  const _TeamCrest({required this.team, required this.size});

  final RatibaTeam team;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        shape: BoxShape.circle,
        border: Border.all(color: AppTheme.white14),
      ),
      child: Center(
        child: Text(
          team.monogram,
          style: TextStyle(
            fontSize: size * 0.36,
            fontWeight: FontWeight.w900,
            color: AppTheme.cyan,
          ),
        ),
      ),
    );

    if (team.logo.isEmpty) return fallback;

    return SizedBox(
      width: size,
      height: size,
      child: Image.network(
        team.logo,
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _LeagueIcon extends StatelessWidget {
  const _LeagueIcon({required this.logoUrl});

  final String logoUrl;

  @override
  Widget build(BuildContext context) {
    const fallback = Icon(
      Icons.emoji_events_rounded,
      color: AppTheme.gold,
      size: 20,
    );
    if (logoUrl.isEmpty) return fallback;
    return Container(
      width: 24,
      height: 24,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Image.network(
        logoUrl,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _MatchDetailSheet extends StatelessWidget {
  const _MatchDetailSheet({required this.match, this.onWatchSports});

  final RatibaMatch match;
  final VoidCallback? onWatchSports;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 26),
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
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppTheme.white20,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _LeagueIcon(logoUrl: match.leagueLogo),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    match.leagueName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.titleMedium.copyWith(fontSize: 13.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      _TeamCrest(team: match.homeTeam, size: 54),
                      const SizedBox(height: 8),
                      Text(
                        match.homeTeam.name,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.titleMedium.copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    children: [
                      if (match.isUpcoming)
                        Text(
                          match.localKickoffTime,
                          style: AppTheme.displayMedium.copyWith(
                            fontSize: 26,
                            color: AppTheme.cyan,
                          ),
                        )
                      else
                        Text(
                          '${match.homeTeam.score} - ${match.awayTeam.score}',
                          style: AppTheme.displayLarge.copyWith(
                            fontSize: 30,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      const SizedBox(height: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: (match.isLive ? AppTheme.live : AppTheme.surfaceElevated)
                              .withValues(alpha: match.isLive ? 0.2 : 1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: match.isLive ? AppTheme.live : AppTheme.white10,
                          ),
                        ),
                        child: Text(
                          match.isLive
                              ? (match.clock.isNotEmpty ? 'LIVE · ${match.clock}' : 'LIVE')
                              : match.isFinished
                                  ? 'Imemalizika (${match.statusDetail})'
                                  : 'Inayokuja',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: match.isLive
                                ? AppTheme.live
                                : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      _TeamCrest(team: match.awayTeam, size: 54),
                      const SizedBox(height: 8),
                      Text(
                        match.awayTeam.name,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.titleMedium.copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (match.venue.isNotEmpty) ...[
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.stadium_outlined,
                    size: 14,
                    color: AppTheme.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      match.venue,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.bodyMedium.copyWith(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
            if (match.events.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Divider(color: AppTheme.white07),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Matukio Muhimu',
                  style: AppTheme.labelSmall.copyWith(
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: match.events.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final ev = match.events[i];
                    final isHome = ev.teamId == match.homeTeam.id;
                    final icon = ev.type == 'red_card'
                        ? Icons.rectangle_rounded
                        : Icons.sports_soccer_rounded;
                    final iconColor = ev.type == 'red_card'
                        ? AppTheme.danger
                        : AppTheme.emerald;
                    return Row(
                      mainAxisAlignment: isHome
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.end,
                      children: [
                        if (isHome) ...[
                          Icon(icon, size: 14, color: iconColor),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          '${ev.player} (${ev.minute})',
                          style: AppTheme.bodyMedium.copyWith(
                            fontSize: 12.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        if (!isHome) ...[
                          const SizedBox(width: 6),
                          Icon(icon, size: 14, color: iconColor),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
            if (onWatchSports != null) ...[
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onWatchSports!();
                  },
                  icon: const Icon(Icons.live_tv_rounded, size: 19),
                  label: const Text('Tazama Kwenye Channels za Michezo'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
