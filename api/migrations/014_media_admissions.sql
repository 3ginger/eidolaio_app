CREATE TABLE eidola.media_admissions (
  id uuid PRIMARY KEY,
  owner_id integer NOT NULL REFERENCES eidola.users(id) ON DELETE CASCADE,
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  lease_until timestamptz
);
CREATE INDEX media_admissions_owner_started ON eidola.media_admissions (owner_id, started_at);
ALTER TABLE eidola.media_admissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON eidola.media_admissions FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'eidola_api') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON eidola.media_admissions TO eidola_api;
    CREATE POLICY api_admissions ON eidola.media_admissions FOR ALL TO eidola_api
      USING (true) WITH CHECK (true);
  END IF;
END $$;
