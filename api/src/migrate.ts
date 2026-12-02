import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import pool, { transaction } from './services/db.js'

const migrationsDir = join(dirname(fileURLToPath(import.meta.url)), '../migrations')

async function migrate() {
  await transaction(async client => {
    await client.query("SELECT pg_advisory_xact_lock(hashtext('eidola.migrations'))")
    await client.query('CREATE SCHEMA IF NOT EXISTS eidola')
    await client.query(`
      CREATE TABLE IF NOT EXISTS eidola.migrations (
        id SERIAL PRIMARY KEY,
        filename VARCHAR(255) UNIQUE NOT NULL,
        applied_at TIMESTAMP DEFAULT NOW()
      )
    `)

    const applied = await client.query('SELECT filename FROM eidola.migrations')
    const appliedSet = new Set(applied.rows.map(row => row.filename))
    const files = readdirSync(migrationsDir).filter(file => file.endsWith('.sql')).sort()
    for (const file of files) {
      if (appliedSet.has(file)) continue
      console.log(`Applying ${file}...`)
      await client.query(readFileSync(join(migrationsDir, file), 'utf8'))
      await client.query('INSERT INTO eidola.migrations (filename) VALUES ($1)', [file])
    }
  })
}

try {
  await migrate()
  console.log('Migration completed successfully')
} catch (error) {
  console.error('Migration failed:', error)
  process.exitCode = 1
} finally {
  await pool?.end()
}
