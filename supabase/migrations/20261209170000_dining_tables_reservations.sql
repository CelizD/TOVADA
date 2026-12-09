-- RD-08 (FR-04, FR-05, AT-04, AT-05): dining areas and tables, table sessions, reservations with overlap control.
-- Decisions of the owner of 2026-12-09 ("sí a todo", ADR-020): permission set below; overlap allowed only with an
-- explicit override permission and reason (audited); no-show tolerance is a versioned parameter (15 minutes
-- when none is set); no deposit and no split or merge of checks in this phase; orders attach to table sessions
-- through table_session_orders without touching sales.orders.channel.

DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_namespace WHERE nspname='extensions') THEN
    CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;
  ELSE
    CREATE EXTENSION IF NOT EXISTS btree_gist;
  END IF;
END;
$$;

INSERT INTO core.permissions (code,description) VALUES
  ('tables.read','Consultar plano y ocupación de mesas'),
  ('tables.manage','Administrar zonas, mesas y parámetros de reservas'),
  ('tables.assign','Abrir, trasladar y cerrar cuentas de mesa'),
  ('reservations.read','Consultar reservaciones'),
  ('reservations.write','Crear y gestionar reservaciones'),
  ('reservations.override','Autorizar reservaciones solapadas');
CREATE POLICY onboarding_read_dining_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('tables.read','tables.manage','tables.assign','reservations.read','reservations.write',
    'reservations.override'));
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','cash.close','payments.capture',
    'refunds.request','refunds.approve','refunds.execute','finance.read','finance.post',
    'tables.read','tables.manage','tables.assign','reservations.read','reservations.write',
    'reservations.override')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active'
  AND p.code IN ('tables.read','tables.manage','tables.assign','reservations.read','reservations.write',
    'reservations.override')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE TABLE sales.dining_areas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 60),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);
CREATE UNIQUE INDEX dining_area_name ON sales.dining_areas(tenant_id,branch_id,lower(btrim(name)))
  WHERE status='active';

CREATE TABLE sales.dining_tables (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  area_id uuid NOT NULL,
  code text NOT NULL CHECK (char_length(btrim(code)) BETWEEN 1 AND 20),
  capacity integer NOT NULL CHECK (capacity BETWEEN 1 AND 50),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  housekeeping text NOT NULL DEFAULT 'ready' CHECK (housekeeping IN ('ready','cleaning')),
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,area_id) REFERENCES sales.dining_areas(tenant_id,branch_id,id)
);
CREATE UNIQUE INDEX dining_table_code ON sales.dining_tables(tenant_id,branch_id,lower(btrim(code)))
  WHERE status='active';
CREATE INDEX dining_table_area ON sales.dining_tables(tenant_id,branch_id,area_id);

CREATE TABLE sales.reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  table_id uuid NOT NULL,
  start_at timestamptz NOT NULL,
  end_at timestamptz NOT NULL,
  party_size integer NOT NULL CHECK (party_size BETWEEN 1 AND 50),
  status text NOT NULL DEFAULT 'requested'
    CHECK (status IN ('requested','confirmed','seated','completed','cancelled','no_show')),
  contact_name text NOT NULL CHECK (char_length(btrim(contact_name)) BETWEEN 1 AND 80),
  contact_phone text CHECK (contact_phone IS NULL OR contact_phone ~ '^[0-9+() .-]{5,30}$'),
  overlap_authorized boolean NOT NULL DEFAULT false,
  override_reason text CHECK (override_reason IS NULL OR char_length(btrim(override_reason)) BETWEEN 3 AND 240),
  cancel_reason text CHECK (cancel_reason IS NULL OR char_length(btrim(cancel_reason)) BETWEEN 3 AND 240),
  session_id uuid,
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,id),
  CHECK (end_at>start_at AND end_at-start_at<=interval '12 hours'),
  CHECK (overlap_authorized=(override_reason IS NOT NULL)),
  FOREIGN KEY (tenant_id,branch_id,table_id) REFERENCES sales.dining_tables(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,created_by) REFERENCES core.memberships(tenant_id,id)
);
-- AT-05 backstop: two reservations of one table cannot overlap unless one was explicitly authorized.
ALTER TABLE sales.reservations ADD CONSTRAINT reservation_no_overlap EXCLUDE USING gist (
  tenant_id WITH =, table_id WITH =, tstzrange(start_at,end_at) WITH &&
) WHERE (status IN ('requested','confirmed','seated') AND NOT overlap_authorized);
CREATE INDEX reservation_agenda ON sales.reservations(tenant_id,branch_id,start_at,id);
CREATE INDEX reservation_table ON sales.reservations(tenant_id,branch_id,table_id);
CREATE INDEX reservation_creator ON sales.reservations(tenant_id,created_by);

CREATE TABLE sales.table_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  table_id uuid NOT NULL,
  opened_by uuid NOT NULL,
  server_id uuid,
  party_size integer NOT NULL CHECK (party_size BETWEEN 1 AND 50),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  reservation_id uuid,
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  opened_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  closed_at timestamptz,
  UNIQUE (tenant_id,branch_id,id),
  CHECK ((status='closed')=(closed_at IS NOT NULL)),
  FOREIGN KEY (tenant_id,branch_id,table_id) REFERENCES sales.dining_tables(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,reservation_id) REFERENCES sales.reservations(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,opened_by) REFERENCES core.memberships(tenant_id,id),
  FOREIGN KEY (tenant_id,server_id) REFERENCES core.memberships(tenant_id,id)
);
-- AT-04: one active session per table, enforced by the database whatever the caller does.
CREATE UNIQUE INDEX table_one_open_session ON sales.table_sessions(tenant_id,table_id) WHERE status='open';
CREATE INDEX table_session_table ON sales.table_sessions(tenant_id,branch_id,table_id);
CREATE INDEX table_session_opener ON sales.table_sessions(tenant_id,opened_by);
CREATE INDEX table_session_server ON sales.table_sessions(tenant_id,server_id);
CREATE INDEX table_session_reservation ON sales.table_sessions(tenant_id,branch_id,reservation_id);
ALTER TABLE sales.reservations ADD FOREIGN KEY (tenant_id,branch_id,session_id)
  REFERENCES sales.table_sessions(tenant_id,branch_id,id) DEFERRABLE INITIALLY DEFERRED;
CREATE INDEX reservation_session ON sales.reservations(tenant_id,branch_id,session_id);

CREATE TABLE sales.table_session_orders (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  session_id uuid NOT NULL,
  order_id uuid NOT NULL,
  attached_by uuid NOT NULL,
  attached_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,order_id),
  FOREIGN KEY (tenant_id,branch_id,session_id) REFERENCES sales.table_sessions(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,order_id) REFERENCES sales.orders(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,attached_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX table_session_order_session ON sales.table_session_orders(tenant_id,branch_id,session_id);
CREATE INDEX table_session_order_branch_order ON sales.table_session_orders(tenant_id,branch_id,order_id);
CREATE INDEX table_session_order_actor ON sales.table_session_orders(tenant_id,attached_by);

CREATE TABLE sales.reservation_policies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  tolerance_minutes integer NOT NULL CHECK (tolerance_minutes BETWEEN 0 AND 240),
  effective_from timestamptz NOT NULL,
  approved_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,effective_from),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id),
  FOREIGN KEY (tenant_id,approved_by) REFERENCES core.memberships(tenant_id,id)
);
CREATE INDEX reservation_policy_approver ON sales.reservation_policies(tenant_id,approved_by);

CREATE TABLE sales.dining_operation_receipts (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  command text NOT NULL CHECK (btrim(command)<>''),
  request_hash bytea NOT NULL CHECK (octet_length(request_hash)=32),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,operation_id),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);
CREATE INDEX dining_receipt_branch ON sales.dining_operation_receipts(tenant_id,branch_id);

