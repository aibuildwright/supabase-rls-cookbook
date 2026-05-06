# 01. Service role vs anon

Supabase ships your project with two different API keys. Knowing which one to use where is the single most important RLS decision you make.

## When to use this

Always. Every Supabase client instantiation is one of these two flavors. Pick wrong and you either expose your whole database to the browser or silently fail every server-side write.

## The two roles

| Role | Key env var | RLS behavior | Use it from |
|---|---|---|---|
| **anon** | `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Subject to RLS policies | Browser, public reads from server |
| **service_role** | `SUPABASE_SERVICE_ROLE_KEY` | **Bypasses RLS entirely** | Server only, never browser |

The service role key is functionally a superuser credential for your database. Treat it the same way you treat your Stripe secret key.

## Pattern: one factory per role

Cache one client per role per process. Lazy-instantiate so build-time renders that don't need Supabase don't trigger a missing-env throw.

```ts
// lib/supabase.ts
import { createClient, type SupabaseClient } from '@supabase/supabase-js';

let _serverClient: SupabaseClient | undefined;
let _anonClient: SupabaseClient | undefined;

export function getSupabaseServerClient(): SupabaseClient {
  if (_serverClient) return _serverClient;
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL!;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY!;
  _serverClient = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  return _serverClient;
}

export function getSupabaseAnonClient(): SupabaseClient {
  if (_anonClient) return _anonClient;
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL!;
  const key = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!;
  _anonClient = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  return _anonClient;
}
```

The `auth: { persistSession: false, autoRefreshToken: false }` is important on the server: you do not want the SDK trying to manage user sessions in a stateless API route.

## When to use which

**Use service_role when:**
- The route runs server-side AND
- You need to write to a table OR
- You need to read a table that doesn't have a permissive anon read policy

**Use anon when:**
- The code might run in the browser
- The data is genuinely public (e.g. published content with a permissive read policy)
- You want RLS policies enforced (e.g. user-owned-rows pattern)

In a Next.js App Router app, the typical split is: every API route handler uses service_role, every server component that reads "public" data uses anon, no client component instantiates either directly (server actions handle DB access).

## Common mistakes

**1. Putting `SUPABASE_SERVICE_ROLE_KEY` in a `NEXT_PUBLIC_*` env var.** Catastrophic. The variable gets bundled into the browser and exposes your entire database. The `NEXT_PUBLIC_` prefix is the Next.js convention for "ship this to the browser". The service role key must NEVER carry that prefix.

**2. Using anon to write from the server.** Anon writes are subject to RLS. If your table has no INSERT policy for anon (and it usually shouldn't), the write silently fails or returns a permission error. See [gotcha 02](../gotchas/02-anon-key-in-server-routes.md).

**3. Using service_role to read user-scoped data without manually filtering.** Service role bypasses RLS, so a query like `SELECT * FROM user_documents WHERE user_id = $1` is your responsibility to scope correctly. RLS isn't there to save you. See [pattern 03](03-user-owned-rows.md).

## Verification

After wiring the factories:

```bash
# In your app's server console / test, confirm the right key is in use:
node -e "console.log(process.env.SUPABASE_SERVICE_ROLE_KEY?.slice(0, 20))"
# Should start with the service role JWT prefix, not the anon prefix.
```

The two keys both look like JWTs. Decode the payload (e.g. paste at jwt.io): the `role` claim is `service_role` for one and `anon` for the other. If you ever doubt which is which, decode both.

## Real example

Drawn from BuildEngine. The `products` catalog has RLS enabled with an anon read policy for `active = true` rows. The site's storefront uses anon to render product cards. The `/api/checkout` route uses service_role to read full product details (including `stripe_price_id`) for the checkout session. Mixing those up would either ship the price ID into bundle (anon read policy includes it) or break the storefront (no anon access at all).

## Related

- [pattern 02 - server-only tables](02-server-only-tables.md): when you don't need anon access at all
- [pattern 04 - public read, private write](04-public-read-private-write.md): the storefront pattern in detail
- [gotcha 02 - anon key in server routes](../gotchas/02-anon-key-in-server-routes.md)
