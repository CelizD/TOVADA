-- Test-only stand-in for the provider-owned auth.users relation.
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