-- Guards: legal transitions, optimistic versions and immutable identity, whoever writes.
CREATE FUNCTION sales.guard_reservation() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF NEW.id<>OLD.id OR NEW.tenant_id<>OLD.tenant_id OR NEW.branch_id<>OLD.branch_id
    OR NEW.created_by<>OLD.created_by OR NEW.created_at<>OLD.created_at
    OR NEW.contact_name<>OLD.contact_name OR NEW.contact_phone IS DISTINCT FROM OLD.contact_phone THEN
    RAISE EXCEPTION 'reservation_immutable' USING ERRCODE='42501';
  END IF;
  IF OLD.status IN ('completed','cancelled','no_show') THEN
    RAISE EXCEPTION 'reservation_terminal' USING ERRCODE='PT409';
  END IF;
  IF NEW.version<>OLD.version+1 THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF NEW.status<>OLD.status AND NOT (
    (OLD.status='requested' AND NEW.status IN ('confirmed','cancelled'))
    OR (OLD.status='confirmed' AND NEW.status IN ('seated','cancelled','no_show'))
    OR (OLD.status='seated' AND NEW.status='completed')) THEN
    RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER reservation_guard BEFORE UPDATE ON sales.reservations
  FOR EACH ROW EXECUTE FUNCTION sales.guard_reservation();

CREATE FUNCTION sales.guard_table_session() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF NEW.id<>OLD.id OR NEW.tenant_id<>OLD.tenant_id OR NEW.branch_id<>OLD.branch_id
    OR NEW.opened_by<>OLD.opened_by OR NEW.opened_at<>OLD.opened_at
    OR NEW.reservation_id IS DISTINCT FROM OLD.reservation_id OR NEW.party_size<>OLD.party_size THEN
    RAISE EXCEPTION 'table_session_immutable' USING ERRCODE='42501';
  END IF;
  IF OLD.status='closed' THEN RAISE EXCEPTION 'table_session_closed' USING ERRCODE='PT409'; END IF;
  IF NEW.version<>OLD.version+1 THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER table_session_guard BEFORE UPDATE ON sales.table_sessions
  FOR EACH ROW EXECUTE FUNCTION sales.guard_table_session();

CREATE FUNCTION sales.guard_dining_config() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF NEW.id<>OLD.id OR NEW.tenant_id<>OLD.tenant_id OR NEW.branch_id<>OLD.branch_id THEN
    RAISE EXCEPTION 'dining_immutable' USING ERRCODE='42501';
  END IF;
  IF OLD.status='archived' THEN RAISE EXCEPTION 'dining_archived' USING ERRCODE='PT409'; END IF;
  IF NEW.version<>OLD.version+1 THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER dining_area_guard BEFORE UPDATE ON sales.dining_areas
  FOR EACH ROW EXECUTE FUNCTION sales.guard_dining_config();
CREATE TRIGGER dining_table_guard BEFORE UPDATE ON sales.dining_tables
  FOR EACH ROW EXECUTE FUNCTION sales.guard_dining_config();

-- The immutable history of reservations and sessions cannot be deleted.
CREATE FUNCTION sales.forbid_dining_delete() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$ BEGIN RAISE EXCEPTION 'dining_records_immutable' USING ERRCODE='42501'; END; $$;
CREATE TRIGGER reservation_no_delete BEFORE DELETE ON sales.reservations
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_dining_delete();
CREATE TRIGGER table_session_no_delete BEFORE DELETE ON sales.table_sessions
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_dining_delete();
CREATE TRIGGER dining_table_no_delete BEFORE DELETE ON sales.dining_tables
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_dining_delete();
CREATE TRIGGER dining_area_no_delete BEFORE DELETE ON sales.dining_areas
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_dining_delete();
REVOKE ALL ON FUNCTION sales.guard_reservation(),sales.guard_table_session(),sales.guard_dining_config(),
  sales.forbid_dining_delete() FROM PUBLIC,anon,authenticated,service_role;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='tavora_dining_writer') THEN
    CREATE ROLE tavora_dining_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_dining_writer;
GRANT USAGE ON SCHEMA ops TO tavora_dining_writer;
GRANT SELECT,INSERT ON sales.dining_areas,sales.dining_tables,sales.reservations,sales.table_sessions,
  sales.table_session_orders,sales.reservation_policies,sales.dining_operation_receipts TO tavora_dining_writer;
GRANT UPDATE ON sales.dining_areas,sales.dining_tables,sales.reservations,sales.table_sessions
  TO tavora_dining_writer;
GRANT INSERT ON ops.outbox_events TO tavora_dining_writer;
GRANT INSERT (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,
  request_id) ON ops.audit_events TO tavora_dining_writer;

ALTER TABLE sales.dining_areas ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.dining_tables ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.table_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.table_session_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.reservation_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.dining_operation_receipts ENABLE ROW LEVEL SECURITY;

-- Every access of the writer role is bound to the permissions of the command that needs it.
CREATE POLICY dining_area_read ON sales.dining_areas FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.read',branch_id) OR api.has_permission(tenant_id,'tables.manage',branch_id)
    OR api.has_permission(tenant_id,'tables.assign',branch_id));
CREATE POLICY dining_area_insert ON sales.dining_areas FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'tables.manage',branch_id));
CREATE POLICY dining_area_update ON sales.dining_areas FOR UPDATE TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.manage',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'tables.manage',branch_id));
CREATE POLICY dining_table_read ON sales.dining_tables FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.read',branch_id) OR api.has_permission(tenant_id,'tables.manage',branch_id)
    OR api.has_permission(tenant_id,'tables.assign',branch_id) OR api.has_permission(tenant_id,'reservations.write',branch_id));
CREATE POLICY dining_table_insert ON sales.dining_tables FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'tables.manage',branch_id));
CREATE POLICY dining_table_update ON sales.dining_tables FOR UPDATE TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id));
CREATE POLICY table_session_read ON sales.table_sessions FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.read',branch_id) OR api.has_permission(tenant_id,'tables.manage',branch_id)
    OR api.has_permission(tenant_id,'tables.assign',branch_id) OR api.has_permission(tenant_id,'reservations.write',branch_id));
CREATE POLICY table_session_insert ON sales.table_sessions FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'tables.assign',branch_id)
    AND opened_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=table_sessions.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY table_session_update ON sales.table_sessions FOR UPDATE TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.assign',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'tables.assign',branch_id));
CREATE POLICY table_session_order_read ON sales.table_session_orders FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.assign',branch_id) OR api.has_permission(tenant_id,'tables.read',branch_id));
CREATE POLICY table_session_order_insert ON sales.table_session_orders FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'tables.assign',branch_id)
    AND attached_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=table_session_orders.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY reservation_read ON sales.reservations FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'reservations.read',branch_id) OR api.has_permission(tenant_id,'reservations.write',branch_id)
    OR api.has_permission(tenant_id,'tables.assign',branch_id) OR api.has_permission(tenant_id,'tables.read',branch_id));
CREATE POLICY reservation_insert ON sales.reservations FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'reservations.write',branch_id)
    AND created_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=reservations.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (NOT overlap_authorized OR api.has_permission(tenant_id,'reservations.override',branch_id)));
CREATE POLICY reservation_update ON sales.reservations FOR UPDATE TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'reservations.write',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'reservations.write',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id));
CREATE POLICY reservation_policy_read ON sales.reservation_policies FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'reservations.write',branch_id)
    OR api.has_permission(tenant_id,'reservations.read',branch_id));
CREATE POLICY reservation_policy_insert ON sales.reservation_policies FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'tables.manage',branch_id)
    AND approved_by IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=reservation_policies.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY dining_receipt_read ON sales.dining_operation_receipts FOR SELECT TO tavora_dining_writer
  USING (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id)
    OR api.has_permission(tenant_id,'reservations.write',branch_id));
CREATE POLICY dining_receipt_insert ON sales.dining_operation_receipts FOR INSERT TO tavora_dining_writer
  WITH CHECK (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id)
    OR api.has_permission(tenant_id,'reservations.write',branch_id));
CREATE POLICY dining_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_dining_writer
  WITH CHECK (aggregate_type IN ('dining_table','table_session','reservation')
    AND (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id)
      OR api.has_permission(tenant_id,'reservations.write',branch_id)));
