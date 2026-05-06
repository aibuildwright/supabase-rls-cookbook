# 02. Server-only tables

Some tables exist purely as server-side state: audit logs, cron-driven scrape buffers, internal queues. Browsers should never touch them. For these tables, the right call is to disable RLS entirely and rely on never handing out the anon key with write access.

## When to use this

A table is server-only when:

- All writes come from your server code via the service role
- All reads come from your server code OR from admin-only routes
- No browser code (server components included, but anon clients) needs to touch it

Examples from BuildEngine: `syndication_log` (audit trail of cross-platform article syndication), `interceptor_keywords` and `interceptor_mentions` (cron-driven Comment Interceptor pipeline data), and any future `tool_usage_events` table that records internal activity.

## Pattern

Don't enable RLS at all. Document why, prominently:

```sql
CREATE TABLE syndication_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  article_slug text NOT NULL,
  platform text NOT NULL,
  status text NOT NULL,
  syndicated_at timestamptz NOT NULL DEFAULT now()
);

-- Server-only table: no RLS. Only the cron handler at
-- app/api/syndicate/route.ts writes to it (service-role client),
-- and only server-side admin queries read from it. There is no
-- browser-facing read path, so RLS adds no protection while
-- introducing risk of silent insert failure if a policy is missed.
ALTER TABLE syndication_log DISABLE ROW LEVEL SECURITY;
```

The `ALTER TABLE ... DISABLE ROW LEVEL SECURITY` line is idempotent. RLS defaults to off on new Postgres tables. But Supabase's project settings can toggle "default RLS on for new tables", and the dashboard nudges you to enable it. **Disable explicitly so future-you (and CI snapshots, and `supabase db reset`) all agree.**

## Why "no RLS" beats "RLS-on with no policies"

A common reflex is to enable RLS for every table because "it's safer". For a server-only table this is actively worse than disabling RLS:

- **Service role bypasses RLS, so the policy doesn't add any protection** that wasn't already there from "the anon key has no INSERT grant"
- **If your service role env var is misconfigured to the anon key**, the insert silently drops with no error you can see in the response (Supabase returns `data: []`, `error: null` for RLS-blocked inserts in some configurations)
- **Future contributors will add a policy "to make it work" without understanding the model**

Explicit "no RLS" is the honest signal: this table is server-only, RLS is the wrong tool, the protection model is "service role only writes here, full stop".

## Common mistakes

**1. Enabling RLS to satisfy a security checklist.** Some auditors check "is RLS enabled on every table?" without understanding the model. If a server-only table fails the check, document why (in a CONTROLS.md or similar) instead of caving and adding policies that don't add protection.

**2. Forgetting that `supabase db reset` re-runs migrations.** If your RLS-disable lives only in the Supabase dashboard, `db reset` will lose it. Always commit it as a SQL migration so the state is reproducible.

**3. Adding a permissive `FOR ALL TO authenticated USING (true)` policy.** This grants every signed-in user full access to a table that should never be reached by users at all. The anon-only-no-grant model is stricter; this policy actively widens the surface.

## Verification

After running the migration, confirm RLS is off:

```sql
SELECT relname, relrowsecurity, relforcerowsecurity
FROM pg_class
WHERE relname = 'syndication_log';
-- Expect: relrowsecurity = false
```

And confirm the anon role can't write (this is the actual protection):

```sql
SET ROLE anon;
INSERT INTO syndication_log (article_slug, platform, status)
VALUES ('test', 'bluesky', 'success');
-- Expect: ERROR:  permission denied for table syndication_log
RESET ROLE;
```

The error means the anon role has no INSERT grant on the table. That's the layer doing the actual protection, not RLS. (The `service_role` and `postgres` roles have implicit grants on all tables in the public schema by default.)

## Real example

The `syndication_log` bug from [gotcha 01](../gotchas/01-silent-insert-failure.md) is exactly what this pattern is designed to prevent. The original migration created the table without ENABLE RLS, but the Supabase project had "default RLS on" toggled at some point, RLS got enabled silently, no policies existed, and inserts started silently dropping. Migration 006 was a one-line `DISABLE ROW LEVEL SECURITY`. The fix is the lesson.

## Related

- [pattern 01 - service role vs anon](01-service-role-vs-anon.md)
- [gotcha 01 - silent insert failure](../gotchas/01-silent-insert-failure.md)
- [example: server-only table SQL](../examples/02-server-only-table.sql)
