# Supabase RLS Cookbook

A practical reference for Supabase Row Level Security: the patterns that work, the gotchas that bite, and the SQL you can copy. Drawn from production code, not docs paraphrasing.

## Why this exists

Supabase RLS is powerful, but every solo founder hits the same set of gotchas. RLS-enabled-with-no-policies silently drops your inserts. Service role vs anon vs authenticated is easy to mix up. The Data API "Exposed schemas" setting is buried in a sub-menu and 404s your queries until you find it.

I documented these the day they bit me, while shipping [BuildEngine](https://buildengine.tech). This repo is what I wish someone had handed me on day one.

## Table of contents

### Patterns

- [01. Service role vs anon](patterns/01-service-role-vs-anon.md) - which Supabase client to use where
- [02. Server-only tables](patterns/02-server-only-tables.md) - tables only the server touches; turn RLS off
- [03. User-owned rows](patterns/03-user-owned-rows.md) - `auth.uid()` patterns for accounts
- [04. Public read, private write](patterns/04-public-read-private-write.md) - the storefront pattern
- [05. Multi-tenant isolation](patterns/05-multi-tenant-isolation.md) - one app, many businesses or orgs
- [06. Data API exposed schemas](patterns/06-data-api-exposed-schemas.md) - the project-settings gotcha
- [07. Policy debugging](patterns/07-policy-debugging.md) - finding why your INSERT silently fails

### Gotchas (real production failure modes)

- [01. Silent insert failure](gotchas/01-silent-insert-failure.md) - INSERT returns success, no row appears
- [02. Anon key in server routes](gotchas/02-anon-key-in-server-routes.md) - the wrong client in the wrong place
- [03. Data API not exposing schema](gotchas/03-data-api-not-exposing-schema.md) - 404 from a table that exists
- [04. Stale types after migration](gotchas/04-stale-types-after-migration.md) - TypeScript happy, runtime broken

### Examples (runnable SQL)

- [01-service-role-example.sql](examples/01-service-role-example.sql)
- [02-server-only-table.sql](examples/02-server-only-table.sql)
- [03-user-owned-rows.sql](examples/03-user-owned-rows.sql)
- [04-public-read-private-write.sql](examples/04-public-read-private-write.sql)
- [05-multi-tenant-isolation.sql](examples/05-multi-tenant-isolation.sql)

## How to use this

Each pattern doc tells you when the pattern applies, gives you copy-pasteable SQL, lists the most common ways people break it, and shows you how to verify the policy actually does what you think it does.

Each gotcha doc starts with the symptom you observe (so you can find the right one by searching the failure message), explains the root cause, and gives you a specific fix.

If your situation matches the symptom but not the root cause, file an issue. The point is to keep this aligned with what people actually hit.

## About

Built by Build Wright while shipping [BuildEngine](https://buildengine.tech), a portfolio of AI-assisted operator tools and a build-in-public newsletter for solo founders. The patterns here are the ones I use across the BuildEngine codebase. The gotchas are the ones that cost me hours.

For the full Stripe + Supabase + Next.js setup process, see the [BuildEngine Quick Start Guide](https://buildengine.tech/quick-start).

## Contributing

PRs welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Most useful contributions are real production failure modes that aren't already documented, with a one-paragraph "what I observed and what fixed it" writeup.

## License

MIT. See [LICENSE](LICENSE).
