# RD-02.02 — Core identity

Implementing: ten core tables, composite tenant foreign keys, actor references, indexes, NULLS NOT DISTINCT role assignments and default-deny RLS. CI uses a synthetic auth.users fixture; never deploy that fixture. No application grants or policies yet. Status/scope semantics, timezone validation, branch-role eligibility and authorization commands require review against the approved business and security contracts before phase closure. SQL drafts require CLI versioning and real Supabase validation. AT-X01 and restoration remain pending. No production changes.
