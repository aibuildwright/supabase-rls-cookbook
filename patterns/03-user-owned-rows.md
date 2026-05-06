# 03. User-owned rows

The classic RLS pattern: rows belong to users, users only see and modify their own. `auth.uid()` is the lever.

## When to use this

When your app has user accounts (Supabase Auth or any other system that populates `auth.uid()`) and a table where each row is owned by exactly one user. Examples: a personal documents table, user preferences, saved searches, draft posts, customer-uploaded files.

This pattern does NOT apply to multi-tenant org isolation (one user belongs to multiple orgs). For that see [pattern 05](05-multi-tenant-isolation.md).

## Pattern

The table has a `user_id uuid` column, indexed and not-null, that defaults to `auth.uid()`. Four policies cover the four operations:

```sql
CREATE TABLE user_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  title text NOT NULL,
  body text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX user_documents_user_id_idx ON user_documents(user_id);

ALTER TABLE user_documents ENABLE ROW LEVEL SECURITY;

CREATE POLICY "user_documents: read own"
  ON user_documents FOR SELECT TO authenticated
  USING (user_id = auth.uid());

CREATE POLICY "user_documents: insert own"
  ON user_documents FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "user_documents: update own"
  ON user_documents FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "user_documents: delete own"
  ON user_documents FOR DELETE TO authenticated
  USING (user_id = auth.uid());
```

The `DEFAULT auth.uid()` on the column means the client doesn't need to pass `user_id` on insert. The `WITH CHECK` on INSERT/UPDATE prevents users from passing someone else's `user_id` to claim a row.

## Common mistakes

**1. `USING` without `WITH CHECK` on UPDATE.** `USING` controls which rows the user can SEE for the update. `WITH CHECK` controls what the row is allowed to look like AFTER the update. Without `WITH CHECK`, a user can update their own row to set `user_id = some-other-uuid`, transferring ownership. Always pair them on UPDATE.

**2. Granting the policy `TO public` instead of `TO authenticated`.** `public` includes the `anon` role. An unauthenticated user calling `auth.uid()` gets `NULL`, which is never equal to anything (NULL comparisons return NULL, treated as false), so it usually still works. But "usually" is the problem. Be explicit: `TO authenticated`.

**3. Using `(user_id = auth.uid())` on a column that allows NULL.** If `user_id` is nullable and a row has `user_id IS NULL`, no user can see it (NULL = anything is NULL is false). Probably fine, but if you intended NULL to mean "system-owned", you need `(user_id = auth.uid() OR user_id IS NULL)` and then a separate plan for who can write the NULL case.

**4. Missing the index on `user_id`.** Every query under this policy is `WHERE user_id = ?`. Without an index, you get a sequential scan on every read. The CREATE INDEX above is not optional once the table grows.

## Verification

```sql
-- As user A:
SET request.jwt.claim.sub = 'user-a-uuid-here';
SET ROLE authenticated;

INSERT INTO user_documents (title) VALUES ('A''s doc');
SELECT id, user_id, title FROM user_documents;
-- Expect: only A's row

-- Try to set someone else's user_id:
INSERT INTO user_documents (user_id, title) VALUES ('user-b-uuid', 'fake');
-- Expect: ERROR:  new row violates row-level security policy

RESET ROLE;
RESET request.jwt.claim.sub;
```

In production, your test should also confirm that user A literally cannot see user B's row even with a malicious filter:

```sql
SET request.jwt.claim.sub = 'user-a-uuid';
SET ROLE authenticated;
SELECT * FROM user_documents WHERE user_id = 'user-b-uuid';
-- Expect: 0 rows (RLS filters before WHERE)
```

## Common variant: append shared-link policy

If you want users to share read access via a token (e.g. `?share=...`), add a separate `share_token text UNIQUE` column and a policy:

```sql
CREATE POLICY "user_documents: read by share token"
  ON user_documents FOR SELECT TO anon, authenticated
  USING (
    share_token IS NOT NULL
    AND share_token = current_setting('app.share_token', true)
  );
```

The route handler sets `app.share_token` per request. This avoids putting share-link logic into application code while keeping the policy auditable.

## Related

- [pattern 05 - multi-tenant isolation](05-multi-tenant-isolation.md)
- [pattern 07 - policy debugging](07-policy-debugging.md)
- [example: user-owned rows SQL](../examples/03-user-owned-rows.sql)
