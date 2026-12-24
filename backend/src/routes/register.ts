import type { FastifyInstance } from 'fastify';
import type { Env } from '../config/env.js';
import type { DbPool } from '../db/pool.js';
import { bumpConfigVersion, getConfigMeta, getConfigVersion } from '../lib/version.js';
import type { SseHub } from '../lib/sseHub.js';
import {
  findDeviceIdByPhone,
  findOpenSonicpesaOrderForDevice,
  grantPremiumFromPayment,
  resolvePlanKeyByAmount,
  upsertPendingSonicpesaTransaction,
  withDbRetry,
} from '../lib/premiumPayment.js';
import { normalizeAllPremiumWindows, normalizeUserPremiumWindows } from '../lib/premiumAccess.js';
import {
  detectTzMobileNetwork,
  mobileMoneyMethodLabel,
  paymentPromptForPhone,
} from '../lib/mobileMoney.js';
import {
  isSonicpesaFailure,
  isSonicpesaSuccess,
  normalizePaymentStatus,
  normalizeTzPhone,
  toLocalTzPhone,
  sonicpesaConfigured,
  sonicpesaCreateOrder,
  sonicpesaOrderStatus,
} from '../lib/sonicpesa.js';
import { MAX_ADMIN_SESSION_SECONDS } from '../config/env.js';
import { registerAdminNotificationRoutes } from './adminNotifications.js';
import { registerAdminPaymentRoutes } from './adminPayments.js';
import {
  ADMIN_USER_FILTER_SQL,
  adminUserCountsSelect,
  parseAdminUserFilter,
  readAdminUserCounts,
} from '../lib/adminUserFilters.js';
import { startPendingPaymentReconciler } from '../lib/sonicpesaVerify.js';
import { registerPartnerPushRoutes } from './partnerPush.js';
import { fetchAdminStatsOverview, fetchAdminSubscriptions } from '../lib/adminStats.js';
import {
  buildAppUpdatePayload,
  fetchAppUpdateSettings,
  normalizeForceUpdateSettings,
  readClientAppIdentity,
  stripCatalogForForcedUpdate,
} from '../lib/appUpdatePolicy.js';
import bcrypt from 'bcrypt';
import { nanoid } from 'nanoid';
import { safeEqual } from '../lib/clientAuth.js';
import { touchLastSeen } from '../lib/presence.js';
import { FixedWindowLimiter } from '../lib/rateLimit.js';
import { clientIp, ipAllowed, ipTag, parseIpAllowList } from '../lib/clientIp.js';
import { registerPlaybackProxyRoutes } from './playbackProxy.js';
import { readViewerClaims, registerViewerSecurityRoutes } from './viewerSecurity.js';
import { registerOfferRoutes, validateActiveOfferForCheckout } from './offers.js';
import { registerRadioRatibaRoutes } from './radioRatiba.js';

/** Viewer catalog never carries playback secrets; streams come from POST /public/playback. */
const PUBLIC_CHANNEL_COLUMNS = `id, name, category, premium, live, status, thumbnail,
  (stream_url <> '') AS has_stream, viewers, rating, drm, sort_order, updated_at`;
const LEGACY_PUBLIC_CHANNEL_COLUMNS = `id, name, category, premium, live, status, thumbnail,
  (stream_url <> '') AS has_stream, stream_url, viewers, rating, drm, drm_clear_key, sort_order, updated_at`;

/** Referer / Origin typed by the admin: trimmed, single line, bounded. Invalid text is simply not used at playback. */
function cleanHeaderValue(raw: unknown): string {
  return String(raw ?? '')
    .replace(/[\r\n]+/g, '')
    .trim()
    .slice(0, 500);
}

function maskPhone(phone: string | null | undefined): string {
  const p = String(phone ?? '').trim();
  if (p.length < 6) return p ? '***' : '';
  return `${p.slice(0, 3)}${'*'.repeat(p.length - 5)}${p.slice(-2)}`;
}

/** Normalize admin user search so Device IDs / USR ids still match with messy paste. */
function parseAdminUserSearch(raw: string): {
  like: string | null;
  exact: string | null;
  compact: string | null;
} {
  const q = String(raw ?? '').trim().replace(/\s+/g, ' ');
  if (!q) return { like: null, exact: null, compact: null };
  const escaped = q.replace(/[%_]/g, '');
  const compact = escaped.replace(/[\s\-_.]+/g, '').toUpperCase();
  return {
    like: `%${escaped}%`,
    exact: escaped,
    compact: compact.length >= 4 ? compact : null,
  };
}

const ADMIN_USER_SEARCH_WHERE = `
  ($1::text IS NULL)
  OR name ILIKE $1
  OR phone ILIKE $1
  OR COALESCE(device_id, '') ILIKE $1
  OR id ILIKE $1
  OR ($2::text IS NOT NULL AND LOWER(COALESCE(device_id, '')) = LOWER($2))
  OR ($2::text IS NOT NULL AND LOWER(id) = LOWER($2))
  OR (
    $3::text IS NOT NULL
    AND UPPER(REGEXP_REPLACE(COALESCE(device_id, ''), '[^A-Za-z0-9]', '', 'g')) LIKE '%' || $3 || '%'
  )
  OR (
    $3::text IS NOT NULL
    AND UPPER(REGEXP_REPLACE(id, '[^A-Za-z0-9]', '', 'g')) LIKE '%' || $3 || '%'
  )
`;

const ADMIN_USER_SEARCH_ORDER = `
  CASE
    WHEN $2::text IS NOT NULL AND LOWER(COALESCE(device_id, '')) = LOWER($2) THEN 0
    WHEN $2::text IS NOT NULL AND LOWER(id) = LOWER($2) THEN 1
    WHEN COALESCE(device_id, '') ILIKE $2 || '%' THEN 2
    WHEN id ILIKE $2 || '%' THEN 3
    ELSE 4
  END,
  created_at DESC NULLS LAST,
  id DESC
`;

type SoftLog = {
  warn: (obj: unknown, msg?: string) => void;
  error?: (obj: unknown, msg?: string) => void;
};

/**
 * Ensure a successful SonicPesa payment unlocks all premium channels for this device
 * without requiring an admin grant. Covers:
 * 1) completed txs that never wrote premium_until
 * 2) pending txs that SonicPesa already marks SUCCESS (missed webhook / closed app)
 */
async function reconcileDevicePremium(
  pool: DbPool,
  env: Env,
  deviceId: string,
  log: SoftLog,
): Promise<string | null> {
  const id = deviceId.trim();
  if (!id) return null;

  // 1) Completed payment, no paid window yet (admin window alone does not block repair).
  try {
    const stuck = await pool.query(
      `SELECT t.provider_ref, t.amount, t.plan_key, t.phone, u.name
       FROM transactions t
       JOIN users u ON u.id = t.user_id
       WHERE u.device_id = $1
         AND t.provider = 'sonicpesa'
         AND t.status = 'completed'
         AND t.amount > 0
         AND (u.premium_until IS NULL OR u.premium_until <= now())
         AND (u.admin_access_until IS NULL OR u.admin_access_until <= now())
         -- Only repair when this payment never produced a lasting window:
         -- completed_at is after any prior premium_until (or premium was never set).
         AND (
           u.premium_until IS NULL
           OR COALESCE(t.completed_at, t.created_at) >= u.premium_until
         )
       ORDER BY COALESCE(t.completed_at, t.created_at) DESC
       LIMIT 1`,
      [id],
    );
    if (stuck.rowCount) {
      const row = stuck.rows[0] as {
        provider_ref: string;
        amount: number;
        plan_key: string | null;
        phone: string | null;
        name: string | null;
      };
      const granted = await withDbRetry(() =>
        grantPremiumFromPayment(pool, {
          deviceId: id,
          userName: String(row.name ?? 'Viewer').trim() || 'Viewer',
          phone: row.phone ?? '',
          amount: Number(row.amount),
          method: mobileMoneyMethodLabel(detectTzMobileNetwork(row.phone ?? '')),
          planKey: row.plan_key ?? '',
          provider: 'sonicpesa',
          providerRef: String(row.provider_ref),
          metadata: { source: 'stuck-completed-repair' },
        }),
      );
      if (granted.premium_until && Date.parse(granted.premium_until) > Date.now()) {
        return granted.premium_until;
      }
    }
  } catch (e) {
    log.warn(e, 'stuck completed payment repair failed');
  }

  // 2) Pending order already paid at SonicPesa — grant now (webhook / poll never finished).
  if (!sonicpesaConfigured(env)) return null;
  try {
    const pending = await pool.query(
      `SELECT t.provider_ref, t.amount, t.plan_key, t.phone, u.name
       FROM transactions t
       JOIN users u ON u.id = t.user_id
       WHERE u.device_id = $1
         AND t.provider = 'sonicpesa'
         AND t.status = 'pending'
         AND t.amount > 0
         AND t.created_at > now() - interval '7 days'
       ORDER BY t.created_at DESC
       LIMIT 3`,
      [id],
    );
    for (const raw of pending.rows) {
      const row = raw as {
        provider_ref: string;
        amount: number;
        plan_key: string | null;
        phone: string | null;
        name: string | null;
      };
      const orderId = String(row.provider_ref ?? '').trim();
      if (!orderId) continue;
      let remote;
      try {
        remote = await sonicpesaOrderStatus(env, orderId);
      } catch (e) {
        log.warn(e, 'reconcile: sonicpesa status failed');
        continue;
      }
      if (!remote.ok) continue;
      const remoteStatus = normalizePaymentStatus(remote.payment_status ?? remote.status ?? 'PENDING');
      if (isSonicpesaFailure(remoteStatus)) {
        await pool.query(
          `UPDATE transactions SET status = 'failed', updated_at = now(),
             metadata = COALESCE(metadata, '{}'::jsonb) || $2::jsonb
           WHERE provider = 'sonicpesa' AND provider_ref = $1 AND status = 'pending'`,
          [orderId, JSON.stringify({ sonicpesa_status: remoteStatus, closed_at: 'profile-reconcile' })],
        );
        continue;
      }
      if (!isSonicpesaSuccess(remoteStatus)) continue;

      const granted = await withDbRetry(() =>
        grantPremiumFromPayment(pool, {
          deviceId: id,
          userName: String(row.name ?? 'Viewer').trim() || 'Viewer',
          phone: row.phone ?? '',
          amount: Number(row.amount) || Number(remote.amount ?? 0),
          method: mobileMoneyMethodLabel(detectTzMobileNetwork(row.phone ?? '')),
          planKey: row.plan_key ?? '',
          provider: 'sonicpesa',
          providerRef: orderId,
          metadata: {
            source: 'profile-reconcile-pending-success',
            sonicpesa_status: remoteStatus,
          },
        }),
      );
      if (granted.premium_until && Date.parse(granted.premium_until) > Date.now()) {
        return granted.premium_until;
      }
    }
  } catch (e) {
    log.warn(e, 'pending payment reconcile failed');
  }

  return null;
}

