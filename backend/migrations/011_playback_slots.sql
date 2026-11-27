-- Short ids for CDN urls. The phone only ever requests /api/playback/m/:id
-- so a long signed segment url cannot come back as HTTP 414.

CREATE TABLE IF NOT EXISTS playback_slots (
  id text PRIMARY KEY,
  kind text NOT NULL CHECK (kind IN ('file', 'dir')),
  url text NOT NULL,
  referer text NOT NULL DEFAULT '',
  origin text NOT NULL DEFAULT '',
  expires_at timestamptz NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_playback_slots_expires ON playback_slots (expires_at);
