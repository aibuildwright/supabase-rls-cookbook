-- =============================================================================
-- Example 05: Multi-tenant isolation
-- See: patterns/05-multi-tenant-isolation.md
--
-- One database, many organizations. Users belong to organizations via the
-- organization_members join table. Domain rows scoped by organization_id;
-- policies verify membership before granting access.
-- =============================================================================

CREATE TABLE IF NOT EXISTS organizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS organization_members (
  organization_id uuid NOT NULL
    REFERENCES organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL
    REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL DEFAULT 'member'
    CHECK (role IN ('owner', 'admin', 'member')),
  joined_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id, user_id)
);

CREATE INDEX IF NOT EXISTS organization_members_user_id_idx
  ON organization_members(user_id);

ALTER TABLE organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE organization_members ENABLE ROW LEVEL SECURITY;

-- Helper function: returns the set of org IDs the current user belongs to.
-- SECURITY DEFINER + STABLE lets Postgres cache the result within a query
-- and bypasses RLS on organization_members for the lookup itself.
CREATE OR REPLACE FUNCTION user_org_ids()
RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT organization_id FROM organization_members
  WHERE user_id = auth.uid()
$$;

-- Users see organizations they belong to.
CREATE POLICY "organizations: read own"
  ON organizations FOR SELECT TO authenticated
  USING (id IN (SELECT user_org_ids()));

-- Users see their own membership rows.
CREATE POLICY "organization_members: read own"
  ON organization_members FOR SELECT TO authenticated
  USING (user_id = auth.uid());

-- Domain table example: projects
CREATE TABLE IF NOT EXISTS projects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL
    REFERENCES organizations(id) ON DELETE CASCADE,
  name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS projects_org_id_idx ON projects(organization_id);

ALTER TABLE projects ENABLE ROW LEVEL SECURITY;

CREATE POLICY "projects: read in own orgs"
  ON projects FOR SELECT TO authenticated
  USING (organization_id IN (SELECT user_org_ids()));

CREATE POLICY "projects: insert in own orgs"
  ON projects FOR INSERT TO authenticated
  WITH CHECK (organization_id IN (SELECT user_org_ids()));

CREATE POLICY "projects: update in own orgs"
  ON projects FOR UPDATE TO authenticated
  USING (organization_id IN (SELECT user_org_ids()))
  WITH CHECK (organization_id IN (SELECT user_org_ids()));

CREATE POLICY "projects: delete in own orgs"
  ON projects FOR DELETE TO authenticated
  USING (organization_id IN (SELECT user_org_ids()));

-- =============================================================================
-- Verification
-- =============================================================================

-- Setup as service role: two orgs, two users, one membership each.
SET ROLE service_role;
INSERT INTO organizations (id, name) VALUES
  ('11111111-1111-1111-1111-111111111111', 'Org X'),
  ('22222222-2222-2222-2222-222222222222', 'Org Y');

-- Assume two users already exist in auth.users with these IDs.
INSERT INTO organization_members (organization_id, user_id, role) VALUES
  ('11111111-1111-1111-1111-111111111111', '00000000-0000-0000-0000-000000000001', 'owner'),
  ('22222222-2222-2222-2222-222222222222', '00000000-0000-0000-0000-000000000002', 'owner');
RESET ROLE;

-- As user A in org X:
SET request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
SET ROLE authenticated;

INSERT INTO projects (organization_id, name)
VALUES ('11111111-1111-1111-1111-111111111111', 'A''s project in X');

SELECT name FROM projects;
-- Expected: only A's project (org X)

-- Try to plant a row in org Y:
INSERT INTO projects (organization_id, name)
VALUES ('22222222-2222-2222-2222-222222222222', 'leak attempt');
-- Expected: ERROR: new row violates row-level security policy

RESET ROLE;
RESET request.jwt.claim.sub;

-- As user B in org Y:
SET request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
SET ROLE authenticated;

SELECT name FROM projects;
-- Expected: 0 rows (B is not in org X)

RESET ROLE;
RESET request.jwt.claim.sub;
