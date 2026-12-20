import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/ratiba_match.dart';

class RatibaLeagueSpec {
  const RatibaLeagueSpec({
    required this.slug,
    required this.shortLabel,
    required this.name,
    required this.country,
    required this.priority,
  });

  final String slug;
  final String shortLabel;
  final String name;
  final String country;
  final int priority;
}

const List<RatibaLeagueSpec> kRatibaLeagues = [
  RatibaLeagueSpec(
    slug: 'tza.1',
    shortLabel: 'NBC PL',
    name: 'NBC Premier League',
    country: 'Tanzania',
    priority: 0,
  ),
  RatibaLeagueSpec(
    slug: 'uefa.champions',
    shortLabel: 'UCL',
    name: 'UEFA Champions League',
    country: 'Europe',
    priority: 1,
  ),
  RatibaLeagueSpec(
    slug: 'eng.1',
    shortLabel: 'EPL',
    name: 'Premier League',
    country: 'England',
    priority: 2,
  ),
  RatibaLeagueSpec(
    slug: 'esp.1',
    shortLabel: 'La Liga',
    name: 'La Liga',
    country: 'Spain',
    priority: 3,
  ),
  RatibaLeagueSpec(
    slug: 'ita.1',
    shortLabel: 'Serie A',
    name: 'Serie A',
    country: 'Italy',
    priority: 4,
  ),
  RatibaLeagueSpec(
    slug: 'ger.1',
    shortLabel: 'Bundesliga',
    name: 'Bundesliga',
    country: 'Germany',
    priority: 5,
  ),
  RatibaLeagueSpec(
    slug: 'fra.1',
    shortLabel: 'Ligue 1',
    name: 'Ligue 1',
    country: 'France',
    priority: 6,
  ),
  RatibaLeagueSpec(
    slug: 'uefa.europa',
    shortLabel: 'Europa',
    name: 'UEFA Europa League',
    country: 'Europe',
    priority: 7,
  ),
  RatibaLeagueSpec(
    slug: 'caf.champions',
    shortLabel: 'CAF CL',
    name: 'CAF Champions League',
    country: 'Africa',
    priority: 8,
  ),
  RatibaLeagueSpec(
    slug: 'caf.confed',
    shortLabel: 'CAF CC',
    name: 'CAF Confederation Cup',
    country: 'Africa',
    priority: 9,
  ),
  RatibaLeagueSpec(
    slug: 'caf.nations',
    shortLabel: 'AFCON',
    name: 'AFCON',
    country: 'Africa',
    priority: 10,
  ),
  RatibaLeagueSpec(
    slug: 'eng.fa',
    shortLabel: 'FA Cup',
    name: 'FA Cup',
    country: 'England',
    priority: 11,
  ),
  RatibaLeagueSpec(
    slug: 'eng.league_cup',
    shortLabel: 'Carabao',
    name: 'Carabao Cup',
    country: 'England',
    priority: 12,
  ),
];

class RatibaService {
  RatibaService._();
  static final instance = RatibaService._();

  final Map<String, ({DateTime fetchedAt, List<RatibaMatch> matches})> _cache = {};

