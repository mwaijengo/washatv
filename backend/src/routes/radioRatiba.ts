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
  region: 'tanzania' | 'caf' | 'europe';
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

// ── Ratiba (LiveScore primary + Tanzania NBC Premier League + CAF + Europe) ──

const LIVESCORE_IMG_BASE = 'https://lsm-static-prod.livescore.com/medium/';
const LIVESCORE_HEADERS = {
  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
  Accept: 'application/json',
};

interface ClassifiedStage {
  slug: string;
  leagueName: string;
  country: string;
  region: 'tanzania' | 'caf' | 'europe';
  priority: number;
}

function classifyLiveScoreStage(ccdRaw: string, snmRaw: string, cnmRaw: string): ClassifiedStage | null {
  const ccd = ccdRaw.toLowerCase().trim();
  const snm = snmRaw.trim();
  const sl = snm.toLowerCase();

  // 1. Tanzania (Ligi Kuu Tanzania Bara / NBC Premier League)
  if (ccd === 'tanzania') {
    return {
      slug: 'tza.1',
      leagueName: 'NBC Premier League (Tanzania)',
      country: 'Tanzania',
      region: 'tanzania',
      priority: 0,
    };
  }

  // 2. CAF (Champions League, Confederation Cup, AFCON, Qualifiers)
  if (ccd === 'africa' || sl.includes('caf ') || sl.includes('confederation cup') || sl.includes('africa cup')) {
    if (sl.includes('women')) return null;
    const isCl = sl.includes('champions');
    const isConfed = sl.includes('confederation');
    const isAfcon = sl.includes('africa cup') || sl.includes('afcon');
    return {
      slug: isCl ? 'caf.champions' : isConfed ? 'caf.confed' : isAfcon ? 'caf.nations' : 'caf.other',
      leagueName: snm.startsWith('CAF') || isAfcon ? snm : `CAF ${snm}`,
      country: 'Africa · CAF',
      region: 'caf',
      priority: isCl ? 1 : isConfed ? 2 : 3,
    };
  }

  // 3. UEFA European Club Competitions
  if (ccd === 'champions-league' || (ccd === 'europe' && sl.includes('champions league'))) {
    if (sl.includes('women') || sl.includes('youth')) return null;
    return { slug: 'uefa.champions', leagueName: 'UEFA Champions League', country: 'Europe', region: 'europe', priority: 4 };
  }
  if (ccd === 'europa-league' || (ccd === 'europe' && sl.includes('europa league'))) {
    return { slug: 'uefa.europa', leagueName: 'UEFA Europa League', country: 'Europe', region: 'europe', priority: 10 };
  }
  if (ccd === 'europa-conference-league' || (ccd === 'europe' && sl.includes('conference league'))) {
    return { slug: 'uefa.conf', leagueName: 'UEFA Conference League', country: 'Europe', region: 'europe', priority: 11 };
  }

  // 4. Top European Leagues & Cups
  if (ccd === 'england') {
    if (sl === 'premier league') {
      return { slug: 'eng.1', leagueName: 'Premier League', country: 'England', region: 'europe', priority: 5 };
    }
    if (sl === 'fa cup' || sl.startsWith('fa cup:')) {
      return { slug: 'eng.fa', leagueName: 'FA Cup', country: 'England', region: 'europe', priority: 12 };
    }
    if (sl === 'efl cup' || sl.includes('carabao')) {
      return { slug: 'eng.cup', leagueName: 'Carabao Cup', country: 'England', region: 'europe', priority: 13 };
    }
    if (sl === 'championship') {
      return { slug: 'eng.2', leagueName: 'Championship', country: 'England', region: 'europe', priority: 16 };
    }
    return null;
  }

  if (ccd === 'spain') {
    if (sl === 'laliga' || sl === 'la liga') {
      return { slug: 'esp.1', leagueName: 'LaLiga', country: 'Spain', region: 'europe', priority: 6 };
    }
    if (sl.includes('copa del rey')) {
      return { slug: 'esp.cup', leagueName: 'Copa del Rey', country: 'Spain', region: 'europe', priority: 14 };
    }
    return null;
  }

  if (ccd === 'italy') {
    if (sl === 'serie a') {
      return { slug: 'ita.1', leagueName: 'Serie A', country: 'Italy', region: 'europe', priority: 7 };
    }
    if (sl.includes('coppa italia')) {
      return { slug: 'ita.cup', leagueName: 'Coppa Italia', country: 'Italy', region: 'europe', priority: 15 };
    }
    return null;
  }

  if (ccd === 'germany') {
    if (sl === 'bundesliga') {
      return { slug: 'ger.1', leagueName: 'Bundesliga', country: 'Germany', region: 'europe', priority: 8 };
    }
    if (sl.includes('dfb pokal') || sl.includes('dfb-pokal')) {
      return { slug: 'ger.cup', leagueName: 'DFB-Pokal', country: 'Germany', region: 'europe', priority: 15 };
    }
    return null;
  }

  if (ccd === 'france') {
    if (sl === 'ligue 1') {
      return { slug: 'fra.1', leagueName: 'Ligue 1', country: 'France', region: 'europe', priority: 9 };
    }
    if (sl.includes('coupe de france')) {
      return { slug: 'fra.cup', leagueName: 'Coupe de France', country: 'France', region: 'europe', priority: 14 };
    }
    return null;
  }

  if (ccd === 'portugal' && (sl.includes('primeira') || sl === 'liga portugal')) {
    return { slug: 'por.1', leagueName: 'Liga Portugal', country: 'Portugal', region: 'europe', priority: 17 };
  }
  if (ccd === 'netherlands' && sl === 'eredivisie') {
    return { slug: 'ned.1', leagueName: 'Eredivisie', country: 'Netherlands', region: 'europe', priority: 18 };
  }
  if (ccd === 'turkey' && (sl.includes('super lig') || sl.includes('süper lig'))) {
    return { slug: 'tur.1', leagueName: 'Süper Lig', country: 'Turkey', region: 'europe', priority: 19 };
  }
  if (ccd === 'scotland' && sl === 'premiership') {
    return { slug: 'sco.1', leagueName: 'Scottish Premiership', country: 'Scotland', region: 'europe', priority: 20 };
  }

  void cnmRaw;
  return null;
}

