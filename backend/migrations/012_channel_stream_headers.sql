-- Optional per-channel Referer / Origin. When set, the playback server sends them
-- to the gateway page (.php / embed) and to every media request (.mpd, .m3u8, files).
-- Empty means "work it out automatically" (gateway page, token, or the CDN's own host).

ALTER TABLE channels
  ADD COLUMN IF NOT EXISTS stream_referer text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS stream_origin text NOT NULL DEFAULT '';
