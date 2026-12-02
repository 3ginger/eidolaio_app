ALTER TABLE eidola.users ADD COLUMN previous_generated_username varchar(50);
CREATE UNIQUE INDEX users_previous_generated_username ON eidola.users(previous_generated_username)
  WHERE previous_generated_username IS NOT NULL;

DO $$
DECLARE
  profile record;
  handle text;
BEGIN
  FOR profile IN SELECT id, username FROM eidola.users
    WHERE username ~ '^user_[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
  LOOP
    handle := 'cloud-finder-' || profile.id;
    WHILE EXISTS (SELECT FROM eidola.users WHERE username = handle) LOOP
      handle := 'cloud-finder-' || profile.id || '-' || substr(gen_random_uuid()::text,1,6);
    END LOOP;
    UPDATE eidola.users SET previous_generated_username = username, username = handle WHERE id = profile.id;
  END LOOP;
END $$;
