# Gotcha 02: Anon key used where service role was needed

## Symptom

Server-side route handlers behave inconsistently:

- Reads return some rows but not others (or none, when you expect everything)
- Writes silently fail or return permission errors
- The same query works from the SQL editor (which uses postgres role)
- It "worked yesterday" if you recently deployed an env var change

This is one of the two most common causes of silent insert failure (the other being [gotcha 01](01-silent-insert-failure.md): RLS-enabled-no-policies).

## Root cause

Your server code is instantiating Supabase with the anon key instead of the service role key. Subject to RLS like any browser request. Every operation goes through the policies, and policies that should never apply to your trusted server code are filtering you out.

How this happens:

- **Wrong env var name in Vercel.** `SUPABASE_SERVICE_ROLE_KEY` not set, code falls back to `NEXT_PUBLIC_SUPABASE_ANON_KEY` because the factory has a default.
- **Both keys configured but the wrong one passed to `createClient`.** Easy to fat-finger, especially if `getEnv()` helpers don't validate which key shape they're returning.
- **A `NEXT_PUBLIC_*` prefix accidentally added to the service role key.** This is worse than the silent failure; the key now bundles into the browser. See "How to prevent" below.
- **Keys swapped between projects.** The anon key from project A is the wrong key for project B even though both look like valid JWTs.

## Fix

Three steps, in order:

**1. Verify which key your code is actually using:**

```ts
// Add temporarily to a server route, then hit it once and remove.
import { getSupabaseServerClient } from '@/lib/supabase';

export async function GET() {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  // Decode the JWT payload (middle segment, base64url).
  const payload = JSON.parse(
    Buffer.from(key!.split('.')[1], 'base64url').toString('utf8'),
  );
  return Response.json({ role: payload.role, ref: payload.ref });
}
```

Expected: `role: "service_role"`. If you see `role: "anon"`, your env var holds the wrong key.

**2. Set the correct key in your deployment env.** In Vercel: Settings - Environment Variables. The service role key is in the Supabase dashboard under Project Settings - API, labeled `service_role` (NOT `anon`). Add it WITHOUT a `NEXT_PUBLIC_` prefix.

**3. Redeploy.** Env var changes don't apply to running serverless functions until the next deploy.

## How to prevent

**Lint or runtime-assert the key shape.** A quick guard in your supabase factory catches the mistake at startup:

```ts
function assertServiceRoleKey(key: string): void {
  const [, payload] = key.split('.');
  const decoded = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'));
  if (decoded.role !== 'service_role') {
    throw new Error(
      `getSupabaseServerClient: expected service_role JWT, got role=${decoded.role}`,
    );
  }
}

export function getSupabaseServerClient() {
  const key = requireEnv('SUPABASE_SERVICE_ROLE_KEY');
  assertServiceRoleKey(key);
  return createClient(url, key, { auth: { persistSession: false } });
}
```

This costs one JWT decode at process startup and catches "wrong key in env var" before a single insert silently fails.

**Forbid `NEXT_PUBLIC_` on the service role.** Some teams add a CI check:

```bash
# In .github/workflows/lint.yml or a pre-commit hook
if grep -r "NEXT_PUBLIC_SERVICE_ROLE\|NEXT_PUBLIC_SUPABASE_SERVICE" .; then
  echo "ERROR: service role key must not have NEXT_PUBLIC_ prefix (it would bundle into the browser)"
  exit 1
fi
```

**Audit your factories.** Every `createClient(...)` call should be in a single file (lib/supabase.ts). Code review any PR that adds a new one.

## Real example

Drawn from BuildEngine. The `lib/products.ts` originally used `getSupabaseAnonClient()` for its `getProducts()` query because "products are public-facing, anon should work". This was true for the storefront catalog (`active = true`), but the `getProductById()` call inside the `/api/checkout` route needed to read `stripe_price_id` which the anon read policy excluded. Checkout returned `product not found` for valid product IDs. Switching that one call to `getSupabaseServerClient()` fixed it. Commit `ed66422` ("Use service_role for server-side product queries (RLS-immune)") landed the fix.

The general lesson: **server routes should default to service_role.** Only use anon when you're rendering content for the browser AND the data is genuinely public AND the RLS policy correctly limits exposure. The default of "anon for read, service_role for write" is a footgun if any policy filters your reads.

## Related

- [pattern 01 - service role vs anon](../patterns/01-service-role-vs-anon.md)
- [gotcha 01 - silent insert failure](01-silent-insert-failure.md): the other "RLS ate your write" failure
