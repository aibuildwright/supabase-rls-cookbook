# 06. Data API exposed schemas

The "Exposed schemas" project setting controls which Postgres schemas the Supabase Data API serves over PostgREST. Tables in unexposed schemas return 404 even though they exist. Easy to miss because the gotcha lives in the dashboard, not the SQL.

## When to use this

You're using the Data API (the auto-generated REST endpoints at `/rest/v1/`, used by `supabase-js`'s `.from(t).select(...)`) and:

- You created a table in a non-public schema (e.g. `app`, `internal`, `private`)
- OR you turned off `public` exposure for security and forgot to expose the new schema
- OR your migrations live in a non-public schema by convention

If you only use the Storage API or direct `pg` clients, this doesn't apply. PostgREST is the layer that reads "exposed schemas".

## The setting

Supabase dashboard - Project Settings - API - Exposed schemas (named "Data API" in newer UI). The default value is `public`. Comma-separated list, no spaces tolerated by some UI versions.

```
public, app, billing
```

Whatever's not in this list is invisible to the Data API. The schema can exist, the table can exist, your service role can SELECT from it via direct SQL, and the Data API will still 404.

## Pattern: only `public` until you have a reason

Default to keeping all your tables in `public`. The "exposed schemas" gotcha is the entire reason. You don't need a `private` schema for tables that should be server-only - the right tool for that is the [server-only-tables pattern](02-server-only-tables.md), not a non-public schema.

When you DO need a non-public schema (clean separation between app data and billing data, for example):

1. Create the schema in a migration:
   ```sql
   CREATE SCHEMA IF NOT EXISTS billing;
   ```
2. Add it to "Exposed schemas" in the project settings.
3. Document the dependency in your migration's header comment so the next person knows the dashboard touch is required:
   ```sql
   -- =============================================================================
   -- Migration 015: billing schema
   -- DASHBOARD STEP REQUIRED: add 'billing' to Project Settings - API - Exposed schemas.
   -- Without this, every billing.* table returns 404 from the Data API.
   -- =============================================================================
   ```

The dashboard step is impossible to capture in SQL today. Treating it as part of the deployment runbook is the only honest approach.

## Common mistakes

**1. Creating a `private` schema thinking it's a security boundary.** Removing a schema from "exposed schemas" is the equivalent of an obscurity layer, not a permission layer. Service role direct SQL still reaches it. Anything in your codebase that calls `client.from('private.foo')` will get the 404, which feels secure, but the table is still readable by anyone with the service role key. RLS and grants are the real boundaries; "exposed schemas" is a routing toggle.

**2. Adding the schema to the list but not granting `usage` to the API roles.** PostgREST runs as the `authenticator` role and switches to `anon` / `authenticated` / `service_role` per request. These roles need `USAGE` on the schema and the right grants on the tables. Supabase usually handles this for `public` automatically; for new schemas you may need:
   ```sql
   GRANT USAGE ON SCHEMA billing TO anon, authenticated, service_role;
   GRANT ALL ON ALL TABLES IN SCHEMA billing TO service_role;
   GRANT SELECT ON ALL TABLES IN SCHEMA billing TO anon, authenticated;
   ALTER DEFAULT PRIVILEGES IN SCHEMA billing
     GRANT ALL ON TABLES TO service_role;
   ```

**3. Forgetting that Storage and Realtime live in their own schemas.** If you reset to a strict "only `public` exposed" config, RLS-protected file metadata via the Storage API still works (Storage uses its own internal pathing), but if you query `storage.objects` directly via Data API expecting to filter by RLS, you need `storage` in the exposed list.

## Verification

After updating the exposed schemas list:

```bash
# From a shell with curl, hitting the Data API directly:
curl "$NEXT_PUBLIC_SUPABASE_URL/rest/v1/your_table?select=id&limit=1" \
  -H "apikey: $NEXT_PUBLIC_SUPABASE_ANON_KEY" \
  -H "Authorization: Bearer $NEXT_PUBLIC_SUPABASE_ANON_KEY"
```

- 200 with `[]` or rows: schema is exposed, RLS may or may not be filtering you out
- 404 with `{"code":"PGRST205","message":"Could not find table 'public.your_table'"}` (or similar): the table isn't reachable via the Data API. Check exposed schemas and grants.
- 401: auth issue, separate problem

## Related

- [pattern 02 - server-only tables](02-server-only-tables.md): the right way to make a table "server-only"
- [gotcha 03 - data api not exposing schema](../gotchas/03-data-api-not-exposing-schema.md)
