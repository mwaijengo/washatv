/**
 * Regression checks for offer audience eligibility (free & new users only; never active premium users).
 * Run: npx tsx src/lib/offerEligibility.test.ts
 */
import assert from 'node:assert/strict';
import type { DbPool } from '../db/pool.js';
import {
  checkDeviceOfferEligibility,
  evaluateOfferAudience,
  hasActivePremiumWindow,
  PREMIUM_OFFER_BLOCK_MESSAGE,
} from './offerEligibility.js';
import { validateActiveOfferForCheckout } from '../routes/offers.js';

const NOW = new Date('2026-12-28T00:00:00Z').getTime();
const FUTURE = new Date('2027-01-10T00:00:00Z');
const PAST = new Date('2026-12-20T00:00:00Z');

// ── Pure audience evaluation ────────────────────────────────────────────────
assert.equal(hasActivePremiumWindow(null, NOW), false);
assert.equal(hasActivePremiumWindow({ premium_until: null, admin_access_until: null }, NOW), false);
assert.equal(hasActivePremiumWindow({ premium_until: PAST, admin_access_until: PAST }, NOW), false);
assert.equal(hasActivePremiumWindow({ premium_until: FUTURE, admin_access_until: null }, NOW), true);
assert.equal(hasActivePremiumWindow({ premium_until: null, admin_access_until: FUTURE }, NOW), true);

assert.deepEqual(evaluateOfferAudience(null, NOW), {
  eligible: true,
  audience: 'new_user',
});

assert.deepEqual(
  evaluateOfferAudience(
    { status: 'active', subscription: 'free', premium_until: null, admin_access_until: null },
    NOW,
  ),
  { eligible: true, audience: 'free_user' },
);

assert.deepEqual(
  evaluateOfferAudience(
    { status: 'active', subscription: 'free', premium_until: PAST, admin_access_until: null },
    NOW,
  ),
  { eligible: true, audience: 'free_user' },
  'expired paid user should be eligible as a free user',
);

assert.deepEqual(
  evaluateOfferAudience(
    { status: 'active', subscription: 'free', premium_until: null, admin_access_until: PAST },
    NOW,
  ),
  { eligible: true, audience: 'free_user' },
  'expired admin/offer grant user should be eligible as a free user',
);

const paidPremium = evaluateOfferAudience(
  { status: 'active', subscription: 'premium', premium_until: FUTURE, admin_access_until: null },
  NOW,
);
assert.equal(paidPremium.eligible, false);
assert.equal(paidPremium.reason, 'premium_user');
assert.equal(paidPremium.status, 403);
assert.equal(paidPremium.error, PREMIUM_OFFER_BLOCK_MESSAGE);

const adminPremium = evaluateOfferAudience(
  { status: 'active', subscription: 'free', premium_until: null, admin_access_until: FUTURE },
  NOW,
);
assert.equal(adminPremium.eligible, false);
assert.equal(adminPremium.reason, 'premium_user');

const suspended = evaluateOfferAudience(
  { status: 'suspended', subscription: 'free', premium_until: null, admin_access_until: null },
  NOW,
);
assert.equal(suspended.eligible, false);
assert.equal(suspended.reason, 'device_blocked');

// ── DB eligibility + checkout validation with mock pool ─────────────────────
type MockUser = {
  id: string;
  status: string;
  subscription: string;
  premium_until: Date | null;
  admin_access_until: Date | null;
};

