# 05. Multi-tenant isolation

One database, many tenants (orgs, teams, businesses), each tenant only sees their own data. The pattern is `auth.uid()` plus an `organization_members` join.

## When to use this

Apps where users belong to one or more organizations and every domain row is scoped to an organization. Examples: project management tools, billing dashboards per workspace, multi-business SaaS where one operator runs several brands.

If each row is owned by exactly one user (no orgs), see [pattern 03](03-user-owned-rows.md) instead.

## Pattern

Three pieces: an `organizations` table, an `organization_members` join table linking users to orgs, and an `organization_id` column on every domain table. RLS policies on domain tables join through `organization_members` to check membership.

```sql
CREATE TABLE organizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE organization_members (
  organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL DEFAULT 'member', -- 'owner' | 'admin' | 'member'
  joined_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id, user_id)
);

CREATE INDEX organization_members_user_id_idx ON organization_members(user_id);

ALTER TABLE organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE organization_members ENABLE ROW LEVEL SECURITY;

-- Users see organizations they belong to.
CREATE POLICY "organizations: read own"
  ON organizations FOR SELECT TO authenticated
  USING (
    id IN (
      SELECT organization_id FROM organization_members
      WHERE user_id = auth.uid()
    )
  );

-- Users see their own membership rows.
CREATE POLICY "organization_members: read own"
  ON organization_members FOR SELECT TO authenticated
  USING (user_id = auth.uid());
```

For each domain table, add an `organization_id` column and a policy that joins through `organization_members`:

```sql
CREATE TABLE projects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX projects_org_id_idx ON projects(organization_id);

ALTER TABLE projects ENABLE ROW LEVEL SECURITY;

CREATE POLICY "projects: read in own orgs"
  ON projects FOR SELECT TO authenticated
  USING (
    organization_id IN (
      SELECT organization_id FROM organization_members
      WHERE user_id = auth.uid()
    )
  );

CREATE POLICY "projects: insert in own orgs"
  ON projects FOR INSERT TO authenticated
  WITH CHECK (
    organization_id IN (
      SELECT organization_id FROM organization_members
      WHERE user_id = auth.uid()
    )
  );

-- UPDATE and DELETE follow the same shape, with USING + WITH CHECK on UPDATE.
```

## Performance: cache the membership lookup

The `IN (SELECT ... FROM organization_members)` subquery runs on every query against every domain table. For an app with 50+ domain tables and active users, this becomes the hot path.

Two options:

**Option A: a security-definer function.** Wrap the lookup in a function marked `SECURITY DEFINER STABLE` so Postgres can cache the result within a query.

```sql
CREATE OR REPLACE FUNCTION user_org_ids()
RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
  SELECT organization_id FROM organization_members
  WHERE user_id = auth.uid()
$$;

-- Then in policies:
USING (organization_id IN (SELECT user_org_ids()))
```

`STABLE` tells the planner the function returns the same value for the same input within a single query. `SECURITY DEFINER` runs the function as the function owner (typically postgres) so the function itself isn't subject to RLS on `organization_members`.

**Option B: pre-resolve `current_org` per request.** The route handler reads the user's current org once, sets `app.current_org_id` as a session variable, and policies check `organization_id = current_setting('app.current_org_id')::uuid`. Faster, but only works for "one active org per request" UX.

## Common mistakes

**1. Forgetting `WITH CHECK` on INSERT.** Without it, a user can write `organization_id = some-other-org-uuid` and silently leak the row into an org they don't belong to. The other org's users will see it.

**2. Allowing users to UPDATE `organization_id`.** Even with the right `WITH CHECK`, transferring an existing row from org A to org B is usually not what you want. Either omit the column from your UPDATE allow-list at the application layer, or add a column-level check (`WITH CHECK (organization_id = OLD.organization_id)` is not directly supported in policy syntax; use a trigger instead).

**3. Joining through a row the user can't see.** If you join through `organizations` in a policy and the user can't see the org row (because their `organization_members` row was deleted), the join silently returns 0 rows. Always join through `organization_members` directly, not transitively through `organizations`.

**4. Not indexing `organization_id`.** Same lesson as the user-owned-rows pattern. Every query is `WHERE organization_id IN (...)`. Index it.

## Verification

```sql
-- As user A in org X:
SET request.jwt.claim.sub = 'user-a-uuid';
SET ROLE authenticated;

INSERT INTO projects (organization_id, name) VALUES ('org-x-uuid', 'A''s project');
SELECT * FROM projects;
-- Expect: only A's project (org X)

INSERT INTO projects (organization_id, name) VALUES ('org-y-uuid', 'leak');
-- Expect: ERROR:  new row violates row-level security policy

RESET ROLE;
```

## Related

- [pattern 03 - user-owned rows](03-user-owned-rows.md): one user owns the row, no orgs
- [pattern 07 - policy debugging](07-policy-debugging.md): when the join doesn't return what you expect
- [example: multi-tenant isolation SQL](../examples/05-multi-tenant-isolation.sql)
