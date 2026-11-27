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

export async function saveSlots(pool: DbPool, slots: PlaybackSlot[]): Promise<void> {
  const unique = [...new Map(slots.map((slot) => [slot.id, slot])).values()];
  if (!unique.length) return;
  await pool.query(`DELETE FROM playback_slots WHERE expires_at < now()`);
  const chunkSize = 40;
  for (let i = 0; i < unique.length; i += chunkSize) {
    const chunk = unique.slice(i, i + chunkSize);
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

export async function loadSlot(pool: DbPool, id: string): Promise<PlaybackSlot | null> {
  const found = await pool.query(
    `SELECT id, kind, url, referer, origin
     FROM playback_slots
     WHERE id = $1 AND expires_at > now()`,
    [id],
  );
  if (!found.rowCount) return null;
  const row = found.rows[0] as PlaybackSlot;
  if ((row.kind !== 'file' && row.kind !== 'dir') || !isPublicMediaUrl(row.url)) return null;
  return row;
}
