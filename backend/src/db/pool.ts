import pg from 'pg';

export type DbPool = pg.Pool;

export type CreatePoolOptions = {
  onError?: (err: Error) => void;
};

export function createPool(connectionString: string, opts: CreatePoolOptions = {}): DbPool {
  const maxLifetimeSeconds = Number(process.env.PG_POOL_MAX_LIFETIME_SECONDS ?? 240);
  const pool = new pg.Pool({
    connectionString,
    max: Number(process.env.PG_POOL_MAX ?? 20),
    idleTimeoutMillis: 30_000,
    connectionTimeoutMillis: 10_000,
    keepAlive: true,
    keepAliveInitialDelayMillis: 10_000,
    // Recycle long-lived busy connections before Railway's ~5 min internal network drop.
    maxLifetimeSeconds: Number.isFinite(maxLifetimeSeconds) && maxLifetimeSeconds >= 0 ? maxLifetimeSeconds : 240,
    allowExitOnIdle: true,
  });

  // node-postgres emits 'error' on the Pool when an idle client disconnects unexpectedly;
  // without a listener, Node.js terminates the process with an unhandled 'error' event.
  pool.on('error', (err) => {
    if (opts.onError) {
      opts.onError(err);
    } else {
      console.error('[pg-pool] idle client error:', err);
    }
  });

  return pool;
}