CREATE POLICY audit_dining ON ops.audit_events FOR INSERT TO tavora_dining_writer
  WITH CHECK (action IN ('dining.archive','dining.transfer','dining.override','dining.policy',
      'reservation.cancel','reservation.no_show')
    AND resource_type IN ('dining_areas','dining_tables','table_sessions','reservations','reservation_policies')
    AND result='applied' AND reason_code='dining' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'tables.manage',branch_id) OR api.has_permission(tenant_id,'tables.assign',branch_id)
      OR api.has_permission(tenant_id,'reservations.write',branch_id)));

-- Shared command helpers (executable only by the owner role through the commands below).
CREATE FUNCTION sales.dining_gate(
  p_tenant_id uuid,p_branch_id uuid,p_permission text,p_operation_id uuid,p_command text,p_hash bytea
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  prior record;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,p_permission,p_branch_id) THEN
    RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_operation_id IS NULL THEN RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.dining:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM sales.dining_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>p_command OR prior.request_hash<>p_hash THEN
      RAISE EXCEPTION 'dining_idempotency_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;
  RETURN NULL;
END;
$$;

CREATE FUNCTION sales.dining_actor(p_tenant_id uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
BEGIN
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501'; END IF;
  RETURN actor;
END;
$$;

CREATE FUNCTION sales.dining_finish(
  p_tenant_id uuid,p_branch_id uuid,p_operation_id uuid,p_command text,p_hash bytea,p_result jsonb
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  INSERT INTO sales.dining_operation_receipts (tenant_id,branch_id,operation_id,command,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,p_command,p_hash,p_result);
  RETURN p_result;
END;
$$;

CREATE FUNCTION sales.dining_hash(p_values jsonb) RETURNS bytea LANGUAGE sql IMMUTABLE SET search_path=''
AS $$ SELECT sha256(convert_to(p_values::text,'UTF8')) $$;

CREATE FUNCTION sales.dining_tolerance(p_tenant_id uuid,p_branch_id uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
  SELECT COALESCE((SELECT pol.tolerance_minutes FROM sales.reservation_policies pol
    WHERE pol.tenant_id=p_tenant_id AND pol.branch_id=p_branch_id AND pol.effective_from<=statement_timestamp()
    ORDER BY pol.effective_from DESC LIMIT 1),15)
$$;

-- ---------------------------------------------------------------- areas and tables (RD-08.01)
CREATE FUNCTION sales.create_dining_area(p_tenant_id uuid,p_branch_id uuid,p_name text,p_operation_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('create_area',p_branch_id,btrim(p_name)));
  prior jsonb;
  area uuid := gen_random_uuid();
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.manage',p_operation_id,'create_area',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 60 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  INSERT INTO sales.dining_areas (id,tenant_id,branch_id,name) VALUES (area,p_tenant_id,p_branch_id,btrim(p_name));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'create_area',hash,
    jsonb_build_object('areaId',area,'version',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'dining_name_taken' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.create_dining_table(
  p_tenant_id uuid,p_branch_id uuid,p_area_id uuid,p_code text,p_capacity integer,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('create_table',p_branch_id,p_area_id,btrim(p_code),p_capacity));
  prior jsonb;
  tbl uuid := gen_random_uuid();
  area_status text;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.manage',p_operation_id,'create_table',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_area_id IS NULL OR p_code IS NULL OR char_length(btrim(p_code)) NOT BETWEEN 1 AND 20
    OR p_capacity IS NULL OR p_capacity NOT BETWEEN 1 AND 50 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT a.status INTO area_status FROM sales.dining_areas a
  WHERE a.tenant_id=p_tenant_id AND a.branch_id=p_branch_id AND a.id=p_area_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF area_status<>'active' THEN RAISE EXCEPTION 'dining_archived' USING ERRCODE='PT409'; END IF;
  INSERT INTO sales.dining_tables (id,tenant_id,branch_id,area_id,code,capacity)
  VALUES (tbl,p_tenant_id,p_branch_id,p_area_id,btrim(p_code),p_capacity);
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'create_table',hash,
    jsonb_build_object('tableId',tbl,'version',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'dining_name_taken' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.update_dining_table(
  p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_expected_version bigint,p_area_id uuid,
  p_capacity integer,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('update_table',p_branch_id,p_table_id,p_expected_version,p_area_id,p_capacity));
  prior jsonb;
  tbl record;
  area_status text;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.manage',p_operation_id,'update_table',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_table_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1
    OR (p_area_id IS NULL AND p_capacity IS NULL) OR (p_capacity IS NOT NULL AND p_capacity NOT BETWEEN 1 AND 50) THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT t.* INTO tbl FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_table_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tbl.status<>'active' THEN RAISE EXCEPTION 'dining_archived' USING ERRCODE='PT409'; END IF;
  IF tbl.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF p_area_id IS NOT NULL THEN
    SELECT a.status INTO area_status FROM sales.dining_areas a
    WHERE a.tenant_id=p_tenant_id AND a.branch_id=p_branch_id AND a.id=p_area_id FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
    IF area_status<>'active' THEN RAISE EXCEPTION 'dining_archived' USING ERRCODE='PT409'; END IF;
  END IF;
  UPDATE sales.dining_tables SET area_id=COALESCE(p_area_id,area_id),capacity=COALESCE(p_capacity,capacity),
    version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_table_id RETURNING version INTO STRICT revision;
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'update_table',hash,
    jsonb_build_object('tableId',p_table_id,'version',revision));
END;
$$;

CREATE FUNCTION sales.archive_dining_table(
  p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('archive_table',p_branch_id,p_table_id,p_expected_version));
  prior jsonb;
  tbl record;
  actor uuid;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.manage',p_operation_id,'archive_table',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_table_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT t.* INTO tbl FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_table_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tbl.status<>'active' THEN RAISE EXCEPTION 'dining_archived' USING ERRCODE='PT409'; END IF;
  IF tbl.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  -- A table with an open session or live reservations cannot disappear from the floor plan.
  IF EXISTS (SELECT FROM sales.table_sessions s WHERE s.tenant_id=p_tenant_id AND s.table_id=p_table_id
      AND s.status='open')
    OR EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=p_tenant_id AND r.table_id=p_table_id
      AND r.status IN ('requested','confirmed','seated') AND r.end_at>statement_timestamp()) THEN
    RAISE EXCEPTION 'table_in_use' USING ERRCODE='PT409';
  END IF;
  UPDATE sales.dining_tables SET status='archived',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_table_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'dining.archive','dining_tables',p_table_id,'applied','dining',
    jsonb_build_object('before',jsonb_build_object('status','active'),'after',jsonb_build_object('status','archived')),
    p_operation_id);
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'archive_table',hash,
    jsonb_build_object('tableId',p_table_id,'status','archived','version',revision));
END;
$$;

CREATE FUNCTION sales.archive_dining_area(
  p_tenant_id uuid,p_branch_id uuid,p_area_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('archive_area',p_branch_id,p_area_id,p_expected_version));
  prior jsonb;
  area record;
  actor uuid;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.manage',p_operation_id,'archive_area',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_area_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT a.* INTO area FROM sales.dining_areas a
  WHERE a.tenant_id=p_tenant_id AND a.branch_id=p_branch_id AND a.id=p_area_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF area.status<>'active' THEN RAISE EXCEPTION 'dining_archived' USING ERRCODE='PT409'; END IF;
  IF area.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM sales.dining_tables t WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id
      AND t.area_id=p_area_id AND t.status='active') THEN
    RAISE EXCEPTION 'dining_area_in_use' USING ERRCODE='PT409';
  END IF;
  UPDATE sales.dining_areas SET status='archived',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_area_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'dining.archive','dining_areas',p_area_id,'applied','dining',
    jsonb_build_object('before',jsonb_build_object('status','active'),'after',jsonb_build_object('status','archived')),
    p_operation_id);
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'archive_area',hash,
    jsonb_build_object('areaId',p_area_id,'status','archived','version',revision));
END;
$$;

