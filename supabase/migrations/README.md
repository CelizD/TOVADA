# Supabase migrations

The phase 02 history was generated with Supabase CLI 3.5.0 and is replayed from
zero by CI against the disposable local Supabase stack:

1. `20261207010522_domain_foundation.sql` creates private domain schemas and the
   deliberately exposed, projection-only `api` schema.
2. `20261207010525_core_identity.sql` creates the provider-linked identity and
   tenant foundation with composite tenant constraints and default-deny RLS.
3. `20261207010528_core_rls.sql` grants the minimum authenticated read surface
   through `security_invoker` views.

`supabase/config.jsonc` exposes only `api` in addition to the platform defaults.
Core tables remain outside the Data API. CI runs `supabase db reset --no-seed`,
creates real local Auth users, exercises the Data API with their JWTs, and proves
AT-X01 for two tenants. These files have not been pushed to any hosted or
production database.
