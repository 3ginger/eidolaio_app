import { randomUUID } from 'node:crypto'
import type { PoolClient } from 'pg'
import { query } from './db.js'

export const mediaLimits = { perMinute: 10, per24Hours: 100, concurrent: 2 }
export class MediaLimitError extends Error {
  constructor(readonly retryAfter: number) { super('Too many image requests. Please try again later.') }
}

// Call inside a transaction. The owner lock serializes admissions across API instances.
export async function reserveMedia(client: PoolClient, owner: number) {
  await client.query('SELECT pg_advisory_xact_lock(7431001, $1::integer)', [owner])
  await client.query("DELETE FROM eidola.media_admissions WHERE owner_id=$1 AND started_at <= statement_timestamp()-interval '24 hours'", [owner])
  const { rows } = await client.query<{wait: number | null}>(`
    SELECT ceil(extract(epoch FROM greatest(
      CASE WHEN count(*) >= $2 THEN min(started_at) + interval '24 hours' END,
      CASE WHEN count(*) FILTER (WHERE recent) >= $3 THEN min(started_at) FILTER (WHERE recent) + interval '1 minute' END,
      CASE WHEN count(*) FILTER (WHERE lease_until > statement_timestamp()) >= $4 THEN statement_timestamp() + interval '2 seconds' END
    ) - statement_timestamp()))::integer AS wait
    FROM (SELECT *, started_at > statement_timestamp() - interval '1 minute' AS recent
          FROM eidola.media_admissions WHERE owner_id=$1) AS admissions`,
    [owner, mediaLimits.per24Hours, mediaLimits.perMinute, mediaLimits.concurrent])
  if (rows[0].wait !== null) throw new MediaLimitError(Math.max(1, rows[0].wait))
  const id = randomUUID()
  // Expires after the maximum possible function lifetime if a worker is killed.
  await client.query("INSERT INTO eidola.media_admissions(id, owner_id, lease_until) VALUES ($1,$2,clock_timestamp()+interval '1 hour')", [id, owner])
  return id
}

export async function runReservedMedia<T>(id: string, work: () => Promise<T>): Promise<T> {
  try {
    return await work()
  } finally {
    await query('UPDATE eidola.media_admissions SET lease_until=NULL WHERE id=$1', [id])
  }
}