function parseLiveScoreEsdToIso(esdRaw: unknown): string {
  const s = String(esdRaw ?? '').replace(/\D/g, '');
  if (s.length < 14) return '';
  // Esd from /3 endpoint is already in UTC+03:00 (East Africa Time)
  return `${s.slice(0, 4)}-${s.slice(4, 6)}-${s.slice(6, 8)}T${s.slice(8, 10)}:${s.slice(10, 12)}:${s.slice(12, 14)}+03:00`;
}

function parseLiveScoreStatus(epsRaw: unknown, eprRaw: unknown): 'live' | 'upcoming' | 'finished' {
  const eps = String(epsRaw ?? '').trim().toUpperCase();
  const epr = Number(eprRaw ?? 0);
  if (epr === 1) return 'live';
  if (epr === 2) return 'finished';
  if (eps === 'FT' || eps === 'AET' || eps === 'AP' || eps === 'AWD') return 'finished';
  if (
    eps === 'HT' ||
    eps === '1H' ||
    eps === '2H' ||
    eps === 'ET' ||
    eps === 'PEN' ||
    eps === 'LIVE' ||
    eps.includes("'")
  ) {
    return 'live';
  }
  return 'upcoming';
}

function mapLiveScoreEvent(ev: Record<string, unknown>, stage: ClassifiedStage, leagueBadge: string): RatibaMatch | null {
  const t1Arr = Array.isArray(ev.T1) ? (ev.T1 as Array<Record<string, unknown>>) : [];
  const t2Arr = Array.isArray(ev.T2) ? (ev.T2 as Array<Record<string, unknown>>) : [];
  const t1 = t1Arr[0];
  const t2 = t2Arr[0];
  if (!t1 || !t2) return null;

  const eps = String(ev.Eps ?? 'NS').trim();
  const status = parseLiveScoreStatus(eps, ev.Epr);
  const img1 = String(t1.Img ?? '').trim();
  const img2 = String(t2.Img ?? '').trim();

  return {
    id: String(ev.Eid ?? `${stage.slug}-${t1.ID}-${t2.ID}`),
    leagueSlug: stage.slug,
    leagueName: stage.leagueName,
    leagueLogo: leagueBadge,
    country: stage.country,
    region: stage.region,
    startTimeIso: parseLiveScoreEsdToIso(ev.Esd),
    status,
    statusDetail: eps,
    clock: status === 'live' ? eps : eps === 'NS' ? '' : eps,
    venue: '',
    homeTeam: {
      id: String(t1.ID ?? ''),
      name: String(t1.Nm ?? 'Home'),
      shortName: String(t1.Abr ?? t1.Nm ?? 'HOM'),
      logo: img1 ? (img1.startsWith('http') ? img1 : `${LIVESCORE_IMG_BASE}${img1}`) : '',
      score: status === 'upcoming' ? '' : String(ev.Tr1 ?? '0'),
    },
    awayTeam: {
      id: String(t2.ID ?? ''),
      name: String(t2.Nm ?? 'Away'),
      shortName: String(t2.Abr ?? t2.Nm ?? 'AWY'),
      logo: img2 ? (img2.startsWith('http') ? img2 : `${LIVESCORE_IMG_BASE}${img2}`) : '',
      score: status === 'upcoming' ? '' : String(ev.Tr2 ?? '0'),
    },
    events: [],
  };
}

