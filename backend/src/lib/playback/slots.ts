import { createHmac } from 'node:crypto';
import type { DbPool } from '../../db/pool.js';

export type SlotKind = 'file' | 'dir';

export type PlaybackSlot = {
  id: string;
  kind: SlotKind;
  url: string;
  referer: string;
  origin: string;
};

/** Stable id for one upstream url. The phone URL stays under 80 characters. */
export function slotId(secret: string, kind: SlotKind, url: string, referer: string): string {
  return createHmac('sha256', secret).update(`${kind}\n${url}\n${referer}`).digest('base64url');
}

/**
 * Relative path Exo can append to the short BaseURL.
 * A long query stays on the server (file slot) so the phone request cannot 414.
 */
export function shortRelative(dirUrl: string, absolute: string): string | null {
  let dir: URL;
  let abs: URL;
  try {
    dir = new URL(dirUrl);
    abs = new URL(absolute);
  } catch {
    return null;
  }
  if (dir.origin !== abs.origin) return null;
  const prefix = dir.pathname.endsWith('/') ? dir.pathname : `${dir.pathname}/`;
  if (!abs.pathname.startsWith(prefix)) return null;
  const relPath = abs.pathname.slice(prefix.length);
  if (!relPath || relPath.split('/').some((part) => part === '..' || part === '.')) return null;
  if (abs.search.length > 80 || relPath.length > 240) return null;
  return `${relPath}${abs.search}`;
}

export function isPublicMediaUrl(url: string): boolean {
  try {
    const u = new URL(url);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return false;
    const host = u.hostname.toLowerCase();
    if (host === 'localhost' || host.endsWith('.local') || host === 'metadata.google.internal') return false;
    if (/^(127\.|10\.|192\.168\.|169\.254\.|0\.0\.0\.0)/.test(host)) return false;
    if (/^172\.(1[6-9]|2\d|3[0-1])\./.test(host)) return false;
    return true;
  } catch {
    return false;
  }
}

const SLOT_TTL_MS = 18 * 3600 * 1000;
const MEMORY_SLOT_LIMIT = 20_000;
const CLEANUP_EVERY_MS = 10 * 60 * 1000;

/**
 * Slots already written to the database, kept in memory. A live playlist refresh lists the same
 * segments again every few seconds, and every segment request looks one up. Serving both from
 * memory keeps Postgres out of the hot path, so playlists and segments no longer wait on it.
 */
const known = new Map<string, { slot: PlaybackSlot; exp: number }>();
let lastCleanup = 0;

function remember(slot: PlaybackSlot) {
  if (known.size >= MEMORY_SLOT_LIMIT) {
    const now = Date.now();
    for (const [id, item] of known) if (item.exp <= now) known.delete(id);
    // Still full: drop the oldest entries (Map keeps insertion order).
    for (const id of known.keys()) {
      if (known.size < MEMORY_SLOT_LIMIT * 0.9) break;
      known.delete(id);
    }
  }
  known.delete(slot.id);
  known.set(slot.id, { slot, exp: Date.now() + SLOT_TTL_MS });
}

function sameSlot(a: PlaybackSlot, b: PlaybackSlot): boolean {
  return a.url === b.url && a.referer === b.referer && a.origin === b.origin && a.kind === b.kind;
}

export async function saveSlots(pool: DbPool, slots: PlaybackSlot[]): Promise<void> {
  const unique = [...new Map(slots.map((slot) => [slot.id, slot])).values()];
  if (!unique.length) return;
  // Only slots the database has not seen yet need a write. On a live playlist that is usually one segment.
  const fresh = unique.filter((slot) => {
    const hit = known.get(slot.id);
    return !hit || hit.exp <= Date.now() || !sameSlot(hit.slot, slot);
  });
  if (!fresh.length) return;
  // Populate memory immediately so concurrent segment requests never wait on Postgres.
  for (const slot of fresh) remember(slot);
  const now = Date.now();
  if (now - lastCleanup > CLEANUP_EVERY_MS) {
    lastCleanup = now;
    void pool.query(`DELETE FROM playback_slots WHERE expires_at < now()`).catch(() => undefined);
  }
  const chunkSize = 40;
  for (let i = 0; i < fresh.length; i += chunkSize) {
    const chunk = fresh.slice(i, i + chunkSize);
    const values: unknown[] = [];
    const rows = chunk.map((slot, index) => {
      const base = index * 5;
      values.push(slot.id, slot.kind, slot.url, slot.referer, slot.origin);
      return `($${base + 1}, $${base + 2}, $${base + 3}, $${base + 4}, $${base + 5}, now() + interval '18 hours')`;
    });
    await pool.query(
      `INSERT INTO playback_slots (id, kind, url, referer, origin, expires_at)
       VALUES ${rows.join(', ')}
       ON CONFLICT (id) DO UPDATE SET
         url = EXCLUDED.url,
         referer = EXCLUDED.referer,
         origin = EXCLUDED.origin,
         expires_at = EXCLUDED.expires_at`,
      values,
    );
  }
}

/**
 * Remember live HLS segment slots in memory immediately and persist to Postgres
 * in the background so playlist refreshes never block on DB latency.
 */
export function saveSlotsNonBlocking(pool: DbPool, slots: PlaybackSlot[], onError?: (err: unknown) => void): void {
  void saveSlots(pool, slots).catch((err) => {
    onError?.(err);
  });
}

export async function loadSlot(pool: DbPool, id: string): Promise<PlaybackSlot | null> {
  const hit = known.get(id);
  if (hit && hit.exp > Date.now()) return isPublicMediaUrl(hit.slot.url) ? hit.slot : null;
  const found = await pool.query(
    `SELECT id, kind, url, referer, origin
     FROM playback_slots
     WHERE id = $1 AND expires_at > now()`,
    [id],
  );
  if (!found.rowCount) return null;
  const row = found.rows[0] as PlaybackSlot;
  if ((row.kind !== 'file' && row.kind !== 'dir') || !isPublicMediaUrl(row.url)) return null;
  remember(row);
  return row;
}
