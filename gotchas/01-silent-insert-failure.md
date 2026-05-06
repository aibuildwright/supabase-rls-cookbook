# Gotcha 01: INSERT returns success but no row appears

## Symptom

Your server-side code calls `supabase.from('your_table').insert(rows)`, the response is `{ data: null, error: null }` (or `{ data: [...], error: null }` with the inserted shape), the API route returns 200 with a happy-looking summary. No row appears in the table. SELECT returns 0 rows. You re-run the call. Same result. No error logs. No clues.

## Root cause

RLS is enabled on the table AND there are no policies AND your code is using a Supabase client that doesn't bypass RLS (anon key, or service role key but misconfigured to be the anon key).

What happens:

1. Postgres receives the INSERT
2. RLS evaluates: no permissive INSERT policy exists for the role, so the insert is denied
3. Depending on Supabase library version and cluster config, the response either contains a permission error OR (the silent failure case) returns `error: null` because the policy treats the row as "filtered out" rather than "rejected"
4. Your code logs the success path; rows aren't there

The deeper reason this is "silent" rather than "error": `INSERT ... RETURNING *` under RLS can return zero rows when the new row doesn't satisfy the SELECT policy after insertion (a row you can write but can't read back). Some library versions interpret zero returned rows as a successful no-op rather than a denied insert.

## Fix

If the table is server-only (cron writes, no browser ever reads or writes), disable RLS:

```sql
ALTER TABLE your_table DISABLE ROW LEVEL SECURITY;
```

This is idempotent. RLS defaults to off; this just makes the off state explicit and locks it in for `db reset`.

If the table genuinely needs RLS (some role IS supposed to read), add the policy AND verify the writing role can satisfy both INSERT and SELECT policies:

```sql
ALTER TABLE your_table ENABLE ROW LEVEL SECURITY;

CREATE POLICY "your_table: service_role full access"
  ON your_table FOR ALL TO service_role
  USING (true) WITH CHECK (true);
-- Plus whatever anon/authenticated policies the table actually needs.
```

Note: `service_role` already bypasses RLS, so this policy is technically redundant for service_role itself. The value is being explicit so a reader of the migration knows the role's access is intentional.

## Real example

This is the actual `syndication_log` bug from BuildEngine, May 2026:

- The Cross-Platform Article Syndicator wrote to `syndication_log` after every cron run
- Migration 004 created the table without `ENABLE ROW LEVEL SECURITY`
- The Supabase project had "default RLS for new tables" toggled at some point
- ~10 successful cron runs returned 200 from the API; the table stayed empty
- No error logs, no signal in the response

Diagnosis:

```sql
SELECT relrowsecurity FROM pg_class WHERE relname = 'syndication_log';
-- true. RLS is on.

SELECT count(*) FROM pg_policies WHERE tablename = 'syndication_log';
-- 0. No policies. Every operation denied for non-superuser roles.
```

The fix landed as migration 006:

```sql
ALTER TABLE syndication_log DISABLE ROW LEVEL SECURITY;
```

The orchestrator was also changed to **return the persistence error in the API response**, not just log it, so the next instance fails loudly instead of silently. The pattern (return persistence outcome alongside results) is good for any audit-write path, not just this table.

## How to prevent

Three layers of defense:

**1. Default to "no RLS" on server-only tables.** Use the [server-only-tables pattern](../patterns/02-server-only-tables.md). Document why in the migration header.

**2. Surface persistence errors in the API response.** Don't just `if (error) logger.error(...)`. Return the error in the response body so the caller (you, hitting curl) sees it without grepping logs:

   ```ts
   const { error } = await supabase.from(t).insert(rows);
   return NextResponse.json({
     ok: !error,
     persistError: error?.message ?? null,
   });
   ```

**3. Add a smoke test that queries `count: 'exact'` after inserts.** A mismatch between "platform calls succeeded" and "rows in audit table" is the first signal something silent is happening.

## Related

- [pattern 02 - server-only tables](../patterns/02-server-only-tables.md)
- [pattern 07 - policy debugging](../patterns/07-policy-debugging.md)
- [gotcha 02 - anon key in server routes](02-anon-key-in-server-routes.md): the other common cause of "silent" writes