function formatTodayYmd(): string {
  const eat = new Date(Date.now() + 3 * 3600_000);
  const y = eat.getUTCFullYear();
  const m = String(eat.getUTCMonth() + 1).padStart(2, '0');
  const d = String(eat.getUTCDate()).padStart(2, '0');
  return `${y}${m}${d}`;
}

const ratibaCache = new Map<string, { fetchedAt: number; matches: RatibaMatch[]; tanzaniaUpcoming: RatibaMatch[] }>();
let tanzaniaStageCache: { fetchedAt: number; matches: RatibaMatch[] } | null = null;
const RATIBA_CACHE_MS = 45_000;
const TZ_STAGE_CACHE_MS = 5 * 60_000;

async function fetchTanzaniaPremierLeagueSeason(): Promise<RatibaMatch[]> {
  if (tanzaniaStageCache && Date.now() - tanzaniaStageCache.fetchedAt < TZ_STAGE_CACHE_MS) {
    return tanzaniaStageCache.matches;
  }
  try {
    const res = await fetch(
      'https://prod-public-api.livescore.com/v1/api/app/stage/soccer/tanzania/premier-league/3?MD=1',
      { headers: LIVESCORE_HEADERS, signal: AbortSignal.timeout(9000) },
    );
    if (!res.ok) return [];
    const data = (await res.json()) as Record<string, unknown>;
    const stages = Array.isArray(data.Stages) ? (data.Stages as Array<Record<string, unknown>>) : [];
    const tzStage: ClassifiedStage = {
      slug: 'tza.1',
      leagueName: 'NBC Premier League (Tanzania)',
      country: 'Tanzania',
      region: 'tanzania',
      priority: 0,
    };
    const out: RatibaMatch[] = [];
    for (const st of stages) {
      const events = Array.isArray(st.Events) ? (st.Events as Array<Record<string, unknown>>) : [];
      for (const ev of events) {
        const mapped = mapLiveScoreEvent(ev, tzStage, '');
        if (mapped) out.push(mapped);
      }
    }
    if (out.length > 0) {
      tanzaniaStageCache = { fetchedAt: Date.now(), matches: out };
    }
    return out;
  } catch {
    return [];
  }
}

