CREATE TABLE IF NOT EXISTS eidola.media_assets (
  key text PRIMARY KEY,
  owner_id integer REFERENCES eidola.users(id) ON DELETE SET NULL,
  status text NOT NULL CHECK (status IN ('pending','approved','rejected')),
  object_path text NOT NULL UNIQUE,
  content_type text NOT NULL,
  bytes bigint NOT NULL CHECK (bytes >= 0),
  sha256 text,
  categories text[] NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE eidola.media_assets ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS media_assets_owner_idx ON eidola.media_assets(owner_id, created_at DESC);
