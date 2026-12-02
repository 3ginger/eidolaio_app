CREATE UNIQUE INDEX IF NOT EXISTS media_asset_upload_hash
  ON eidola.media_assets(owner_id,sha256) WHERE object_path LIKE 'uploads/%';
