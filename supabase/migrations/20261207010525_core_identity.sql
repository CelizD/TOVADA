-- RD-02.02: versioned core identity foundation. auth.users is provider-owned.
CREATE TABLE core.tenants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  name text NOT NULL,
  slug text NOT NULL UNIQUE,
  status text NOT NULL,
  base_currency char(3) NOT NULL CHECK (base_currency ~ '^[A-Z]{3}$'),
  locale text NOT NULL,
  settings jsonb NOT NULL DEFAULT '{}'::jsonb
);
ALTER TABLE core.tenants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.tenants FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.profiles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  user_id uuid NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE RESTRICT,
  display_name text NOT NULL,
  locale text NOT NULL
);
ALTER TABLE core.profiles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.profiles FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.permissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  code text NOT NULL UNIQUE,
  description text NOT NULL
);
ALTER TABLE core.permissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.permissions FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  status text NOT NULL,
  invited_at timestamptz,
  accepted_at timestamptz,
  UNIQUE(tenant_id,user_id)
);
ALTER TABLE core.memberships ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.memberships FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.branches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  code text NOT NULL,
  name text NOT NULL,
  timezone text NOT NULL,
  business_cutoff time NOT NULL,
  currency char(3) NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  status text NOT NULL,
  address jsonb NOT NULL DEFAULT '{}'::jsonb,
  UNIQUE(tenant_id,code)
);
ALTER TABLE core.branches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.branches FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  code text NOT NULL,
  name text NOT NULL,
  scope text NOT NULL,
  status text NOT NULL,
  UNIQUE(tenant_id,code)
);
ALTER TABLE core.roles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.roles FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.branch_memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  membership_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  FOREIGN KEY (tenant_id,membership_id) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,membership_id,branch_id)
);
ALTER TABLE core.branch_memberships ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.branch_memberships FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.role_permissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  role_id uuid NOT NULL,
  permission_id uuid NOT NULL REFERENCES core.permissions(id) ON DELETE RESTRICT,
  FOREIGN KEY (tenant_id,role_id) REFERENCES core.roles(tenant_id,id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,role_id,permission_id)
);
ALTER TABLE core.role_permissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.role_permissions FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.membership_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  membership_id uuid NOT NULL,
  role_id uuid NOT NULL,
  branch_id uuid,
  FOREIGN KEY (tenant_id,membership_id) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (tenant_id,role_id) REFERENCES core.roles(tenant_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id) ON DELETE RESTRICT,
  UNIQUE NULLS NOT DISTINCT(tenant_id,membership_id,role_id,branch_id)
);
ALTER TABLE core.membership_roles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.membership_roles FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE core.invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id) ON DELETE RESTRICT,
  UNIQUE(tenant_id,id),
  created_by uuid,
  updated_by uuid,
  email text NOT NULL,
  token_hash text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  accepted_at timestamptz,
  role_id uuid NOT NULL,
  branch_id uuid,
  FOREIGN KEY (tenant_id,role_id) REFERENCES core.roles(tenant_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id) ON DELETE RESTRICT
);
ALTER TABLE core.invitations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE core.invitations FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE core.memberships ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.memberships ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.memberships (user_id);
CREATE INDEX ON core.memberships (tenant_id,created_by);
CREATE INDEX ON core.memberships (tenant_id,updated_by);
ALTER TABLE core.branches ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.branches ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.branches (tenant_id,created_by);
CREATE INDEX ON core.branches (tenant_id,updated_by);
ALTER TABLE core.roles ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.roles ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.roles (tenant_id,created_by);
CREATE INDEX ON core.roles (tenant_id,updated_by);
ALTER TABLE core.branch_memberships ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.branch_memberships ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.branch_memberships (tenant_id,branch_id);
CREATE INDEX ON core.branch_memberships (tenant_id,created_by);
CREATE INDEX ON core.branch_memberships (tenant_id,updated_by);
ALTER TABLE core.role_permissions ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.role_permissions ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.role_permissions (permission_id);
CREATE INDEX ON core.role_permissions (tenant_id,created_by);
CREATE INDEX ON core.role_permissions (tenant_id,updated_by);
ALTER TABLE core.membership_roles ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.membership_roles ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.membership_roles (tenant_id,role_id);
CREATE INDEX ON core.membership_roles (tenant_id,branch_id);
CREATE INDEX ON core.membership_roles (tenant_id,created_by);
CREATE INDEX ON core.membership_roles (tenant_id,updated_by);
ALTER TABLE core.invitations ADD FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
ALTER TABLE core.invitations ADD FOREIGN KEY (tenant_id,updated_by) REFERENCES core.memberships(tenant_id,id) ON DELETE RESTRICT;
CREATE INDEX ON core.invitations (tenant_id,role_id);
CREATE INDEX ON core.invitations (tenant_id,branch_id);
CREATE INDEX ON core.invitations (tenant_id,created_by);
CREATE INDEX ON core.invitations (tenant_id,updated_by);
CREATE INDEX membership_lookup ON core.memberships(user_id,tenant_id,status);
