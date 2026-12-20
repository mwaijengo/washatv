-- Promotional offers created by admin (free watching channels or price discount)
-- and per-device claims tracking.

CREATE TABLE IF NOT EXISTS offers (
  id text PRIMARY KEY,
  title text NOT NULL,
  description text NOT NULL DEFAULT '',
  offer_type text NOT NULL CHECK (offer_type IN ('free_access', 'price_discount')),
  plan_key text,
  original_price double precision NOT NULL DEFAULT 0,
  offer_price double precision NOT NULL DEFAULT 0,
  duration_value int NOT NULL DEFAULT 1 CHECK (duration_value > 0),
  duration_unit text NOT NULL DEFAULT 'days' CHECK (duration_unit IN ('hours', 'days', 'weeks')),
  max_claims int NOT NULL DEFAULT 100 CHECK (max_claims >= 0),
  claimed_count int NOT NULL DEFAULT 0 CHECK (claimed_count >= 0),
  expires_at timestamptz NOT NULL,
  published boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_offers_published_expires ON offers (published, expires_at DESC);
CREATE INDEX IF NOT EXISTS idx_offers_created ON offers (created_at DESC);

CREATE TABLE IF NOT EXISTS offer_claims (
  id text PRIMARY KEY,
  offer_id text NOT NULL REFERENCES offers(id) ON DELETE CASCADE,
  user_id text REFERENCES users(id) ON DELETE SET NULL,
  device_id text NOT NULL,
  status text NOT NULL DEFAULT 'claimed' CHECK (status IN ('claimed', 'paid', 'pending')),
  order_id text,
  granted_until timestamptz,
  claimed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (offer_id, device_id)
);

CREATE INDEX IF NOT EXISTS idx_offer_claims_offer ON offer_claims (offer_id, claimed_at DESC);
CREATE INDEX IF NOT EXISTS idx_offer_claims_device ON offer_claims (device_id);
