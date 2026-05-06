# 07. Policy debugging

Your INSERT returns success and no row appears. Your SELECT returns `[]` and you can see the rows in the table editor. Your UPDATE affects 0 rows. RLS is the prime suspect; here's how to confirm and fix.

## When to use this

Whenever a Supabase query "works" but produces the wrong result and you suspect RLS. Typical symptoms:

- `INSERT` returns `data: null, error: null` and the row count doesn't increase
- `SELECT` returns fewer rows than you expect (or none)
- `UPDATE` says it succeeded but nothing changed
- Same query works from the SQL editor (which uses postgres role) but fails from your app

## Step 1: confirm RLS is enabled and what policies exist

```sql
-- What's the RLS state of the table?
SELECT relname, relrowsecurity, relforcerowsecurity
FROM pg_class
WHERE relname = 'your_table_name';

-- What policies are defined?
SELECT schemaname, tablename, policyname, cmd, roles, qual, with_check
FROM pg_policies
WHERE tablename = 'your_table_name';
```

`relrowsecurity = false` means RLS is off. If it's off and you're getting permission denied, the issue is grants, not policies (`GRANT ... ON your_table TO ...`).

`relrowsecurity = true` with zero policies means **every operation is denied except for service_role**. This is the silent-insert-failure case; see [gotcha 01](../gotchas/01-silent-insert-failure.md).

## Step 2: reproduce as the same role your app uses

The Supabase SQL editor runs as the `postgres` superuser, which bypasses RLS. To reproduce what your app sees, switch roles:

```sql
-- For an unauthenticated request (anon key, no auth header):
SET ROLE anon;
SELECT * FROM your_table;
RESET ROLE;

-- For an authenticated user:
SET request.jwt.claim.sub = 'the-uuid-of-the-user';
SET ROLE authenticated;
SELECT * FROM your_table;
RESET ROLE;
RESET request.jwt.claim.sub;
```

Also useful: `auth.uid()` returns `request.jwt.claim.sub::uuid` if set, otherwise `NULL`. Run `SELECT auth.uid();` after your SET to confirm the right user is "logged in" for your test.

## Step 3: test the policy condition directly

If a policy reads `USING (user_id = auth.uid())`, run the predicate as the role:

```sql
SET request.jwt.claim.sub = 'user-uuid';
SET ROLE authenticated;

SELECT id, user_id, user_id = auth.uid() AS visible
FROM your_table;
```

The `visible` column shows you, per row, whether the policy would let it through. Rows with `visible = false` are the ones being filtered out.

## Step 4: check grants

RLS sits ON TOP of Postgres grants. If the role doesn't have a grant for the operation, RLS never gets a chance to allow it.

```sql
SELECT grantee, privilege_type
FROM information_schema.role_table_grants
WHERE table_name = 'your_table_name';
```

Supabase's `anon` and `authenticated` roles get `SELECT`, `INSERT`, `UPDATE`, `DELETE` on tables in `public` by default. If you created a table in another schema, you may need:

```sql
GRANT SELECT, INSERT, UPDATE, DELETE ON your_table TO authenticated;
GRANT SELECT ON your_table TO anon;
```

## Step 5: check INSERT vs UPDATE behavior carefully

For `UPDATE`, RLS uses `USING` to decide which rows the user sees, and `WITH CHECK` to validate the new row state. A bare `USING` policy without `WITH CHECK` means the user can see the row but can't update it (the implicit `WITH CHECK` is `false`). Common confusion. Always pair them:

```sql
CREATE POLICY "..." FOR UPDATE TO authenticated
  USING (...)
  WITH CHECK (...);  -- often the same condition
```

## Step 6: enable detailed logging temporarily

Supabase doesn't expose Postgres logs by default for free projects, but for paid projects you can crank up logging in the dashboard. Look for messages like:

```
permission denied for table your_table_name
new row violates row-level security policy for table "your_table_name"
```

The first means the role has no grant. The second means the grant exists but the policy denies the row.

## Common mistakes

**1. Assuming `data: []` from `supabase-js` means RLS denied.** It often does, but it can also mean: the row doesn't exist, the column filter excluded it, or you're querying the wrong table. Add a `count: 'exact'` to disambiguate:

   ```ts
   const { data, count } = await client
     .from('your_table').select('*', { count: 'exact' });
   ```

   `count: 0` confirms zero matching rows. The reason for zero is the next question.

**2. Testing in the SQL editor and assuming it represents your app.** SQL editor = postgres role = RLS bypass. You have to `SET ROLE` to reproduce.

**3. Trusting that "no error" means "the operation happened".** With certain Supabase configurations and library versions, an RLS-denied INSERT returns `data: null, error: null` instead of an error. The clue is `count: 0` on a no-affected-rows insert. Always check both.

## Real example

Drawn from BuildEngine. The `syndication_log` insert silently failed for ten production cron runs. SELECT from the table returned 0 rows. The error was "RLS enabled with no policies, no error returned". Diagnosis took longer than the fix:

```sql
-- Diagnosis:
SELECT relrowsecurity FROM pg_class WHERE relname = 'syndication_log';
-- true (RLS enabled)
SELECT count(*) FROM pg_policies WHERE tablename = 'syndication_log';
-- 0 (no policies)

-- Fix:
ALTER TABLE syndication_log DISABLE ROW LEVEL SECURITY;
```

See [gotcha 01](../gotchas/01-silent-insert-failure.md) for the full story and how the orchestrator was changed to surface the error in the response so the next instance is loud, not silent.

## Related

- [gotcha 01 - silent insert failure](../gotchas/01-silent-insert-failure.md)
- [gotcha 02 - anon key in server routes](../gotchas/02-anon-key-in-server-routes.md)