async function fetchLiveScoreDateMatches(dateYmd: string): Promise<Array<{ priority: number; match: RatibaMatch }>> {
  try {
    const res = await fetch(
      `https://prod-public-api.livescore.com/v1/api/app/date/soccer/${dateYmd}/3?MD=1`,
      { headers: LIVESCORE_HEADERS, signal: AbortSignal.timeout(9000) },
    );
    if (!res.ok) return [];
    const data = (await res.json()) as Record<string, unknown>;
    const stages = Array.isArray(data.Stages) ? (data.Stages as Array<Record<string, unknown>>) : [];
    const out: Array<{ priority: number; match: RatibaMatch }> = [];

    for (const st of stages) {
      const classified = classifyLiveScoreStage(
        String(st.Ccd ?? ''),
        String(st.Snm ?? ''),
        String(st.Cnm ?? ''),
      );
      if (!classified) continue;
      const badgeRaw = String(st.badgeUrl ?? '').trim();
      const leagueBadge = badgeRaw
        ? (badgeRaw.startsWith('http') ? badgeRaw : `https://static.livescore.com/i2/fh/${badgeRaw}`)
        : '';
      const events = Array.isArray(st.Events) ? (st.Events as Array<Record<string, unknown>>) : [];
      for (const ev of events) {
        const mapped = mapLiveScoreEvent(ev, classified, leagueBadge);
        if (mapped) {
          out.push({ priority: classified.priority, match: mapped });
        }
      }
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

  app.get<{ Querystring: { date?: string; league?: string; region?: string } }>(
    '/api/v1/public/ratiba',
    async (req, reply) => {
      const rawDate = String(req.query?.date ?? '').replace(/\D/g, '');
      const dateYmd = rawDate.length === 8 ? rawDate : formatTodayYmd();
      const regionFilter = String(req.query?.region ?? 'all').trim().toLowerCase();
      const leagueFilter = String(req.query?.league ?? 'all').trim().toLowerCase();

      let cached = ratibaCache.get(dateYmd);
      if (!cached || Date.now() - cached.fetchedAt >= RATIBA_CACHE_MS) {
        const [dateItems, tzAll] = await Promise.all([
          fetchLiveScoreDateMatches(dateYmd),
          fetchTanzaniaPremierLeagueSeason(),
        ]);

        const seenIds = new Set(dateItems.map((x) => x.match.id));
        const datePrefix = `${dateYmd.slice(0, 4)}-${dateYmd.slice(4, 6)}-${dateYmd.slice(6, 8)}`;

        // Merge any Tanzania NBC Premier League matches on this date
        for (const m of tzAll) {
          if (m.startTimeIso.startsWith(datePrefix) && !seenIds.has(m.id)) {
            dateItems.push({ priority: 0, match: m });
            seenIds.add(m.id);
          }
        }

        const statusWeight = { live: 0, upcoming: 1, finished: 2 };
        const sortedMatches = dateItems
          .sort((a, b) => {
            const sw = statusWeight[a.match.status] - statusWeight[b.match.status];
            if (sw !== 0) return sw;
            const pw = a.priority - b.priority;
            if (pw !== 0) return pw;
            return Date.parse(a.match.startTimeIso) - Date.parse(b.match.startTimeIso);
          })
          .map((x) => x.match);

        // Next upcoming Tanzania Premier League fixtures (even during a brief league break)
        const nowMs = Date.now() - 3 * 3600_000;
        const tanzaniaUpcoming = tzAll
          .filter((m) => m.status === 'live' || (m.status === 'upcoming' && Date.parse(m.startTimeIso) >= nowMs))
          .sort((a, b) => Date.parse(a.startTimeIso) - Date.parse(b.startTimeIso))
          .slice(0, 12);

        // Only cache non-empty results so transient upstream glitches recover immediately.
        if (sortedMatches.length > 0 || tanzaniaUpcoming.length > 0) {
          cached = { fetchedAt: Date.now(), matches: sortedMatches, tanzaniaUpcoming };
          ratibaCache.set(dateYmd, cached);
          if (ratibaCache.size > 30) {
            const oldestKey = ratibaCache.keys().next().value;
            if (oldestKey) ratibaCache.delete(oldestKey);
          }
        } else {
          cached = { fetchedAt: Date.now(), matches: [], tanzaniaUpcoming: [] };
        }
      }

      let matches = cached.matches;
      if (regionFilter && regionFilter !== 'all') {
        matches = matches.filter((m) => m.region === regionFilter);
      }
      if (leagueFilter && leagueFilter !== 'all') {
        matches = matches.filter((m) => m.leagueSlug === leagueFilter);
      }

      reply.header('Cache-Control', 'public, max-age=30');
      return {
        ok: true,
        date: dateYmd,
        liveCount: matches.filter((m) => m.status === 'live').length,
        upcomingCount: matches.filter((m) => m.status === 'upcoming').length,
        matches,
        tanzaniaUpcoming: cached.tanzaniaUpcoming,
      };
    },
  );
}
