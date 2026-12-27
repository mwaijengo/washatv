import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { nanoid } from 'nanoid';
import type { DbPool } from '../db/pool.js';
import {
  checkDeviceOfferEligibility,
  evaluateOfferAudience,
  type OfferAudienceRow,
} from '../lib/offerEligibility.js';
import { normalizeUserPremiumWindows } from '../lib/premiumAccess.js';
import type { SseHub } from '../lib/sseHub.js';
import { bumpConfigVersion } from '../lib/version.js';

type AdminPre = (req: FastifyRequest, reply: FastifyReply) => Promise<unknown>;

export type OfferType = 'free_access' | 'price_discount';
export type OfferDurationUnit = 'hours' | 'days' | 'weeks';

export interface OfferRow {
  id: string;
  title: string;
  description: string;
  offer_type: OfferType;
  plan_key: string | null;
  original_price: number;
  offer_price: number;
  duration_value: number;
  duration_unit: OfferDurationUnit;
  max_claims: number;
  claimed_count: number;
  expires_at: string;
  published: boolean;
  created_at: string;
  updated_at: string;
}

const VALID_OFFER_TYPES = new Set<OfferType>(['free_access', 'price_discount']);
const VALID_DURATION_UNITS = new Set<OfferDurationUnit>(['hours', 'days', 'weeks']);

export function normalizeDurationUnit(raw: unknown): OfferDurationUnit {
  const s = String(raw ?? 'days').trim().toLowerCase();
  if (s === 'hour' || s === 'hours' || s === 'masaa' || s === 'saa') return 'hours';
  if (s === 'week' || s === 'weeks' || s === 'wiki') return 'weeks';
  return 'days';
}

export function normalizeOfferType(raw: unknown): OfferType {
  const s = String(raw ?? 'free_access').trim().toLowerCase();
  if (s === 'price_discount' || s === 'discount' || s === 'punguzo') return 'price_discount';
  return 'free_access';
}

export function durationToPgInterval(value: number, unit: OfferDurationUnit): string {
  const safeVal = Math.max(1, Math.min(3650, Math.trunc(value)));
  if (unit === 'hours') return `${safeVal} hours`;
  if (unit === 'weeks') return `${safeVal * 7} days`;
  return `${safeVal} days`;
}

function serializeOffer(row: Record<string, unknown>) {
  const maxClaims = Number(row.max_claims ?? 0);
  const claimedCount = Number(row.claimed_count ?? 0);
  const expiresAt = row.expires_at ? new Date(String(row.expires_at)).toISOString() : null;
  const expiresAtMs = expiresAt ? Date.parse(expiresAt) : 0;
  const remainingClaims = maxClaims > 0 ? Math.max(0, maxClaims - claimedCount) : null;
  const isExpired = expiresAtMs > 0 && expiresAtMs <= Date.now();
  const isExhausted = maxClaims > 0 && claimedCount >= maxClaims;
  const originalPrice = Number(row.original_price ?? 0);
  const offerPrice = Number(row.offer_price ?? 0);
  const discountPercent =
    row.offer_type === 'price_discount' && originalPrice > 0 && offerPrice < originalPrice
      ? Math.round(((originalPrice - offerPrice) / originalPrice) * 100)
      : row.offer_type === 'free_access'
        ? 100
        : 0;

  return {
    id: String(row.id ?? ''),
    title: String(row.title ?? ''),
    description: String(row.description ?? ''),
    offer_type: String(row.offer_type ?? 'free_access'),
    plan_key: row.plan_key ? String(row.plan_key) : null,
    original_price: originalPrice,
    offer_price: offerPrice,
    discount_percent: discountPercent,
    duration_value: Number(row.duration_value ?? 1),
    duration_unit: String(row.duration_unit ?? 'days'),
    max_claims: maxClaims,
    claimed_count: claimedCount,
    remaining_claims: remainingClaims,
    expires_at: expiresAt,
    expires_at_ms: expiresAtMs,
    published: Boolean(row.published),
    is_expired: isExpired,
    is_exhausted: isExhausted,
    is_active: Boolean(row.published) && !isExpired && !isExhausted,
    audience: 'free_and_new',
    created_at: row.created_at ? new Date(String(row.created_at)).toISOString() : null,
    updated_at: row.updated_at ? new Date(String(row.updated_at)).toISOString() : null,
  };
}