  static String formatYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }

  Future<List<RatibaMatch>> fetchMatches({
    required String apiBaseUrl,
    required DateTime date,
    bool forceRefresh = false,
  }) async {
    final ymd = formatYmd(date);
    final hit = _cache[ymd];
    if (!forceRefresh &&
        hit != null &&
        DateTime.now().difference(hit.fetchedAt) < const Duration(seconds: 40)) {
      return hit.matches;
    }

    // 1. Try Washa backend first (aggregated + cached).
    try {
      final uri = Uri.parse('$apiBaseUrl/api/v1/public/ratiba').replace(
        queryParameters: {'date': ymd},
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final map = jsonDecode(res.body) as Map<String, dynamic>;
        final raw = (map['matches'] as List?) ?? const [];
        final parsed = raw
            .whereType<Map>()
            .map((e) => RatibaMatch.fromJson(e.cast<String, dynamic>()))
            .toList();
        _cache[ymd] = (fetchedAt: DateTime.now(), matches: parsed);
        return parsed;
      }
    } catch (_) {}

    // 2. Direct fallback to ESPN public soccer scoreboards so Ratiba always works live.
    final results = await Future.wait(
      kRatibaLeagues.map((l) => _fetchEspnLeague(l, ymd)),
    );
    final priorityBySlug = {for (final l in kRatibaLeagues) l.slug: l.priority};
    final all = results.expand((e) => e).toList()
      ..sort((a, b) {
        final sw = a.status.index.compareTo(b.status.index);
        if (sw != 0) return sw;
        final pw = (priorityBySlug[a.leagueSlug] ?? 99)
            .compareTo(priorityBySlug[b.leagueSlug] ?? 99);
        if (pw != 0) return pw;
        final ta = a.startTime?.millisecondsSinceEpoch ?? 0;
        final tb = b.startTime?.millisecondsSinceEpoch ?? 0;
        return ta.compareTo(tb);
      });

    _cache[ymd] = (fetchedAt: DateTime.now(), matches: all);
    return all;
  }

  Future<List<RatibaMatch>> _fetchEspnLeague(
    RatibaLeagueSpec league,
    String ymd,
  ) async {
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/site/v2/sports/soccer/${league.slug}/scoreboard?dates=$ymd&limit=50',
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final leaguesArr = (data['leagues'] as List?) ?? const [];
      final leagueMeta = leaguesArr.isNotEmpty && leaguesArr.first is Map
          ? (leaguesArr.first as Map).cast<String, dynamic>()
          : const <String, dynamic>{};
      final logos = (leagueMeta['logos'] as List?) ?? const [];
      final leagueLogo = logos.isNotEmpty && logos.first is Map
          ? ((logos.first as Map)['href'] ?? '').toString()
          : '';
      final leagueName = (leagueMeta['name'] ?? league.name).toString();
      final events = (data['events'] as List?) ?? const [];

      final out = <RatibaMatch>[];
      for (final rawEv in events) {
        if (rawEv is! Map) continue;
        final ev = rawEv.cast<String, dynamic>();
        final comps = (ev['competitions'] as List?) ?? const [];
        if (comps.isEmpty || comps.first is! Map) continue;
        final comp = (comps.first as Map).cast<String, dynamic>();
        final competitors = ((comp['competitors'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
        if (competitors.length < 2) continue;

        final home = competitors.firstWhere(
          (c) => c['homeAway'] == 'home',
          orElse: () => competitors[0],
        );
        final away = competitors.firstWhere(
          (c) => c['homeAway'] == 'away',
          orElse: () => competitors[1],
        );

        final homeTeamObj = ((home['team'] as Map?) ?? const {}).cast<String, dynamic>();
        final awayTeamObj = ((away['team'] as Map?) ?? const {}).cast<String, dynamic>();
        final statusObj = (((ev['status'] ?? comp['status']) as Map?) ?? const {})
            .cast<String, dynamic>();
        final statusType = ((statusObj['type'] as Map?) ?? const {}).cast<String, dynamic>();
        final state = (statusType['state'] ?? 'pre').toString().toLowerCase();
        final status = state == 'in'
            ? RatibaMatchStatus.live
            : state == 'post'
                ? RatibaMatchStatus.finished
                : RatibaMatchStatus.upcoming;
        final shortDetail =
            (statusType['shortDetail'] ?? statusType['detail'] ?? '').toString();
        final displayClock = (statusObj['displayClock'] ?? shortDetail).toString();
        final venueObj = ((comp['venue'] as Map?) ?? const {}).cast<String, dynamic>();

        final goalEvents = <RatibaGoalEvent>[];
        final details = (comp['details'] as List?) ?? const [];
        for (final rawDet in details) {
          if (rawDet is! Map) continue;
          final det = rawDet.cast<String, dynamic>();
          final isScore = det['scoringPlay'] == true;
          final isRed = det['redCard'] == true;
          if (!isScore && !isRed) continue;
          final athletes = (det['athletesInvolved'] as List?) ?? const [];
          final player = athletes.isNotEmpty && athletes.first is Map
              ? ((athletes.first as Map)['displayName'] ??
                      (athletes.first as Map)['shortName'] ??
                      '')
                  .toString()
              : '';
          final clockObj = ((det['clock'] as Map?) ?? const {}).cast<String, dynamic>();
          final teamObj = ((det['team'] as Map?) ?? const {}).cast<String, dynamic>();
          goalEvents.add(
            RatibaGoalEvent(
              minute: (clockObj['displayValue'] ?? '').toString(),
              player: player.isNotEmpty ? player : (isRed ? 'Red Card' : 'Goal'),
              teamId: (teamObj['id'] ?? '').toString(),
              type: isRed
                  ? 'red_card'
                  : det['ownGoal'] == true
                      ? 'own_goal'
                      : det['penaltyKick'] == true
                          ? 'penalty'
                          : 'goal',
            ),
          );
        }

        out.add(
          RatibaMatch(
            id: (ev['id'] ?? '${league.slug}-${homeTeamObj['id']}-${awayTeamObj['id']}')
                .toString(),
            leagueSlug: league.slug,
            leagueName: leagueName,
            leagueLogo: leagueLogo,
            country: league.country,
            startTime: DateTime.tryParse((ev['date'] ?? '').toString()),
            status: status,
            statusDetail: shortDetail,
            clock: status == RatibaMatchStatus.live
                ? (shortDetail.isNotEmpty ? shortDetail : displayClock)
                : shortDetail,
            venue: (venueObj['fullName'] ?? '').toString(),
            homeTeam: RatibaTeam(
              id: (homeTeamObj['id'] ?? '').toString(),
              name: (homeTeamObj['displayName'] ?? homeTeamObj['name'] ?? 'Home')
                  .toString(),
              shortName: (homeTeamObj['shortDisplayName'] ??
                      homeTeamObj['abbreviation'] ??
                      homeTeamObj['name'] ??
                      'HOM')
                  .toString(),
              logo: (homeTeamObj['logo'] ?? '').toString(),
              score: status == RatibaMatchStatus.upcoming
                  ? ''
                  : (home['score'] ?? '0').toString(),
            ),
            awayTeam: RatibaTeam(
              id: (awayTeamObj['id'] ?? '').toString(),
              name: (awayTeamObj['displayName'] ?? awayTeamObj['name'] ?? 'Away')
                  .toString(),
              shortName: (awayTeamObj['shortDisplayName'] ??
                      awayTeamObj['abbreviation'] ??
                      awayTeamObj['name'] ??
                      'AWY')
                  .toString(),
              logo: (awayTeamObj['logo'] ?? '').toString(),
              score: status == RatibaMatchStatus.upcoming
                  ? ''
                  : (away['score'] ?? '0').toString(),
            ),
            events: goalEvents,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
