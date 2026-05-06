-- =============================================================================
-- Example 01: Service role vs anon
-- See: patterns/01-service-role-vs-anon.md
--
-- This file isn't a runnable migration; it shows the role behavior you can
-- reproduce in the SQL editor with `SET ROLE`. Copy the relevant section
-- and run it against your project to feel the difference between the two
-- roles.
-- =============================================================================

-- A small table with RLS on and a public read policy.
CREATE TABLE IF NOT EXISTS demo_articles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  published boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE demo_articles ENABLE ROW LEVEL SECURITY;

CREATE POLICY "demo_articles: read published"
  ON demo_articles FOR SELECT TO anon, authenticated
  USING (published = true);

-- Seed: one published, one draft.
INSERT INTO demo_articles (title, published) VALUES
  ('Public article', true),
  ('Draft article', false)
ON CONFLICT DO NOTHING;

-- =============================================================================
-- Behavior under each role
-- =============================================================================

-- As anon (browser, public visitor):
SET ROLE anon;
SELECT title, published FROM demo_articles;
-- Expected: only 'Public article'

INSERT INTO demo_articles (title) VALUES ('anon attempt');
-- Expected: ERROR: new row violates row-level security policy for table "demo_articles"
-- (because no INSERT policy exists for anon)
RESET ROLE;

-- As service_role (server-side trusted code):
SET ROLE service_role;
SELECT title, published FROM demo_articles;
-- Expected: both rows (RLS bypassed)

INSERT INTO demo_articles (title, published) VALUES ('service insert', true);
-- Expected: INSERT 0 1 (RLS bypassed, write succeeds)
RESET ROLE;

-- =============================================================================
-- Cleanup (optional; comment out if you want to inspect):
-- DROP TABLE demo_articles;
-- =============================================================================
