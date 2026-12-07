# RD-02.04 — Restoration and isolation

Status: implementing; CI verification pending for this commit.

DB-T20: CI seeds two synthetic tenants, performs a custom-format PostgreSQL dump, restores into a fresh database on the disposable GitHub-hosted runner, compares schema and row contents, and reruns isolation and denied-write checks against the restored database. Version, backup digest and test outcome are retained as CI evidence. The dump is ephemeral. No production connection or real PII is used.

Limitations: synthetic auth fixture and shared cluster roles are not actual Supabase Auth, Data API or disaster recovery of a provider project. The test does not establish production RPO/RTO, real user sessions, full permission matrix, or isolation for unimplemented business domains. AT-X01 and formal phase closure remain pending real provider validation and versioned CLI migrations. Existing root checksum manifest must be regenerated before closure.
