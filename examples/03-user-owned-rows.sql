-- =============================================================================
-- Example 03: User-owned rows
-- See: patterns/03-user-owned-rows.md
--
-- Each row belongs to exactly one user. Users can only read, write, update,
-- and delete their own rows. The DEFAULT auth.uid() means clients don't
-- need to pass user_id on insert; the WITH CHECK clauses prevent claiming
-- someone else's row.
-- =============================================================================

CREATE TABLE IF NOT EXISTS user_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid()
    REFERENCES auth.users(id) ON DELETE CASCADE,
  title text NOT NULL,
  body text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS user_documents_user_id_idx
  ON user_documents(user_id);

ALTER TABLE user_documents ENABLE ROW LEVEL SECURITY;

CREATE POLICY "user_documents: read own"
  ON user_documents FOR SELECT TO authenticated
  USING (user_id = auth.uid());

CREATE POLICY "user_documents: insert own"
  ON user_documents FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "user_documents: update own"
  ON user_documents FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "user_documents: delete own"
  ON user_documents FOR DELETE TO authenticated
  USING (user_id = auth.uid());

-- Updated_at trigger (optional but recommended):
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

CREATE TRIGGER user_documents_set_updated_at
  BEFORE UPDATE ON user_documents
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- =============================================================================
-- Verification
-- =============================================================================

-- Simulate user A:
SET request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SET ROLE authenticated;

INSERT INTO user_documents (title, body)
VALUES ('A''s first doc', 'visible only to A');

-- Try to set someone else's user_id (should fail):
INSERT INTO user_documents (user_id, title)
VALUES ('00000000-0000-0000-0000-000000000002', 'leak attempt');
-- Expected: ERROR: new row violates row-level security policy

SELECT title FROM user_documents;
-- Expected: only A's row

RESET ROLE;
RESET request.jwt.claim.sub;

-- Simulate user B:
SET request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
SET ROLE authenticated;

SELECT title FROM user_documents;
-- Expected: 0 rows (A's docs are not visible to B)

RESET ROLE;
RESET request.jwt.claim.sub;
