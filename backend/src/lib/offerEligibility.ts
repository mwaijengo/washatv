import type { DbPool } from '../db/pool.js';
import { normalizeUserPremiumWindows } from './premiumAccess.js';

export type OfferAudienceRow = {
  id?: string;
  status?: string | null;
  subscription?: string | null;
  premium_until: Date | string | null;
  admin_access_until: Date | string | null;
};

export type OfferEligibilityResult =
  | {
      eligible: true;
      audience: 'new_user' | 'free_user';
    }
  | {
      eligible: false;
      reason: 'premium_user' | 'device_blocked';
      status: 403;
      error: string;
    };

export const PREMIUM_OFFER_BLOCK_MESSAGE =
  'Ofa hii ni kwa watumiaji wapya na wa bure pekee. Tayari una kifurushi cha Premium.';

export const BLOCKED_DEVICE_OFFER_MESSAGE = 'Akaunti hii imezuiwa.';

function toTimestampMs(val: Date | string | null | undefined): number {
  if (!val) return 0;
  const ms = val instanceof Date ? val.getTime() : Date.parse(String(val));
  return Number.isFinite(ms) ? ms : 0;
}

/** True when the user currently has an active paid or admin/offer premium window. */
export function hasActivePremiumWindow(
  row: Pick<OfferAudienceRow, 'premium_until' | 'admin_access_until'> | null | undefined,
  nowMs: number = Date.now(),
): boolean {
  if (!row) return false;
  return toTimestampMs(row.premium_until) > nowMs || toTimestampMs(row.admin_access_until) > nowMs;
}

/**
 * Pure audience check:
 * - No user row yet => new user (eligible)
 * - Suspended user => blocked
 * - Active premium_until or admin_access_until => premium user (ineligible)
 * - Otherwise => free / expired user (eligible)
 */
export function evaluateOfferAudience(
  row: OfferAudienceRow | null | undefined,
  nowMs: number = Date.now(),
): OfferEligibilityResult {
  if (!row) {
    return { eligible: true, audience: 'new_user' };
  }
  if (String(row.status ?? '').trim().toLowerCase() === 'suspended') {
    return {
      eligible: false,
      reason: 'device_blocked',
      status: 403,
      error: BLOCKED_DEVICE_OFFER_MESSAGE,
    };
  }
  if (hasActivePremiumWindow(row, nowMs)) {
    return {
      eligible: false,
      reason: 'premium_user',
      status: 403,
      error: PREMIUM_OFFER_BLOCK_MESSAGE,
    };
  }
  return { eligible: true, audience: 'free_user' };
}

/**
 * Authoritative DB check for whether [deviceId] may view/claim/checkout promotional offers.
 * Normalizes legacy/expired premium windows first so newly expired users immediately qualify.
 */
export async function checkDeviceOfferEligibility(
  pool: DbPool,
  deviceId: string,
  nowMs: number = Date.now(),
): Promise<OfferEligibilityResult> {
  const id = deviceId.trim();
  if (!id) {
    return { eligible: true, audience: 'new_user' };
  }

  const r = await pool.query(
    `SELECT id, status, subscription, premium_until, admin_access_until
     FROM users
     WHERE device_id = $1
     LIMIT 1`,
    [id],
  );
  if (!r.rowCount) {
    return { eligible: true, audience: 'new_user' };
  }

  const row = r.rows[0] as {
    id: string;
    status: string | null;
    subscription: string | null;
    premium_until: Date | null;
    admin_access_until: Date | null;
  };

  if (String(row.status ?? '').trim().toLowerCase() === 'suspended') {
    return evaluateOfferAudience(row, nowMs);
  }

  const normalized = await normalizeUserPremiumWindows(pool, row.id);
  return evaluateOfferAudience(
    {
      id: row.id,
      status: row.status,
      subscription: normalized?.subscription ?? row.subscription,
      premium_until: normalized?.premium_until ?? row.premium_until,
      admin_access_until: normalized?.admin_access_until ?? row.admin_access_until,
    },
    nowMs,
  );
}
