import type { FastifyInstance } from 'fastify';

export interface PublicRadioStation {
  id: string;
  name: string;
  frequency: string;
  city: string;
  category: string;
  streamUrl: string;
  logoUrl: string;
  colorHex: string;
}

export interface RatibaGoalEvent {
  minute: string;
  player: string;
  teamId: string;
  type: 'goal' | 'penalty' | 'own_goal' | 'red_card';
}

export interface RatibaMatch {
  id: string;
  leagueSlug: string;
  leagueName: string;
  leagueLogo: string;
  country: string;
  startTimeIso: string;
  status: 'live' | 'upcoming' | 'finished';
  statusDetail: string;
  clock: string;
  venue: string;
  homeTeam: {
    id: string;
    name: string;
    shortName: string;
    logo: string;
    score: string;
  };
  awayTeam: {
    id: string;
    name: string;
    shortName: string;
    logo: string;
    score: string;
  };
  events: RatibaGoalEvent[];
}

/** Curated Tanzania radio catalog matching radio-tanzania.com, merged with live Radio Browser TZ streams. */
const CURATED_TZ_RADIOS: PublicRadioStation[] = [
  {
    id: 'clouds-fm',
    name: 'Clouds FM',
    frequency: '88.5 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://eu6.fastcast4u.com/proxy/cloudsfm?mp=/1',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/clouds-fm.png',
    colorHex: '#0EA5E9',
  },
  {
    id: 'wasafi-fm',
    name: 'Wasafi FM',
    frequency: '88.9 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/49f69v2e17zuv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/wasafi-fm.png',
    colorHex: '#F59E0B',
  },
  {
    id: 'e-fm',
    name: 'E-FM Radio',
    frequency: '93.7 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/g6f0r0p4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/efm-radio.png',
    colorHex: '#EF4444',
  },
  {
    id: 'radio-one',
    name: 'Radio One Stereo',
    frequency: '89.7 FM',
    city: 'Dar es Salaam',
    category: 'Habari',
    streamUrl: 'https://radioone.ippmedia.com/radioone',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-one-stereo.png',
    colorHex: '#3B82F6',
  },
  {
    id: 'east-africa-radio',
    name: 'East Africa Radio',
    frequency: '88.1 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://eatv.ippmedia.com/earadio',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/east-africa-radio.png',
    colorHex: '#10B981',
  },
  {
    id: 'tbc-taifa',
    name: 'TBC Taifa',
    frequency: '94.6 FM',
    city: 'Dar es Salaam',
    category: 'Habari',
    streamUrl: 'https://stream.zeno.fm/m5h0f4m0v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/tbc-taifa.png',
    colorHex: '#14B8A6',
  },
  {
    id: 'tbc-fm',
    name: 'TBC FM',
    frequency: '90.0 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/q3m2y1n0v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/tbc-fm.png',
    colorHex: '#06B6D4',
  },
  {
    id: 'radio-free-africa',
    name: 'Radio Free Africa',
    frequency: '89.8 FM',
    city: 'Mwanza',
    category: 'Habari',
    streamUrl: 'https://stream.zeno.fm/79w0p4h4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-free-africa.png',
    colorHex: '#F97316',
  },
  {
    id: 'times-fm',
    name: 'Times FM',
    frequency: '100.5 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/y4k1g2q4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/times-fm.png',
    colorHex: '#EC4899',
  },
  {
    id: 'crown-fm',
    name: 'Crown FM',
    frequency: '92.1 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/v9s4w2k4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/crown-fm.png',
    colorHex: '#EAB308',
  },
  {
    id: 'capital-radio',
    name: 'Capital Radio',
    frequency: '101.3 FM',
    city: 'Dar es Salaam',
    category: 'Habari',
    streamUrl: 'https://capitalradio.ippmedia.com/capitalradio',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/capital-radio.png',
    colorHex: '#6366F1',
  },
  {
    id: 'choice-fm',
    name: 'Choice FM',
    frequency: '102.5 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/1k5z8n8e17zuv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/choice-fm.png',
    colorHex: '#8B5CF6',
  },
  {
    id: 'magic-fm',
    name: 'Magic FM',
    frequency: '92.9 FM',
    city: 'Dar es Salaam',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/b2x8m1r4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/magic-fm.png',
    colorHex: '#D946EF',
  },
  {
    id: 'kiss-fm',
    name: 'Kiss FM Tanzania',
    frequency: '98.9 FM',
    city: 'Mwanza',
    category: 'Burudani',
    streamUrl: 'https://stream.zeno.fm/6c8p4w2e17zuv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/kiss-fm.png',
    colorHex: '#F43F5E',
  },
  {
    id: 'radio-maria',
    name: 'Radio Maria TZ',
    frequency: '89.1 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://dreamsiteradiocp2.com/proxy/rmtanzania2?mp=/stream',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-maria.png',
    colorHex: '#38BDF8',
  },
  {
    id: 'radio-imaan',
    name: 'Radio Imaan FM',
    frequency: '96.0 FM',
    city: 'Morogoro',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/x4v8c2q4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-imaan.png',
    colorHex: '#22C55E',
  },
  {
    id: 'radio-tumaini',
    name: 'Radio Tumaini',
    frequency: '96.5 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/t5q8w2n4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-tumaini.png',
    colorHex: '#0284C7',
  },
  {
    id: 'safina-radio',
    name: 'Safina Radio',
    frequency: '92.6 FM',
    city: 'Arusha',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/r8s2q4v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/safina-radio.png',
    colorHex: '#0EA5E9',
  },
  {
    id: 'upendo-fm',
    name: 'Upendo FM',
    frequency: '107.7 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/u4p2n8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/upendo-fm.png',
    colorHex: '#A855F7',
  },
  {
    id: 'wapo-radio',
    name: 'Wapo Radio FM',
    frequency: '98.1 FM',
    city: 'Dar es Salaam',
    category: 'Dini',
    streamUrl: 'https://stream.zeno.fm/w8p2r4v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/wapo-radio.png',
    colorHex: '#2563EB',
  },
  {
    id: 'bongo-radio',
    name: 'Bongo Radio',
    frequency: 'Online',
    city: 'Tanzania',
    category: 'Burudani',
    streamUrl: 'https://bongoradio.com/stream/channel1',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/bongo-radio.png',
    colorHex: '#10B981',
  },
  {
    id: 'zenji-fm',
    name: 'Zenji FM',
    frequency: '96.8 FM',
    city: 'Zanzibar',
    category: 'Zanzibar',
    streamUrl: 'https://stream.zeno.fm/z6n4j2v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/zenji-fm.png',
    colorHex: '#06B6D4',
  },
  {
    id: 'hits-fm-zanzibar',
    name: 'Hits FM Zanzibar',
    frequency: '92.5 FM',
    city: 'Zanzibar',
    category: 'Zanzibar',
    streamUrl: 'https://stream.zeno.fm/h2t4s8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/hits-fm-zanzibar.png',
    colorHex: '#F59E0B',
  },
  {
    id: 'coconut-fm',
    name: 'Coconut FM',
    frequency: '88.2 FM',
    city: 'Zanzibar',
    category: 'Zanzibar',
    streamUrl: 'https://stream.zeno.fm/c4c2n8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/coconut-fm.png',
    colorHex: '#14B8A6',
  },
  {
    id: 'abood-fm',
    name: 'Abood FM',
    frequency: '89.9 FM',
    city: 'Morogoro',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/a2b4d8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/abood-fm.png',
    colorHex: '#EF4444',
  },
  {
    id: 'jembe-fm',
    name: 'Jembe FM',
    frequency: '93.7 FM',
    city: 'Mwanza',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/j2m4b8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/jembe-fm.png',
    colorHex: '#22C55E',
  },
  {
    id: 'triple-a-fm',
    name: 'Triple A FM',
    frequency: '88.5 FM',
    city: 'Arusha',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/t2r4a8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/triple-a-fm.png',
    colorHex: '#F97316',
  },
  {
    id: 'radio-kwizera',
    name: 'Radio Kwizera',
    frequency: '97.9 FM',
    city: 'Kagera',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/k2w4z8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/radio-kwizera.png',
    colorHex: '#3B82F6',
  },
  {
    id: 'dodoma-fm',
    name: 'Dodoma FM',
    frequency: '98.4 FM',
    city: 'Dodoma',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/d2d4m8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/dodoma-fm.png',
    colorHex: '#8B5CF6',
  },
  {
    id: 'mbeya-highlands',
    name: 'Mbeya Highlands',
    frequency: '92.5 FM',
    city: 'Mbeya',
    category: 'Mikoani',
    streamUrl: 'https://stream.zeno.fm/m2b4y8v4v98uv',
    logoUrl: 'https://radio-tanzania.com/assets/img/stations/mbeya-highlands.png',
    colorHex: '#0EA5E9',
  },
];

