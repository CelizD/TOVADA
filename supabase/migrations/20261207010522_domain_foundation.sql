-- RD-02.01: versioned schema foundation generated with Supabase CLI 3.5.0.
CREATE SCHEMA core;
REVOKE ALL ON SCHEMA core FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA core REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA core REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA catalog;
REVOKE ALL ON SCHEMA catalog FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA catalog REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA catalog REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA sales;
REVOKE ALL ON SCHEMA sales FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA sales REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA sales REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA inventory;
REVOKE ALL ON SCHEMA inventory FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA inventory REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA inventory REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA finance;
REVOKE ALL ON SCHEMA finance FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA finance REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA finance REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA crm;
REVOKE ALL ON SCHEMA crm FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA crm REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA crm REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA workforce;
REVOKE ALL ON SCHEMA workforce FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA workforce REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA workforce REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA fiscal;
REVOKE ALL ON SCHEMA fiscal FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA fiscal REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA fiscal REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA platform;
REVOKE ALL ON SCHEMA platform FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA platform REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA platform REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA ops;
REVOKE ALL ON SCHEMA ops FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA ops REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA ops REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;

CREATE SCHEMA api;
REVOKE ALL ON SCHEMA api FROM PUBLIC, anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA api REVOKE ALL ON TABLES FROM anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA api REVOKE ALL ON SEQUENCES FROM anon, authenticated, service_role;
