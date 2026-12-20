enum RatibaMatchStatus { live, upcoming, finished }

class RatibaTeam {
  const RatibaTeam({
    required this.id,
    required this.name,
    required this.shortName,
    required this.logo,
    required this.score,
  });

  final String id;
  final String name;
  final String shortName;
  final String logo;
  final String score;

  int get scoreInt => int.tryParse(score) ?? 0;

  String get monogram {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'FC';
    if (parts.length == 1) {
      final w = parts.first;
      return w.length >= 2 ? w.substring(0, 2).toUpperCase() : w.toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  factory RatibaTeam.fromJson(Map<String, dynamic> j) {
    return RatibaTeam(
      id: (j['id'] ?? '').toString(),
      name: (j['name'] ?? '').toString(),
      shortName: (j['shortName'] ?? j['name'] ?? '').toString(),
      logo: (j['logo'] ?? '').toString(),
      score: (j['score'] ?? '').toString(),
    );
  }
}

class RatibaGoalEvent {
  const RatibaGoalEvent({
    required this.minute,
    required this.player,
    required this.teamId,
    required this.type,
  });

  final String minute;
  final String player;
  final String teamId;
  final String type; // goal | penalty | own_goal | red_card

  factory RatibaGoalEvent.fromJson(Map<String, dynamic> j) {
    return RatibaGoalEvent(
      minute: (j['minute'] ?? '').toString(),
      player: (j['player'] ?? '').toString(),
      teamId: (j['teamId'] ?? '').toString(),
      type: (j['type'] ?? 'goal').toString(),
    );
  }
}

class RatibaMatch {
  const RatibaMatch({
    required this.id,
    required this.leagueSlug,
    required this.leagueName,
    required this.leagueLogo,
    required this.country,
    this.region = 'europe',
    required this.startTime,
    required this.status,
    required this.statusDetail,
    required this.clock,
    required this.venue,
    required this.homeTeam,
    required this.awayTeam,
    this.events = const [],
  });

  final String id;
  final String leagueSlug;
  final String leagueName;
  final String leagueLogo;
  final String country;
  /// `tanzania`, `caf`, or `europe`.
  final String region;
  final DateTime? startTime;
  final RatibaMatchStatus status;
  final String statusDetail;
  final String clock;
  final String venue;
  final RatibaTeam homeTeam;
  final RatibaTeam awayTeam;
  final List<RatibaGoalEvent> events;

  bool get isLive => status == RatibaMatchStatus.live;
  bool get isUpcoming => status == RatibaMatchStatus.upcoming;
  bool get isFinished => status == RatibaMatchStatus.finished;

  String get localKickoffTime {
    final dt = startTime?.toLocal();
    if (dt == null) return statusDetail.isNotEmpty ? statusDetail : '--:--';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String get localDateShort {
    final dt = startTime?.toLocal();
    if (dt == null) return '';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    return '$d/$m';
  }

  factory RatibaMatch.fromJson(Map<String, dynamic> j) {
    final rawStatus = (j['status'] ?? 'upcoming').toString().toLowerCase();
    final status = switch (rawStatus) {
      'live' => RatibaMatchStatus.live,
      'finished' => RatibaMatchStatus.finished,
      _ => RatibaMatchStatus.upcoming,
    };
    final slug = (j['leagueSlug'] ?? '').toString();
    final rawRegion = (j['region'] ?? '').toString().trim().toLowerCase();
    final region = rawRegion.isNotEmpty
        ? rawRegion
        : slug.startsWith('tza')
            ? 'tanzania'
            : slug.startsWith('caf')
                ? 'caf'
                : 'europe';
    final rawEvents = (j['events'] as List?) ?? const [];
    return RatibaMatch(
      id: (j['id'] ?? '').toString(),
      leagueSlug: slug,
      leagueName: (j['leagueName'] ?? '').toString(),
      leagueLogo: (j['leagueLogo'] ?? '').toString(),
      country: (j['country'] ?? '').toString(),
      region: region,
      startTime: DateTime.tryParse((j['startTimeIso'] ?? '').toString()),
      status: status,
      statusDetail: (j['statusDetail'] ?? '').toString(),
      clock: (j['clock'] ?? '').toString(),
      venue: (j['venue'] ?? '').toString(),
      homeTeam: RatibaTeam.fromJson(
        ((j['homeTeam'] as Map?) ?? const {}).cast<String, dynamic>(),
      ),
      awayTeam: RatibaTeam.fromJson(
        ((j['awayTeam'] as Map?) ?? const {}).cast<String, dynamic>(),
      ),
      events: rawEvents
          .whereType<Map>()
          .map((e) => RatibaGoalEvent.fromJson(e.cast<String, dynamic>()))
          .toList(),
    );
  }
}