-- Floor plan with occupancy derived from open sessions, housekeeping and live reservations (BRD-032).
CREATE FUNCTION sales.dining_floor(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  at_now timestamptz := statement_timestamp();
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'tables.read',p_branch_id) THEN
    RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object(
    'areas',(SELECT COALESCE(jsonb_agg(jsonb_build_object('id',a.id,'name',a.name,'version',a.version)
      ORDER BY a.name,a.id),'[]'::jsonb) FROM sales.dining_areas a
      WHERE a.tenant_id=p_tenant_id AND a.branch_id=p_branch_id AND a.status='active'),
    'tables',(SELECT COALESCE(jsonb_agg(jsonb_build_object('id',x.id,'areaId',x.area_id,'code',x.code,
      'capacity',x.capacity,'version',x.version,'housekeeping',x.housekeeping,
      'state',CASE WHEN x.session IS NOT NULL THEN 'occupied' WHEN x.housekeeping='cleaning' THEN 'cleaning'
        WHEN x.current_reservation THEN 'reserved' ELSE 'free' END,
      'session',x.session,'nextReservation',x.next_reservation) ORDER BY x.code,x.id),'[]'::jsonb)
      FROM (SELECT t.*,
        (SELECT jsonb_build_object('id',s.id,'partySize',s.party_size,'serverId',s.server_id,
          'openedAt',s.opened_at,'version',s.version)
          FROM sales.table_sessions s WHERE s.tenant_id=t.tenant_id AND s.table_id=t.id AND s.status='open') session,
        EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=t.tenant_id AND r.table_id=t.id
          AND r.status IN ('requested','confirmed') AND r.start_at<=at_now AND r.end_at>at_now) current_reservation,
        (SELECT jsonb_build_object('id',r.id,'startAt',r.start_at,'endAt',r.end_at,'partySize',r.party_size,
          'status',r.status) FROM sales.reservations r WHERE r.tenant_id=t.tenant_id AND r.table_id=t.id
          AND r.status IN ('requested','confirmed') AND r.end_at>at_now ORDER BY r.start_at,r.id LIMIT 1) next_reservation
        FROM sales.dining_tables t
        WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.status='active') x));
END;
$$;

-- ---------------------------------------------------------------- table sessions (RD-08.02)
CREATE FUNCTION sales.open_table_session(
  p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_party_size integer,p_server_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('open_session',p_branch_id,p_table_id,p_party_size,p_server_id));
  prior jsonb;
  actor uuid;
  tbl record;
  session uuid := gen_random_uuid();
  result jsonb;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'open_session',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_table_id IS NULL OR p_party_size IS NULL OR p_party_size NOT BETWEEN 1 AND 50 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT t.* INTO tbl FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_table_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tbl.status<>'active' THEN RAISE EXCEPTION 'table_archived' USING ERRCODE='PT409'; END IF;
  IF p_party_size>tbl.capacity THEN RAISE EXCEPTION 'table_capacity' USING ERRCODE='PT422'; END IF;
  IF p_server_id IS NOT NULL AND NOT EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.id=p_server_id AND m.status='active') THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  IF EXISTS (SELECT FROM sales.table_sessions s WHERE s.tenant_id=p_tenant_id AND s.table_id=p_table_id
    AND s.status='open') THEN RAISE EXCEPTION 'table_occupied' USING ERRCODE='PT409'; END IF;
  IF tbl.housekeeping<>'ready' THEN RAISE EXCEPTION 'table_not_ready' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=p_tenant_id AND r.table_id=p_table_id
    AND r.status IN ('requested','confirmed') AND r.start_at<=statement_timestamp()
    AND r.end_at>statement_timestamp()) THEN RAISE EXCEPTION 'table_reserved' USING ERRCODE='PT409'; END IF;
  INSERT INTO sales.table_sessions (id,tenant_id,branch_id,table_id,opened_by,server_id,party_size)
  VALUES (session,p_tenant_id,p_branch_id,p_table_id,actor,p_server_id,p_party_size);
  result := jsonb_build_object('sessionId',session,'tableId',p_table_id,'status','open','version',1);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'table_session.opened','table_session',session,1,p_operation_id,result);
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'open_session',hash,result);
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'table_occupied' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.assign_table_server(
  p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_expected_version bigint,p_server_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('assign_server',p_branch_id,p_session_id,p_expected_version,p_server_id));
  prior jsonb;
  s record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'assign_server',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_session_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT x.* INTO s FROM sales.table_sessions x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF s.status<>'open' THEN RAISE EXCEPTION 'table_session_closed' USING ERRCODE='PT409'; END IF;
  IF s.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF p_server_id IS NOT NULL AND NOT EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.id=p_server_id AND m.status='active') THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  UPDATE sales.table_sessions SET server_id=p_server_id,version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_session_id RETURNING version INTO STRICT revision;
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'assign_server',hash,
    jsonb_build_object('sessionId',p_session_id,'status','open','version',revision));
END;
$$;

-- Move a check to another table: both tables are locked in id order (BRD-032).
CREATE FUNCTION sales.transfer_table_session(
  p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_expected_version bigint,p_to_table_id uuid,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('transfer_session',p_branch_id,p_session_id,p_expected_version,p_to_table_id));
  prior jsonb;
  actor uuid;
  src uuid;
  s record;
  tgt record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'transfer_session',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_session_id IS NULL OR p_to_table_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT x.table_id INTO src FROM sales.table_sessions x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_session_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF src=p_to_table_id THEN RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422'; END IF;
  PERFORM t.id FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id IN (src,p_to_table_id)
  ORDER BY t.id FOR UPDATE;
  SELECT x.* INTO s FROM sales.table_sessions x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_session_id FOR UPDATE;
  IF s.status<>'open' THEN RAISE EXCEPTION 'table_session_closed' USING ERRCODE='PT409'; END IF;
  IF s.version<>p_expected_version OR s.table_id<>src THEN
    RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409';
  END IF;
  SELECT t.* INTO tgt FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_to_table_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tgt.status<>'active' THEN RAISE EXCEPTION 'table_archived' USING ERRCODE='PT409'; END IF;
  IF s.party_size>tgt.capacity THEN RAISE EXCEPTION 'table_capacity' USING ERRCODE='PT422'; END IF;
  IF EXISTS (SELECT FROM sales.table_sessions o WHERE o.tenant_id=p_tenant_id AND o.table_id=p_to_table_id
    AND o.status='open') THEN RAISE EXCEPTION 'table_occupied' USING ERRCODE='PT409'; END IF;
  IF tgt.housekeeping<>'ready' THEN RAISE EXCEPTION 'table_not_ready' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=p_tenant_id AND r.table_id=p_to_table_id
    AND r.status IN ('requested','confirmed') AND r.start_at<=statement_timestamp()
    AND r.end_at>statement_timestamp()) THEN RAISE EXCEPTION 'table_reserved' USING ERRCODE='PT409'; END IF;
  UPDATE sales.table_sessions SET table_id=p_to_table_id,version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_session_id RETURNING version INTO STRICT revision;
  UPDATE sales.dining_tables SET housekeeping='cleaning',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=src;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'dining.transfer','table_sessions',p_session_id,'applied','dining',
    jsonb_build_object('before',jsonb_build_object('tableId',src),'after',jsonb_build_object('tableId',p_to_table_id)),
    p_operation_id);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'table_session.transferred','table_session',p_session_id,revision,p_operation_id,
    jsonb_build_object('sessionId',p_session_id,'tableId',p_to_table_id,'version',revision));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'transfer_session',hash,
    jsonb_build_object('sessionId',p_session_id,'tableId',p_to_table_id,'status','open','version',revision));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'table_occupied' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.close_table_session(
  p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('close_session',p_branch_id,p_session_id,p_expected_version));
  prior jsonb;
  s record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'close_session',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_session_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT x.* INTO s FROM sales.table_sessions x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_session_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  PERFORM t.id FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=s.table_id FOR UPDATE;
  SELECT x.* INTO s FROM sales.table_sessions x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_session_id FOR UPDATE;
  IF s.status<>'open' THEN RAISE EXCEPTION 'table_session_closed' USING ERRCODE='PT409'; END IF;
  IF s.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  UPDATE sales.table_sessions SET status='closed',closed_at=statement_timestamp(),version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_session_id RETURNING version INTO STRICT revision;
  UPDATE sales.dining_tables SET housekeeping='cleaning',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=s.table_id;
  IF s.reservation_id IS NOT NULL THEN
    UPDATE sales.reservations SET status='completed',version=version+1
    WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=s.reservation_id AND status='seated';
  END IF;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'table_session.closed','table_session',p_session_id,revision,p_operation_id,
    jsonb_build_object('sessionId',p_session_id,'status','closed','version',revision));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'close_session',hash,
    jsonb_build_object('sessionId',p_session_id,'status','closed','version',revision));