export async function validateActiveOfferForCheckout(
  pool: DbPool,
  offerId: string,
  deviceId: string,
): Promise<
  | {
      ok: true;
      offer: {
        id: string;
        title: string;
        offer_type: OfferType;
        plan_key: string | null;
        offer_price: number;
        duration_value: number;
        duration_unit: OfferDurationUnit;
      };
    }
  | { ok: false; status: number; error: string }
> {
  const id = offerId.trim();
  if (!id) return { ok: false, status: 400, error: 'offer_id is required' };
  const r = await pool.query(`SELECT * FROM offers WHERE id = $1 LIMIT 1`, [id]);
  if (!r.rowCount) return { ok: false, status: 404, error: 'Ofa haipatikani.' };
  const row = r.rows[0] as Record<string, unknown>;
  if (!row.published) return { ok: false, status: 400, error: 'Ofa hii haijachapishwa.' };
  const expiresMs = Date.parse(String(row.expires_at ?? ''));
  if (!Number.isFinite(expiresMs) || expiresMs <= Date.now()) {
    return { ok: false, status: 410, error: 'Muda wa ofa hii umekwisha.' };
  }
  const maxClaims = Number(row.max_claims ?? 0);
  const claimedCount = Number(row.claimed_count ?? 0);
  if (maxClaims > 0 && claimedCount >= maxClaims) {
    return { ok: false, status: 410, error: 'Nafasi za ofa hii zimejaa.' };
  }
  if (String(row.offer_type) !== 'price_discount') {
    return { ok: false, status: 400, error: 'Ofa hii ni ya bure — chukua moja kwa moja bila kulipa.' };
  }
  const offerPrice = Math.round(Number(row.offer_price ?? 0));
  if (offerPrice <= 0) {
    return { ok: false, status: 400, error: 'Bei ya ofa si sahihi.' };
  }
  if (deviceId.trim()) {
    const eligibility = await checkDeviceOfferEligibility(pool, deviceId);
    if (!eligibility.eligible) {
      return { ok: false, status: eligibility.status, error: eligibility.error };
    }
    const prev = await pool.query(
      `SELECT status FROM offer_claims WHERE offer_id = $1 AND device_id = $2 LIMIT 1`,
      [id, deviceId.trim()],
    );
    if (prev.rowCount && String((prev.rows[0] as { status: string }).status) !== 'pending') {
      return { ok: false, status: 409, error: 'Umeshatumia ofa hii tayari.' };
    }
  }
  return {
    ok: true,
    offer: {
      id: String(row.id),
      title: String(row.title),
      offer_type: 'price_discount',
      plan_key: row.plan_key ? String(row.plan_key) : null,
      offer_price: offerPrice,
      duration_value: Math.max(1, Number(row.duration_value ?? 1)),
      duration_unit: normalizeDurationUnit(row.duration_unit),
    },
  };
}

