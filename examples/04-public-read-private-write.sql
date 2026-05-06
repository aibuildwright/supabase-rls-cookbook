-- =============================================================================
-- Example 04: Public read, private write (the storefront pattern)
-- See: patterns/04-public-read-private-write.md
--
-- Anyone can SELECT rows where the row is "active" / "published". Only the
-- service role can write. The filter inside USING is what makes "public"
-- actually limited to publishable content.
-- =============================================================================

CREATE TABLE IF NOT EXISTS products (
  id text PRIMARY KEY,
  name text NOT NULL,
  description text,
  price_cents integer NOT NULL CHECK (price_cents >= 0),
  active boolean NOT NULL DEFAULT true,
  -- Sensitive field that anon should NOT see (set in your read policy
  -- by selecting only specific columns; or use a view).
  stripe_price_id text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS products_active_idx ON products(active) WHERE active = true;

ALTER TABLE products ENABLE ROW LEVEL SECURITY;

CREATE POLICY "products: read active"
  ON products FOR SELECT TO anon, authenticated
  USING (active = true);

-- No INSERT/UPDATE/DELETE policies. Service role bypasses RLS for admin
-- writes via your API routes.

-- =============================================================================
-- Hiding sensitive columns from anon
-- =============================================================================

-- The policy above lets anon SELECT any column on active rows, including
-- stripe_price_id. If you don't want that exposed (you almost certainly
-- don't), expose only the public columns via a view:

CREATE OR REPLACE VIEW products_public AS
  SELECT id, name, description, price_cents, metadata, created_at
  FROM products
  WHERE active = true;

GRANT SELECT ON products_public TO anon, authenticated;

-- Then in your storefront code, query products_public instead of products.
-- The service role keeps using products directly for /api/checkout where
-- it needs stripe_price_id.

-- =============================================================================
-- Seed (optional)
-- =============================================================================

INSERT INTO products (id, name, description, price_cents, stripe_price_id, active) VALUES
  ('quick-start-pdf', 'Quick Start Guide PDF', 'The 30-day playbook.', 4900, 'price_real_id_here', true),
  ('draft-product', 'Hidden draft', 'Should not appear publicly.', 9900, 'price_draft', false)
ON CONFLICT DO NOTHING;

-- =============================================================================
-- Verification
-- =============================================================================

-- Anon: only active rows, public-safe view:
SET ROLE anon;
SELECT id, name FROM products_public;
-- Expected: Quick Start Guide PDF

SELECT id, stripe_price_id FROM products_public;
-- Expected: ERROR: column "stripe_price_id" does not exist
-- (the view doesn't include it)

UPDATE products SET active = true WHERE id = 'draft-product';
-- Expected: 0 rows updated (anon has no UPDATE policy)
RESET ROLE;

-- Service role: full access, both rows visible:
SET ROLE service_role;
SELECT id, stripe_price_id, active FROM products;
-- Expected: 2 rows including the draft and the price ID
RESET ROLE;
