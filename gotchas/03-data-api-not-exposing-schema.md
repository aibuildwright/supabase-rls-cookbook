# Gotcha 03: Data API returns 404 for a table that exists

## Symptom

You created a table in a non-public schema (`app.foo`, `billing.invoice`, `internal.audit`). You can SELECT from it in the Supabase SQL editor. You try to query it from your app:

```ts
const { data, error } = await supabase.from('app.foo').select('*');
```

You get a 404 with a message like:

```
{ code: "PGRST205", message: "Could not find the table 'app.foo' in the schema cache" }
```

Or if the schema-qualified name isn't accepted at all:

```
{ code: "PGRST106", message: "The schema must be one of the following: public" }
```

## Root cause

The Supabase Data API (PostgREST) only serves tables in schemas that are listed in your project's "Exposed schemas" setting. The default value is just `public`. Tables in any other schema are invisible to the API even though they exist in the database.

This is a routing / config issue, not a permission issue. Service role direct SQL still works. Migrations still apply. The Data API just refuses to serve the table.

## Fix

Two parts. Both are required:

**Part 1: Add the schema to "Exposed schemas".**

Supabase dashboard - Project Settings - API (sometimes labeled "Data API") - Exposed schemas. Comma-separated list:

```
public, app
```

Save. PostgREST reloads its schema cache within seconds.

**Part 2: Grant the API roles access to the schema and tables.**

Supabase grants `usage` on `public` and basic table privileges by default. New schemas you create don't get these grants automatically:

```sql
GRANT USAGE ON SCHEMA app TO anon, authenticated, service_role;

-- Existing tables:
GRANT ALL ON ALL TABLES IN SCHEMA app TO service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA app TO anon, authenticated;
GRANT ALL ON ALL SEQUENCES IN SCHEMA app TO service_role;

-- Future tables (auto-grant):
ALTER DEFAULT PRIVILEGES IN SCHEMA app
  GRANT ALL ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA app
  GRANT SELECT ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA app
  GRANT ALL ON SEQUENCES TO service_role;
```

Tighten the anon/authenticated grants to specific tables if you don't want catch-all SELECT exposure.

After both, query without the schema prefix:

```ts
const { data, error } = await supabase.from('foo').select('*');
// PostgREST resolves 'foo' against all exposed schemas in order.
```

If you have name collisions across schemas (`public.users` and `app.users`), use schema-qualified names: `from('app.users')`. Some `supabase-js` versions support this, others require a `.schema('app')` chain.

## How to prevent

**Default to `public` until you have a real reason.** Most apps don't need a separate schema. The complexity (dashboard step, grants, default privileges, library compatibility) outweighs the organizational benefit for projects under 50 tables.

**If you must use multiple schemas:**

- Document the dashboard step in the migration header. SQL alone can't fully reproduce the deploy.
  ```sql
  -- DASHBOARD STEP: add 'app' to Project Settings - API - Exposed schemas
  -- before this migration applies in production.
  ```
- Run `db reset` periodically. If the reset breaks because of missing exposed-schemas config, you've found a gap in your runbook.
- Consider a `private` schema for tables that should never be Data-API-reachable, but remember that "not exposed" is obscurity, not a security boundary. RLS and grants are the real layer.

## Related

- [pattern 06 - data api exposed schemas](../patterns/06-data-api-exposed-schemas.md)
- [pattern 02 - server-only tables](../patterns/02-server-only-tables.md): the better tool when the goal is "browser can't reach this"