export function registerOfferRoutes(
  app: FastifyInstance,
  deps: { pool: DbPool; sse: SseHub; adminPre: AdminPre },
) {
  const { pool, sse, adminPre } = deps;

  async function notifyConfigChange() {
    try {
      const v = await bumpConfigVersion(pool);
      sse.notifyConfigVersion(v);
      return v;
    } catch {
      return null;
    }
  }

  // ── Public: active offers for viewer popup (free & new users only) ───────
  app.get<{ Querystring: { device_id?: string } }>(
    '/api/v1/public/offers/active',
    async (req, reply) => {
      const deviceId = String(req.query?.device_id ?? '').trim();
      reply.header('Cache-Control', 'private, no-store');

      const eligibility = await checkDeviceOfferEligibility(pool, deviceId);
      if (!eligibility.eligible) {
        return {
          ok: true,
          eligible: false,
          reason: eligibility.reason,
          offers: [],
          activeOffer: null,
        };
      }

      const r = await pool.query(
        `SELECT o.*
         FROM offers o
         WHERE o.published = true
           AND o.expires_at > now()
           AND (o.max_claims = 0 OR o.claimed_count < o.max_claims)
           AND (
             $1::text = ''
             OR NOT EXISTS (
               SELECT 1 FROM offer_claims c
               WHERE c.offer_id = o.id
                 AND c.device_id = $1
                 AND c.status IN ('claimed', 'paid')
             )
           )
         ORDER BY o.updated_at DESC, o.created_at DESC
         LIMIT 10`,
        [deviceId],
      );
      const offers = r.rows.map((row) => serializeOffer(row as Record<string, unknown>));
      return {
        ok: true,
        eligible: true,
        audience: eligibility.audience,
        offers,
        activeOffer: offers.length > 0 ? offers[0] : null,
      };
    },
  );

  // ── Public: claim a free_access offer atomically ─────────────────────────
  app.post<{
    Params: { id: string };
    Body: { device_id?: string; user_name?: string };
  }>('/api/v1/public/offers/:id/claim', async (req, reply) => {
    const offerId = decodeURIComponent(req.params.id ?? '').trim();
    const deviceId = String(req.body?.device_id ?? '').trim();
    const userName = String(req.body?.user_name ?? '').trim();

    if (!offerId || !deviceId) {
      return reply.code(400).send({ error: 'offer_id na device_id zinahitajika.' });
    }

    // Normalize any legacy/expired premium window before taking the row lock.
    const preUser = await pool.query(
      `SELECT id FROM users WHERE device_id = $1 LIMIT 1`,
      [deviceId],
    );
    if (preUser.rowCount) {
      await normalizeUserPremiumWindows(pool, String((preUser.rows[0] as { id: string }).id));
    }

    const client = await pool.connect();
    try {
      await client.query('BEGIN');

      const existingUserRes = await client.query(
        `SELECT id, status, subscription, premium_until, admin_access_until
         FROM users
         WHERE device_id = $1
         FOR UPDATE`,
        [deviceId],
      );
      const existingUser = existingUserRes.rowCount
        ? (existingUserRes.rows[0] as OfferAudienceRow)
        : null;
      const eligibility = evaluateOfferAudience(existingUser);
      if (!eligibility.eligible) {
        await client.query('ROLLBACK');
        return reply.code(eligibility.status).send({
          error: eligibility.error,
          reason: eligibility.reason,
        });
      }

      const offerRes = await client.query(
        `SELECT * FROM offers WHERE id = $1 FOR UPDATE`,
        [offerId],
      );
      if (!offerRes.rowCount) {
        await client.query('ROLLBACK');
        return reply.code(404).send({ error: 'Ofa hii haipatikani.' });
      }
      const offer = offerRes.rows[0] as Record<string, unknown>;
      if (!offer.published) {
        await client.query('ROLLBACK');
        return reply.code(400).send({ error: 'Ofa hii haijachapishwa.' });
      }
      if (Date.parse(String(offer.expires_at)) <= Date.now()) {
        await client.query('ROLLBACK');
        return reply.code(410).send({ error: 'Muda wa ofa hii umekwisha.' });
      }
      const maxClaims = Number(offer.max_claims ?? 0);
      const claimedCount = Number(offer.claimed_count ?? 0);
      if (maxClaims > 0 && claimedCount >= maxClaims) {
        await client.query('ROLLBACK');
        return reply.code(410).send({ error: 'Samahani, nafasi zote za ofa hii zimejaa.' });
      }
      if (String(offer.offer_type) !== 'free_access') {
        await client.query('ROLLBACK');
        return reply.code(400).send({ error: 'Ofa hii ya punguzo inahitaji kukamilisha malipo.' });
      }

      const existingClaim = await client.query(
        `SELECT id, granted_until FROM offer_claims WHERE offer_id = $1 AND device_id = $2 LIMIT 1`,
        [offerId, deviceId],
      );
      if (existingClaim.rowCount) {
        await client.query('ROLLBACK');
        return reply.code(409).send({ error: 'Umeshapokea ofa hii tayari.' });
      }

      const generic = new Set(['', 'viewer', 'free user', 'freeuser', 'mtumiaji']);
      const safeName = generic.has(userName.toLowerCase()) ? '' : userName;

      const userUpsert = await client.query(
        `INSERT INTO users (id, name, phone, device_id, status, subscription, created_at)
         VALUES ($1, $2, 'N/A', $3, 'active', 'free', now())
         ON CONFLICT (device_id) DO UPDATE SET
           name = CASE
             WHEN EXCLUDED.name <> '' AND LOWER(TRIM(EXCLUDED.name)) NOT IN ('viewer', 'free user', 'freeuser', 'mtumiaji')
             THEN EXCLUDED.name
             ELSE users.name
           END,
           last_seen_at = now()
         RETURNING id`,
        [`USR-${nanoid(10)}`, safeName || 'Viewer', deviceId],
      );
      const userId = String((userUpsert.rows[0] as { id: string }).id);

      const durationValue = Math.max(1, Number(offer.duration_value ?? 1));
      const durationUnit = normalizeDurationUnit(offer.duration_unit);
      const intervalStr = durationToPgInterval(durationValue, durationUnit);

      // Extend active premium/admin window if already active, otherwise start from now().
      // Update only admin_access_until (matching /admin/users/:id/grant-access) so we never
      // leave subscription='premium' with NULL premium_until.
      const granted = await client.query(
        `UPDATE users SET
           admin_access_until = GREATEST(
             COALESCE(admin_access_until, now()),
             COALESCE(premium_until, now()),
             now()
           ) + $2::interval
         WHERE id = $1
         RETURNING admin_access_until`,
        [userId, intervalStr],
      );
      const grantedUntil = (granted.rows[0] as { admin_access_until: Date }).admin_access_until;

      await client.query(
        `INSERT INTO offer_claims (id, offer_id, user_id, device_id, status, granted_until, claimed_at)
         VALUES ($1, $2, $3, $4, 'claimed', $5, now())`,
        [`CLM-${nanoid(10)}`, offerId, userId, deviceId, grantedUntil],
      );

      const updatedOfferRes = await client.query(
        `UPDATE offers
         SET claimed_count = claimed_count + 1, updated_at = now()
         WHERE id = $1
         RETURNING *`,
        [offerId],
      );

      await client.query('COMMIT');
      await notifyConfigChange();

      const untilMs = new Date(grantedUntil).getTime();
      return {
        ok: true,
        message: 'Hongera! Ofa imewashwa — channel zote zimefunguliwa!',
        premium_until: new Date(grantedUntil).toISOString(),
        premiumUntilMs: untilMs,
        offer: serializeOffer(updatedOfferRes.rows[0] as Record<string, unknown>),
      };
    } catch (e) {
      await client.query('ROLLBACK');
      req.log.error(e, 'offer claim failed');
      return reply.code(500).send({ error: 'Imeshindikana kuwasha ofa. Jaribu tena.' });
    } finally {
      client.release();
    }
  });

  // ── Admin: list all offers ───────────────────────────────────────────────
  app.get('/api/v1/admin/offers', { preHandler: adminPre }, async () => {
    const r = await pool.query(
      `SELECT * FROM offers ORDER BY published DESC, created_at DESC LIMIT 100`,
    );
    const offers = r.rows.map((row) => serializeOffer(row as Record<string, unknown>));
    return { ok: true, offers };
  });

  // ── Admin: create offer ──────────────────────────────────────────────────
  app.post<{ Body: Record<string, unknown> }>(
    '/api/v1/admin/offers',
    { preHandler: adminPre },
    async (req, reply) => {
      const b = req.body ?? {};
      const title = String(b.title ?? '').trim();
      const description = String(b.description ?? '').trim();
      const offerType = normalizeOfferType(b.offer_type);
      const durationUnit = normalizeDurationUnit(b.duration_unit);
      const durationValue = Math.trunc(Number(b.duration_value ?? 0));
      const maxClaims = Math.trunc(Number(b.max_claims ?? 100));
      const published = Boolean(b.published);
      const planKeyRaw = String(b.plan_key ?? '').trim();
      const planKey = planKeyRaw || null;

      if (!title) return reply.code(400).send({ error: 'Andika kichwa cha ofa.' });
      if (!VALID_OFFER_TYPES.has(offerType)) {
        return reply.code(400).send({ error: 'Aina ya ofa si sahihi.' });
      }
      if (!VALID_DURATION_UNITS.has(durationUnit)) {
        return reply.code(400).send({ error: 'Kipimo cha muda si sahihi (masaa, siku, au wiki).' });
      }
      if (!Number.isFinite(durationValue) || durationValue <= 0 || durationValue > 3650) {
        return reply.code(400).send({ error: 'Weka thamani sahihi ya muda wa ofa (angalau 1).' });
      }
      if (!Number.isFinite(maxClaims) || maxClaims < 0) {
        return reply.code(400).send({ error: 'Idadi ya nafasi si sahihi.' });
      }

      const originalPrice =
        offerType === 'price_discount' ? Math.max(0, Number(b.original_price ?? 0)) : 0;
      const offerPrice =
        offerType === 'price_discount' ? Math.max(0, Number(b.offer_price ?? 0)) : 0;

      if (offerType === 'price_discount' && offerPrice <= 0) {
        return reply.code(400).send({ error: 'Weka bei ya ofa (kubwa kuliko 0 TZS).' });
      }

      const expiresAtRaw = String(b.expires_at ?? '').trim();
      const expiresDate = expiresAtRaw ? new Date(expiresAtRaw) : null;
      if (!expiresDate || Number.isNaN(expiresDate.getTime())) {
        return reply.code(400).send({ error: 'Weka tarehe na muda wa kuisha ofa.' });
      }

      const id = `OFR-${nanoid(10)}`;
      const inserted = await pool.query(
        `INSERT INTO offers (
           id, title, description, offer_type, plan_key,
           original_price, offer_price, duration_value, duration_unit,
           max_claims, claimed_count, expires_at, published, created_at, updated_at
         ) VALUES (
           $1, $2, $3, $4, $5,
           $6, $7, $8, $9,
           $10, 0, $11, $12, now(), now()
         )
         RETURNING *`,
        [
          id,
          title.slice(0, 140),
          description.slice(0, 400),
          offerType,
          planKey,
          originalPrice,
          offerPrice,
          durationValue,
          durationUnit,
          maxClaims,
          expiresDate.toISOString(),
          published,
        ],
      );

      await pool
        .query(
          `INSERT INTO admin_logs (id, admin_name, action, details, created_at)
           VALUES ($1, 'Admin', 'create_offer', $2, now())`,
          [`LOG-${nanoid(10)}`, `${title} (${offerType}, ${durationValue} ${durationUnit}, published=${published})`],
        )
        .catch(() => {});

      const version = await notifyConfigChange();
      return reply.code(201).send({
        ok: true,
        version,
        offer: serializeOffer(inserted.rows[0] as Record<string, unknown>),
      });
    },
  );

  // ── Admin: update / publish / unpublish offer ────────────────────────────
  app.patch<{ Params: { id: string }; Body: Record<string, unknown> }>(
    '/api/v1/admin/offers/:id',
    { preHandler: adminPre },
    async (req, reply) => {
      const id = decodeURIComponent(req.params.id ?? '').trim();
      const b = req.body ?? {};
      const existing = await pool.query(`SELECT * FROM offers WHERE id = $1 LIMIT 1`, [id]);
      if (!existing.rowCount) return reply.code(404).send({ error: 'Ofa haipatikani.' });
      const cur = existing.rows[0] as Record<string, unknown>;

      const title = b.title !== undefined ? String(b.title).trim() : String(cur.title);
      const description =
        b.description !== undefined ? String(b.description).trim() : String(cur.description ?? '');
      const offerType =
        b.offer_type !== undefined ? normalizeOfferType(b.offer_type) : normalizeOfferType(cur.offer_type);
      const planKey =
        b.plan_key !== undefined
          ? (String(b.plan_key ?? '').trim() || null)
          : (cur.plan_key ? String(cur.plan_key) : null);
      const originalPrice =
        offerType === 'price_discount'
          ? (b.original_price !== undefined ? Math.max(0, Number(b.original_price)) : Number(cur.original_price ?? 0))
          : 0;
      const offerPrice =
        offerType === 'price_discount'
          ? (b.offer_price !== undefined ? Math.max(0, Number(b.offer_price)) : Number(cur.offer_price ?? 0))
          : 0;
      const durationValue =
        b.duration_value !== undefined
          ? Math.max(1, Math.trunc(Number(b.duration_value)))
          : Number(cur.duration_value ?? 1);
      const durationUnit =
        b.duration_unit !== undefined
          ? normalizeDurationUnit(b.duration_unit)
          : normalizeDurationUnit(cur.duration_unit);
      const maxClaims =
        b.max_claims !== undefined
          ? Math.max(0, Math.trunc(Number(b.max_claims)))
          : Number(cur.max_claims ?? 100);
      const published = b.published !== undefined ? Boolean(b.published) : Boolean(cur.published);
      const expiresAt =
        b.expires_at !== undefined
          ? new Date(String(b.expires_at)).toISOString()
          : new Date(String(cur.expires_at)).toISOString();

      if (!title) return reply.code(400).send({ error: 'Kichwa cha ofa kinahitajika.' });
      if (offerType === 'price_discount' && offerPrice <= 0) {
        return reply.code(400).send({ error: 'Bei ya ofa lazima izidi 0 TZS.' });
      }

      const updated = await pool.query(
        `UPDATE offers SET
           title = $2,
           description = $3,
           offer_type = $4,
           plan_key = $5,
           original_price = $6,
           offer_price = $7,
           duration_value = $8,
           duration_unit = $9,
           max_claims = $10,
           expires_at = $11,
           published = $12,
           updated_at = now()
         WHERE id = $1
         RETURNING *`,
        [
          id,
          title.slice(0, 140),
          description.slice(0, 400),
          offerType,
          planKey,
          originalPrice,
          offerPrice,
          durationValue,
          durationUnit,
          maxClaims,
          expiresAt,
          published,
        ],
      );

      const version = await notifyConfigChange();
      return {
        ok: true,
        version,
        offer: serializeOffer(updated.rows[0] as Record<string, unknown>),
      };
    },
  );

  // ── Admin: delete offer ──────────────────────────────────────────────────
  app.delete<{ Params: { id: string } }>(
    '/api/v1/admin/offers/:id',
    { preHandler: adminPre },
    async (req, reply) => {
      const id = decodeURIComponent(req.params.id ?? '').trim();
      const del = await pool.query(`DELETE FROM offers WHERE id = $1 RETURNING title`, [id]);
      if (!del.rowCount) return reply.code(404).send({ error: 'Ofa haipatikani.' });
      const version = await notifyConfigChange();
      return { ok: true, version, deleted: true };
    },
  );

  // ── Admin: list claims for an offer ──────────────────────────────────────
  app.get<{ Params: { id: string } }>(
    '/api/v1/admin/offers/:id/claims',
    { preHandler: adminPre },
    async (req) => {
      const id = decodeURIComponent(req.params.id ?? '').trim();
      const r = await pool.query(
        `SELECT c.id, c.offer_id, c.device_id, c.status, c.order_id, c.granted_until, c.claimed_at,
                COALESCE(u.name, 'Viewer') AS user_name, COALESCE(u.phone, '') AS phone
         FROM offer_claims c
         LEFT JOIN users u ON u.id = c.user_id OR u.device_id = c.device_id
         WHERE c.offer_id = $1
         ORDER BY c.claimed_at DESC
         LIMIT 200`,
        [id],
      );
      return { ok: true, claims: r.rows };
    },
  );
}
