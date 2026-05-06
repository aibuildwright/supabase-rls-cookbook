# 04. Public read, private write

The storefront pattern: anyone can SELECT (catalog browse), only the server can INSERT / UPDATE / DELETE. This is the most common RLS shape for content-driven sites.

## When to use this

A table whose contents are public-facing but server-managed. Examples: a published article catalog, a product list, a public roadmap, an FAQ. Anyone visiting the site needs to read the data; only your admin tooling or webhook handlers should change it.

## Pattern

Enable RLS, add ONE policy granting anon SELECT (often filtered to "published"/"active" rows), and add no other policies. Service role bypasses RLS for the writes.

```sql
CREATE TABLE products (
  id text PRIMARY KEY,
  name text NOT NULL,
  description text,
  price_cents integer NOT NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE products ENABLE ROW LEVEL SECURITY;

CREATE POLICY "products: read active"
  ON products FOR SELECT TO anon, authenticated
  USING (active = true);

-- No INSERT/UPDATE/DELETE policies. Service role bypasses RLS, so the
-- /api/admin routes that manage the catalog still work. Anon clients
-- and authenticated users get permission denied on any write.
```

That's the whole pattern. The filter inside `USING` is where the "public" actually applies: anon sees rows where `active = true`, never inactive ones, even though the same table holds drafts.

## Common mistakes

**1. Forgetting the filter in `USING`.** A bare `USING (true)` exposes ALL rows including soft-deleted, draft, and internal rows. The filter is what separates "public" from "stored". If your draft state lives in the same table as published content, the filter is your only line of defense.

**2. Adding a permissive INSERT policy "in case admins need to write from the dashboard".** If admins need to write, they should go through a server route that uses service_role. A permissive INSERT policy on a "public read" table opens the door to anyone with the anon key (which is shipped to every browser).

**3. Filtering on a column that's also user-supplied.** If your filter is `USING (status = 'published')` and `status` is set by an INSERT from the same anon role, you've created a self-bypass: write a row with `status = 'published'` to expose it. Either lock writes server-side (this pattern), or filter on a column that anon can't write.

**4. Missing the `TO anon, authenticated` clause.** Defaults to `TO public`, which works but is ambiguous. Be explicit so a future reader knows you considered both roles.

## Verification

```sql
-- As anon:
SET ROLE anon;

SELECT id, name FROM products;
-- Expect: only rows where active = true

INSERT INTO products (id, name, price_cents) VALUES ('p1', 'X', 100);
-- Expect: ERROR:  new row violates row-level security policy

UPDATE products SET name = 'pwned' WHERE id = 'existing-id';
-- Expect: 0 rows updated (RLS filters out the row from the UPDATE)

RESET ROLE;
```

In production, the actual test is: hit `/api/checkout` with a known product ID and confirm the server-side route can complete the checkout (proves service_role can READ all fields). Then hit a hypothetical anon write endpoint and confirm it 401s or returns no-op.

## Variant: include a server-side "draft preview" path

Sometimes you want admins to preview a draft via a tokenized URL before publishing. Two approaches:

- **Server-rendered preview.** The `/preview/[id]?token=...` route uses service_role to fetch the row regardless of `active`. RLS policy stays unchanged.
- **Token-scoped policy.** Add a second policy `USING (active = true OR preview_token = current_setting('app.preview_token', true))`. The route sets the GUC per request. Auditable in SQL, no app-layer bypass.

The first is simpler and fits most uses. The second is worth it if you have many preview surfaces.

## Real example

Drawn from BuildEngine. The `products` table has exactly this shape: `active = true` SELECT policy for anon (used by the storefront), service_role for the `/api/checkout` route that needs to read `stripe_price_id` (a column the storefront doesn't care about), and the only writes happen via the seed migration. Browsers can render product cards; nothing in the browser can mutate the catalog.

## Related

- [pattern 01 - service role vs anon](01-service-role-vs-anon.md)
- [pattern 02 - server-only tables](02-server-only-tables.md): when even SELECT shouldn't be public
- [example: public read, private write SQL](../examples/04-public-read-private-write.sql)
