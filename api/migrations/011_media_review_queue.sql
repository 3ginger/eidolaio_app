ALTER TABLE eidola.media_assets
  ADD COLUMN IF NOT EXISTS retry_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS attempts integer NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS media_review_queue_idx ON eidola.media_assets(retry_at)
  WHERE status = 'pending' AND object_path LIKE 'uploads/%';
