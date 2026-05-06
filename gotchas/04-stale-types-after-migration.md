# Gotcha 04: TypeScript happy, runtime broken after a migration

## Symptom

You ran a migration that adds a column. Everything compiles. Tests pass. You deploy. Production logs:

```
PGRST204: column "your_new_column" of relation "your_table" does not exist
```

Or the inverse: you removed a column in a migration, your code still references it, TypeScript doesn't catch it. Production returns 400 from PostgREST: `column "removed_column" does not exist`.

A subtler variant: types/supabase.ts says a column is `string | null`, the actual column is `string NOT NULL` or vice versa. Inserts fail at runtime with constraint violations that TypeScript believed were impossible.

## Root cause

The `Database` type used by `supabase-js` (typically a hand-written or generated `types/supabase.ts`) is a **snapshot of the schema at one moment in time**. The Supabase CLI's `supabase gen types typescript` command captures it; without that, you maintain it by hand.

After a migration that adds, removes, or renames columns, three things must update:

1. The migration runs against the database (always: that's how the schema actually changes)
2. The `Database` type in your code updates to match (often forgotten)
3. Your application code is checked against the new type (forced by step 2)

Skip step 2 and TypeScript checks against an out-of-date schema. TypeScript believes the new column doesn't exist (so any reference is an error you'll catch in a code review) OR the removed column still exists (so existing references look fine). Either direction creates runtime breakage.

## Fix

**Option A: regenerate types from the live DB.**

```bash
# Requires the Supabase CLI installed and your project ID.
supabase gen types typescript --project-id YOUR_PROJECT_REF > types/supabase.ts
```

This is the lowest-friction approach if you have CLI access. The downside: it pulls from the live database, so it captures whatever's actually deployed - including any drift between your migrations and production.

**Option B: regenerate from migrations.**

```bash
# Requires a local Postgres + Supabase CLI.
supabase db reset           # Apply all migrations to a fresh local DB.
supabase gen types typescript --local > types/supabase.ts
```

This captures the schema as your migrations DEFINE it, regardless of production drift. Better for "what should the code believe?" reproducibility.

**Option C: hand-maintain `types/supabase.ts` and require a checklist on every migration PR.**

If you're in early-stage development without CLI integration set up, this is fine. The migration PR template should include "[ ] updated `types/supabase.ts` for any column changes". A diff between migration and types in the same PR is reviewable.

Pick one and stick with it. The mistake is treating types as an afterthought.

## How to prevent

**Add a CI check that types are in sync.** A GitHub Action that runs `supabase gen types typescript` against a local DB built from migrations and `git diff --exit-code types/supabase.ts`:

```yaml
# .github/workflows/types-sync.yml
- run: supabase db reset
- run: supabase gen types typescript --local > /tmp/expected-types.ts
- run: diff types/supabase.ts /tmp/expected-types.ts
```

PR fails if the committed types diverge from what migrations would produce. Forces the type update to land in the same PR as the migration.

**Treat any migration PR as touching three files minimum:** the migration SQL, the types file, and at least one usage site (so reviewers can confirm the new column is actually used somewhere). PRs that touch only the migration deserve scrutiny.

**Avoid `as any` casts on Supabase queries.** They paper over type drift and let runtime errors through. If you need to cast, leave a TODO with a date and the reason.

## Real example

Drawn from BuildEngine. The `newsletter_signups` table started with five columns. A later migration (`002_newsletter_signups_extension.sql`) added `tier`, `confirmed`, `unsubscribed`, and `metadata`. The hand-maintained `types/supabase.ts` was updated in the same PR. Without that discipline, every later commit that referenced `signup.confirmed` would have compiled (because the field was assumed present) but failed at runtime against the old schema, or compiled-against-old-types and silently dropped the new field on insert.

The header comment on `types/supabase.ts` makes the discipline explicit:

```ts
/**
 * Supabase Database type definition.
 * Hand-maintained to mirror sql/migrations/001_initial.sql.
 * Regenerate via `supabase gen types typescript` once the project URL
 * is wired into CI; until then, keep this in sync with migrations by hand.
 */
```

The "until then" is doing a lot of work. Set up the CI check before "by hand" becomes "by accident".

## Related

- [pattern 07 - policy debugging](../patterns/07-policy-debugging.md): some "stale types" symptoms feel like RLS but are actually shape mismatches