function makeMockPool(userByDevice: Record<string, MockUser | undefined>): DbPool {
  const activeOffer = {
    id: 'OFR-TEST1',
    title: 'Ofa ya Wiki',
    offer_type: 'price_discount',
    plan_key: 'weekly',
    offer_price: 5000,
    duration_value: 7,
    duration_unit: 'days',
    max_claims: 100,
    claimed_count: 5,
    published: true,
    expires_at: new Date(Date.now() + 86_400_000).toISOString(),
  };

  return {
    async query(sql: string, params: unknown[] = []) {
      const q = sql.trim();
      if (q.startsWith('SELECT * FROM offers WHERE id = $1')) {
        return params[0] === activeOffer.id
          ? { rowCount: 1, rows: [activeOffer] }
          : { rowCount: 0, rows: [] };
      }
      if (q.includes('FROM users') && q.includes('WHERE device_id = $1')) {
        const u = userByDevice[String(params[0] ?? '')];
        return u ? { rowCount: 1, rows: [u] } : { rowCount: 0, rows: [] };
      }
      if (q.startsWith('SELECT subscription, premium_until, admin_access_until FROM users WHERE id = $1')) {
        const u = Object.values(userByDevice).find((item) => item?.id === params[0]);
        return u ? { rowCount: 1, rows: [u] } : { rowCount: 0, rows: [] };
      }
      if (q.startsWith('UPDATE users')) {
        return { rowCount: 0, rows: [] };
      }
      if (q.includes('FROM offer_claims')) {
        return { rowCount: 0, rows: [] };
      }
      return { rowCount: 0, rows: [] };
    },
  } as unknown as DbPool;
}

const mockPool = makeMockPool({
  'DEV-FREE': {
    id: 'USR-FREE',
    status: 'active',
    subscription: 'free',
    premium_until: null,
    admin_access_until: null,
  },
  'DEV-EXPIRED': {
    id: 'USR-EXPIRED',
    status: 'active',
    subscription: 'free',
    premium_until: new Date(Date.now() - 3_600_000),
    admin_access_until: null,
  },
  'DEV-PREMIUM': {
    id: 'USR-PREMIUM',
    status: 'active',
    subscription: 'premium',
    premium_until: new Date(Date.now() + 86_400_000),
    admin_access_until: null,
  },
  'DEV-ADMIN-GRANT': {
    id: 'USR-GRANT',
    status: 'active',
    subscription: 'free',
    premium_until: null,
    admin_access_until: new Date(Date.now() + 86_400_000),
  },
});

assert.deepEqual(await checkDeviceOfferEligibility(mockPool, 'DEV-BRAND-NEW'), {
  eligible: true,
  audience: 'new_user',
});
assert.deepEqual(await checkDeviceOfferEligibility(mockPool, 'DEV-FREE'), {
  eligible: true,
  audience: 'free_user',
});
assert.deepEqual(await checkDeviceOfferEligibility(mockPool, 'DEV-EXPIRED'), {
  eligible: true,
  audience: 'free_user',
});

const premCheck = await checkDeviceOfferEligibility(mockPool, 'DEV-PREMIUM');
assert.equal(premCheck.eligible, false);
assert.equal(premCheck.reason, 'premium_user');

const grantCheck = await checkDeviceOfferEligibility(mockPool, 'DEV-ADMIN-GRANT');
assert.equal(grantCheck.eligible, false);
assert.equal(grantCheck.reason, 'premium_user');

// Checkout validation must block active premium users and allow new/free users
const checkoutNew = await validateActiveOfferForCheckout(mockPool, 'OFR-TEST1', 'DEV-BRAND-NEW');
assert.equal(checkoutNew.ok, true);

const checkoutFree = await validateActiveOfferForCheckout(mockPool, 'OFR-TEST1', 'DEV-FREE');
assert.equal(checkoutFree.ok, true);

const checkoutExpired = await validateActiveOfferForCheckout(mockPool, 'OFR-TEST1', 'DEV-EXPIRED');
assert.equal(checkoutExpired.ok, true);

const checkoutPrem = await validateActiveOfferForCheckout(mockPool, 'OFR-TEST1', 'DEV-PREMIUM');
assert.equal(checkoutPrem.ok, false);
if (!checkoutPrem.ok) {
  assert.equal(checkoutPrem.status, 403);
  assert.equal(checkoutPrem.error, PREMIUM_OFFER_BLOCK_MESSAGE);
}

const checkoutGrant = await validateActiveOfferForCheckout(mockPool, 'OFR-TEST1', 'DEV-ADMIN-GRANT');
assert.equal(checkoutGrant.ok, false);
if (!checkoutGrant.ok) {
  assert.equal(checkoutGrant.status, 403);
}

console.log('offerEligibility tests passed');
