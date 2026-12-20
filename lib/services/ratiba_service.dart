import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/ratiba_match.dart';

class RatibaLeagueSpec {
  const RatibaLeagueSpec({
    required this.slug,
    required this.shortLabel,
    required this.name,
    required this.country,
    required this.region,
    required this.priority,
  });

  final String slug;
  final String shortLabel;
  final String name;
  final String country;
  final String region; // tanzania | caf | europe
  final int priority;
}

const List<RatibaLeagueSpec> kRatibaLeagues = [
  RatibaLeagueSpec(
    slug: 'tza.1',
    shortLabel: 'NBC PL (TZ)',
    name: 'NBC Premier League (Tanzania)',
    country: 'Tanzania',
    region: 'tanzania',
    priority: 0,
  ),
  RatibaLeagueSpec(
    slug: 'caf.champions',
    shortLabel: 'CAF CL',
    name: 'CAF Champions League',
    country: 'Africa · CAF',
    region: 'caf',
    priority: 1,
  ),
  RatibaLeagueSpec(
    slug: 'caf.confed',
    shortLabel: 'CAF CC',
    name: 'CAF Confederation Cup',
    country: 'Africa · CAF',
    region: 'caf',
    priority: 2,
  ),
  RatibaLeagueSpec(
    slug: 'caf.nations',
    shortLabel: 'AFCON',
    name: 'AFCON',
    country: 'Africa · CAF',
    region: 'caf',
    priority: 3,
  ),
  RatibaLeagueSpec(
    slug: 'uefa.champions',
    shortLabel: 'UCL',
    name: 'UEFA Champions League',
    country: 'Europe',
    region: 'europe',
    priority: 4,
  ),
  RatibaLeagueSpec(
    slug: 'eng.1',
    shortLabel: 'EPL',
    name: 'Premier League',
    country: 'England',
    region: 'europe',
    priority: 5,
  ),
  RatibaLeagueSpec(
    slug: 'esp.1',
    shortLabel: 'LaLiga',
    name: 'LaLiga',
    country: 'Spain',
    region: 'europe',
    priority: 6,
  ),
  RatibaLeagueSpec(
    slug: 'ita.1',
    shortLabel: 'Serie A',
    name: 'Serie A',
    country: 'Italy',
    region: 'europe',
    priority: 7,
  ),
  RatibaLeagueSpec(
    slug: 'ger.1',
    shortLabel: 'Bundesliga',
    name: 'Bundesliga',
    country: 'Germany',
    region: 'europe',
    priority: 8,
  ),
  RatibaLeagueSpec(
    slug: 'fra.1',
    shortLabel: 'Ligue 1',
    name: 'Ligue 1',
    country: 'France',
    region: 'europe',
    priority: 9,
  ),
  RatibaLeagueSpec(
    slug: 'uefa.europa',
    shortLabel: 'Europa',
    name: 'UEFA Europa League',
    country: 'Europe',
    region: 'europe',
    priority: 10,
  ),
  RatibaLeagueSpec(
    slug: 'uefa.conf',
    shortLabel: 'Conference',
    name: 'UEFA Conference League',
    country: 'Europe',
    region: 'europe',
    priority: 11,
  ),
  RatibaLeagueSpec(
    slug: 'eng.fa',
    shortLabel: 'FA Cup',
    name: 'FA Cup',
    country: 'England',
    region: 'europe',
    priority: 12,
  ),
  RatibaLeagueSpec(
    slug: 'eng.cup',
    shortLabel: 'Carabao',
    name: 'Carabao Cup',
    country: 'England',
    region: 'europe',
    priority: 13,
  ),
  RatibaLeagueSpec(
    slug: 'fra.cup',
    shortLabel: 'Coupe Fr',
    name: 'Coupe de France',
    country: 'France',
    region: 'europe',
    priority: 14,
  ),
  RatibaLeagueSpec(
    slug: 'esp.cup',
    shortLabel: 'Copa Rey',
    name: 'Copa del Rey',
    country: 'Spain',
    region: 'europe',
    priority: 14,
  ),
  RatibaLeagueSpec(
    slug: 'ita.cup',
    shortLabel: 'Coppa Ita',
    name: 'Coppa Italia',
    country: 'Italy',
    region: 'europe',
    priority: 15,
  ),
  RatibaLeagueSpec(
    slug: 'por.1',
    shortLabel: 'Portugal',
    name: 'Liga Portugal',
    country: 'Portugal',
    region: 'europe',
    priority: 17,
  ),
  RatibaLeagueSpec(
    slug: 'ned.1',
    shortLabel: 'Eredivisie',
    name: 'Eredivisie',
    country: 'Netherlands',
    region: 'europe',
    priority: 18,
  ),
  RatibaLeagueSpec(
    slug: 'tur.1',
    shortLabel: 'Super Lig',
    name: 'Süper Lig',
    country: 'Turkey',
    region: 'europe',
    priority: 19,
  ),
];

