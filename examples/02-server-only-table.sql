-- =============================================================================
-- Example 02: Server-only table
-- See: patterns/02-server-only-tables.md
--
-- A table that only your server-side cron and webhook handlers ever touch.
-- RLS is explicitly DISABLED so the (rare) future case of "someone enables
-- 'default RLS for new tables' in the project" doesn't silently break inserts.
-- =============================================================================

CREATE TABLE IF NOT EXISTS audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor text NOT NULL,
  action text NOT NULL,
  target_id text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS audit_log_actor_idx ON audit_log(actor, created_at DESC);
CREATE INDEX IF NOT EXISTS audit_log_action_idx ON audit_log(action, created_at DESC);

-- Server-only: no RLS, no anon/authenticated grants. Service role bypasses
-- RLS by design and has implicit grants on public tables, so writes from
-- server code work without policies. Browsers can't reach this table because
-- the anon key has no INSERT/SELECT/UPDATE/DELETE grant via the Data API.
ALTER TABLE audit_log DISABLE ROW LEVEL SECURITY;

-- =============================================================================
-- Verification
-- =============================================================================

-- RLS is off:
SELECT relname, relrowsecurity
FROM pg_class
WHERE relname = 'audit_log';
-- Expected: relrowsecurity = false

-- Anon can't write:
SET ROLE anon;
INSERT INTO audit_log (actor, action) VALUES ('attacker', 'sneaky');
-- Expected: ERROR: permission denied for table audit_log
RESET ROLE;

-- Service role can write:
SET ROLE service_role;
INSERT INTO audit_log (actor, action, target_id, metadata)
VALUES ('cron', 'scrape_completed', 'job-123', '{"items": 47}'::jsonb);
SELECT actor, action FROM audit_log WHERE target_id = 'job-123';
-- Expected: 1 row
RESET ROLE;