END;
$$;

CREATE FUNCTION sales.mark_table_ready(
  p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('mark_ready',p_branch_id,p_table_id,p_expected_version));
  prior jsonb;
  tbl record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'mark_ready',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_table_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT t.* INTO tbl FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_table_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tbl.status<>'active' THEN RAISE EXCEPTION 'table_archived' USING ERRCODE='PT409'; END IF;
  IF tbl.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF tbl.housekeeping<>'cleaning' THEN RAISE EXCEPTION 'table_state' USING ERRCODE='PT409'; END IF;
  UPDATE sales.dining_tables SET housekeeping='ready',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_table_id RETURNING version INTO STRICT revision;
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'mark_ready',hash,
    jsonb_build_object('tableId',p_table_id,'housekeeping','ready','version',revision));
END;
$$;

CREATE FUNCTION sales.attach_order_to_session(
  p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_order_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('attach_order',p_branch_id,p_session_id,p_order_id));
  prior jsonb;
  actor uuid;
  s record;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'attach_order',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_session_id IS NULL OR p_order_id IS NULL THEN RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422'; END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT x.* INTO s FROM sales.table_sessions x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.id=p_session_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF s.status<>'open' THEN RAISE EXCEPTION 'table_session_closed' USING ERRCODE='PT409'; END IF;
  INSERT INTO sales.table_session_orders (tenant_id,branch_id,session_id,order_id,attached_by)
  VALUES (p_tenant_id,p_branch_id,p_session_id,p_order_id,actor);
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'attach_order',hash,
    jsonb_build_object('sessionId',p_session_id,'orderId',p_order_id));
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'order_already_attached' USING ERRCODE='PT409';
  WHEN foreign_key_violation THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404';
END;
$$;

-- ---------------------------------------------------------------- reservations (RD-08.03)
CREATE FUNCTION sales.create_reservation(
  p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_start_at timestamptz,p_end_at timestamptz,
  p_party_size integer,p_contact_name text,p_contact_phone text,p_override_reason text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('create_reservation',p_branch_id,p_table_id,p_start_at,p_end_at,
    p_party_size,btrim(p_contact_name),btrim(p_contact_phone),btrim(p_override_reason)));
  prior jsonb;
  actor uuid;
  tbl record;
  reservation uuid := gen_random_uuid();
  overlapping boolean;
  reason text := nullif(btrim(p_override_reason),'');
  result jsonb;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'reservations.write',p_operation_id,'create_reservation',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_table_id IS NULL OR p_start_at IS NULL OR p_end_at IS NULL OR p_end_at<=p_start_at
    OR p_end_at-p_start_at>interval '12 hours' OR p_end_at<=statement_timestamp()
    OR p_party_size IS NULL OR p_party_size NOT BETWEEN 1 AND 50
    OR p_contact_name IS NULL OR char_length(btrim(p_contact_name)) NOT BETWEEN 1 AND 80
    OR (p_contact_phone IS NOT NULL AND btrim(p_contact_phone) !~ '^[0-9+() .-]{5,30}$')
    OR (reason IS NOT NULL AND char_length(reason) NOT BETWEEN 3 AND 240) THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT t.* INTO tbl FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_table_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tbl.status<>'active' THEN RAISE EXCEPTION 'table_archived' USING ERRCODE='PT409'; END IF;
  IF p_party_size>tbl.capacity THEN RAISE EXCEPTION 'table_capacity' USING ERRCODE='PT422'; END IF;
  SELECT EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=p_tenant_id AND r.table_id=p_table_id
    AND r.status IN ('requested','confirmed','seated') AND tstzrange(r.start_at,r.end_at) && tstzrange(p_start_at,p_end_at))
    INTO overlapping;
  IF overlapping AND reason IS NULL THEN RAISE EXCEPTION 'reservation_overlap' USING ERRCODE='PT409'; END IF;
  -- AT-05: an overlap needs the explicit permission and a recorded reason.
  IF overlapping AND NOT api.has_permission(p_tenant_id,'reservations.override',p_branch_id) THEN
    RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501';
  END IF;
  IF NOT overlapping AND reason IS NOT NULL THEN RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422'; END IF;
  INSERT INTO sales.reservations (id,tenant_id,branch_id,table_id,start_at,end_at,party_size,contact_name,
    contact_phone,overlap_authorized,override_reason,created_by)
  VALUES (reservation,p_tenant_id,p_branch_id,p_table_id,p_start_at,p_end_at,p_party_size,btrim(p_contact_name),
    nullif(btrim(p_contact_phone),''),overlapping,reason,actor);
  IF overlapping THEN
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'dining.override','reservations',reservation,'applied','dining',
      jsonb_build_object('after',jsonb_build_object('tableId',p_table_id,'overlap',true,'reason',reason)),p_operation_id);
  END IF;
  result := jsonb_build_object('reservationId',reservation,'status','requested','version',1);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'reservation.created','reservation',reservation,1,p_operation_id,
    jsonb_build_object('reservationId',reservation,'tableId',p_table_id,'status','requested','version',1));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'create_reservation',hash,result);
EXCEPTION WHEN exclusion_violation THEN
  RAISE EXCEPTION 'reservation_overlap' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.update_reservation(
  p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,
  p_start_at timestamptz,p_end_at timestamptz,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('update_reservation',p_branch_id,p_reservation_id,
    p_expected_version,p_start_at,p_end_at));
  prior jsonb;
  res record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'reservations.write',p_operation_id,'update_reservation',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_reservation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR p_start_at IS NULL
    OR p_end_at IS NULL OR p_end_at<=p_start_at OR p_end_at-p_start_at>interval '12 hours'
    OR p_end_at<=statement_timestamp() THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  PERFORM t.id FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=res.table_id FOR UPDATE;
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id FOR UPDATE;
  IF res.status NOT IN ('requested','confirmed') THEN RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409'; END IF;
  IF res.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=p_tenant_id AND r.table_id=res.table_id
    AND r.id<>p_reservation_id AND r.status IN ('requested','confirmed','seated')
    AND tstzrange(r.start_at,r.end_at) && tstzrange(p_start_at,p_end_at)) THEN
    RAISE EXCEPTION 'reservation_overlap' USING ERRCODE='PT409';
  END IF;
  UPDATE sales.reservations SET start_at=p_start_at,end_at=p_end_at,version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_reservation_id RETURNING version INTO STRICT revision;
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'update_reservation',hash,
    jsonb_build_object('reservationId',p_reservation_id,'status',res.status,'version',revision));
EXCEPTION WHEN exclusion_violation THEN
  RAISE EXCEPTION 'reservation_overlap' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.confirm_reservation(
  p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('confirm_reservation',p_branch_id,p_reservation_id,p_expected_version));
  prior jsonb;
  res record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'reservations.write',p_operation_id,'confirm_reservation',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_reservation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF res.status<>'requested' THEN RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409'; END IF;
  IF res.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF res.end_at<=statement_timestamp() THEN RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409'; END IF;
  UPDATE sales.reservations SET status='confirmed',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_reservation_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'reservation.confirmed','reservation',p_reservation_id,revision,p_operation_id,
    jsonb_build_object('reservationId',p_reservation_id,'status','confirmed','version',revision));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'confirm_reservation',hash,
    jsonb_build_object('reservationId',p_reservation_id,'status','confirmed','version',revision));