class RatibaDayBundle {
  const RatibaDayBundle({
    required this.matches,
    required this.tanzaniaUpcoming,
  });

  final List<RatibaMatch> matches;
  final List<RatibaMatch> tanzaniaUpcoming;
}

class _ClassifiedStage {
  const _ClassifiedStage({
    required this.slug,
    required this.leagueName,
    required this.country,
    required this.region,
    required this.priority,
  });

  final String slug;
  final String leagueName;
  final String country;
  final String region;
  final int priority;
}

const _liveScoreImgBase = 'https://lsm-static-prod.livescore.com/medium/';
const _liveScoreHeaders = {
  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
  'Accept': 'application/json',
};

class RatibaService {
  RatibaService._();
  static final instance = RatibaService._();

  final Map<String, ({DateTime fetchedAt, RatibaDayBundle bundle})> _cache = {};
  ({DateTime fetchedAt, List<RatibaMatch> matches})? _tzSeasonCache;

  static String formatYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }

  Future<RatibaDayBundle> fetchBundle({
    required String apiBaseUrl,
    required DateTime date,
    bool forceRefresh = false,
  }) async {
    final ymd = formatYmd(date);
    final hit = _cache[ymd];
    if (!forceRefresh &&
        hit != null &&
        DateTime.now().difference(hit.fetchedAt) < const Duration(seconds: 40)) {
      return hit.bundle;
    }

    // 1. Try Washa backend first (only accept non-empty responses so stale/old deploys never hide matches).
    try {
      final uri = Uri.parse('$apiBaseUrl/api/v1/public/ratiba').replace(
        queryParameters: {'date': ymd},
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final map = jsonDecode(res.body) as Map<String, dynamic>;
        final rawMatches = (map['matches'] as List?) ?? const [];
        final rawTz = (map['tanzaniaUpcoming'] as List?) ?? const [];
        final parsedMatches = rawMatches
            .whereType<Map>()
            .map((e) => RatibaMatch.fromJson(e.cast<String, dynamic>()))
            .toList();
        final parsedTz = rawTz
            .whereType<Map>()
            .map((e) => RatibaMatch.fromJson(e.cast<String, dynamic>()))
            .toList();
        if (parsedMatches.isNotEmpty || parsedTz.isNotEmpty) {
          final bundle = RatibaDayBundle(
            matches: parsedMatches,
            tanzaniaUpcoming: parsedTz,
          );
          _cache[ymd] = (fetchedAt: DateTime.now(), bundle: bundle);
          return bundle;
        }
      }
    } catch (_) {}

    // 2. Direct LiveScore API fetch (Tanzania NBC Premier League + CAF + Europe leagues).
    final results = await Future.wait([
      _fetchLiveScoreDate(ymd),
      _fetchTanzaniaSeason(),
    ]);

    final dateItems = List<({int priority, RatibaMatch match})>.from(
      results[0] as List<({int priority, RatibaMatch match})>,
    );
    final tzAll = results[1] as List<RatibaMatch>;

    final seenIds = dateItems.map((e) => e.match.id).toSet();
    final targetY = date.year;
    final targetM = date.month;
    final targetD = date.day;
    for (final m in tzAll) {
      final dt = m.startTime?.toLocal();
      if (dt != null &&
          dt.year == targetY &&
          dt.month == targetM &&
          dt.day == targetD &&
          !seenIds.contains(m.id)) {
        dateItems.add((priority: 0, match: m));
        seenIds.add(m.id);
      }
    }

    dateItems.sort((a, b) {
      final sw = a.match.status.index.compareTo(b.match.status.index);
      if (sw != 0) return sw;
      final pw = a.priority.compareTo(b.priority);
      if (pw != 0) return pw;
      final ta = a.match.startTime?.millisecondsSinceEpoch ?? 0;
      final tb = b.match.startTime?.millisecondsSinceEpoch ?? 0;
      return ta.compareTo(tb);
    });

    final cutoff = DateTime.now().subtract(const Duration(hours: 3));
    final tzUpcoming = tzAll
        .where((m) =>
            m.isLive ||
            (m.isUpcoming && m.startTime != null && m.startTime!.isAfter(cutoff)))
        .toList()
      ..sort((a, b) => (a.startTime?.millisecondsSinceEpoch ?? 0)
          .compareTo(b.startTime?.millisecondsSinceEpoch ?? 0));

    final bundle = RatibaDayBundle(
      matches: dateItems.map((e) => e.match).toList(),
      tanzaniaUpcoming: tzUpcoming.take(12).toList(),
    );

    if (bundle.matches.isNotEmpty || bundle.tanzaniaUpcoming.isNotEmpty) {
      _cache[ymd] = (fetchedAt: DateTime.now(), bundle: bundle);
    }
    return bundle;
  }

  Future<List<({int priority, RatibaMatch match})>> _fetchLiveScoreDate(
    String ymd,
  ) async {
    final uri = Uri.parse(
      'https://prod-public-api.livescore.com/v1/api/app/date/soccer/$ymd/3?MD=1',
    );
    try {
      final res = await http
          .get(uri, headers: _liveScoreHeaders)
          .timeout(const Duration(seconds: 9));
      if (res.statusCode != 200) return const [];
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final stages = (data['Stages'] as List?) ?? const [];
      final out = <({int priority, RatibaMatch match})>[];

      for (final rawStage in stages) {
        if (rawStage is! Map) continue;
        final st = rawStage.cast<String, dynamic>();
        final classified = _classifyStage(
          (st['Ccd'] ?? '').toString(),
          (st['Snm'] ?? '').toString(),
        );
        if (classified == null) continue;
        final badgeRaw = (st['badgeUrl'] ?? '').toString().trim();
        final badgeUrl = badgeRaw.isEmpty
            ? ''
            : badgeRaw.startsWith('http')
                ? badgeRaw
                : 'https://static.livescore.com/i2/fh/$badgeRaw';
        final events = (st['Events'] as List?) ?? const [];
        for (final rawEv in events) {
          if (rawEv is! Map) continue;
          final mapped = _mapEvent(
            rawEv.cast<String, dynamic>(),
            classified,
            badgeUrl,
          );
          if (mapped != null) {
            out.add((priority: classified.priority, match: mapped));
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<RatibaMatch>> _fetchTanzaniaSeason() async {
    final cached = _tzSeasonCache;
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < const Duration(minutes: 5)) {
      return cached.matches;
    }
    final uri = Uri.parse(
      'https://prod-public-api.livescore.com/v1/api/app/stage/soccer/tanzania/premier-league/3?MD=1',
    );
    try {
      final res = await http
          .get(uri, headers: _liveScoreHeaders)
          .timeout(const Duration(seconds: 9));
      if (res.statusCode != 200) return const [];
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final stages = (data['Stages'] as List?) ?? const [];
      const tzStage = _ClassifiedStage(
        slug: 'tza.1',
        leagueName: 'NBC Premier League (Tanzania)',
        country: 'Tanzania',
        region: 'tanzania',
        priority: 0,
      );
      final out = <RatibaMatch>[];
      for (final rawStage in stages) {
        if (rawStage is! Map) continue;
        final st = rawStage.cast<String, dynamic>();
        final events = (st['Events'] as List?) ?? const [];
        for (final rawEv in events) {
          if (rawEv is! Map) continue;
          final mapped = _mapEvent(rawEv.cast<String, dynamic>(), tzStage, '');
          if (mapped != null) out.add(mapped);
        }
      }
      if (out.isNotEmpty) {
        _tzSeasonCache = (fetchedAt: DateTime.now(), matches: out);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  _ClassifiedStage? _classifyStage(String ccdRaw, String snmRaw) {
    final ccd = ccdRaw.toLowerCase().trim();
    final snm = snmRaw.trim();
    final sl = snm.toLowerCase();

    if (ccd == 'tanzania') {
      return const _ClassifiedStage(
        slug: 'tza.1',
        leagueName: 'NBC Premier League (Tanzania)',
        country: 'Tanzania',
        region: 'tanzania',
        priority: 0,
      );
    }

    if (ccd == 'africa' ||
        sl.contains('caf ') ||
        sl.contains('confederation cup') ||
        sl.contains('africa cup')) {
      if (sl.contains('women')) return null;
      final isCl = sl.contains('champions');
      final isConfed = sl.contains('confederation');
      final isAfcon = sl.contains('africa cup') || sl.contains('afcon');
      return _ClassifiedStage(
        slug: isCl
            ? 'caf.champions'
            : isConfed
                ? 'caf.confed'
                : isAfcon
                    ? 'caf.nations'
                    : 'caf.other',
        leagueName:
            snm.startsWith('CAF') || isAfcon ? snm : 'CAF $snm',
        country: 'Africa · CAF',
        region: 'caf',
        priority: isCl ? 1 : isConfed ? 2 : 3,
      );
    }

    if (ccd == 'champions-league' ||
        (ccd == 'europe' && sl.contains('champions league'))) {
      if (sl.contains('women') || sl.contains('youth')) return null;
      return const _ClassifiedStage(
        slug: 'uefa.champions',
        leagueName: 'UEFA Champions League',
        country: 'Europe',
        region: 'europe',
        priority: 4,
      );
    }
    if (ccd == 'europa-league' ||
        (ccd == 'europe' && sl.contains('europa league'))) {
      return const _ClassifiedStage(
        slug: 'uefa.europa',
        leagueName: 'UEFA Europa League',
        country: 'Europe',
        region: 'europe',
        priority: 10,
      );
    }
    if (ccd == 'europa-conference-league' ||
        (ccd == 'europe' && sl.contains('conference league'))) {
      return const _ClassifiedStage(
        slug: 'uefa.conf',
        leagueName: 'UEFA Conference League',
        country: 'Europe',
        region: 'europe',
        priority: 11,
      );
    }

    if (ccd == 'england') {
      if (sl == 'premier league') {
        return const _ClassifiedStage(
          slug: 'eng.1',
          leagueName: 'Premier League',
          country: 'England',
          region: 'europe',
          priority: 5,
        );
      }
      if (sl == 'fa cup' || sl.startsWith('fa cup:')) {
        return const _ClassifiedStage(
          slug: 'eng.fa',
          leagueName: 'FA Cup',
          country: 'England',
          region: 'europe',
          priority: 12,
        );
      }
      if (sl == 'efl cup' || sl.contains('carabao')) {
        return const _ClassifiedStage(
          slug: 'eng.cup',
          leagueName: 'Carabao Cup',
          country: 'England',
          region: 'europe',
          priority: 13,
        );
      }
      return null;
    }

    if (ccd == 'spain') {
      if (sl == 'laliga' || sl == 'la liga') {
        return const _ClassifiedStage(
          slug: 'esp.1',
          leagueName: 'LaLiga',
          country: 'Spain',
          region: 'europe',
          priority: 6,
        );
      }
      if (sl.contains('copa del rey')) {
        return const _ClassifiedStage(
          slug: 'esp.cup',
          leagueName: 'Copa del Rey',
          country: 'Spain',
          region: 'europe',
          priority: 14,
        );
      }
      return null;
    }

    if (ccd == 'italy') {
      if (sl == 'serie a') {
        return const _ClassifiedStage(
          slug: 'ita.1',
          leagueName: 'Serie A',
          country: 'Italy',
          region: 'europe',
          priority: 7,
        );
      }
      if (sl.contains('coppa italia')) {
        return const _ClassifiedStage(
          slug: 'ita.cup',
          leagueName: 'Coppa Italia',
          country: 'Italy',
          region: 'europe',
          priority: 15,
        );
      }
      return null;
    }

    if (ccd == 'germany') {
      if (sl == 'bundesliga') {
        return const _ClassifiedStage(
          slug: 'ger.1',
          leagueName: 'Bundesliga',
          country: 'Germany',
          region: 'europe',
          priority: 8,
        );
      }
      if (sl.contains('dfb pokal') || sl.contains('dfb-pokal')) {
        return const _ClassifiedStage(
          slug: 'ger.cup',
          leagueName: 'DFB-Pokal',
          country: 'Germany',
          region: 'europe',
          priority: 15,
        );
      }
      return null;
    }

    if (ccd == 'france') {
      if (sl == 'ligue 1') {
        return const _ClassifiedStage(
          slug: 'fra.1',
          leagueName: 'Ligue 1',
          country: 'France',
          region: 'europe',
          priority: 9,
        );
      }
      if (sl.contains('coupe de france')) {
        return const _ClassifiedStage(
          slug: 'fra.cup',
          leagueName: 'Coupe de France',
          country: 'France',
          region: 'europe',
          priority: 14,
        );
      }
      return null;
    }

    if (ccd == 'portugal' && (sl.contains('primeira') || sl == 'liga portugal')) {
      return const _ClassifiedStage(
        slug: 'por.1',
        leagueName: 'Liga Portugal',
        country: 'Portugal',
        region: 'europe',
        priority: 17,
      );
    }
    if (ccd == 'netherlands' && sl == 'eredivisie') {
      return const _ClassifiedStage(
        slug: 'ned.1',
        leagueName: 'Eredivisie',
        country: 'Netherlands',
        region: 'europe',
        priority: 18,
      );
    }
    if (ccd == 'turkey' && (sl.contains('super lig') || sl.contains('süper lig'))) {
      return const _ClassifiedStage(
        slug: 'tur.1',
        leagueName: 'Süper Lig',
        country: 'Turkey',
        region: 'europe',
        priority: 19,
      );
    }

    return null;
  }

  RatibaMatch? _mapEvent(
    Map<String, dynamic> ev,
    _ClassifiedStage stage,
    String leagueBadge,
  ) {
    final t1Arr = (ev['T1'] as List?) ?? const [];
    final t2Arr = (ev['T2'] as List?) ?? const [];
    if (t1Arr.isEmpty || t2Arr.isEmpty || t1Arr.first is! Map || t2Arr.first is! Map) {
      return null;
    }
    final t1 = (t1Arr.first as Map).cast<String, dynamic>();
    final t2 = (t2Arr.first as Map).cast<String, dynamic>();

    final eps = (ev['Eps'] ?? 'NS').toString().trim();
    final epr = (ev['Epr'] as num?)?.toInt() ?? 0;
    final epsUp = eps.toUpperCase();
    final status = (epr == 1 ||
            epsUp == 'HT' ||
            epsUp == '1H' ||
            epsUp == '2H' ||
            epsUp == 'ET' ||
            epsUp == 'PEN' ||
            epsUp == 'LIVE' ||
            epsUp.contains("'"))
        ? RatibaMatchStatus.live
        : (epr == 2 || epsUp == 'FT' || epsUp == 'AET' || epsUp == 'AP')
            ? RatibaMatchStatus.finished
            : RatibaMatchStatus.upcoming;

    final img1 = (t1['Img'] ?? '').toString().trim();
    final img2 = (t2['Img'] ?? '').toString().trim();

    return RatibaMatch(
      id: (ev['Eid'] ?? '${stage.slug}-${t1['ID']}-${t2['ID']}').toString(),
      leagueSlug: stage.slug,
      leagueName: stage.leagueName,
      leagueLogo: leagueBadge,
      country: stage.country,
      region: stage.region,
      startTime: _parseEsd(ev['Esd']),
      status: status,
      statusDetail: eps,
      clock: status == RatibaMatchStatus.live ? eps : (eps == 'NS' ? '' : eps),
      venue: '',
      homeTeam: RatibaTeam(
        id: (t1['ID'] ?? '').toString(),
        name: (t1['Nm'] ?? 'Home').toString(),
        shortName: (t1['Abr'] ?? t1['Nm'] ?? 'HOM').toString(),
        logo: img1.isEmpty
            ? ''
            : (img1.startsWith('http') ? img1 : '$_liveScoreImgBase$img1'),
        score: status == RatibaMatchStatus.upcoming
            ? ''
            : (ev['Tr1'] ?? '0').toString(),
      ),
      awayTeam: RatibaTeam(
        id: (t2['ID'] ?? '').toString(),
        name: (t2['Nm'] ?? 'Away').toString(),
        shortName: (t2['Abr'] ?? t2['Nm'] ?? 'AWY').toString(),
        logo: img2.isEmpty
            ? ''
            : (img2.startsWith('http') ? img2 : '$_liveScoreImgBase$img2'),
        score: status == RatibaMatchStatus.upcoming
            ? ''
            : (ev['Tr2'] ?? '0').toString(),
      ),
    );
  }

  DateTime? _parseEsd(Object? raw) {
    final s = (raw ?? '').toString().replaceAll(RegExp(r'\D'), '');
    if (s.length < 14) return null;
    final iso =
        '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6, 8)}T'
        '${s.substring(8, 10)}:${s.substring(10, 12)}:${s.substring(12, 14)}+03:00';
    return DateTime.tryParse(iso);
  }
}