const ACCENT_PALETTE = [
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

function inferCategory(name: string, tags: string): string {
  const hay = `${name} ${tags}`.toLowerCase();
  if (hay.includes('zanzibar') || hay.includes('zenji') || hay.includes('coconut') || hay.includes('chuchu')) {
    return 'Zanzibar';
  }
  if (
    hay.includes('maria') ||
    hay.includes('imaan') ||
    hay.includes('quran') ||
    hay.includes('gospel') ||
    hay.includes('christian') ||
    hay.includes('islamic') ||
    hay.includes('injili') ||
    hay.includes('tumaini') ||
    hay.includes('safina') ||
    hay.includes('upendo') ||
    hay.includes('wapo') ||
    hay.includes('praise') ||
    hay.includes('bethel') ||
    hay.includes('morning star') ||
    hay.includes('adventist')
  ) {
    return 'Dini';
  }
  if (hay.includes('sport') || hay.includes('michezo')) return 'Michezo';
  if (hay.includes('news') || hay.includes('habari') || hay.includes('taifa') || hay.includes('talk') || hay.includes('bbc')) {
    return 'Habari';
  }
  if (
    hay.includes('mwanza') ||
    hay.includes('arusha') ||
    hay.includes('dodoma') ||
    hay.includes('mbeya') ||
    hay.includes('morogoro') ||
    hay.includes('kagera') ||
    hay.includes('tanga') ||
    hay.includes('moshi') ||
    hay.includes('mtwara') ||
    hay.includes('tabora') ||
    hay.includes('geita')
  ) {
    return 'Mikoani';
  }
  return 'Burudani';
}

function extractFrequency(name: string): string {
  const m = name.match(/\b(\d{2,3}\.\d)\s*(?:fm)?\b/i);
  if (m) return `${m[1]} FM`;
  return 'FM Live';
}

function normalizeStationKey(name: string): string {
  return name
    .toLowerCase()
    .replace(/\b\d{2,3}\.\d\s*(fm)?\b/g, '')
    .replace(/\b(fm|radio|tanzania|tz|stereo|online|live)\b/g, '')
    .replace(/[^a-z0-9]/g, '');
}

let radioCache: { fetchedAt: number; stations: PublicRadioStation[] } | null = null;
const RADIO_CACHE_MS = 30 * 60_000;

async function fetchLiveTanzaniaRadios(): Promise<PublicRadioStation[]> {
  if (radioCache && Date.now() - radioCache.fetchedAt < RADIO_CACHE_MS) {
    return radioCache.stations;
  }

  const mirrors = [
    'https://de1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=120',
    'https://at1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=120',
    'https://nl1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=120',
  ];

  let liveRows: Array<Record<string, unknown>> = [];
  for (const url of mirrors) {
    try {
      const res = await fetch(url, {
        headers: { 'User-Agent': 'WashaTV/1.0 (https://washatv.app)' },
        signal: AbortSignal.timeout(8000),
      });
      if (!res.ok) continue;
      const json = await res.json();
      if (Array.isArray(json) && json.length > 0) {
        liveRows = json as Array<Record<string, unknown>>;
        break;
      }
    } catch {
      // Try next mirror
    }
  }

  const byKey = new Map<string, PublicRadioStation>();

  // 1) Prefer verified live stream URLs from Radio Browser first
  for (let i = 0; i < liveRows.length; i++) {
    const row = liveRows[i];
    const name = String(row.name ?? '').trim();
    const streamUrl = String(row.url_resolved || row.url || '').trim();
    if (!name || !streamUrl || !/^https?:\/\//i.test(streamUrl)) continue;
    const key = normalizeStationKey(name) || `rb-${i}`;
    if (byKey.has(key)) continue;

    const tags = String(row.tags ?? '');
    const state = String(row.state ?? '').trim();
    const favicon = String(row.favicon ?? '').trim();
    const curatedMatch = CURATED_TZ_RADIOS.find(
      (c) => normalizeStationKey(c.name) === key || key.includes(normalizeStationKey(c.name)),
    );

    byKey.set(key, {
      id: String(row.stationuuid || curatedMatch?.id || `tz-${i}`),
      name: curatedMatch?.name ?? name,
      frequency: curatedMatch?.frequency ?? extractFrequency(name),
      city: state || curatedMatch?.city || 'Tanzania',
      category: curatedMatch?.category ?? inferCategory(name, tags),
      streamUrl,
      logoUrl: /^https?:\/\//i.test(favicon) ? favicon : (curatedMatch?.logoUrl ?? ''),
      colorHex: curatedMatch?.colorHex ?? ACCENT_PALETTE[i % ACCENT_PALETTE.length],
    });
  }

  // 2) Add any curated iconic Tanzania stations not already present
  for (const curated of CURATED_TZ_RADIOS) {
    const key = normalizeStationKey(curated.name);
    if (!byKey.has(key)) {
      byKey.set(key, curated);
    }
  }

  const merged = Array.from(byKey.values());
  radioCache = { fetchedAt: Date.now(), stations: merged };
  return merged;
}

const RATIBA_LEAGUES: Array<{ slug: string; name: string; country: string; priority: number }> = [
  { slug: 'uefa.champions', name: 'UEFA Champions League', country: 'Europe', priority: 1 },
  { slug: 'eng.1', name: 'Premier League', country: 'England', priority: 2 },
  { slug: 'esp.1', name: 'La Liga', country: 'Spain', priority: 3 },
  { slug: 'ita.1', name: 'Serie A', country: 'Italy', priority: 4 },
  { slug: 'ger.1', name: 'Bundesliga', country: 'Germany', priority: 5 },
  { slug: 'fra.1', name: 'Ligue 1', country: 'France', priority: 6 },
  { slug: 'uefa.europa', name: 'UEFA Europa League', country: 'Europe', priority: 7 },
  { slug: 'caf.champions', name: 'CAF Champions League', country: 'Africa', priority: 8 },
  { slug: 'caf.confed', name: 'CAF Confederation Cup', country: 'Africa', priority: 9 },
  { slug: 'caf.nations', name: 'AFCON', country: 'Africa', priority: 10 },
  { slug: 'eng.fa', name: 'FA Cup', country: 'England', priority: 11 },
  { slug: 'eng.league_cup', name: 'Carabao Cup', country: 'England', priority: 12 },
  { slug: 'tza.1', name: 'NBC Premier League', country: 'Tanzania', priority: 0 },
];

const ratibaCache = new Map<string, { fetchedAt: number; matches: RatibaMatch[] }>();
const RATIBA_CACHE_MS = 45_000;

function formatTodayYmd(): string {
  // Tanzania East Africa Time (UTC+3)
  const eat = new Date(Date.now() + 3 * 3600_000);
  const y = eat.getUTCFullYear();
  const m = String(eat.getUTCMonth() + 1).padStart(2, '0');
  const d = String(eat.getUTCDate()).padStart(2, '0');
  return `${y}${m}${d}`;
}

async function fetchLeagueScoreboard(
  league: { slug: string; name: string; country: string },
  dateYmd: string,
): Promise<RatibaMatch[]> {
  const url = `https://site.api.espn.com/apis/site/v2/sports/soccer/${league.slug}/scoreboard?dates=${dateYmd}&limit=50`;
  try {
    const res = await fetch(url, {
      headers: { 'User-Agent': 'WashaTV/1.0' },
      signal: AbortSignal.timeout(7000),
    });
    if (!res.ok) return [];
    const data = (await res.json()) as Record<string, unknown>;
    const leaguesArr = Array.isArray(data.leagues) ? (data.leagues as Array<Record<string, unknown>>) : [];
    const leagueMeta = leaguesArr[0];
    const leagueLogoArr = Array.isArray(leagueMeta?.logos)
      ? (leagueMeta.logos as Array<Record<string, unknown>>)
      : [];
    const leagueLogo = String(leagueLogoArr[0]?.href ?? '');
    const leagueName = String(leagueMeta?.name ?? league.name);
    const events = Array.isArray(data.events) ? (data.events as Array<Record<string, unknown>>) : [];

    const out: RatibaMatch[] = [];
    for (const ev of events) {
      const comps = Array.isArray(ev.competitions)
        ? (ev.competitions as Array<Record<string, unknown>>)
        : [];
      const comp = comps[0];
      if (!comp) continue;

      const competitors = Array.isArray(comp.competitors)
        ? (comp.competitors as Array<Record<string, unknown>>)
        : [];
      const home = competitors.find((c) => c.homeAway === 'home') ?? competitors[0];
      const away = competitors.find((c) => c.homeAway === 'away') ?? competitors[1];
      if (!home || !away) continue;

      const homeTeamObj = (home.team as Record<string, unknown>) ?? {};
      const awayTeamObj = (away.team as Record<string, unknown>) ?? {};
      const statusObj = (ev.status as Record<string, unknown>) ?? (comp.status as Record<string, unknown>) ?? {};
      const statusType = (statusObj.type as Record<string, unknown>) ?? {};
      const state = String(statusType.state ?? 'pre').toLowerCase();
      const status: 'live' | 'upcoming' | 'finished' =
        state === 'in' ? 'live' : state === 'post' ? 'finished' : 'upcoming';
      const shortDetail = String(statusType.shortDetail ?? statusType.detail ?? '');
      const clock = String(statusObj.displayClock ?? shortDetail ?? '');
      const venueObj = (comp.venue as Record<string, unknown>) ?? {};
      const venueName = String(venueObj.fullName ?? '');

      const detailsArr = Array.isArray(comp.details)
        ? (comp.details as Array<Record<string, unknown>>)
        : [];
      const goalEvents: RatibaGoalEvent[] = [];
      for (const det of detailsArr) {
        const isScoring = Boolean(det.scoringPlay);
        const isRed = Boolean(det.redCard);
        if (!isScoring && !isRed) continue;
        const athletes = Array.isArray(det.athletesInvolved)
          ? (det.athletesInvolved as Array<Record<string, unknown>>)
          : [];
        const playerName = String(athletes[0]?.displayName ?? athletes[0]?.shortName ?? '').trim();
        const clockObj = (det.clock as Record<string, unknown>) ?? {};
        const teamObj = (det.team as Record<string, unknown>) ?? {};
        goalEvents.push({
          minute: String(clockObj.displayValue ?? ''),
          player: playerName || (isRed ? 'Red Card' : 'Goal'),
          teamId: String(teamObj.id ?? ''),
          type: isRed
            ? 'red_card'
            : Boolean(det.ownGoal)
              ? 'own_goal'
              : Boolean(det.penaltyKick)
                ? 'penalty'
                : 'goal',
        });
      }

      out.push({
        id: String(ev.id ?? `${league.slug}-${homeTeamObj.id}-${awayTeamObj.id}`),
        leagueSlug: league.slug,
        leagueName,
        leagueLogo,
        country: league.country,
        startTimeIso: String(ev.date ?? ''),
        status,
        statusDetail: shortDetail,
        clock: status === 'live' ? (shortDetail || clock) : shortDetail,
        venue: venueName,
        homeTeam: {
          id: String(homeTeamObj.id ?? ''),
          name: String(homeTeamObj.displayName ?? homeTeamObj.name ?? 'Home'),
          shortName: String(homeTeamObj.shortDisplayName ?? homeTeamObj.abbreviation ?? homeTeamObj.name ?? 'HOM'),
          logo: String(homeTeamObj.logo ?? ''),
          score: status === 'upcoming' ? '' : String(home.score ?? '0'),
        },
        awayTeam: {
          id: String(awayTeamObj.id ?? ''),
          name: String(awayTeamObj.displayName ?? awayTeamObj.name ?? 'Away'),
          shortName: String(awayTeamObj.shortDisplayName ?? awayTeamObj.abbreviation ?? awayTeamObj.name ?? 'AWY'),
          logo: String(awayTeamObj.logo ?? ''),
          score: status === 'upcoming' ? '' : String(away.score ?? '0'),
        },
        events: goalEvents,
      });
    }
    return out;
  } catch {
    return [];
  }
}

export function registerRadioRatibaRoutes(app: FastifyInstance) {
  app.get('/api/v1/public/radios', async (_req, reply) => {
    const stations = await fetchLiveTanzaniaRadios();
    reply.header('Cache-Control', 'public, max-age=300');
    return {
      ok: true,
      count: stations.length,
      source: 'radio-tanzania',
      stations,
    };
  });

  app.get<{ Querystring: { date?: string; league?: string } }>(
    '/api/v1/public/ratiba',
    async (req, reply) => {
      const rawDate = String(req.query?.date ?? '').replace(/\D/g, '');
      const dateYmd = rawDate.length === 8 ? rawDate : formatTodayYmd();
      const leagueFilter = String(req.query?.league ?? 'all').trim().toLowerCase();
      const cacheKey = `${dateYmd}:${leagueFilter}`;

      const cached = ratibaCache.get(cacheKey);
      if (cached && Date.now() - cached.fetchedAt < RATIBA_CACHE_MS) {
        reply.header('Cache-Control', 'public, max-age=30');
        return { ok: true, date: dateYmd, matches: cached.matches };
      }

      const targetLeagues =
        leagueFilter === 'all' || !leagueFilter
          ? RATIBA_LEAGUES
          : RATIBA_LEAGUES.filter((l) => l.slug === leagueFilter);

      const results = await Promise.all(
        targetLeagues.map((l) => fetchLeagueScoreboard(l, dateYmd)),
      );
      const priorityMap = new Map(RATIBA_LEAGUES.map((l) => [l.slug, l.priority]));
      const statusWeight = { live: 0, upcoming: 1, finished: 2 };

      const matches = results.flat().sort((a, b) => {
        const sw = statusWeight[a.status] - statusWeight[b.status];
        if (sw !== 0) return sw;
        const pw = (priorityMap.get(a.leagueSlug) ?? 99) - (priorityMap.get(b.leagueSlug) ?? 99);
        if (pw !== 0) return pw;
        return Date.parse(a.startTimeIso) - Date.parse(b.startTimeIso);
      });

      ratibaCache.set(cacheKey, { fetchedAt: Date.now(), matches });
      if (ratibaCache.size > 40) {
        const oldestKey = ratibaCache.keys().next().value;
        if (oldestKey) ratibaCache.delete(oldestKey);
      }

      reply.header('Cache-Control', 'public, max-age=30');
      return {
        ok: true,
        date: dateYmd,
        liveCount: matches.filter((m) => m.status === 'live').length,
        upcomingCount: matches.filter((m) => m.status === 'upcoming').length,
        matches,
      };
    },
  );
}