END;
$$;

CREATE FUNCTION sales.cancel_reservation(
  p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_reason text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('cancel_reservation',p_branch_id,p_reservation_id,
    p_expected_version,btrim(p_reason)));
  prior jsonb;
  actor uuid;
  res record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'reservations.write',p_operation_id,'cancel_reservation',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_reservation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR p_reason IS NULL
    OR char_length(btrim(p_reason)) NOT BETWEEN 3 AND 240 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF res.status NOT IN ('requested','confirmed') THEN RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409'; END IF;
  IF res.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  -- Cancelling frees the capacity: the interval stops counting as soon as the status changes.
  UPDATE sales.reservations SET status='cancelled',cancel_reason=btrim(p_reason),version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_reservation_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'reservation.cancel','reservations',p_reservation_id,'applied','dining',
    jsonb_build_object('before',jsonb_build_object('status',res.status),'after',jsonb_build_object('status','cancelled')),
    p_operation_id);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'reservation.cancelled','reservation',p_reservation_id,revision,p_operation_id,
    jsonb_build_object('reservationId',p_reservation_id,'status','cancelled','version',revision));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'cancel_reservation',hash,
    jsonb_build_object('reservationId',p_reservation_id,'status','cancelled','version',revision));
END;
$$;

CREATE FUNCTION sales.mark_reservation_no_show(
  p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('no_show',p_branch_id,p_reservation_id,p_expected_version));
  prior jsonb;
  actor uuid;
  res record;
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'reservations.write',p_operation_id,'no_show',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_reservation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF res.status<>'confirmed' THEN RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409'; END IF;
  IF res.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  IF statement_timestamp()<res.start_at+make_interval(mins=>sales.dining_tolerance(p_tenant_id,p_branch_id)) THEN
    RAISE EXCEPTION 'reservation_too_early' USING ERRCODE='PT409';
  END IF;
  UPDATE sales.reservations SET status='no_show',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_reservation_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'reservation.no_show','reservations',p_reservation_id,'applied','dining',
    jsonb_build_object('before',jsonb_build_object('status','confirmed'),'after',jsonb_build_object('status','no_show')),
    p_operation_id);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'reservation.no_show','reservation',p_reservation_id,revision,p_operation_id,
    jsonb_build_object('reservationId',p_reservation_id,'status','no_show','version',revision));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'no_show',hash,
    jsonb_build_object('reservationId',p_reservation_id,'status','no_show','version',revision));
END;
$$;

-- Arrival: a confirmed reservation becomes a table session, on its table or on another one that is free.
CREATE FUNCTION sales.seat_reservation(
  p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_table_id uuid,p_expected_version bigint,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('seat_reservation',p_branch_id,p_reservation_id,p_table_id,p_expected_version));
  prior jsonb;
  actor uuid;
  res record;
  tgt record;
  session uuid := gen_random_uuid();
  revision bigint;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.assign',p_operation_id,'seat_reservation',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_reservation_id IS NULL OR p_table_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  PERFORM t.id FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id IN (res.table_id,p_table_id)
  ORDER BY t.id FOR UPDATE;
  SELECT r.* INTO res FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id FOR UPDATE;
  IF res.status<>'confirmed' OR res.end_at<=statement_timestamp() THEN
    RAISE EXCEPTION 'reservation_state' USING ERRCODE='PT409';
  END IF;
  IF res.version<>p_expected_version THEN RAISE EXCEPTION 'dining_version_conflict' USING ERRCODE='PT409'; END IF;
  SELECT t.* INTO tgt FROM sales.dining_tables t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_table_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  IF tgt.status<>'active' THEN RAISE EXCEPTION 'table_archived' USING ERRCODE='PT409'; END IF;
  IF res.party_size>tgt.capacity THEN RAISE EXCEPTION 'table_capacity' USING ERRCODE='PT422'; END IF;
  IF tgt.housekeeping<>'ready' THEN RAISE EXCEPTION 'table_not_ready' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM sales.table_sessions o WHERE o.tenant_id=p_tenant_id AND o.table_id=p_table_id
    AND o.status='open') THEN RAISE EXCEPTION 'table_occupied' USING ERRCODE='PT409'; END IF;
  IF p_table_id<>res.table_id AND EXISTS (SELECT FROM sales.reservations r WHERE r.tenant_id=p_tenant_id
    AND r.table_id=p_table_id AND r.id<>p_reservation_id AND r.status IN ('requested','confirmed','seated')
    AND tstzrange(r.start_at,r.end_at) && tstzrange(res.start_at,res.end_at)) THEN
    RAISE EXCEPTION 'table_reserved' USING ERRCODE='PT409';
  END IF;
  INSERT INTO sales.table_sessions (id,tenant_id,branch_id,table_id,opened_by,party_size,reservation_id)
  VALUES (session,p_tenant_id,p_branch_id,p_table_id,actor,res.party_size,p_reservation_id);
  UPDATE sales.reservations SET status='seated',table_id=p_table_id,session_id=session,version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_reservation_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'reservation.seated','reservation',p_reservation_id,revision,p_operation_id,
    jsonb_build_object('reservationId',p_reservation_id,'sessionId',session,'status','seated','version',revision));
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'seat_reservation',hash,
    jsonb_build_object('reservationId',p_reservation_id,'sessionId',session,'tableId',p_table_id,
      'status','seated','version',revision));