export async function registerRoutes(
  app: FastifyInstance,
  deps: { pool: DbPool; sse: SseHub; env: Env },
) {
  const { pool, sse, env } = deps;

  /** Admin signs in with the password only — ADMIN_EMAIL is no longer needed (nor shown anywhere). */
  const adminLoginConfigured = Boolean(env.ADMIN_PASSWORD_HASH);
  // Always the full 24 hours. A shorter ADMIN_SESSION_TTL_SECONDS left over in the host's variables
  // (the old example used 8 hours) would otherwise log the admin out early.
  const adminSessionSeconds = MAX_ADMIN_SESSION_SECONDS;
  const adminLoginLimiter = new FixedWindowLimiter(10, 15 * 60_000);
  const adminAllowList = parseIpAllowList(env.ADMIN_ALLOWED_IPS);
  const adminIpSecret = `${env.JWT_SECRET}|admin-ip-binding`;
  const publicChannelColumns = env.LEGACY_CATALOG_STREAMS
    ? LEGACY_PUBLIC_CHANNEL_COLUMNS
    : PUBLIC_CHANNEL_COLUMNS;

  await registerViewerSecurityRoutes(app, { pool, env });
  await registerPlaybackProxyRoutes(app, { pool, env });
  registerRadioRatibaRoutes(app);

  async function notifyClientsAfterPremiumGrant() {
    try {
      const v = await bumpConfigVersion(pool);
      sse.notifyConfigVersion(v);
      return v;
    } catch (e) {
      app.log.error(e, 'Failed to bump config after premium grant');
      return null;
    }
  }

  app.get('/health', async () => ({
    ok: true,
    service: 'washa-api',
    time: new Date().toISOString(),
  }));

  /** Lightweight poll — includes force-update gate (cheap; no catalog). */
  app.get('/api/v1/public/bootstrap-meta', async (req, reply) => {
    const meta = await getConfigMeta(pool);
    const clientId = readClientAppIdentity({
      query: req.query as Record<string, unknown>,
      headers: req.headers as Record<string, unknown>,
    });
    const updateSettings = await fetchAppUpdateSettings(pool);
    const appUpdate = buildAppUpdatePayload(updateSettings, clientId);
    reply.header('Cache-Control', 'private, no-store');
    return {
      ok: true,
      version: meta.version,
      configSyncedAt: meta.configSyncedAt,
      appUpdate,
      updateRequired: appUpdate.updateRequired,
    };
  });

  /** Viewer premium sync by stable device id (admin grants + paid subscriptions). */
  app.get<{ Params: { device_id: string } }>('/api/v1/public/user-premium/:device_id', async (req, reply) => {
    const deviceId = (req.params.device_id ?? '').trim();
    if (!deviceId) return reply.code(400).send({ error: 'device_id is required' });
    touchLastSeen(pool, deviceId);

    const repairedUntil = await reconcileDevicePremium(pool, env, deviceId, req.log);
    if (repairedUntil) await notifyClientsAfterPremiumGrant();

    const r = await pool.query(
      `SELECT id, subscription, premium_until, admin_access_until FROM users WHERE device_id = $1 LIMIT 1`,
      [deviceId],
    );
    if (!r.rowCount) return { ok: true, premiumUntilMs: null };
    const row = r.rows[0] as {
      id: string;
      subscription: string;
      premium_until: Date | null;
      admin_access_until: Date | null;
    };

    const normalized = await normalizeUserPremiumWindows(pool, row.id);
    const premiumUntil = normalized?.premium_until ?? row.premium_until;
    const adminUntil = normalized?.admin_access_until ?? row.admin_access_until;

    const now = Date.now();
    const candidates: number[] = [];
    if (premiumUntil) {
      const ms = new Date(premiumUntil).getTime();
      if (ms > now) candidates.push(ms);
    }
    if (adminUntil) {
      const ms = new Date(adminUntil).getTime();
      if (ms > now) candidates.push(ms);
    }
    const premiumUntilMs = candidates.length > 0 ? Math.max(...candidates) : null;
    reply.header('Cache-Control', 'private, no-store');
    return { ok: true, premiumUntilMs };
  });

  /** Full viewer profile — name, premium window, plan (for Mtumiaji / Fungua zote UI). */
  app.get<{ Params: { device_id: string } }>('/api/v1/public/user-profile/:device_id', async (req, reply) => {
    const deviceId = (req.params.device_id ?? '').trim();
    if (!deviceId) return reply.code(400).send({ error: 'device_id is required' });
    touchLastSeen(pool, deviceId);

    const repairedUntil = await reconcileDevicePremium(pool, env, deviceId, req.log);
    if (repairedUntil) await notifyClientsAfterPremiumGrant();

    const r = await pool.query(
      `SELECT
         u.id,
         u.name,
         u.phone,
         u.subscription,
         u.premium_until,
         u.admin_access_until,
         latest.plan_key,
         pp.name AS plan_name
       FROM users u
       LEFT JOIN LATERAL (
         SELECT plan_key
         FROM transactions
         WHERE user_id = u.id AND status = 'completed'
         ORDER BY COALESCE(completed_at, created_at) DESC
         LIMIT 1
       ) latest ON true
       LEFT JOIN pricing_plans pp ON pp.plan_key = latest.plan_key
       WHERE u.device_id = $1
       LIMIT 1`,
      [deviceId],
    );

    if (!r.rowCount) {
      reply.header('Cache-Control', 'private, no-store');
      return { ok: true, premiumActive: false, premiumUntilMs: null, name: null, accessSource: 'none' };
    }

    const row = r.rows[0] as {
      id: string;
      name: string;
      phone: string;
      subscription: string;
      premium_until: Date | null;
      admin_access_until: Date | null;
      plan_key: string | null;
      plan_name: string | null;
    };

    const normalized = await normalizeUserPremiumWindows(pool, row.id);
    if (normalized) {
      row.subscription = normalized.subscription;
      row.premium_until = normalized.premium_until;
      row.admin_access_until = normalized.admin_access_until;
    }

    const now = Date.now();
    const candidates: number[] = [];
    let accessSource: 'admin' | 'payment' | 'none' = 'none';

    const adminMs = row.admin_access_until ? new Date(row.admin_access_until).getTime() : 0;
    const premMs = row.premium_until ? new Date(row.premium_until).getTime() : 0;
    if (adminMs > now) {
      candidates.push(adminMs);
      accessSource = 'admin';
    }
    if (premMs > now) {
      candidates.push(premMs);
      if (accessSource !== 'admin') accessSource = 'payment';
    }

    const premiumUntilMs = candidates.length > 0 ? Math.max(...candidates) : null;
    const premiumActive = premiumUntilMs != null && premiumUntilMs > now;
    const adminAccessUntilMs = adminMs > now ? adminMs : null;
    const viewer = await readViewerClaims(req);
    const ownsDevice = viewer?.sub === deviceId;

    reply.header('Cache-Control', 'private, no-store');
    return {
      ok: true,
      ...(req.headers.authorization && !viewer ? { session_valid: false } : {}),
      name: row.name,
      phone: ownsDevice ? row.phone : maskPhone(row.phone),
      subscription: row.subscription,
      premiumActive,
      premiumUntilMs,
      adminAccessUntilMs,
      premium_until: row.premium_until ? new Date(row.premium_until).toISOString() : null,
      admin_access_until: row.admin_access_until ? new Date(row.admin_access_until).toISOString() : null,
      plan_key: row.plan_key,
      plan_name: row.plan_name,
      accessSource: premiumActive ? accessSource : 'none',
    };
  });

  /** Single round-trip for mobile cold start */
  app.get('/api/v1/public/bootstrap', async (req, reply) => {
    const since = Number((req.query as { since?: string }).since ?? 0);
    const version = await getConfigVersion(pool);
    const clientId = readClientAppIdentity({
      query: req.query as Record<string, unknown>,
      headers: req.headers as Record<string, unknown>,
    });
    const updateSettings = await fetchAppUpdateSettings(pool);
    const appUpdate = buildAppUpdatePayload(updateSettings, clientId);

    // Force-update always wins over 304 — outdated clients must see the gate payload.
    if (!appUpdate.updateRequired && since > 0 && since >= version) {
      reply.header('Cache-Control', 'private, no-store');
      return reply.code(304).send();
    }
    const [settings, plans, channels, slides] = await Promise.all([
      pool.query(
        `SELECT site_name, subscription_enabled, maintenance_mode, whatsapp_number,
                force_update_enabled, min_android_build, min_android_version,
                latest_android_version, latest_android_build, play_store_url,
                update_title, update_message, updated_at
         FROM app_settings WHERE id = 1`,
      ),
      pool.query(
        `SELECT plan_key, name, original_price, price, discount, duration_days, features, popular, enabled, color_key, updated_at
         FROM pricing_plans ORDER BY plan_key`,
      ),
      pool.query(
        `SELECT ${publicChannelColumns}
         FROM channels WHERE status = 'active' ORDER BY sort_order, name`,
      ),
      pool.query(
        `SELECT id, title, subtitle, image_url, premium, active, sort_order, updated_at
         FROM slides WHERE active = true ORDER BY sort_order, id`,
      ),
    ]);
    const meta = await getConfigMeta(pool);
    reply.header('Cache-Control', 'private, no-store');
    let payload: Record<string, unknown> = {
      version,
      configSyncedAt: meta.configSyncedAt,
      settings: settings.rows[0],
      plans: plans.rows,
      channels: channels.rows,
      slides: slides.rows,
      appUpdate,
      updateRequired: appUpdate.updateRequired,
    };
    if (appUpdate.updateRequired) {
      payload = stripCatalogForForcedUpdate(payload);
    }
    return payload;
  });

  /** Lightweight force-update check (pollable without full catalog). */
  app.get('/api/v1/public/app-update', async (req, reply) => {
    const clientId = readClientAppIdentity({
      query: req.query as Record<string, unknown>,
      headers: req.headers as Record<string, unknown>,
    });
    const updateSettings = await fetchAppUpdateSettings(pool);
    const appUpdate = buildAppUpdatePayload(updateSettings, clientId);
    reply.header('Cache-Control', 'private, no-store');
    return { ok: true, ...appUpdate, updateRequired: appUpdate.updateRequired };
  });

  app.get('/api/v1/public/config', async (req, reply) => {
    const since = Number((req.query as { since?: string }).since ?? 0);
    const version = await getConfigVersion(pool);
    const clientId = readClientAppIdentity({
      query: req.query as Record<string, unknown>,
      headers: req.headers as Record<string, unknown>,
    });
    const updateSettings = await fetchAppUpdateSettings(pool);
    const appUpdate = buildAppUpdatePayload(updateSettings, clientId);
    if (!appUpdate.updateRequired && since > 0 && since >= version) {
      reply.header('Cache-Control', 'private, no-store');
      return reply.code(304).send();
    }
    const r = await pool.query(
      `SELECT site_name, subscription_enabled, maintenance_mode, whatsapp_number,
              force_update_enabled, min_android_build, min_android_version,
              latest_android_version, latest_android_build, play_store_url,
              update_title, update_message, updated_at
       FROM app_settings WHERE id = 1`,
    );
    reply.header('Cache-Control', 'private, no-store');
    reply.header('ETag', `"${version}"`);
    return { version, settings: r.rows[0], appUpdate, updateRequired: appUpdate.updateRequired };
  });

  app.get('/api/v1/public/plans', async () => {
    const r = await pool.query(
      `SELECT plan_key, name, original_price, price, discount, duration_days, features, popular, enabled, color_key, updated_at
       FROM pricing_plans WHERE enabled = true ORDER BY plan_key`,
    );
    const v = await getConfigVersion(pool);
    return { version: v, plans: r.rows };
  });

  app.get('/api/v1/public/channels', async () => {
    const r = await pool.query(
      `SELECT ${publicChannelColumns}
       FROM channels WHERE status = 'active' ORDER BY sort_order, name`,
    );
    const v = await getConfigVersion(pool);
    return { version: v, channels: r.rows };
  });

  app.post<{ Body: { name?: string; phone?: string; device_id?: string } }>(
    '/api/v1/public/users/sync',
    async (req, reply) => {
      const b = req.body ?? {};
      const name = (b.name ?? '').trim();
      const phone = (b.phone ?? '').trim();
      const deviceId = (b.device_id ?? '').trim();
      if (!deviceId) return reply.code(400).send({ error: 'device_id is required' });

      const userId = `USR-${nanoid(10)}`;
      const generic = new Set(['', 'viewer', 'free user', 'freeuser']);
      const incomingName = name.trim();
      const safeName = generic.has(incomingName.toLowerCase()) ? '' : incomingName;
      const row = await pool.query(
        `INSERT INTO users (id, name, phone, device_id, status, subscription, created_at)
         VALUES ($1, $2, $3, $4, 'active', 'free', now())
         ON CONFLICT (device_id) DO UPDATE SET
           name = CASE
             WHEN EXCLUDED.name <> '' AND LOWER(TRIM(EXCLUDED.name)) NOT IN ('viewer', 'free user', 'freeuser')
             THEN EXCLUDED.name
             ELSE users.name
           END,
           phone = CASE WHEN EXCLUDED.phone <> '' AND EXCLUDED.phone <> 'N/A' THEN EXCLUDED.phone ELSE users.phone END,
           last_seen_at = now()
         RETURNING id, name, phone, device_id, status, subscription, premium_until, admin_access_until, created_at`,
        [userId, safeName || 'Viewer', phone || 'N/A', deviceId],
      );
      return { ok: true, user: row.rows[0] };
    },
  );

  /** Persist FCM token per device — survives weeks without opening the app (topics + token on server). */
  app.post<{ Body: { device_id?: string; fcm_token?: string; platform?: string } }>(
    '/api/v1/public/push/register',
    async (req, reply) => {
      const deviceId = (req.body?.device_id ?? '').trim();
      const fcmToken = (req.body?.fcm_token ?? '').trim();
      if (!deviceId || !fcmToken) {
        return reply.code(400).send({ error: 'device_id and fcm_token are required' });
      }
      if (fcmToken.length < 20) {
        return reply.code(400).send({ error: 'invalid fcm_token' });
      }

      const userId = `USR-${nanoid(10)}`;
      // One phone = one token: never leave the same token on another device row (duplicate pushes).
      await pool.query(`UPDATE users SET fcm_token = NULL WHERE fcm_token = $1 AND device_id IS DISTINCT FROM $2`, [
        fcmToken,
        deviceId,
      ]);
      await pool.query(
        `INSERT INTO users (id, name, phone, device_id, status, subscription, fcm_token, fcm_updated_at, created_at)
         VALUES ($1, 'Viewer', 'N/A', $2, 'active', 'free', $3, now(), now())
         ON CONFLICT (device_id) DO UPDATE SET
           fcm_token = EXCLUDED.fcm_token,
           fcm_updated_at = now()`,
        [userId, deviceId, fcmToken],
      );
      return { ok: true };
    },
  );

  app.post<{
    Body: {
      device_id?: string;
      user_name?: string;
      phone?: string;
      amount?: number;
      method?: string;
      plan_key?: string;
      offer_id?: string;
      provider?: string;
      provider_ref?: string;
    };
  }>('/api/v1/public/transactions/complete', async (req, reply) => {
    if (env.NODE_ENV === 'production') {
      return reply.code(403).send({
        error: 'Direct payment completion is only available against a local development server',
      });
    }

    const b = req.body ?? {};
    const deviceId = (b.device_id ?? '').trim();
    let amount = Number(b.amount ?? 0);
    const offerId = (b.offer_id ?? '').trim();
    let offerMeta: Record<string, unknown> = {};
    let resolvedPlanKey = (b.plan_key ?? '').trim();

    if (offerId) {
      const check = await validateActiveOfferForCheckout(pool, offerId, deviceId);
      if (!check.ok) return reply.code(check.status).send({ error: check.error });
      amount = check.offer.offer_price;
      resolvedPlanKey = check.offer.plan_key || 'offer';
      offerMeta = {
        offer_id: check.offer.id,
        offer_title: check.offer.title,
        offer_duration_value: check.offer.duration_value,
        offer_duration_unit: check.offer.duration_unit,
      };
    }

    if (!deviceId || amount <= 0) {
      return reply.code(400).send({ error: 'device_id and positive amount are required' });
    }

    const name = (b.user_name ?? '').trim();
    const phone = (b.phone ?? '').trim();
    const method = (b.method ?? 'M-Pesa').trim() || 'M-Pesa';
    const planKey = resolvedPlanKey;
    const provider = (b.provider ?? 'mobile').trim() || 'mobile';
    const providerRef = (b.provider_ref ?? `TX-${Date.now()}-${nanoid(6)}`).trim();

    try {
      const result = await grantPremiumFromPayment(pool, {
        deviceId,
        userName: name || 'Viewer',
        phone,
        amount,
        method,
        planKey,
        provider,
        providerRef,
        metadata: { source: 'viewer-app', ...offerMeta },
      });
      await notifyClientsAfterPremiumGrant();
      return { ok: true, transaction_ref: result.transaction_ref, premium_until: result.premium_until };
    } catch (e) {
      req.log.error(e);
      return reply.code(500).send({ error: 'Failed to record payment' });
    }
  });

  /** Start SonicPesa M-Pesa push (USSD prompt on customer phone). */
  app.post<{
    Body: {
      device_id?: string;
      user_name?: string;
      phone?: string;
      plan_key?: string;
      offer_id?: string;
      buyer_email?: string;
      /** When true, force a brand-new order even if a pending one exists (only after confirmed failure). */
      force_new?: boolean;
    };
  }>('/api/v1/public/payments/sonicpesa/initiate', async (req, reply) => {
    if (!sonicpesaConfigured(env)) {
      return reply.code(503).send({ error: 'SonicPesa is not configured on server (SONICPESA_API_KEY)' });
    }

    try {
      const b = req.body ?? {};
      const deviceId = (b.device_id ?? '').trim();
      let planKey = (b.plan_key ?? '').trim();
      const offerId = (b.offer_id ?? '').trim();
      const userName = (b.user_name ?? '').trim() || 'Viewer';
      const phoneRaw = (b.phone ?? '').trim();
      const buyerPhone = normalizeTzPhone(phoneRaw);
      const localPhone = toLocalTzPhone(phoneRaw);
      const forceNew = b.force_new === true;

      if (!deviceId || (!planKey && !offerId)) {
        return reply.code(400).send({ error: 'device_id and plan_key are required' });
      }
      if (!buyerPhone || !localPhone) {
        return reply.code(400).send({
          error:
            'Namba ya simu si sahihi. Tumia 07…, 06… (Halotel 061/062/063/069), tarakimu 9 bila 0, au 255…',
        });
      }

      const settings = await pool.query(`SELECT subscription_enabled FROM app_settings WHERE id = 1`);
      const subEnabled = settings.rows[0]?.subscription_enabled;
      if (subEnabled === false) {
        return reply.code(403).send({ error: 'Subscriptions are disabled' });
      }

      const updateSettings = await fetchAppUpdateSettings(pool);
      const headerId = readClientAppIdentity({
        query: req.query as Record<string, unknown>,
        headers: req.headers as Record<string, unknown>,
      });
      const bodyBuild = Number((req.body as { app_build?: unknown })?.app_build);
      const bodyVersion = String((req.body as { app_version?: unknown })?.app_version ?? '').trim();
      const identity = {
        build:
          headerId.build ??
          (Number.isFinite(bodyBuild) && bodyBuild > 0 ? Math.trunc(bodyBuild) : undefined),
        version: headerId.version ?? (bodyVersion || undefined),
      };
      const appUpdate = buildAppUpdatePayload(updateSettings, identity);
      if (appUpdate.updateRequired) {
        return reply.code(426).send({
          error: 'App update required',
          updateRequired: true,
          appUpdate,
        });
      }

      let amount = 0;
      let offerMetadata: Record<string, unknown> = {};

      if (offerId) {
        const check = await validateActiveOfferForCheckout(pool, offerId, deviceId);
        if (!check.ok) {
          return reply.code(check.status).send({ error: check.error });
        }
        amount = check.offer.offer_price;
        planKey = check.offer.plan_key || 'offer';
        offerMetadata = {
          offer_id: check.offer.id,
          offer_title: check.offer.title,
          offer_duration_value: check.offer.duration_value,
          offer_duration_unit: check.offer.duration_unit,
        };
      } else {
        const planRow = await pool.query(
          `SELECT plan_key, name, price, duration_days, enabled FROM pricing_plans WHERE plan_key = $1`,
          [planKey],
        );
        if (!planRow.rowCount) return reply.code(404).send({ error: 'plan not found' });
        const plan = planRow.rows[0] as { price: number; enabled: boolean; name: string };
        if (!plan.enabled) return reply.code(400).send({ error: 'plan is not available' });

        amount = Math.round(Number(plan.price));
        if (amount <= 0) return reply.code(400).send({ error: 'invalid plan price' });
      }

      const network = detectTzMobileNetwork(localPhone);
      const payMethod = mobileMoneyMethodLabel(network);

      // Reuse an open pending order so "Jaribu tena" never fires a second STK/USSD charge
      // while money may already have been deducted on the first push.
      // Never reuse a non-offer pending order when initiating an offer checkout.
      if (!forceNew && !offerId) {
        const open = await findOpenSonicpesaOrderForDevice(pool, deviceId);
        if (open && (!open.phone || open.phone === localPhone) && (!open.planKey || open.planKey === planKey)) {
          const remote = await sonicpesaOrderStatus(env, open.orderId);
          const remoteStatus = remote.ok
            ? normalizePaymentStatus(remote.payment_status ?? remote.status ?? 'PENDING')
            : 'PENDING';

          if (remote.ok && isSonicpesaSuccess(remoteStatus)) {
            try {
              const granted = await withDbRetry(() =>
                grantPremiumFromPayment(pool, {
                  deviceId,
                  userName: userName || open.userName || 'Viewer',
                  phone: localPhone || open.phone || '',
                  amount: open.amount || amount,
                  method: payMethod,
                  planKey: open.planKey || planKey,
                  provider: 'sonicpesa',
                  providerRef: open.orderId,
                  metadata: { source: 'sonicpesa-initiate-reuse-complete', sonicpesa_status: remoteStatus },
                }),
              );
              await notifyClientsAfterPremiumGrant();
              if (!granted.premium_until) {
                return reply.code(500).send({
                  error: 'Payment received but premium activation failed. Contact support.',
                  payment_received: true,
                  order_id: open.orderId,
                  retry_safe: false,
                });
              }
              return {
                ok: true,
                order_id: open.orderId,
                amount: open.amount || amount,
                currency: 'TZS',
                plan_key: open.planKey || planKey,
                payment_status: 'SUCCESS',
                completed: true,
                reused: true,
                premium_until: granted.premium_until,
                message: 'Malipo yamekamilika. Premium imeanzishwa.',
                network,
                pay_method: payMethod,
              };
            } catch (e) {
              req.log.error(e, 'initiate reuse: grant after remote success failed');
              return reply.code(500).send({
                error: 'Payment received but premium activation failed. Contact support.',
                payment_received: true,
                order_id: open.orderId,
                retry_safe: false,
              });
            }
          }

          if (remote.ok && isSonicpesaFailure(remoteStatus)) {
            await pool.query(
              `UPDATE transactions SET status = 'failed', updated_at = now(), metadata = metadata || $2::jsonb
               WHERE provider = 'sonicpesa' AND provider_ref = $1 AND status = 'pending'`,
              [open.orderId, JSON.stringify({ sonicpesa_status: remoteStatus, closed_at: 'initiate-reuse' })],
            );
            // Fall through to create a fresh order.
          } else {
            // Still pending (or status API blip) — hand the same order back. Never create a second charge.
            return {
              ok: true,
              order_id: open.orderId,
              amount: open.amount || amount,
              currency: 'TZS',
              plan_key: open.planKey || planKey,
              payment_status: remoteStatus,
              completed: false,
              pending: true,
              reused: true,
              message: paymentPromptForPhone(localPhone),
              network,
              pay_method: payMethod,
            };
          }
        }
      }

      const emailBase = deviceId.replace(/[^a-zA-Z0-9._-]/g, '').slice(0, 40) || 'viewer';
      const buyerEmail = (b.buyer_email ?? '').trim() || `${emailBase}@washatv.app`;

      const order = await sonicpesaCreateOrder(env, {
        buyer_email: buyerEmail,
        buyer_name: userName,
        buyer_phone: buyerPhone,
        amount,
        currency: 'TZS',
      });

      if (!order.ok || !order.order_id) {
        const errLower = (order.error ?? '').toLowerCase();
        const timedOut = errLower.includes('timed out') || errLower.includes('timeout');
        const unreachable = errLower.includes('unreachable') || timedOut;
        // Timeout after create_order may mean STK was already sent — do not tell user to pay again immediately.
        return reply.code(unreachable ? 503 : 502).send({
          error: timedOut
            ? 'Ombi la malipo linaweza kuwa limetumwa. Angalia simu yako kabla ya kujaribu tena.'
            : 'Imeshindikana kuanzisha malipo. Hakikisha namba ya simu ni sahihi na jaribu tena.',
          retry_safe: !timedOut,
          cooldown_seconds: timedOut ? 300 : 60,
        });
      }

      const orderId = order.order_id;

      try {
        await withDbRetry(() =>
          upsertPendingSonicpesaTransaction(pool, {
            deviceId,
            userName,
            phone: localPhone,
            amount,
            planKey,
            orderId,
            method: payMethod,
            metadata: {
              reference: order.reference,
              initial_status: order.payment_status,
              network,
              ...offerMetadata,
            },
          }),
        );
      } catch (dbErr) {
        // Order already exists at SonicPesa — still return order_id so the app can poll.
        // Status/webhook paths will recreate the pending row and grant when payment succeeds.
        req.log.error(dbErr, 'upsertPendingSonicpesaTransaction failed — returning order for client recovery');
      }

      return {
        ok: true,
        order_id: orderId,
        reference: order.reference ?? null,
        amount,
        currency: 'TZS',
        plan_key: planKey,
        payment_status: order.payment_status ?? 'PENDING',
        message: paymentPromptForPhone(localPhone),
        network,
        pay_method: payMethod,
        reused: false,
      };
    } catch (e) {
      req.log.error(e, 'SonicPesa initiate failed');
      const msg = e instanceof Error ? e.message : String(e);
      const unreachable = msg.toLowerCase().includes('fetch') || msg.toLowerCase().includes('timeout');
      // Before create_order, a retry is safe; after an unknown throw we stay conservative.
      return reply.code(unreachable ? 503 : 500).send({
        error: unreachable
          ? 'Seva ya malipo haipatikani kwa sasa. Jaribu tena baada ya dakika moja.'
          : 'Imeshindikana kuanzisha malipo. Jaribu tena baada ya dakika moja.',
        retry_safe: unreachable,
        cooldown_seconds: unreachable ? 60 : 120,
      });
    }
  });

  /** Poll SonicPesa order — completes premium when payment succeeds. */
  app.post<{
    Body: {
      device_id?: string;
      order_id?: string;
      user_name?: string;
      phone?: string;
      plan_key?: string;
      offer_id?: string;
      amount?: number;
    };
  }>(
    '/api/v1/public/payments/sonicpesa/status',
    async (req, reply) => {
      if (!sonicpesaConfigured(env)) {
        return reply.code(503).send({ error: 'SonicPesa is not configured on server' });
      }

      try {
        const body = req.body ?? {};
        const deviceId = (body.device_id ?? '').trim();
        const orderId = (body.order_id ?? '').trim();
        if (!deviceId || !orderId) {
          return reply.code(400).send({ error: 'device_id and order_id are required' });
        }

        let txRow = await pool.query(
          `SELECT t.id, t.status, t.amount, t.plan_key, t.phone, t.metadata, u.device_id
           FROM transactions t
           LEFT JOIN users u ON u.id = t.user_id
           WHERE t.provider = 'sonicpesa' AND t.provider_ref = $1
           LIMIT 1`,
          [orderId],
        );

        // Recover orphan orders (DB persist failed after SonicPesa create_order).
        if (!txRow.rowCount) {
          let planKey = (body.plan_key ?? '').trim();
          const offerId = (body.offer_id ?? '').trim();
          const phoneRaw = (body.phone ?? '').trim();
          const localPhone = toLocalTzPhone(phoneRaw) ?? phoneRaw;
          let amount = Number(body.amount ?? 0);
          let recoveryOfferMeta: Record<string, unknown> = {};

          if (offerId) {
            const offerRow = await pool.query(
              `SELECT id, title, plan_key, offer_price, duration_value, duration_unit
               FROM offers WHERE id = $1 LIMIT 1`,
              [offerId],
            );
            if (offerRow.rowCount) {
              const o = offerRow.rows[0] as {
                id: string;
                title: string;
                plan_key: string | null;
                offer_price: number;
                duration_value: number;
                duration_unit: string;
              };
              const offerAmt = Math.round(Number(o.offer_price ?? 0));
              if (offerAmt > 0) amount = offerAmt;
              planKey = o.plan_key || 'offer';
              recoveryOfferMeta = {
                offer_id: o.id,
                offer_title: o.title,
                offer_duration_value: Math.max(1, Number(o.duration_value ?? 1)),
                offer_duration_unit: String(o.duration_unit ?? 'days'),
              };
            }
          }

          if (planKey && amount <= 0) {
            const planRow = await pool.query(
              `SELECT price FROM pricing_plans WHERE plan_key = $1`,
              [planKey],
            );
            if (planRow.rowCount) {
              amount = Math.round(Number((planRow.rows[0] as { price: number }).price));
            }
          }

          if (!planKey || amount <= 0) {
            const remoteProbe = await sonicpesaOrderStatus(env, orderId);
            if (
              remoteProbe.ok &&
              isSonicpesaSuccess(
                normalizePaymentStatus(remoteProbe.payment_status ?? remoteProbe.status),
              )
            ) {
              const remoteAmount = Number(remoteProbe.amount ?? 0);
              if (remoteAmount > 0) amount = Math.round(remoteAmount);
              if (!planKey && amount > 0) {
                planKey = (await resolvePlanKeyByAmount(pool, amount)) ?? 'gold';
              }
            }
          }

          if (!planKey || amount <= 0) {
            return reply.code(404).send({ error: 'payment session not found' });
          }

          try {
            await withDbRetry(() =>
              upsertPendingSonicpesaTransaction(pool, {
                deviceId,
                userName: body.user_name?.trim() || 'Viewer',
                phone: localPhone,
                amount,
                planKey,
                orderId,
                method: mobileMoneyMethodLabel(detectTzMobileNetwork(localPhone)),
                metadata: { source: 'sonicpesa-status-recovery', ...recoveryOfferMeta },
              }),
            );
          } catch (e) {
            req.log.error(e, 'status recovery: failed to upsert pending tx');
            return reply.code(404).send({ error: 'payment session not found' });
          }

          txRow = await pool.query(
            `SELECT t.id, t.status, t.amount, t.plan_key, t.phone, t.metadata, u.device_id
             FROM transactions t
             LEFT JOIN users u ON u.id = t.user_id
             WHERE t.provider = 'sonicpesa' AND t.provider_ref = $1
             LIMIT 1`,
            [orderId],
          );
          if (!txRow.rowCount) {
            return reply.code(404).send({ error: 'payment session not found' });
          }
        }

        const tx = txRow.rows[0] as {
          status: string;
          amount: number;
          plan_key: string | null;
          phone: string | null;
          device_id: string | null;
        };
        if (tx.device_id && tx.device_id !== deviceId) {
          return reply.code(403).send({ error: 'device mismatch' });
        }

        const grantPhone = (body.phone ?? tx.phone ?? '').trim();
        const localGrantPhone = toLocalTzPhone(grantPhone) ?? grantPhone;
        const payMethod = mobileMoneyMethodLabel(detectTzMobileNetwork(localGrantPhone));
        const planKey = (tx.plan_key || body.plan_key || '').trim();

        if (tx.status === 'completed') {
          try {
            const granted = await withDbRetry(() =>
              grantPremiumFromPayment(pool, {
                deviceId,
                userName: body.user_name?.trim() || 'Viewer',
                phone: localGrantPhone,
                amount: Number(tx.amount),
                method: payMethod,
                planKey,
                provider: 'sonicpesa',
                providerRef: orderId,
                metadata: {
                  source: 'sonicpesa-status-completed-repair',
                  ...(body.offer_id?.trim() ? { offer_id: body.offer_id.trim() } : {}),
                },
              }),
            );
            if (granted.repaired || granted.newly_granted) await notifyClientsAfterPremiumGrant();
            if (!granted.premium_until) {
              // Money is marked completed but premium window missing — keep client retrying.
              return reply.code(500).send({
                error: 'Payment received but premium activation failed. Contact support.',
                payment_received: true,
                order_id: orderId,
                retry_safe: false,
              });
            }
            return {
              ok: true,
              payment_status: 'SUCCESS',
              completed: true,
              premium_until: granted.premium_until,
            };
          } catch (e) {
            req.log.error(e, 'completed tx premium repair failed');
            const prem = await pool.query(`SELECT premium_until FROM users WHERE device_id = $1`, [deviceId]);
            const until = prem.rows[0]?.premium_until
              ? new Date(prem.rows[0].premium_until as Date).toISOString()
              : null;
            if (!until) {
              return reply.code(500).send({
                error: 'Payment received but premium activation failed. Contact support.',
                payment_received: true,
                order_id: orderId,
                retry_safe: false,
              });
            }
            return {
              ok: true,
              payment_status: 'SUCCESS',
              completed: true,
              premium_until: until,
            };
          }
        }

        const remote = await sonicpesaOrderStatus(env, orderId);
        if (!remote.ok) {
          // Keep the session pending on provider blips — never tell the user to pay again
          // while money may already have been taken.
          return {
            ok: true,
            payment_status: 'PENDING',
            completed: false,
            pending: true,
            message: 'Seva inaendelea kuchakata malipo…',
            provider_unreachable: true,
          };
        }

        const paymentStatus = normalizePaymentStatus(remote.payment_status ?? remote.status ?? 'PENDING');

        if (isSonicpesaSuccess(paymentStatus)) {
          try {
            const granted = await withDbRetry(() =>
              grantPremiumFromPayment(pool, {
                deviceId,
                userName: body.user_name?.trim() || 'Viewer',
                phone: localGrantPhone,
                amount: Number(tx.amount) || Number(remote.amount ?? 0),
                method: payMethod,
                planKey: planKey || tx.plan_key || '',
                provider: 'sonicpesa',
                providerRef: orderId,
                metadata: {
                  sonicpesa_status: paymentStatus,
                  reference: remote.reference,
                  ...(body.offer_id?.trim() ? { offer_id: body.offer_id.trim() } : {}),
                },
              }),
            );
            await notifyClientsAfterPremiumGrant();
            if (!granted.premium_until) {
              return reply.code(500).send({
                error: 'Payment received but premium activation failed. Contact support.',
                payment_received: true,
                order_id: orderId,
                retry_safe: false,
              });
            }
            return {
              ok: true,
              payment_status: paymentStatus,
              completed: true,
              premium_until: granted.premium_until,
            };
          } catch (e) {
            req.log.error(e, 'grantPremiumFromPayment failed after SonicPesa success');
            return reply.code(500).send({
              error: 'Payment received but premium activation failed. Contact support.',
              payment_received: true,
              order_id: orderId,
              retry_safe: false,
            });
          }
        }

        if (isSonicpesaFailure(paymentStatus)) {
          await pool.query(
            `UPDATE transactions SET status = 'failed', updated_at = now(), metadata = metadata || $2::jsonb
             WHERE provider = 'sonicpesa' AND provider_ref = $1 AND status = 'pending'`,
            [orderId, JSON.stringify({ sonicpesa_status: paymentStatus })],
          );
          return {
            ok: true,
            payment_status: paymentStatus,
            completed: false,
            failed: true,
            message: 'Malipo hayajakamilika. Unaweza kujaribu tena.',
          };
        }

        return {
          ok: true,
          payment_status: paymentStatus,
          completed: false,
          pending: true,
        };
      } catch (e) {
        req.log.error(e, 'SonicPesa status check failed');
        return reply.code(500).send({
          error: 'Imeshindikana kuangalia hali ya malipo. Jaribu tena.',
        });
      }
    },
  );

  /**
   * SonicPesa webhook — paste this URL in SonicPesa dashboard → Webhook System.
   * Example payload: { "event": "payment.completed", "order_id": "sp_…", "amount": 10000, "status": "SUCCESS", "transid": "…" }
   */
  app.post('/api/v1/webhooks/sonicpesa', async (req, reply) => {
    const b = (req.body ?? {}) as Record<string, unknown>;
    const orderId = String(b.order_id ?? b.orderId ?? '').trim();
    const nested = b.data && typeof b.data === 'object' && !Array.isArray(b.data)
      ? (b.data as Record<string, unknown>)
      : null;
    const status = normalizePaymentStatus(
      b.payment_status ??
        b.order_status ??
        nested?.payment_status ??
        nested?.order_status ??
        nested?.status ??
        b.status,
    );
    const event = String(b.event ?? nested?.event ?? '').trim().toLowerCase();
    const transid = String(b.transid ?? b.transaction_id ?? nested?.transid ?? '').trim();
    const webhookPhone = String(
      b.buyer_phone ??
        b.buyerPhone ??
        b.phone ??
        b.customer_phone ??
        b.msisdn ??
        nested?.buyer_phone ??
        nested?.phone ??
        '',
    ).trim();

    if (env.SONICPESA_WEBHOOK_SECRET) {
      const headerSecret = String(
        req.headers['x-webhook-secret'] ?? req.headers['x-sonicpesa-secret'] ?? '',
      ).trim();
      if (!safeEqual(headerSecret, env.SONICPESA_WEBHOOK_SECRET)) {
        return reply.code(401).send({ error: 'invalid webhook secret' });
      }
    }

    if (!orderId) {
      return reply.code(400).send({ error: 'order_id is required' });
    }

    let txRow = await pool.query(
      `SELECT t.status, t.amount, t.plan_key, t.phone, t.metadata, u.device_id, u.name
       FROM transactions t
       LEFT JOIN users u ON u.id = t.user_id
       WHERE t.provider = 'sonicpesa' AND t.provider_ref = $1
       LIMIT 1`,
      [orderId],
    );

    const completedEvent = event === 'payment.completed' || event === 'payment.success';
    let success = completedEvent || isSonicpesaSuccess(status);
    const failed = isSonicpesaFailure(status);

    // Without a shared webhook secret the body is unauthenticated — confirm with SonicPesa before granting.
    if (success && !env.SONICPESA_WEBHOOK_SECRET) {
      let confirmed = false;
      try {
        const remote = await sonicpesaOrderStatus(env, orderId);
        confirmed =
          remote.ok && isSonicpesaSuccess(normalizePaymentStatus(remote.payment_status ?? remote.status ?? ''));
      } catch (e) {
        req.log.warn(e, 'SonicPesa webhook: confirmation lookup failed');
        return reply.code(503).send({ error: 'confirmation unavailable, will retry' });
      }
      if (!confirmed) {
        req.log.warn({ orderId, ip: clientIp(req) }, 'SonicPesa webhook: success claim not confirmed by provider');
        success = false;
      }
    }

    // Orphan recovery: paid webhook for an order we never stored (initiate DB failure).
    if (!txRow.rowCount && success) {
      let buyerPhone = webhookPhone;
      let amount = Number(b.amount ?? nested?.amount ?? 0);
      try {
        const remote = await sonicpesaOrderStatus(env, orderId);
        if (remote.ok) {
          if (!buyerPhone && remote.buyer_phone) buyerPhone = remote.buyer_phone;
          if (!(amount > 0) && remote.amount != null) amount = Number(remote.amount);
        }
      } catch (e) {
        req.log.warn(e, 'SonicPesa webhook: order_status lookup failed for orphan');
      }

      const deviceId = buyerPhone ? await findDeviceIdByPhone(pool, buyerPhone) : null;
      if (!deviceId || !(amount > 0)) {
        req.log.warn(
          { orderId, event, hasPhone: Boolean(buyerPhone), amount },
          'SonicPesa webhook: unknown order_id and cannot recover device',
        );
        // Non-2xx so SonicPesa retries — a later status poll may have created the pending row.
        return reply.code(500).send({
          error: 'order_not_found_retry',
          reason: 'cannot_recover_device_or_amount',
        });
      }

      const localPhone = toLocalTzPhone(buyerPhone) ?? buyerPhone;
      const planKey = await resolvePlanKeyByAmount(pool, amount);
      if (!planKey) {
        req.log.warn({ orderId, amount }, 'SonicPesa webhook: cannot map amount to plan');
        return reply.code(500).send({
          error: 'order_not_found_retry',
          reason: 'cannot_resolve_plan_from_amount',
        });
      }
      try {
        await withDbRetry(() =>
          upsertPendingSonicpesaTransaction(pool, {
            deviceId,
            userName: 'Viewer',
            phone: localPhone,
            amount: Math.round(amount),
            planKey,
            orderId,
            method: mobileMoneyMethodLabel(detectTzMobileNetwork(localPhone)),
            metadata: { source: 'sonicpesa-webhook-orphan', sonicpesa_event: event, resolved_plan: planKey },
          }),
        );
        txRow = await pool.query(
          `SELECT t.status, t.amount, t.plan_key, t.phone, t.metadata, u.device_id, u.name
           FROM transactions t
           LEFT JOIN users u ON u.id = t.user_id
           WHERE t.provider = 'sonicpesa' AND t.provider_ref = $1
           LIMIT 1`,
          [orderId],
        );
      } catch (e) {
        req.log.error(e, 'SonicPesa webhook: orphan pending upsert failed');
        return reply.code(500).send({ error: 'orphan recovery failed, will retry' });
      }
    }

    if (!txRow.rowCount) {
      req.log.warn({ orderId, event }, 'SonicPesa webhook: unknown order_id');
      if (success) {
        return reply.code(500).send({ error: 'order_not_found_retry' });
      }
      return { ok: true, ignored: true, reason: 'order_not_found' };
    }

    const tx = txRow.rows[0] as {
      status: string;
      amount: number;
      plan_key: string | null;
      phone: string | null;
      metadata: Record<string, unknown> | null;
      device_id: string | null;
      name: string | null;
    };

    const meta = tx.metadata ?? {};
    const deviceId = String(tx.device_id ?? meta.device_id ?? '').trim();

    if (tx.status === 'completed') {
      // Ensure premium is still applied (repairs stuck completed rows).
      if (success && deviceId) {
        try {
          const granted = await withDbRetry(() =>
            grantPremiumFromPayment(pool, {
              deviceId,
              userName: String(tx.name ?? 'Viewer').trim() || 'Viewer',
              phone: tx.phone ?? '',
              amount: Number(tx.amount),
              method: mobileMoneyMethodLabel(detectTzMobileNetwork(tx.phone ?? '')),
              planKey: tx.plan_key ?? '',
              provider: 'sonicpesa',
              providerRef: orderId,
              metadata: { source: 'sonicpesa-webhook-repair' },
            }),
          );
          if (granted.repaired || granted.newly_granted) await notifyClientsAfterPremiumGrant();
          if (!granted.premium_until) {
            return reply.code(500).send({ error: 'premium grant missing until, will retry' });
          }
        } catch (e) {
          req.log.error(e, 'SonicPesa webhook: completed repair failed');
          return reply.code(500).send({ error: 'premium repair failed, will retry' });
        }
      }
      return { ok: true, already_completed: true, order_id: orderId };
    }

    if (success) {
      if (!deviceId) {
        req.log.error({ orderId }, 'SonicPesa webhook: missing device_id on transaction');
        return reply.code(422).send({ error: 'cannot grant premium without device_id' });
      }
      const localPhone = tx.phone ?? '';
      const payMethod = mobileMoneyMethodLabel(detectTzMobileNetwork(localPhone));
      try {
        const granted = await withDbRetry(() =>
          grantPremiumFromPayment(pool, {
            deviceId,
            userName: String(tx.name ?? 'Viewer').trim() || 'Viewer',
            phone: localPhone,
            amount: Number(tx.amount),
            method: payMethod,
            planKey: tx.plan_key ?? '',
            provider: 'sonicpesa',
            providerRef: orderId,
            metadata: {
              source: 'sonicpesa-webhook',
              sonicpesa_status: status,
              sonicpesa_event: event,
              transid: transid || undefined,
            },
          }),
        );
        await notifyClientsAfterPremiumGrant();
        if (!granted.premium_until) {
          return reply.code(500).send({ error: 'premium grant missing until, will retry' });
        }
      } catch (e) {
        req.log.error(e, 'SonicPesa webhook: grantPremiumFromPayment failed after retries');
        // Non-2xx so SonicPesa retries the webhook later instead of silently dropping the payment.
        return reply.code(500).send({ error: 'premium grant failed, will retry' });
      }
      return { ok: true, completed: true, order_id: orderId };
    }

    if (failed) {
      await pool.query(
        `UPDATE transactions SET status = 'failed', updated_at = now(), metadata = metadata || $2::jsonb
         WHERE provider = 'sonicpesa' AND provider_ref = $1 AND status = 'pending'`,
        [
          orderId,
          JSON.stringify({
            sonicpesa_status: status,
            sonicpesa_event: event,
            transid: transid || undefined,
          }),
        ],
      );
      return { ok: true, failed: true, order_id: orderId };
    }

    return { ok: true, pending: true, order_id: orderId, payment_status: status };
  });

  /** SSE: clients reconnect automatically; receive config version pushes after admin writes */
  app.get('/api/v1/stream/events', async (_req, reply) => {
    reply.raw.writeHead(200, {
      'Content-Type': 'text/event-stream',
      'Cache-Control': 'no-cache',
      Connection: 'keep-alive',
      'X-Accel-Buffering': 'no',
    });
    sse.subscribe(reply);
    const v = await getConfigVersion(pool);
    reply.raw.write(`event: hello\ndata: ${JSON.stringify({ version: v })}\n\n`);
    const ping = setInterval(() => {
      try {
        reply.raw.write(`: ping ${Date.now()}\n\n`);
      } catch {
        clearInterval(ping);
      }
    }, 25000);
    reply.raw.on('close', () => clearInterval(ping));
    return reply;
  });

  /** --- Admin auth --- */
  app.post<{ Body: { email?: string; password: string } }>('/api/v1/admin/auth/login', async (req, reply) => {
    if (!adminLoginConfigured) {
      return reply.code(503).send({
        error: 'Admin login not configured',
        hint: 'Set ADMIN_PASSWORD_HASH (generate with node scripts/hash-password.mjs) or use ADMIN_API_KEY',
      });
    }
    const ip = clientIp(req);
    if (!ipAllowed(adminAllowList, ip)) {
      req.log.warn({ ip }, 'admin login: IP not in ADMIN_ALLOWED_IPS');
      return reply.code(403).send({ error: 'This network is not allowed to access admin' });
    }
    const wait = adminLoginLimiter.hit(`ip:${ip}`);
    if (wait) {
      req.log.warn({ ip }, 'admin login: rate limited');
      reply.header('Retry-After', String(wait));
      return reply.code(429).send({ error: 'Too many login attempts. Try again later.' });
    }
    // Password only. A legacy `email` field from older admin builds is ignored.
    const password = req.body?.password;
    const ok = typeof password === 'string' && password.length > 0 && password.length <= 256
      ? await bcrypt.compare(password, env.ADMIN_PASSWORD_HASH!)
      : false;
    if (!ok) {
      req.log.warn({ ip }, 'admin login: invalid credentials');
      return reply.code(401).send({ error: 'Invalid credentials' });
    }
    req.log.info({ ip }, 'admin login: success');
    const token = await reply.jwtSign(
      { role: 'admin', sub: 'admin', ipt: ipTag(adminIpSecret, ip) } as Record<string, unknown>,
      { expiresIn: adminSessionSeconds },
    );
    return {
      token,
      expiresIn: adminSessionSeconds,
      expiresAt: new Date(Date.now() + adminSessionSeconds * 1000).toISOString(),
    };
  });

  const adminPre = async (req: import('fastify').FastifyRequest, reply: import('fastify').FastifyReply) => {
    const ip = clientIp(req);
    if (!ipAllowed(adminAllowList, ip)) {
      req.log.warn({ ip, url: req.url }, 'admin API: IP not in ADMIN_ALLOWED_IPS');
      return reply.code(403).send({ error: 'This network is not allowed to access admin' });
    }
    const key = req.headers['x-admin-key'];
    if (env.ADMIN_API_KEY && typeof key === 'string' && safeEqual(key, env.ADMIN_API_KEY)) return;
    if (!adminLoginConfigured) {
      return reply.code(503).send({ error: 'Admin auth is not configured on server' });
    }
    try {
      await req.jwtVerify();
      const p = req.user as { role?: string; ipt?: string };
      if (p.role !== 'admin') throw new Error('forbidden');
      if (env.ADMIN_IP_BINDING && p.ipt !== ipTag(adminIpSecret, ip)) {
        req.log.warn({ ip }, 'admin API: token used from a different IP');
        return reply
          .code(401)
          .send({ error: 'Session is bound to another network. Log in again.', code: 'session_ip_changed' });
      }
    } catch (err) {
      const code = String((err as { code?: string } | null)?.code ?? '');
      const expired = code === 'FST_JWT_AUTHORIZATION_TOKEN_EXPIRED';
      return reply
        .code(401)
        .send({ error: expired ? 'Session expired' : 'Unauthorized', code: expired ? 'session_expired' : 'unauthorized' });
    }
  };

  app.get('/api/v1/admin/meta/version', { preHandler: adminPre }, async () => ({
    version: await getConfigVersion(pool),
  }));

  app.patch<{
    Body: Partial<{
      site_name: string;
      subscription_enabled: boolean;
      maintenance_mode: boolean;
      whatsapp_number: string;
      force_update_enabled: boolean;
      min_android_build: number;
      min_android_version: string;
      latest_android_version: string;
      latest_android_build: number;
      play_store_url: string;
      update_title: string;
      update_message: string;
    }>;
  }>('/api/v1/admin/settings', { preHandler: adminPre }, async (req) => {
      const raw = req.body ?? {};
      const b = normalizeForceUpdateSettings({
        ...raw,
        force_update_enabled: raw.force_update_enabled,
        min_android_build:
          raw.min_android_build !== undefined
            ? Math.max(0, Math.trunc(Number(raw.min_android_build) || 0))
            : undefined,
        min_android_version:
          raw.min_android_version !== undefined ? String(raw.min_android_version) : undefined,
        latest_android_version:
          raw.latest_android_version !== undefined ? String(raw.latest_android_version) : undefined,
        latest_android_build:
          raw.latest_android_build !== undefined
            ? Math.max(0, Math.trunc(Number(raw.latest_android_build) || 0))
            : undefined,
        play_store_url: raw.play_store_url !== undefined ? String(raw.play_store_url) : undefined,
        update_title: raw.update_title !== undefined ? String(raw.update_title) : undefined,
        update_message: raw.update_message !== undefined ? String(raw.update_message) : undefined,
      }) as Partial<{
        site_name: string;
        subscription_enabled: boolean;
        maintenance_mode: boolean;
        whatsapp_number: string;
        force_update_enabled: boolean;
        min_android_build: number;
        min_android_version: string;
        latest_android_version: string;
        latest_android_build: number;
        play_store_url: string;
        update_title: string;
        update_message: string;
      }>;
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const sets: string[] = [];
        const vals: unknown[] = [];
        let i = 1;
        if (b.site_name !== undefined) {
          sets.push(`site_name = $${i++}`);
          vals.push(b.site_name);
        }
        if (b.subscription_enabled !== undefined) {
          sets.push(`subscription_enabled = $${i++}`);
          vals.push(b.subscription_enabled);
        }
        if (b.maintenance_mode !== undefined) {
          sets.push(`maintenance_mode = $${i++}`);
          vals.push(b.maintenance_mode);
        }
        if (b.whatsapp_number !== undefined) {
          sets.push(`whatsapp_number = $${i++}`);
          vals.push(b.whatsapp_number);
        }
        if (b.force_update_enabled !== undefined) {
          sets.push(`force_update_enabled = $${i++}`);
          vals.push(Boolean(b.force_update_enabled));
        }
        if (b.min_android_build !== undefined) {
          sets.push(`min_android_build = $${i++}`);
          vals.push(Math.max(0, Math.trunc(Number(b.min_android_build) || 0)));
        }
        if (b.min_android_version !== undefined) {
          sets.push(`min_android_version = $${i++}`);
          vals.push(String(b.min_android_version));
        }
        if (b.latest_android_version !== undefined) {
          sets.push(`latest_android_version = $${i++}`);
          vals.push(String(b.latest_android_version));
        }
        if (b.latest_android_build !== undefined) {
          sets.push(`latest_android_build = $${i++}`);
          vals.push(Math.max(0, Math.trunc(Number(b.latest_android_build) || 0)));
        }
        if (b.play_store_url !== undefined) {
          sets.push(`play_store_url = $${i++}`);
          vals.push(String(b.play_store_url));
        }
        if (b.update_title !== undefined) {
          sets.push(`update_title = $${i++}`);
          vals.push(String(b.update_title));
        }
        if (b.update_message !== undefined) {
          sets.push(`update_message = $${i++}`);
          vals.push(String(b.update_message));
        }
        if (!sets.length) {
          await client.query('COMMIT');
          return { ok: true, version: await getConfigVersion(pool) };
        }
        sets.push(`updated_at = now()`);
        await client.query(`UPDATE app_settings SET ${sets.join(', ')} WHERE id = 1`, vals);
        const v = await bumpConfigVersion(client);
        await client.query('COMMIT');
        sse.notifyConfigVersion(v);
        const settings = await fetchAppUpdateSettings(pool);
        return { ok: true, version: v, appUpdate: buildAppUpdatePayload(settings) };
      } catch (e) {
        await client.query('ROLLBACK');
        throw e;
      } finally {
        client.release();
      }
    },
  );

  app.get('/api/v1/admin/settings', { preHandler: adminPre }, async () => {
    const r = await pool.query(
      `SELECT site_name, subscription_enabled, maintenance_mode, whatsapp_number,
              force_update_enabled, min_android_build, min_android_version,
              latest_android_version, latest_android_build, play_store_url,
              update_title, update_message, updated_at
       FROM app_settings WHERE id = 1`,
    );
    const updateSettings = await fetchAppUpdateSettings(pool);
    return {
      settings: r.rows[0],
      appUpdate: buildAppUpdatePayload(updateSettings),
    };
  });

  app.put<{ Params: { plan_key: string }; Body: Record<string, unknown> }>(
    '/api/v1/admin/pricing/:plan_key',
    { preHandler: adminPre },
    async (req, reply) => {
      const planKey = req.params.plan_key;
      if (!['gold', 'platinum', 'weekly'].includes(planKey)) {
        return reply.code(400).send({ error: 'Invalid plan_key' });
      }
      const b = req.body ?? {};
      const cur = await pool.query(`SELECT * FROM pricing_plans WHERE plan_key = $1`, [planKey]);
      if (!cur.rowCount) return reply.code(404).send({ error: 'Plan not found' });
      const row = cur.rows[0] as Record<string, unknown>;
      const name = (b.name as string) ?? String(row.name);
      const original_price = Number(b.original_price ?? row.original_price);
      const price = Number(b.price ?? row.price);
      const discount = Number(b.discount ?? row.discount);
      const duration_days = Number(b.duration_days ?? row.duration_days);
      const features = b.features !== undefined ? JSON.stringify(b.features) : JSON.stringify(row.features);
      const popular = b.popular !== undefined ? Boolean(b.popular) : Boolean(row.popular);
      const enabled = b.enabled !== undefined ? Boolean(b.enabled) : Boolean(row.enabled);
      const color_key = (b.color_key as string) ?? String(row.color_key);
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        await client.query(
          `UPDATE pricing_plans SET name=$1, original_price=$2, price=$3, discount=$4, duration_days=$5,
           features=$6::jsonb, popular=$7, enabled=$8, color_key=$9, updated_at=now() WHERE plan_key=$10`,
          [name, original_price, price, discount, duration_days, features, popular, enabled, color_key, planKey],
        );
        const v = await bumpConfigVersion(client);
        await client.query('COMMIT');
        sse.notifyConfigVersion(v);
        const out = await pool.query(`SELECT * FROM pricing_plans WHERE plan_key = $1`, [planKey]);
        return { ok: true, version: v, plan: out.rows[0] };
      } catch (e) {
        await client.query('ROLLBACK');
        throw e;
      } finally {
        client.release();
      }
    },
  );

  app.get('/api/v1/admin/channels', { preHandler: adminPre }, async () => {
    const r = await pool.query(
      `SELECT id, name, category, premium, live, status, thumbnail, stream_url, viewers, rating, drm, drm_clear_key, stream_referer, stream_origin, sort_order, updated_at
       FROM channels ORDER BY sort_order, name, id`,
    );
    return { channels: r.rows };
  });

  app.post<{ Body: Record<string, unknown> }>('/api/v1/admin/channels', { preHandler: adminPre }, async (req, reply) => {
    const b = req.body ?? {};
    if (!b.name || !b.category) return reply.code(400).send({ error: 'name and category required' });
    const id = (b.id as string) ?? `CH-${nanoid(8)}`;
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        `INSERT INTO channels (id, name, category, premium, live, status, thumbnail, stream_url, viewers, rating, drm, drm_clear_key, stream_referer, stream_origin, sort_order, updated_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15, now())`,
        [
          id,
          b.name,
          b.category,
          b.premium ?? true,
          b.live ?? false,
          b.status ?? 'active',
          b.thumbnail ?? '',
          String(b.stream_url ?? b.streamUrl ?? ''),
          Number(b.viewers ?? 0),
          String(b.rating ?? '5.0'),
          b.drm ?? 'none',
          String(b.drm_clear_key ?? b.drmClearKey ?? ''),
          cleanHeaderValue(b.stream_referer ?? b.streamReferer),
          cleanHeaderValue(b.stream_origin ?? b.streamOrigin),
          Number(b.sort_order ?? 0),
        ],
      );
      const v = await bumpConfigVersion(client);
      await client.query('COMMIT');
      sse.notifyConfigVersion(v);
      const row = await pool.query(`SELECT * FROM channels WHERE id = $1`, [id]);
      return reply.code(201).send({ ok: true, version: v, channel: row.rows[0] });
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  });

  app.patch<{ Params: { id: string }; Body: Record<string, unknown> }>(
    '/api/v1/admin/channels/:id',
    { preHandler: adminPre },
    async (req) => {
      const id = req.params.id;
      const b = req.body ?? {};
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const sets: string[] = [];
        const vals: unknown[] = [];
        let i = 1;
        const map: Record<string, string> = {
          name: 'name',
          category: 'category',
          premium: 'premium',
          live: 'live',
          status: 'status',
          thumbnail: 'thumbnail',
          stream_url: 'stream_url',
          streamUrl: 'stream_url',
          viewers: 'viewers',
          rating: 'rating',
          drm: 'drm',
          drm_clear_key: 'drm_clear_key',
          drmClearKey: 'drm_clear_key',
          stream_referer: 'stream_referer',
          streamReferer: 'stream_referer',
          stream_origin: 'stream_origin',
          streamOrigin: 'stream_origin',
          sort_order: 'sort_order',
        };
        const headerCols = new Set(['stream_referer', 'stream_origin']);
        for (const [k, col] of Object.entries(map)) {
          if (b[k] !== undefined) {
            sets.push(`${col} = $${i++}`);
            vals.push(headerCols.has(col) ? cleanHeaderValue(b[k]) : b[k]);
          }
        }
        if (!sets.length) {
          await client.query('COMMIT');
          const row = await pool.query(`SELECT * FROM channels WHERE id = $1`, [id]);
          return { ok: true, channel: row.rows[0] };
        }
        sets.push(`updated_at = now()`);
        vals.push(id);
        await client.query(`UPDATE channels SET ${sets.join(', ')} WHERE id = $${i}`, vals);
        const v = await bumpConfigVersion(client);
        await client.query('COMMIT');
        sse.notifyConfigVersion(v);
        const row = await pool.query(`SELECT * FROM channels WHERE id = $1`, [id]);
        return { ok: true, version: v, channel: row.rows[0] };
      } catch (e) {
        await client.query('ROLLBACK');
        throw e;
      } finally {
        client.release();
      }
    },
  );

  app.delete<{ Params: { id: string } }>('/api/v1/admin/channels/:id', { preHandler: adminPre }, async (req, reply) => {
    const id = decodeURIComponent(req.params.id).trim();
    if (!id) return reply.code(400).send({ error: 'id required' });
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const del = await client.query(`DELETE FROM channels WHERE id = $1`, [id]);
      if ((del.rowCount ?? 0) === 0) {
        await client.query('ROLLBACK');
        return reply.code(404).send({ error: 'channel not found', id });
      }
      const v = await bumpConfigVersion(client);
      await client.query('COMMIT');
      sse.notifyConfigVersion(v);
      return { ok: true, version: v, deleted: id };
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  });

  app.get<{ Querystring: { q?: string; limit?: string; premium?: string; filter?: string } }>(
    '/api/v1/admin/users',
    { preHandler: adminPre },
    async (req) => {
      const q = String(req.query?.q ?? '').trim();
      const filter = parseAdminUserFilter(req.query?.filter, req.query?.premium);
      // Search path skips the expensive batch premium repair — listing correctness > normalize.
      if (!q) await normalizeAllPremiumWindows(pool);
      const limitRaw = Number(req.query?.limit ?? 300);
      const limit = Number.isFinite(limitRaw) ? Math.min(Math.max(Math.trunc(limitRaw), 1), 5000) : 300;
      const { like, exact, compact } = parseAdminUserSearch(q);
      const searchWhere = `(${ADMIN_USER_SEARCH_WHERE})`;
      const where = `${searchWhere} AND ${ADMIN_USER_FILTER_SQL[filter]}`;
      const [r, countsRes, totalRes] = await Promise.all([
        pool.query(
          `SELECT id, name, phone, device_id, status, subscription, premium_until, admin_access_until, created_at
           FROM users
           WHERE ${where}
           ORDER BY ${ADMIN_USER_SEARCH_ORDER}
           LIMIT $4`,
          [like, exact, compact, limit],
        ),
        // Per-filter counts within the current search, so the filter chips show real totals.
        pool.query(`${adminUserCountsSelect()} FROM users WHERE ${searchWhere}`, [like, exact, compact]),
        pool.query(`SELECT COUNT(*)::int AS c FROM users`),
      ]);
      const total = Number((totalRes.rows[0] as { c: number }).c ?? r.rowCount ?? 0);
      const counts = readAdminUserCounts(countsRes.rows[0] as Record<string, unknown> | undefined);
      return {
        users: r.rows,
        total,
        matched: counts[filter],
        limit,
        filter,
        counts,
        premium_only: filter === 'premium',
        ...(filter === 'premium' ? { premium_total: counts.premium } : {}),
      };
    },
  );

  /** One round-trip for admin dashboard — parallel DB reads (faster than 7 separate HTTP calls). */
  app.get<{ Querystring: { q?: string; limit?: string; skip_users?: string } }>(
    '/api/v1/admin/sync',
    { preHandler: adminPre },
    async (req) => {
      const q = String(req.query?.q ?? '').trim();
      const skipUsers =
        String(req.query?.skip_users ?? '') === '1' ||
        String(req.query?.skip_users ?? '').toLowerCase() === 'true';
      // Skip heavy normalize while searching; still run on normal dashboard sync.
      if (!q && !skipUsers) await normalizeAllPremiumWindows(pool);
      const limitRaw = Number(req.query?.limit ?? 300);
      const limit = Number.isFinite(limitRaw) ? Math.min(Math.max(Math.trunc(limitRaw), 1), 5000) : 300;
      const { like, exact, compact } = parseAdminUserSearch(q);
      const usersQuery = skipUsers
        ? Promise.resolve({ rows: [] as unknown[], rowCount: 0 })
        : pool.query(
            `SELECT id, name, phone, device_id, status, subscription, premium_until, admin_access_until, created_at
             FROM users
             WHERE ${ADMIN_USER_SEARCH_WHERE}
             ORDER BY ${ADMIN_USER_SEARCH_ORDER}
             LIMIT $4`,
            [like, exact, compact, limit],
          );
      const [
        usersRes,
        usersTotalRes,
        channelsRes,
        slidesRes,
        txRes,
        notiRes,
        logsRes,
        subscriptions,
        stats,
      ] = await Promise.all([
        usersQuery,
        pool.query(`SELECT COUNT(*)::int AS c FROM users`),
        pool.query(
          `SELECT id, name, category, premium, live, status, thumbnail, stream_url, viewers, rating, drm, drm_clear_key, stream_referer, stream_origin, sort_order, updated_at
           FROM channels ORDER BY sort_order, name, id`,
        ),
        pool.query(
          `SELECT id, title, subtitle, image_url, premium, active, sort_order, updated_at
           FROM slides ORDER BY sort_order, id`,
        ),
        pool.query(
          `SELECT t.*, COALESCE(u.name, 'Viewer') AS user_name
           FROM transactions t
           LEFT JOIN users u ON u.id = t.user_id
           ORDER BY t.created_at DESC NULLS LAST
           LIMIT 1000`,
        ),
        pool.query(`SELECT * FROM notifications ORDER BY created_at DESC NULLS LAST LIMIT 100`),
        pool.query(
          `SELECT id, admin_name, action, details, created_at FROM admin_logs ORDER BY created_at DESC NULLS LAST LIMIT 200`,
        ),
        fetchAdminSubscriptions(pool),
        fetchAdminStatsOverview(pool),
      ]);
      return {
        users: usersRes.rows,
        users_total: Number((usersTotalRes.rows[0] as { c: number }).c ?? usersRes.rowCount ?? 0),
        channels: channelsRes.rows,
        slides: slidesRes.rows,
        transactions: txRes.rows,
        notifications: notiRes.rows,
        logs: logsRes.rows,
        subscriptions,
        stats,
      };
    },
  );

  app.get('/api/v1/admin/stats/overview', { preHandler: adminPre }, async () => {
    const stats = await fetchAdminStatsOverview(pool);
    return { stats };
  });

  app.get('/api/v1/admin/subscriptions', { preHandler: adminPre }, async () => {
    const subscriptions = await fetchAdminSubscriptions(pool);
    return { subscriptions };
  });

  app.get('/api/v1/admin/logs', { preHandler: adminPre }, async () => {
    const r = await pool.query(
      `SELECT id, admin_name, action, details, created_at FROM admin_logs ORDER BY created_at DESC LIMIT 200`,
    );
    return { logs: r.rows };
  });

  app.patch<{ Params: { id: string }; Body: Record<string, unknown> }>(
    '/api/v1/admin/users/:id',
    { preHandler: adminPre },
    async (req) => {
      const id = req.params.id;
      const b = req.body ?? {};
      const sets: string[] = [];
      const vals: unknown[] = [];
      let i = 1;
      if (b.name !== undefined) {
        sets.push(`name = $${i++}`);
        vals.push(b.name);
      }
      if (b.status !== undefined) {
        sets.push(`status = $${i++}`);
        vals.push(b.status);
      }
      if (b.subscription !== undefined) {
        sets.push(`subscription = $${i++}`);
        vals.push(b.subscription);
        // When explicitly revoking to free, also wipe premium windows unless caller overrides them.
        if (b.subscription === 'free') {
          if (b.premium_until === undefined) {
            sets.push(`premium_until = NULL`);
          }
          if (b.admin_access_until === undefined) {
            sets.push(`admin_access_until = NULL`);
          }
        }
        // Never allow subscription='premium' with a NULL forever window — materialize 30 days
        // unless the caller also provides premium_until / admin_access_until.
        if (
          b.subscription === 'premium' &&
          b.premium_until === undefined &&
          b.admin_access_until === undefined
        ) {
          sets.push(`premium_until = CASE
            WHEN premium_until IS NOT NULL AND premium_until > now() THEN premium_until
            WHEN admin_access_until IS NOT NULL AND admin_access_until > now() THEN premium_until
            ELSE now() + interval '30 days'
          END`);
        }
      }
      if (b.admin_access_until !== undefined) {
        sets.push(`admin_access_until = $${i++}`);
        vals.push(b.admin_access_until === null ? null : new Date(String(b.admin_access_until)));
      }
      if (b.premium_until !== undefined) {
        sets.push(`premium_until = $${i++}`);
        vals.push(b.premium_until === null ? null : new Date(String(b.premium_until)));
      }
      if (!sets.length) {
        const row = await pool.query(`SELECT * FROM users WHERE id = $1`, [id]);
        return { user: row.rows[0] };
      }
      vals.push(id);
      await pool.query(`UPDATE users SET ${sets.join(', ')} WHERE id = $${i}`, vals);
      const row = await pool.query(`SELECT * FROM users WHERE id = $1`, [id]);
      const v = await bumpConfigVersion(pool);
      sse.notifyConfigVersion(v);
      return { ok: true, version: v, user: row.rows[0] };
    },
  );

  /** Stack admin premium time using server clock (exact expiry in DB). */
  app.post<{ Params: { id: string }; Body: Record<string, unknown> }>(
    '/api/v1/admin/users/:id/grant-access',
    { preHandler: adminPre },
    async (req, reply) => {
      const id = req.params.id;
      const b = req.body ?? {};
      let durationMs = Number(b.duration_ms);
      if (!Number.isFinite(durationMs) || durationMs < 1000) {
        const hours = Number(b.hours ?? 0);
        const days = Number(b.days ?? 0);
        const weeks = Number(b.weeks ?? 0);
        const months = Number(b.months ?? 0);
        durationMs =
          hours * 3_600_000 +
          days * 86_400_000 +
          weeks * 7 * 86_400_000 +
          months * 30 * 86_400_000;
      }
      if (!Number.isFinite(durationMs) || durationMs < 1000) {
        return reply.code(400).send({ error: 'duration_ms or hours/days/weeks/months required' });
      }
      const secs = durationMs / 1000;
      const r = await pool.query(
        `UPDATE users SET admin_access_until =
           GREATEST(COALESCE(admin_access_until, now()), now()) + ($2::double precision * interval '1 second')
         WHERE id = $1
         RETURNING id, name, phone, device_id, status, subscription, premium_until, admin_access_until, created_at`,
        [id, secs],
      );
      if (!r.rowCount) return reply.code(404).send({ error: 'user not found' });
      const v = await bumpConfigVersion(pool);
      sse.notifyConfigVersion(v);
      const user = r.rows[0] as { name: string; admin_access_until: Date | null };
      const adminName = (() => {
        try { return (req.user as { sub?: string })?.sub ?? 'admin'; } catch { return 'admin'; }
      })();
      pool.query(
        `INSERT INTO admin_logs (id, admin_name, action, details, created_at) VALUES ($1,$2,$3,$4,now())`,
        [
          `LOG-${nanoid(10)}`,
          adminName,
          'grant_premium',
          `Granted ${Math.round(durationMs / 60000)} min premium to "${user.name}" (id:${id}); expires ${user.admin_access_until ? new Date(user.admin_access_until).toISOString() : 'n/a'}`,
        ],
      ).catch(() => {});
      return {
        ok: true,
        version: v,
        user: r.rows[0],
        admin_access_until: user.admin_access_until
          ? new Date(user.admin_access_until).toISOString()
          : null,
      };
    },
  );

  /** Remove all premium access (paid window, admin grant, legacy subscription flag). */
  app.post<{ Params: { id: string } }>(
    '/api/v1/admin/users/:id/revoke-premium',
    { preHandler: adminPre, attachValidation: true },
    async (req, reply) => {
      const id = req.params.id;
      const r = await pool.query(
        `UPDATE users
         SET subscription = 'free', premium_until = NULL, admin_access_until = NULL
         WHERE id = $1
         RETURNING id, name, phone, device_id, status, subscription, premium_until, admin_access_until, created_at`,
        [id],
      );
      if (!r.rowCount) return reply.code(404).send({ error: 'user not found' });
      const v = await bumpConfigVersion(pool);
      sse.notifyConfigVersion(v);
      const revokedUser = r.rows[0] as { name: string };
      const adminName = (() => {
        try { return (req.user as { sub?: string })?.sub ?? 'admin'; } catch { return 'admin'; }
      })();
      pool.query(
        `INSERT INTO admin_logs (id, admin_name, action, details, created_at) VALUES ($1,$2,$3,$4,now())`,
        [
          `LOG-${nanoid(10)}`,
          adminName,
          'revoke_premium',
          `Revoked all premium access for "${revokedUser.name}" (id:${id})`,
        ],
      ).catch(() => {});
      return { ok: true, version: v, user: r.rows[0] };
    },
  );

  /** Bulk-remove premium so selected viewers must pay again. */
  app.post<{ Body: Record<string, unknown> }>(
    '/api/v1/admin/users/bulk-revoke-premium',
    { preHandler: adminPre, attachValidation: true },
    async (req, reply) => {
      const b = req.body ?? {};
      const rawIds = Array.isArray(b.user_ids)
        ? b.user_ids
        : Array.isArray(b.ids)
          ? b.ids
          : [];
      const ids = [
        ...new Set(
          rawIds
            .map((v) => String(v ?? '').trim())
            .filter((id) => id.length > 0 && id.length < 128),
        ),
      ];
      if (!ids.length) {
        return reply.code(400).send({ error: 'user_ids required (non-empty array)' });
      }
      if (ids.length > 2000) {
        return reply.code(400).send({ error: 'too many user_ids (max 2000)' });
      }

      const r = await pool.query(
        `UPDATE users
         SET subscription = 'free', premium_until = NULL, admin_access_until = NULL
         WHERE id = ANY($1::text[])
         RETURNING id, name, phone, device_id, status, subscription, premium_until, admin_access_until, created_at`,
        [ids],
      );
      const revoked = r.rows as Array<{ id: string; name: string }>;
      const revokedIds = new Set(revoked.map((u) => u.id));
      const missing = ids.filter((id) => !revokedIds.has(id));

      const v = await bumpConfigVersion(pool);
      sse.notifyConfigVersion(v);

      const adminName = (() => {
        try {
          return (req.user as { sub?: string })?.sub ?? 'admin';
        } catch {
          return 'admin';
        }
      })();
      const sample = revoked
        .slice(0, 8)
        .map((u) => u.name || u.id)
        .join(', ');
      pool
        .query(
          `INSERT INTO admin_logs (id, admin_name, action, details, created_at) VALUES ($1,$2,$3,$4,now())`,
          [
            `LOG-${nanoid(10)}`,
            adminName,
            'bulk_revoke_premium',
            `Revoked premium for ${revoked.length} user(s)` +
              (sample ? `: ${sample}${revoked.length > 8 ? '…' : ''}` : '') +
              (missing.length ? `; missing: ${missing.length}` : ''),
          ],
        )
        .catch(() => {});

      return {
        ok: true,
        version: v,
        revoked_count: revoked.length,
        requested_count: ids.length,
        missing_ids: missing,
        users: revoked,
      };
    },
  );

  app.post<{ Body: Record<string, unknown> }>('/api/v1/admin/users', { preHandler: adminPre }, async (req, reply) => {
    const b = req.body ?? {};
    const id = (b.id as string) ?? `USR-${nanoid(10)}`;
    await pool.query(
      `INSERT INTO users (id, name, phone, device_id, status, subscription, admin_access_until, created_at)
       VALUES ($1,$2,$3,$4,$5,$6,$7, now())`,
      [
        id,
        b.name,
        b.phone,
        b.device_id ?? null,
        b.status ?? 'active',
        b.subscription ?? 'free',
        b.admin_access_until ? new Date(String(b.admin_access_until)) : null,
      ],
    );
    const row = await pool.query(`SELECT * FROM users WHERE id = $1`, [id]);
    return reply.code(201).send({ user: row.rows[0] });
  });

  app.get('/api/v1/admin/payments', { preHandler: adminPre }, async () => {
    const r = await pool.query(`SELECT * FROM payments ORDER BY created_at DESC LIMIT 200`);
    return { payments: r.rows };
  });

  app.get('/api/v1/admin/transactions', { preHandler: adminPre }, async () => {
    const r = await pool.query(
      `SELECT t.*, COALESCE(u.name, 'Viewer') AS user_name
       FROM transactions t
       LEFT JOIN users u ON u.id = t.user_id
       ORDER BY t.created_at DESC
       LIMIT 500`,
    );
    return { transactions: r.rows };
  });

  app.get('/api/v1/admin/revenue/summary', { preHandler: adminPre }, async () => {
    // Daily total in Tanzania time (Africa/Dar_es_Salaam) — resets at 00:00 EAT.
    const r = await pool.query(
      `SELECT
         COALESCE(SUM(amount) FILTER (
           WHERE status = 'completed'
             AND COALESCE(completed_at, created_at) >=
               (date_trunc('day', now() AT TIME ZONE 'Africa/Dar_es_Salaam') AT TIME ZONE 'Africa/Dar_es_Salaam')
             AND COALESCE(completed_at, created_at) <
               (date_trunc('day', now() AT TIME ZONE 'Africa/Dar_es_Salaam') AT TIME ZONE 'Africa/Dar_es_Salaam'
                + interval '1 day')
         ), 0) AS total_revenue,
         COUNT(*) FILTER (
           WHERE status = 'completed'
             AND COALESCE(completed_at, created_at) >=
               (date_trunc('day', now() AT TIME ZONE 'Africa/Dar_es_Salaam') AT TIME ZONE 'Africa/Dar_es_Salaam')
             AND COALESCE(completed_at, created_at) <
               (date_trunc('day', now() AT TIME ZONE 'Africa/Dar_es_Salaam') AT TIME ZONE 'Africa/Dar_es_Salaam'
                + interval '1 day')
         ) AS completed_transactions
       FROM transactions`,
    );
    return {
      revenue: Number(r.rows[0]?.total_revenue ?? 0),
      completed_transactions: Number(r.rows[0]?.completed_transactions ?? 0),
      currency: 'TZS',
      timezone: 'Africa/Dar_es_Salaam',
      period: 'today',
    };
  });

  // Notification compose, push health and subscription reminders live in adminNotifications.ts.
  registerAdminNotificationRoutes(app, { pool, env, adminPre });
  registerAdminPaymentRoutes(app, { pool, env, adminPre, onPremiumGranted: notifyClientsAfterPremiumGrant });
  registerOfferRoutes(app, { pool, sse, adminPre });
  registerPartnerPushRoutes(app, { pool, env });

  let stopReconciler = () => {};
  app.addHook('onReady', async () => {
    stopReconciler = startPendingPaymentReconciler({
      pool,
      env,
      log: app.log,
      onPremiumGranted: notifyClientsAfterPremiumGrant,
    });
  });
  app.addHook('onClose', async () => stopReconciler());

  app.get('/api/v1/admin/slides', { preHandler: adminPre }, async () => {
    const r = await pool.query(
      `SELECT id, title, subtitle, image_url, premium, active, sort_order, updated_at
       FROM slides ORDER BY sort_order, id`,
    );
    return { slides: r.rows };
  });

  app.post<{ Body: Record<string, unknown> }>('/api/v1/admin/slides', { preHandler: adminPre }, async (req, reply) => {
    const b = req.body ?? {};
    const title = String(b.title ?? '').trim();
    const imageUrl = String(b.image_url ?? '').trim();
    if (!title || !imageUrl) return reply.code(400).send({ error: 'title and image_url required' });
    const id = (b.id as string) ?? `SL-${nanoid(8)}`;
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        `INSERT INTO slides (id, title, subtitle, image_url, premium, active, sort_order, updated_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7, now())`,
        [
          id,
          title,
          String(b.subtitle ?? ''),
          imageUrl,
          Boolean(b.premium ?? false),
          Boolean(b.active ?? true),
          Number(b.sort_order ?? 0),
        ],
      );
      const v = await bumpConfigVersion(client);
      await client.query('COMMIT');
      sse.notifyConfigVersion(v);
      const row = await pool.query(`SELECT * FROM slides WHERE id = $1`, [id]);
      return reply.code(201).send({ ok: true, version: v, slide: row.rows[0] });
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  });

  app.patch<{ Params: { id: string }; Body: Record<string, unknown> }>(
    '/api/v1/admin/slides/:id',
    { preHandler: adminPre },
    async (req) => {
      const id = req.params.id;
      const b = req.body ?? {};
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const sets: string[] = [];
        const vals: unknown[] = [];
        let i = 1;
        const map: Record<string, string> = {
          title: 'title',
          subtitle: 'subtitle',
          image_url: 'image_url',
          premium: 'premium',
          active: 'active',
          sort_order: 'sort_order',
        };
        for (const [k, col] of Object.entries(map)) {
          if (b[k] !== undefined) {
            sets.push(`${col} = $${i++}`);
            vals.push(b[k]);
          }
        }
        if (!sets.length) {
          await client.query('COMMIT');
          const row = await pool.query(`SELECT * FROM slides WHERE id = $1`, [id]);
          return { ok: true, slide: row.rows[0] };
        }
        sets.push(`updated_at = now()`);
        vals.push(id);
        await client.query(`UPDATE slides SET ${sets.join(', ')} WHERE id = $${i}`, vals);
        const v = await bumpConfigVersion(client);
        await client.query('COMMIT');
        sse.notifyConfigVersion(v);
        const row = await pool.query(`SELECT * FROM slides WHERE id = $1`, [id]);
        return { ok: true, version: v, slide: row.rows[0] };
      } catch (e) {
        await client.query('ROLLBACK');
        throw e;
      } finally {
        client.release();
      }
    },
  );

  app.delete<{ Params: { id: string } }>('/api/v1/admin/slides/:id', { preHandler: adminPre }, async (req, reply) => {
    const id = decodeURIComponent(req.params.id).trim();
    if (!id) return reply.code(400).send({ error: 'id required' });
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const del = await client.query(`DELETE FROM slides WHERE id = $1`, [id]);
      if ((del.rowCount ?? 0) === 0) {
        await client.query('ROLLBACK');
        return reply.code(404).send({ error: 'slide not found', id });
      }
      const v = await bumpConfigVersion(client);
      await client.query('COMMIT');
      sse.notifyConfigVersion(v);
      return { ok: true, version: v, deleted: id };
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  });
}
