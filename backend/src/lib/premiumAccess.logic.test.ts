/**
 * Regression checks for premium duration / plan resolution helpers.
 * Run: npx tsx src/lib/premiumAccess.logic.test.ts
 */
import assert from 'node:assert/strict';
import { normalizeAllPremiumWindows, normalizeUserPremiumWindows } from './premiumAccess.js';
import { readOfferOverrideFromMeta } from './premiumPayment.js';
import { durationToPgInterval, normalizeDurationUnit } from '../routes/offers.js';

/** Mirrors resolvePlanKeyByAmount exact-then-near logic without a live DB. */
function resolvePlanKeyByAmountLogic(
  amount: number,
  plans: { plan_key: string; price: number; enabled: boolean }[],
): string | null {
  const amt = Math.round(Number(amount));
  if (!(amt > 0)) return null;
  const exact = plans
    .filter((p) => Math.round(p.price) === amt)
    .sort((a, b) => Number(b.enabled) - Number(a.enabled) || a.plan_key.localeCompare(b.plan_key));
  if (exact[0]) return exact[0].plan_key;
  const near = plans
    .filter((p) => Math.abs(Math.round(p.price) - amt) <= 100)
    .sort(
      (a, b) =>
        Math.abs(Math.round(a.price) - amt) - Math.abs(Math.round(b.price) - amt) ||
        Number(b.enabled) - Number(a.enabled) ||
        a.price - b.price,
    );
  return near[0]?.plan_key ?? null;
}

/** Mirrors PREMIUM_ACTIVE_SQL semantics. */
function isPremiumActive(row: {
  subscription: string;
  premium_until: Date | null;
  admin_access_until: Date | null;
  now?: Date;
}): boolean {
  const now = row.now ?? new Date();
  if (row.premium_until && row.premium_until.getTime() > now.getTime()) return true;
  if (row.admin_access_until && row.admin_access_until.getTime() > now.getTime()) return true;
  return false;
}

const plans = [
  { plan_key: 'weekly', price: 12000, enabled: true },
  { plan_key: 'gold', price: 25000, enabled: true },
  { plan_key: 'platinum', price: 85000, enabled: true },
];

assert.equal(resolvePlanKeyByAmountLogic(85000, plans), 'platinum');
assert.equal(resolvePlanKeyByAmountLogic(25000, plans), 'gold');
assert.equal(resolvePlanKeyByAmountLogic(12000, plans), 'weekly');
// Must NOT nearest-neighbor platinum → gold
assert.equal(resolvePlanKeyByAmountLogic(50000, plans), null);
assert.equal(resolvePlanKeyByAmountLogic(25050, plans), 'gold'); // within ±100

const now = new Date('2026-08-10T12:00:00Z');
assert.equal(
  isPremiumActive({
    subscription: 'premium',
    premium_until: null,
    admin_access_until: null,
    now,
  }),
  false,
  'null premium_until must NOT count as forever',
);
assert.equal(
  isPremiumActive({
    subscription: 'premium',
    premium_until: new Date('2026-07-01T00:00:00Z'),
    admin_access_until: null,
    now,
  }),
  false,
  'expired premium_until is inactive',
);
assert.equal(
  isPremiumActive({
    subscription: 'free',
    premium_until: new Date('2026-09-01T00:00:00Z'),
    admin_access_until: null,
    now,
  }),
  true,
  'future premium_until is active even if flag already free',
);
assert.equal(
  isPremiumActive({
    subscription: 'free',
    premium_until: null,
    admin_access_until: new Date('2026-08-11T00:00:00Z'),
    now,
  }),
  true,
  'admin grant alone is enough',
);

/** Mirrors shouldReapplyCompletedPayment — do not resurrect legitimate expiries. */
function shouldReapplyCompletedPayment(
  premiumUntil: Date | null,
  paymentCompletedAt: Date | null,
  now: Date = new Date(),
): boolean {
  if (premiumUntil == null) return true;
  if (premiumUntil.getTime() > now.getTime()) return false;
  if (!paymentCompletedAt) return false;
  return paymentCompletedAt.getTime() >= premiumUntil.getTime();
}

const paidAt = new Date('2026-07-01T12:00:00Z');
const untilAfterGrant = new Date('2026-07-31T12:00:00Z');
assert.equal(
  shouldReapplyCompletedPayment(untilAfterGrant, paidAt, new Date('2026-08-10T12:00:00Z')),
  false,
  'legitimately expired payment must not re-apply',
);
assert.equal(
  shouldReapplyCompletedPayment(null, paidAt, now),
  true,
  'null premium_until must re-apply',
);
assert.equal(
  shouldReapplyCompletedPayment(new Date('2026-06-01T00:00:00Z'), new Date('2026-08-01T00:00:00Z'), now),
  true,
  'stale until before payment completed_at must re-apply',
);

// Offer duration parsing & interval conversion — must grant exact offered duration, never 30 days.
assert.equal(durationToPgInterval(2, 'days'), '2 days');
assert.equal(durationToPgInterval(6, 'hours'), '6 hours');
assert.equal(durationToPgInterval(1, 'weeks'), '7 days');
assert.equal(durationToPgInterval(2, 'weeks'), '14 days');
assert.equal(normalizeDurationUnit('siku'), 'days');
assert.equal(normalizeDurationUnit('masaa'), 'hours');
assert.equal(normalizeDurationUnit('wiki'), 'weeks');

assert.deepEqual(
  readOfferOverrideFromMeta({
    offer_id: 'OFR-2DAY',
    offer_duration_value: 2,
    offer_duration_unit: 'days',
  }),
  { offerId: 'OFR-2DAY', durationOverride: { value: 2, unit: 'days' } },
);
assert.deepEqual(
  readOfferOverrideFromMeta({
    offer_id: 'OFR-6HR',
    offer_duration_value: 6,
    offer_duration_unit: 'hours',
  }),
  { offerId: 'OFR-6HR', durationOverride: { value: 6, unit: 'hours' } },
);
assert.deepEqual(
  readOfferOverrideFromMeta({ offer_id: 'OFR-ONLY-ID' }),
  { offerId: 'OFR-ONLY-ID' },
);

// Regression check: legacy premium_until normalization MUST exclude rows with admin_access_until
// so a 2-day free offer / admin grant is never turned into a 30-day premium_until.
const capturedSql: string[] = [];
const fakePool = {
  async query(sql: string) {
    capturedSql.push(sql);
    return { rowCount: 0, rows: [] };
  },
} as unknown as Parameters<typeof normalizeUserPremiumWindows>[0];

await normalizeUserPremiumWindows(fakePool, 'USR-TEST');
await normalizeAllPremiumWindows(fakePool);

const materializeQueries = capturedSql.filter((q) => q.includes('SET premium_until ='));
assert.equal(materializeQueries.length, 2, 'expected both single-user and batch normalize queries');
for (const q of materializeQueries) {
  assert.match(
    q,
    /admin_access_until\s+IS\s+NULL/i,
    'legacy premium_until repair must skip rows with admin_access_until',
  );
}

console.log('premiumAccess.logic.test.ts: all assertions passed');