EXCEPTION
  WHEN unique_violation THEN RAISE EXCEPTION 'table_occupied' USING ERRCODE='PT409';
  WHEN exclusion_violation THEN RAISE EXCEPTION 'table_reserved' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.list_reservations(
  p_tenant_id uuid,p_branch_id uuid,p_from timestamptz,p_to timestamptz,p_after_start timestamptz,
  p_after_id uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  size integer := LEAST(GREATEST(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'reservations.read',p_branch_id) THEN
    RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501';
  END IF;
  IF (p_after_start IS NULL)<>(p_after_id IS NULL) OR (p_from IS NOT NULL AND p_to IS NOT NULL AND p_to<=p_from) THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  SELECT COALESCE(jsonb_agg(x.item ORDER BY x.start_at,x.id),'[]'::jsonb),count(*) INTO rows,total FROM (
    SELECT r.start_at,r.id,jsonb_build_object('id',r.id,'tableId',r.table_id,'startAt',r.start_at,'endAt',r.end_at,
      'partySize',r.party_size,'status',r.status,'contactName',r.contact_name,'contactPhone',r.contact_phone,
      'overlapAuthorized',r.overlap_authorized,'sessionId',r.session_id,'version',r.version) item
    FROM sales.reservations r
    WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id
      AND (p_from IS NULL OR r.end_at>p_from) AND (p_to IS NULL OR r.start_at<p_to)
      AND (p_after_start IS NULL OR (r.start_at,r.id)>(p_after_start,p_after_id))
    ORDER BY r.start_at,r.id LIMIT size+1) x;
  RETURN jsonb_build_object('items',CASE WHEN total>size THEN rows-size ELSE rows END,
    'next',CASE WHEN total>size THEN jsonb_build_object('startAt',rows->(size-1)->'startAt','id',rows->(size-1)->'id')
      ELSE NULL END);
END;
$$;

CREATE FUNCTION sales.reservation_detail(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  item jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'reservations.read',p_branch_id) THEN
    RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT jsonb_build_object('id',r.id,'tableId',r.table_id,'startAt',r.start_at,'endAt',r.end_at,
    'partySize',r.party_size,'status',r.status,'contactName',r.contact_name,'contactPhone',r.contact_phone,
    'overlapAuthorized',r.overlap_authorized,'sessionId',r.session_id,'version',r.version) INTO item
  FROM sales.reservations r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.id=p_reservation_id;
  IF item IS NULL THEN RAISE EXCEPTION 'dining_not_found' USING ERRCODE='PT404'; END IF;
  RETURN item;
END;
$$;

CREATE FUNCTION sales.set_reservation_policy(
  p_tenant_id uuid,p_branch_id uuid,p_tolerance_minutes integer,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.dining_hash(jsonb_build_array('set_policy',p_branch_id,p_tolerance_minutes));
  prior jsonb;
  actor uuid;
  current_policy record;
  stored record;
  result jsonb;
BEGIN
  prior := sales.dining_gate(p_tenant_id,p_branch_id,'tables.manage',p_operation_id,'set_policy',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_tolerance_minutes IS NULL OR p_tolerance_minutes NOT BETWEEN 0 AND 240 THEN
    RAISE EXCEPTION 'dining_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.dining_actor(p_tenant_id);
  SELECT pol.* INTO current_policy FROM sales.reservation_policies pol
  WHERE pol.tenant_id=p_tenant_id AND pol.branch_id=p_branch_id AND pol.effective_from<=statement_timestamp()
  ORDER BY pol.effective_from DESC LIMIT 1;
  INSERT INTO sales.reservation_policies (tenant_id,branch_id,tolerance_minutes,effective_from,approved_by)
  VALUES (p_tenant_id,p_branch_id,p_tolerance_minutes,statement_timestamp(),actor) RETURNING * INTO stored;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'dining.policy','reservation_policies',stored.id,'applied','dining',
    jsonb_build_object('before',jsonb_build_object('toleranceMinutes',COALESCE(current_policy.tolerance_minutes,15)),
      'after',jsonb_build_object('toleranceMinutes',p_tolerance_minutes)),p_operation_id);
  result := jsonb_build_object('policyId',stored.id,'toleranceMinutes',stored.tolerance_minutes,
    'effectiveFrom',stored.effective_from);
  RETURN sales.dining_finish(p_tenant_id,p_branch_id,p_operation_id,'set_policy',hash,result);
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'dining_conflict' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.current_reservation_policy(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  pol record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'tables.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'reservations.read',p_branch_id)) THEN
    RAISE EXCEPTION 'dining_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT x.* INTO pol FROM sales.reservation_policies x
  WHERE x.tenant_id=p_tenant_id AND x.branch_id=p_branch_id AND x.effective_from<=statement_timestamp()
  ORDER BY x.effective_from DESC LIMIT 1;
  RETURN jsonb_build_object('toleranceMinutes',COALESCE(pol.tolerance_minutes,15),
    'effectiveFrom',pol.effective_from,'isDefault',pol.id IS NULL);
END;
$$;

-- ---------------------------------------------------------------- ownership, grants and API wrappers
GRANT tavora_dining_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_dining_writer;
ALTER FUNCTION sales.create_dining_area(uuid,uuid,text,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.create_dining_table(uuid,uuid,uuid,text,integer,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.update_dining_table(uuid,uuid,uuid,bigint,uuid,integer,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.archive_dining_table(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.archive_dining_area(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.dining_floor(uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.open_table_session(uuid,uuid,uuid,integer,uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.assign_table_server(uuid,uuid,uuid,bigint,uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.transfer_table_session(uuid,uuid,uuid,bigint,uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.close_table_session(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.mark_table_ready(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.attach_order_to_session(uuid,uuid,uuid,uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.create_reservation(uuid,uuid,uuid,timestamptz,timestamptz,integer,text,text,text,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.update_reservation(uuid,uuid,uuid,bigint,timestamptz,timestamptz,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.confirm_reservation(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.cancel_reservation(uuid,uuid,uuid,bigint,text,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.mark_reservation_no_show(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.seat_reservation(uuid,uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.list_reservations(uuid,uuid,timestamptz,timestamptz,timestamptz,uuid,integer) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.reservation_detail(uuid,uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.set_reservation_policy(uuid,uuid,integer,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.current_reservation_policy(uuid,uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.dining_gate(uuid,uuid,text,uuid,text,bytea) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.dining_actor(uuid) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.dining_finish(uuid,uuid,uuid,text,bytea,jsonb) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.dining_hash(jsonb) OWNER TO tavora_dining_writer;
ALTER FUNCTION sales.dining_tolerance(uuid,uuid) OWNER TO tavora_dining_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_dining_writer;
-- Changed while postgres is still a member of the owner role (a non-owner REVOKE removes nothing).
REVOKE ALL ON FUNCTION sales.create_dining_area(uuid,uuid,text,uuid),
  sales.create_dining_table(uuid,uuid,uuid,text,integer,uuid),
  sales.update_dining_table(uuid,uuid,uuid,bigint,uuid,integer,uuid),
  sales.archive_dining_table(uuid,uuid,uuid,bigint,uuid),
  sales.archive_dining_area(uuid,uuid,uuid,bigint,uuid),
  sales.dining_floor(uuid,uuid),
  sales.open_table_session(uuid,uuid,uuid,integer,uuid,uuid),
  sales.assign_table_server(uuid,uuid,uuid,bigint,uuid,uuid),
  sales.transfer_table_session(uuid,uuid,uuid,bigint,uuid,uuid),
  sales.close_table_session(uuid,uuid,uuid,bigint,uuid),
  sales.mark_table_ready(uuid,uuid,uuid,bigint,uuid),
  sales.attach_order_to_session(uuid,uuid,uuid,uuid,uuid),
  sales.create_reservation(uuid,uuid,uuid,timestamptz,timestamptz,integer,text,text,text,uuid),
  sales.update_reservation(uuid,uuid,uuid,bigint,timestamptz,timestamptz,uuid),
  sales.confirm_reservation(uuid,uuid,uuid,bigint,uuid),
  sales.cancel_reservation(uuid,uuid,uuid,bigint,text,uuid),
  sales.mark_reservation_no_show(uuid,uuid,uuid,bigint,uuid),
  sales.seat_reservation(uuid,uuid,uuid,uuid,bigint,uuid),
  sales.list_reservations(uuid,uuid,timestamptz,timestamptz,timestamptz,uuid,integer),
  sales.reservation_detail(uuid,uuid,uuid),
  sales.set_reservation_policy(uuid,uuid,integer,uuid),
  sales.current_reservation_policy(uuid,uuid),
  sales.dining_gate(uuid,uuid,text,uuid,text,bytea),
  sales.dining_actor(uuid),
  sales.dining_finish(uuid,uuid,uuid,text,bytea,jsonb),
  sales.dining_hash(jsonb),
  sales.dining_tolerance(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.create_dining_area(uuid,uuid,text,uuid),
  sales.create_dining_table(uuid,uuid,uuid,text,integer,uuid),
  sales.update_dining_table(uuid,uuid,uuid,bigint,uuid,integer,uuid),
  sales.archive_dining_table(uuid,uuid,uuid,bigint,uuid),
  sales.archive_dining_area(uuid,uuid,uuid,bigint,uuid),
  sales.dining_floor(uuid,uuid),
  sales.open_table_session(uuid,uuid,uuid,integer,uuid,uuid),
  sales.assign_table_server(uuid,uuid,uuid,bigint,uuid,uuid),
  sales.transfer_table_session(uuid,uuid,uuid,bigint,uuid,uuid),
  sales.close_table_session(uuid,uuid,uuid,bigint,uuid),
  sales.mark_table_ready(uuid,uuid,uuid,bigint,uuid),
  sales.attach_order_to_session(uuid,uuid,uuid,uuid,uuid),
  sales.create_reservation(uuid,uuid,uuid,timestamptz,timestamptz,integer,text,text,text,uuid),
  sales.update_reservation(uuid,uuid,uuid,bigint,timestamptz,timestamptz,uuid),
  sales.confirm_reservation(uuid,uuid,uuid,bigint,uuid),
  sales.cancel_reservation(uuid,uuid,uuid,bigint,text,uuid),
  sales.mark_reservation_no_show(uuid,uuid,uuid,bigint,uuid),
  sales.seat_reservation(uuid,uuid,uuid,uuid,bigint,uuid),
  sales.list_reservations(uuid,uuid,timestamptz,timestamptz,timestamptz,uuid,integer),
  sales.reservation_detail(uuid,uuid,uuid),
  sales.set_reservation_policy(uuid,uuid,integer,uuid),
  sales.current_reservation_policy(uuid,uuid) TO authenticated;
REVOKE tavora_dining_writer FROM postgres;

CREATE FUNCTION api.create_dining_area(p_tenant_id uuid,p_branch_id uuid,p_name text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.create_dining_area(p_tenant_id,p_branch_id,p_name,p_operation_id) $$;
CREATE FUNCTION api.create_dining_table(p_tenant_id uuid,p_branch_id uuid,p_area_id uuid,p_code text,p_capacity integer,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.create_dining_table(p_tenant_id,p_branch_id,p_area_id,p_code,p_capacity,p_operation_id) $$;
CREATE FUNCTION api.update_dining_table(p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_expected_version bigint,p_area_id uuid,p_capacity integer,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.update_dining_table(p_tenant_id,p_branch_id,p_table_id,p_expected_version,p_area_id,p_capacity,p_operation_id) $$;
CREATE FUNCTION api.archive_dining_table(p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.archive_dining_table(p_tenant_id,p_branch_id,p_table_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.archive_dining_area(p_tenant_id uuid,p_branch_id uuid,p_area_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.archive_dining_area(p_tenant_id,p_branch_id,p_area_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.dining_floor(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.dining_floor(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.open_table_session(p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_party_size integer,p_server_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.open_table_session(p_tenant_id,p_branch_id,p_table_id,p_party_size,p_server_id,p_operation_id) $$;
CREATE FUNCTION api.assign_table_server(p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_expected_version bigint,p_server_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.assign_table_server(p_tenant_id,p_branch_id,p_session_id,p_expected_version,p_server_id,p_operation_id) $$;
CREATE FUNCTION api.transfer_table_session(p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_expected_version bigint,p_to_table_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.transfer_table_session(p_tenant_id,p_branch_id,p_session_id,p_expected_version,p_to_table_id,p_operation_id) $$;
CREATE FUNCTION api.close_table_session(p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.close_table_session(p_tenant_id,p_branch_id,p_session_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.mark_table_ready(p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.mark_table_ready(p_tenant_id,p_branch_id,p_table_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.attach_order_to_session(p_tenant_id uuid,p_branch_id uuid,p_session_id uuid,p_order_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.attach_order_to_session(p_tenant_id,p_branch_id,p_session_id,p_order_id,p_operation_id) $$;
CREATE FUNCTION api.create_reservation(p_tenant_id uuid,p_branch_id uuid,p_table_id uuid,p_start_at timestamptz,p_end_at timestamptz,p_party_size integer,p_contact_name text,p_contact_phone text,p_override_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.create_reservation(p_tenant_id,p_branch_id,p_table_id,p_start_at,p_end_at,p_party_size,p_contact_name,p_contact_phone,p_override_reason,p_operation_id) $$;
CREATE FUNCTION api.update_reservation(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_start_at timestamptz,p_end_at timestamptz,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.update_reservation(p_tenant_id,p_branch_id,p_reservation_id,p_expected_version,p_start_at,p_end_at,p_operation_id) $$;
CREATE FUNCTION api.confirm_reservation(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.confirm_reservation(p_tenant_id,p_branch_id,p_reservation_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.cancel_reservation(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.cancel_reservation(p_tenant_id,p_branch_id,p_reservation_id,p_expected_version,p_reason,p_operation_id) $$;
CREATE FUNCTION api.mark_reservation_no_show(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.mark_reservation_no_show(p_tenant_id,p_branch_id,p_reservation_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.seat_reservation(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid,p_table_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.seat_reservation(p_tenant_id,p_branch_id,p_reservation_id,p_table_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.list_reservations(p_tenant_id uuid,p_branch_id uuid,p_from timestamptz,p_to timestamptz,p_after_start timestamptz,p_after_id uuid,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.list_reservations(p_tenant_id,p_branch_id,p_from,p_to,p_after_start,p_after_id,p_limit) $$;
CREATE FUNCTION api.reservation_detail(p_tenant_id uuid,p_branch_id uuid,p_reservation_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.reservation_detail(p_tenant_id,p_branch_id,p_reservation_id) $$;
CREATE FUNCTION api.set_reservation_policy(p_tenant_id uuid,p_branch_id uuid,p_tolerance_minutes integer,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.set_reservation_policy(p_tenant_id,p_branch_id,p_tolerance_minutes,p_operation_id) $$;
CREATE FUNCTION api.current_reservation_policy(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.current_reservation_policy(p_tenant_id,p_branch_id) $$;
REVOKE ALL ON FUNCTION api.create_dining_area(uuid,uuid,text,uuid),
  api.create_dining_table(uuid,uuid,uuid,text,integer,uuid),
  api.update_dining_table(uuid,uuid,uuid,bigint,uuid,integer,uuid),
  api.archive_dining_table(uuid,uuid,uuid,bigint,uuid),
  api.archive_dining_area(uuid,uuid,uuid,bigint,uuid),
  api.dining_floor(uuid,uuid),
  api.open_table_session(uuid,uuid,uuid,integer,uuid,uuid),
  api.assign_table_server(uuid,uuid,uuid,bigint,uuid,uuid),
  api.transfer_table_session(uuid,uuid,uuid,bigint,uuid,uuid),
  api.close_table_session(uuid,uuid,uuid,bigint,uuid),
  api.mark_table_ready(uuid,uuid,uuid,bigint,uuid),
  api.attach_order_to_session(uuid,uuid,uuid,uuid,uuid),
  api.create_reservation(uuid,uuid,uuid,timestamptz,timestamptz,integer,text,text,text,uuid),
  api.update_reservation(uuid,uuid,uuid,bigint,timestamptz,timestamptz,uuid),
  api.confirm_reservation(uuid,uuid,uuid,bigint,uuid),
  api.cancel_reservation(uuid,uuid,uuid,bigint,text,uuid),
  api.mark_reservation_no_show(uuid,uuid,uuid,bigint,uuid),
  api.seat_reservation(uuid,uuid,uuid,uuid,bigint,uuid),
  api.list_reservations(uuid,uuid,timestamptz,timestamptz,timestamptz,uuid,integer),
  api.reservation_detail(uuid,uuid,uuid),
  api.set_reservation_policy(uuid,uuid,integer,uuid),
  api.current_reservation_policy(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.create_dining_area(uuid,uuid,text,uuid),
  api.create_dining_table(uuid,uuid,uuid,text,integer,uuid),
  api.update_dining_table(uuid,uuid,uuid,bigint,uuid,integer,uuid),
  api.archive_dining_table(uuid,uuid,uuid,bigint,uuid),
  api.archive_dining_area(uuid,uuid,uuid,bigint,uuid),
  api.dining_floor(uuid,uuid),
  api.open_table_session(uuid,uuid,uuid,integer,uuid,uuid),
  api.assign_table_server(uuid,uuid,uuid,bigint,uuid,uuid),
  api.transfer_table_session(uuid,uuid,uuid,bigint,uuid,uuid),
  api.close_table_session(uuid,uuid,uuid,bigint,uuid),
  api.mark_table_ready(uuid,uuid,uuid,bigint,uuid),
  api.attach_order_to_session(uuid,uuid,uuid,uuid,uuid),
  api.create_reservation(uuid,uuid,uuid,timestamptz,timestamptz,integer,text,text,text,uuid),
  api.update_reservation(uuid,uuid,uuid,bigint,timestamptz,timestamptz,uuid),
  api.confirm_reservation(uuid,uuid,uuid,bigint,uuid),
  api.cancel_reservation(uuid,uuid,uuid,bigint,text,uuid),
  api.mark_reservation_no_show(uuid,uuid,uuid,bigint,uuid),
  api.seat_reservation(uuid,uuid,uuid,uuid,bigint,uuid),
  api.list_reservations(uuid,uuid,timestamptz,timestamptz,timestamptz,uuid,integer),
  api.reservation_detail(uuid,uuid,uuid),
  api.set_reservation_policy(uuid,uuid,integer,uuid),
  api.current_reservation_policy(uuid,uuid) TO authenticated;
