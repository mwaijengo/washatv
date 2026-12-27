/**
 * Regression checks for PostgreSQL pool error handling and resilience options.
 * Run: npx tsx src/db/pool.test.ts
 */
import assert from 'node:assert/strict';
import { createPool } from './pool.js';

const captured: Error[] = [];
const pool = createPool('postgres://postgres:postgres@127.0.0.1:5432/washa_test', {
  onError: (err) => captured.push(err),
});

assert.equal(pool.listenerCount('error'), 1);
assert.equal(pool.options.keepAlive, true);
assert.equal(pool.options.keepAliveInitialDelayMillis, 10_000);
assert.equal(pool.options.maxLifetimeSeconds, 240);

// Simulate pg-pool emitting an idle client disconnect error — must not crash Node.
const disconnectErr = new Error('Connection terminated unexpectedly');
assert.doesNotThrow(() => {
  pool.emit('error', disconnectErr);
});
assert.equal(captured.length, 1);
assert.equal(captured[0], disconnectErr);

await pool.end();
console.log('pool tests passed');
