-- RD-10.01 (FR-14, FR-15, FR-17, AT-15, BRD-052, BRD-054, BRD-055, BRD-059): warehouses, stock items, lots, units and
-- stock limits administered through audited, idempotent commands. Stock quantities are NOT changed here: entries,
-- exits and adjustments belong to the movement ledger of RD-10.02. Balances are opened at zero.
-- Decisions (ADR-022, proposed): warehouses are branch-scoped (permission warehouses.manage per branch); items and
-- lots are tenant master data (permission stock.manage at tenant scope); lot status changes are audited with a reason
-- and 'recalled' is terminal; a lot that is not 'active' or is expired has zero availability but keeps its history.
-- Locations inside a warehouse and per-user access restrictions are deferred (ADR-022).

INSERT INTO core.permissions (code,description) VALUES
  ('warehouses.manage','Administrar almacenes y límites de stock de la sucursal'),
  ('stock.manage','Administrar artículos de inventario y estado de lotes');
CREATE POLICY onboarding_read_inventory_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('warehouses.manage','stock.manage'));
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','cash.close','payments.capture',
    'refunds.request','refunds.approve','refunds.execute','finance.read','finance.post',
    'tables.read','tables.manage','tables.assign','reservations.read','reservations.write',
    'reservations.override','stations.manage','kds.read','kds.operate','kds.recover',
    'warehouses.manage','stock.manage','stock.read')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active'
  AND p.code IN ('warehouses.manage','stock.manage','stock.read')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

-- Units: conversion only inside a dimension (BRD-055); mass/volume need a density that is not modelled here.
INSERT INTO inventory.units (code,dimension,factor) VALUES
  ('g','mass',1),('kg','mass',1000),('ml','volume',1),('l','volume',1000)
ON CONFLICT (code) DO NOTHING;

ALTER TABLE inventory.warehouses
  ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  ADD COLUMN manager_id uuid,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT statement_timestamp();
ALTER TABLE inventory.stock_items
  ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT statement_timestamp();
ALTER TABLE inventory.lots
  ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version>0);

CREATE UNIQUE INDEX warehouse_name_active ON inventory.warehouses(tenant_id,branch_id,lower(btrim(name)))
  WHERE status='active';

CREATE TABLE inventory.stock_limits (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  stock_item_id uuid NOT NULL,
  min_qty numeric(20,6) CHECK (min_qty IS NULL OR min_qty>=0),
  max_qty numeric(20,6) CHECK (max_qty IS NULL OR max_qty>=0),
  version bigint NOT NULL DEFAULT 1 CHECK (version>0),
  updated_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,branch_id,warehouse_id,stock_item_id),
  CHECK (min_qty IS NULL OR max_qty IS NULL OR min_qty<=max_qty),
  FOREIGN KEY (tenant_id,branch_id,warehouse_id) REFERENCES inventory.warehouses(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,stock_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);

CREATE TABLE inventory.inventory_operation_receipts (
  tenant_id uuid NOT NULL,
  branch_id uuid,
  operation_id uuid NOT NULL,
  command text NOT NULL,
  request_hash bytea NOT NULL,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,operation_id)
);

ALTER TABLE inventory.stock_limits ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.inventory_operation_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.stock_limits,inventory.inventory_operation_receipts
  FROM PUBLIC,anon,authenticated,service_role;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='tavora_inventory_writer') THEN
    CREATE ROLE tavora_inventory_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_inventory_writer;
GRANT USAGE ON SCHEMA ops,inventory TO tavora_inventory_writer;
GRANT SELECT ON inventory.units,inventory.warehouses,inventory.stock_items,inventory.lots,inventory.stock_balances,
  inventory.stock_limits,inventory.inventory_operation_receipts TO tavora_inventory_writer;
GRANT INSERT ON inventory.warehouses,inventory.stock_items,inventory.lots,inventory.stock_limits,
  inventory.inventory_operation_receipts TO tavora_inventory_writer;
GRANT INSERT (id,tenant_id,branch_id,warehouse_id,stock_item_id,lot_id,track_lots,qty) ON inventory.stock_balances
  TO tavora_inventory_writer;
GRANT UPDATE (name,manager_id,status,version) ON inventory.warehouses TO tavora_inventory_writer;
GRANT UPDATE (status,version) ON inventory.stock_items TO tavora_inventory_writer;
GRANT UPDATE (status,version) ON inventory.lots TO tavora_inventory_writer;
GRANT UPDATE (min_qty,max_qty,version,updated_at) ON inventory.stock_limits TO tavora_inventory_writer;
GRANT INSERT (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,
  request_id) ON ops.audit_events TO tavora_inventory_writer;

CREATE POLICY inv_units_read ON inventory.units FOR SELECT TO tavora_inventory_writer USING (true);
CREATE POLICY inv_warehouse_read ON inventory.warehouses FOR SELECT TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.read',branch_id) OR api.has_permission(tenant_id,'warehouses.manage',branch_id));
CREATE POLICY inv_warehouse_insert ON inventory.warehouses FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'warehouses.manage',branch_id));
CREATE POLICY inv_warehouse_update ON inventory.warehouses FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'warehouses.manage',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'warehouses.manage',branch_id));
-- Items and lots are tenant master data: any active member may be read through a command that has already checked
-- the permission; writes require the tenant-wide permission.
CREATE POLICY inv_item_read ON inventory.stock_items FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=stock_items.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_item_insert ON inventory.stock_items FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'stock.manage',NULL));
CREATE POLICY inv_item_update ON inventory.stock_items FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.manage',NULL))
  WITH CHECK (api.has_permission(tenant_id,'stock.manage',NULL));
CREATE POLICY inv_lot_read ON inventory.lots FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=lots.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_lot_insert ON inventory.lots FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'stock.manage',NULL));
CREATE POLICY inv_lot_update ON inventory.lots FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.manage',NULL))
  WITH CHECK (api.has_permission(tenant_id,'stock.manage',NULL));
CREATE POLICY inv_balance_read ON inventory.stock_balances FOR SELECT TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.read',branch_id) OR api.has_permission(tenant_id,'warehouses.manage',branch_id)
    OR api.has_permission(tenant_id,'stock.manage',NULL));
CREATE POLICY inv_balance_insert ON inventory.stock_balances FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'warehouses.manage',branch_id) AND qty=0);
CREATE POLICY inv_limit_read ON inventory.stock_limits FOR SELECT TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'stock.read',branch_id) OR api.has_permission(tenant_id,'warehouses.manage',branch_id));
CREATE POLICY inv_limit_insert ON inventory.stock_limits FOR INSERT TO tavora_inventory_writer
  WITH CHECK (api.has_permission(tenant_id,'warehouses.manage',branch_id));
CREATE POLICY inv_limit_update ON inventory.stock_limits FOR UPDATE TO tavora_inventory_writer
  USING (api.has_permission(tenant_id,'warehouses.manage',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'warehouses.manage',branch_id));
CREATE POLICY inv_receipt_read ON inventory.inventory_operation_receipts FOR SELECT TO tavora_inventory_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=inventory_operation_receipts.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY inv_receipt_insert ON inventory.inventory_operation_receipts FOR INSERT TO tavora_inventory_writer
  WITH CHECK (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=inventory_operation_receipts.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY audit_inventory ON ops.audit_events FOR INSERT TO tavora_inventory_writer
  WITH CHECK (action IN ('inventory.warehouse_create','inventory.warehouse_update','inventory.warehouse_archive',
      'inventory.item_create','inventory.item_archive','inventory.lot_create','inventory.lot_status',
      'inventory.balance_open','inventory.limits')
    AND resource_type IN ('warehouses','stock_items','lots','stock_balances','stock_limits')
    AND result='applied' AND reason_code='inventory' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'warehouses.manage',branch_id) OR api.has_permission(tenant_id,'stock.manage',branch_id)));

-- ---------------------------------------------------------------- shared helpers
CREATE FUNCTION inventory.inv_gate(
  p_tenant_id uuid,p_branch_id uuid,p_permission text,p_tenant_wide boolean,p_operation_id uuid,
  p_command text,p_hash bytea
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  prior record;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,p_permission,p_branch_id)
    OR (p_tenant_wide AND NOT api.has_permission(p_tenant_id,p_permission,NULL)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_operation_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('inventory.admin:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM inventory.inventory_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>p_command OR prior.request_hash<>p_hash THEN
      RAISE EXCEPTION 'inventory_idempotency_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;
  RETURN NULL;
END;
$$;

CREATE FUNCTION inventory.inv_actor(p_tenant_id uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
BEGIN
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501'; END IF;
  RETURN actor;
END;
$$;

CREATE FUNCTION inventory.inv_finish(
  p_tenant_id uuid,p_branch_id uuid,p_operation_id uuid,p_command text,p_hash bytea,p_result jsonb
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  INSERT INTO inventory.inventory_operation_receipts (tenant_id,branch_id,operation_id,command,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,p_command,p_hash,p_result);
  RETURN p_result;
END;
$$;

CREATE FUNCTION inventory.inv_audit(
  p_tenant_id uuid,p_branch_id uuid,p_actor uuid,p_action text,p_resource text,p_resource_id uuid,
  p_changes jsonb,p_operation_id uuid
) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,p_actor,p_action,p_resource,p_resource_id,'applied','inventory',p_changes,p_operation_id);
END;
$$;

CREATE FUNCTION inventory.inv_hash(p_values jsonb) RETURNS bytea LANGUAGE sql IMMUTABLE SET search_path=''
AS $$ SELECT sha256(convert_to(p_values::text,'UTF8')) $$;

CREATE FUNCTION inventory.inv_decimal(p_value text) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SET search_path=''
AS $$
BEGIN
  IF p_value IS NULL THEN RETURN NULL; END IF;
  IF p_value !~ '^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$' THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  RETURN p_value::numeric;
END;
$$;

-- Conversion inside one dimension only (BRD-055): kg to g is valid, g to ml is not.
CREATE FUNCTION inventory.convert_quantity(p_qty text,p_from text,p_to text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  qty numeric := inventory.inv_decimal(p_qty);
  source record;
  target record;
BEGIN
  IF (SELECT auth.uid()) IS NULL OR p_from IS NULL OR p_to IS NULL THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT u.dimension,u.factor INTO source FROM inventory.units u WHERE u.code=p_from;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  SELECT u.dimension,u.factor INTO target FROM inventory.units u WHERE u.code=p_to;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF source.dimension<>target.dimension THEN RAISE EXCEPTION 'inventory_unit_mismatch' USING ERRCODE='PT422'; END IF;
  RETURN trim_scale(round(qty*source.factor/target.factor,6))::text;
END;
$$;

-- ---------------------------------------------------------------- warehouses (RD-10.01, FR-15)
CREATE FUNCTION inventory.create_warehouse(
  p_tenant_id uuid,p_branch_id uuid,p_code text,p_name text,p_kind text,p_manager_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('create_warehouse',p_branch_id,p_code,btrim(p_name),p_kind,p_manager_id));
  prior jsonb;
  actor uuid;
  stored uuid := gen_random_uuid();
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'warehouses.manage',false,p_operation_id,'create_warehouse',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_code IS NULL OR p_code !~ '^[A-Za-z0-9_-]{1,20}$' OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 80
    OR p_kind IS NULL OR p_kind NOT IN ('storage','kitchen','bar','retail') THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  IF p_manager_id IS NOT NULL AND NOT EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.id=p_manager_id AND m.status='active') THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  INSERT INTO inventory.warehouses (id,tenant_id,branch_id,code,name,kind,status,manager_id)
  VALUES (stored,p_tenant_id,p_branch_id,p_code,btrim(p_name),p_kind,'active',p_manager_id);
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.warehouse_create','warehouses',stored,
    jsonb_build_object('after',jsonb_build_object('code',p_code,'kind',p_kind)),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'create_warehouse',hash,
    jsonb_build_object('warehouseId',stored,'status','active','version',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'inventory_name_taken' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION inventory.update_warehouse(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_expected_version bigint,p_name text,
  p_manager_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('update_warehouse',p_branch_id,p_warehouse_id,p_expected_version,
    btrim(p_name),p_manager_id));
  prior jsonb;
  actor uuid;
  current_row record;
  revision bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'warehouses.manage',false,p_operation_id,'update_warehouse',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_warehouse_id IS NULL OR p_expected_version IS NULL OR p_name IS NULL
    OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 80 THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT w.* INTO current_row FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=p_warehouse_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF current_row.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF current_row.version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  IF p_manager_id IS NOT NULL AND NOT EXISTS (SELECT FROM core.memberships m
    WHERE m.tenant_id=p_tenant_id AND m.id=p_manager_id AND m.status='active') THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  UPDATE inventory.warehouses SET name=btrim(p_name),manager_id=p_manager_id,version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_warehouse_id RETURNING version INTO STRICT revision;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.warehouse_update','warehouses',p_warehouse_id,
    jsonb_build_object('before',jsonb_build_object('name',current_row.name,'managerId',current_row.manager_id),
      'after',jsonb_build_object('name',btrim(p_name),'managerId',p_manager_id)),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'update_warehouse',hash,
    jsonb_build_object('warehouseId',p_warehouse_id,'status','active','version',revision));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'inventory_name_taken' USING ERRCODE='PT409';
END;
$$;

-- AT-15 / BRD-059: a warehouse with stock or reservations is not archived. The warehouse row is locked first; any
-- later movement into the warehouse (RD-10.02) must lock the same row in share mode and require status='active'.
CREATE FUNCTION inventory.archive_warehouse(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('archive_warehouse',p_branch_id,p_warehouse_id,p_expected_version));
  prior jsonb;
  actor uuid;
  current_row record;
  revision bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'warehouses.manage',false,p_operation_id,'archive_warehouse',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_warehouse_id IS NULL OR p_expected_version IS NULL THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT w.* INTO current_row FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=p_warehouse_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF current_row.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF current_row.version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
    AND b.warehouse_id=p_warehouse_id AND (b.qty>0 OR b.reserved>0 OR b.quarantined>0)) THEN
    RAISE EXCEPTION 'inventory_warehouse_in_use' USING ERRCODE='PT409';
  END IF;
  UPDATE inventory.warehouses SET status='archived',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_warehouse_id RETURNING version INTO STRICT revision;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.warehouse_archive','warehouses',p_warehouse_id,
    jsonb_build_object('before',jsonb_build_object('status','active'),'after',jsonb_build_object('status','archived')),
    p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'archive_warehouse',hash,
    jsonb_build_object('warehouseId',p_warehouse_id,'status','archived','version',revision));
END;
$$;

-- ---------------------------------------------------------------- stock items (tenant master data)
CREATE FUNCTION inventory.create_stock_item(
  p_tenant_id uuid,p_branch_id uuid,p_sku text,p_name text,p_unit_code text,p_kind text,p_track_lots boolean,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('create_item',p_sku,btrim(p_name),p_unit_code,p_kind,p_track_lots));
  prior jsonb;
  actor uuid;
  unit uuid;
  stored uuid := gen_random_uuid();
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.manage',true,p_operation_id,'create_item',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_sku IS NULL OR p_sku !~ '^[A-Za-z0-9._-]{1,40}$' OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 120
    OR p_unit_code IS NULL OR p_kind IS NULL OR p_kind NOT IN ('ingredient','supply','packaging','resale','finished')
    OR p_track_lots IS NULL THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT u.id INTO unit FROM inventory.units u WHERE u.code=p_unit_code;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  INSERT INTO inventory.stock_items (id,tenant_id,sku,name,base_unit_id,kind,track_lots,status)
  VALUES (stored,p_tenant_id,p_sku,btrim(p_name),unit,p_kind,p_track_lots,'active');
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.item_create','stock_items',stored,
    jsonb_build_object('after',jsonb_build_object('sku',p_sku,'kind',p_kind,'unit',p_unit_code,'trackLots',p_track_lots)),
    p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'create_item',hash,
    jsonb_build_object('itemId',stored,'status','active','version',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'inventory_name_taken' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION inventory.archive_stock_item(
  p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('archive_item',p_item_id,p_expected_version));
  prior jsonb;
  actor uuid;
  current_row record;
  revision bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.manage',true,p_operation_id,'archive_item',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_item_id IS NULL OR p_expected_version IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT i.* INTO current_row FROM inventory.stock_items i
  WHERE i.tenant_id=p_tenant_id AND i.id=p_item_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF current_row.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF current_row.version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM inventory.stock_balances b WHERE b.tenant_id=p_tenant_id AND b.stock_item_id=p_item_id
    AND (b.qty>0 OR b.reserved>0 OR b.quarantined>0)) THEN
    RAISE EXCEPTION 'inventory_item_in_use' USING ERRCODE='PT409';
  END IF;
  UPDATE inventory.stock_items SET status='archived',version=version+1
  WHERE tenant_id=p_tenant_id AND id=p_item_id RETURNING version INTO STRICT revision;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.item_archive','stock_items',p_item_id,
    jsonb_build_object('before',jsonb_build_object('status','active'),'after',jsonb_build_object('status','archived')),
    p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'archive_item',hash,
    jsonb_build_object('itemId',p_item_id,'status','archived','version',revision));
END;
$$;

-- ---------------------------------------------------------------- lots (FR-17, AT-17)
CREATE FUNCTION inventory.create_lot(
  p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_lot_code text,p_expiry_date date,p_manufactured_at timestamptz,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('create_lot',p_item_id,btrim(p_lot_code),p_expiry_date,p_manufactured_at));
  prior jsonb;
  actor uuid;
  item record;
  stored uuid := gen_random_uuid();
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.manage',true,p_operation_id,'create_lot',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_item_id IS NULL OR p_lot_code IS NULL OR char_length(btrim(p_lot_code)) NOT BETWEEN 1 AND 40
    OR (p_expiry_date IS NOT NULL AND p_manufactured_at IS NOT NULL AND p_expiry_date<p_manufactured_at::date) THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT i.status,i.track_lots INTO item FROM inventory.stock_items i
  WHERE i.tenant_id=p_tenant_id AND i.id=p_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF NOT item.track_lots THEN RAISE EXCEPTION 'inventory_item_not_lot_tracked' USING ERRCODE='PT409'; END IF;
  INSERT INTO inventory.lots (id,tenant_id,stock_item_id,lot_code,expiry_date,manufactured_at)
  VALUES (stored,p_tenant_id,p_item_id,btrim(p_lot_code),p_expiry_date,p_manufactured_at);
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.lot_create','lots',stored,
    jsonb_build_object('after',jsonb_build_object('lotCode',btrim(p_lot_code),'expiryDate',p_expiry_date)),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'create_lot',hash,
    jsonb_build_object('lotId',stored,'status','active','version',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'inventory_name_taken' USING ERRCODE='PT409';
END;
$$;

-- active <-> quarantined; recalled is terminal. Existing reservations keep their history; availability of a lot that
-- is not active is zero for new reservations (the POS reservation already filters status='active').
CREATE FUNCTION inventory.set_lot_status(
  p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_lot_id uuid,p_expected_version bigint,p_status text,
  p_reason text,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('lot_status',p_item_id,p_lot_id,p_expected_version,p_status,btrim(p_reason)));
  prior jsonb;
  actor uuid;
  lot record;
  revision bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'stock.manage',true,p_operation_id,'lot_status',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_item_id IS NULL OR p_lot_id IS NULL OR p_expected_version IS NULL
    OR p_status IS NULL OR p_status NOT IN ('active','quarantined','recalled')
    OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 3 AND 200 THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT l.* INTO lot FROM inventory.lots l
  WHERE l.tenant_id=p_tenant_id AND l.stock_item_id=p_item_id AND l.id=p_lot_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF lot.version<>p_expected_version THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
  IF lot.status='recalled' OR lot.status=p_status THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  UPDATE inventory.lots SET status=p_status,version=version+1
  WHERE tenant_id=p_tenant_id AND stock_item_id=p_item_id AND id=p_lot_id RETURNING version INTO STRICT revision;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.lot_status','lots',p_lot_id,
    jsonb_build_object('before',jsonb_build_object('status',lot.status),'after',jsonb_build_object('status',p_status),
      'reason',btrim(p_reason)),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'lot_status',hash,
    jsonb_build_object('lotId',p_lot_id,'status',p_status,'version',revision));
END;
$$;

-- ---------------------------------------------------------------- balances and limits
-- A balance is the (warehouse, item, lot) cell that later movements change; it is opened at zero.
CREATE FUNCTION inventory.open_stock_balance(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_lot_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('open_balance',p_branch_id,p_warehouse_id,p_item_id,p_lot_id));
  prior jsonb;
  actor uuid;
  warehouse record;
  item record;
  lot record;
  stored uuid := gen_random_uuid();
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'warehouses.manage',false,p_operation_id,'open_balance',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_warehouse_id IS NULL OR p_item_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=p_warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT i.status,i.track_lots INTO item FROM inventory.stock_items i
  WHERE i.tenant_id=p_tenant_id AND i.id=p_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  IF item.track_lots<>(p_lot_id IS NOT NULL) THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  IF p_lot_id IS NOT NULL THEN
    SELECT l.status INTO lot FROM inventory.lots l
    WHERE l.tenant_id=p_tenant_id AND l.stock_item_id=p_item_id AND l.id=p_lot_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
    IF lot.status='recalled' THEN RAISE EXCEPTION 'inventory_invalid_state' USING ERRCODE='PT409'; END IF;
  END IF;
  INSERT INTO inventory.stock_balances (id,tenant_id,branch_id,warehouse_id,stock_item_id,lot_id,track_lots,qty)
  VALUES (stored,p_tenant_id,p_branch_id,p_warehouse_id,p_item_id,p_lot_id,item.track_lots,0);
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.balance_open','stock_balances',stored,
    jsonb_build_object('after',jsonb_build_object('warehouseId',p_warehouse_id,'itemId',p_item_id,'lotId',p_lot_id)),
    p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'open_balance',hash,
    jsonb_build_object('balanceId',stored,'qty','0'));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'inventory_name_taken' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION inventory.set_stock_limits(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_min text,p_max text,
  p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := inventory.inv_hash(jsonb_build_array('limits',p_branch_id,p_warehouse_id,p_item_id,p_min,p_max,p_expected_version));
  prior jsonb;
  actor uuid;
  min_value numeric;
  max_value numeric;
  warehouse record;
  item record;
  current_row record;
  revision bigint;
BEGIN
  prior := inventory.inv_gate(p_tenant_id,p_branch_id,'warehouses.manage',false,p_operation_id,'limits',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_warehouse_id IS NULL OR p_item_id IS NULL THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  min_value := inventory.inv_decimal(p_min);
  max_value := inventory.inv_decimal(p_max);
  IF min_value IS NOT NULL AND max_value IS NOT NULL AND min_value>max_value THEN
    RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422';
  END IF;
  actor := inventory.inv_actor(p_tenant_id);
  SELECT w.status INTO warehouse FROM inventory.warehouses w
  WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id AND w.id=p_warehouse_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF warehouse.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT i.status INTO item FROM inventory.stock_items i WHERE i.tenant_id=p_tenant_id AND i.id=p_item_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'inventory_not_found' USING ERRCODE='PT404'; END IF;
  IF item.status<>'active' THEN RAISE EXCEPTION 'inventory_archived' USING ERRCODE='PT409'; END IF;
  SELECT l.* INTO current_row FROM inventory.stock_limits l
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.warehouse_id=p_warehouse_id
    AND l.stock_item_id=p_item_id FOR UPDATE;
  IF NOT FOUND THEN
    IF p_expected_version IS NOT NULL THEN RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409'; END IF;
    INSERT INTO inventory.stock_limits (tenant_id,branch_id,warehouse_id,stock_item_id,min_qty,max_qty)
    VALUES (p_tenant_id,p_branch_id,p_warehouse_id,p_item_id,min_value,max_value);
    revision := 1;
  ELSE
    IF p_expected_version IS DISTINCT FROM current_row.version THEN
      RAISE EXCEPTION 'inventory_version_conflict' USING ERRCODE='PT409';
    END IF;
    UPDATE inventory.stock_limits SET min_qty=min_value,max_qty=max_value,version=version+1,
      updated_at=statement_timestamp()
    WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND warehouse_id=p_warehouse_id AND stock_item_id=p_item_id
    RETURNING version INTO STRICT revision;
  END IF;
  PERFORM inventory.inv_audit(p_tenant_id,p_branch_id,actor,'inventory.limits','stock_limits',p_item_id,
    jsonb_build_object('warehouseId',p_warehouse_id,'before',jsonb_build_object('min',current_row.min_qty,'max',current_row.max_qty),
      'after',jsonb_build_object('min',min_value,'max',max_value)),p_operation_id);
  RETURN inventory.inv_finish(p_tenant_id,p_branch_id,p_operation_id,'limits',hash,
    jsonb_build_object('warehouseId',p_warehouse_id,'itemId',p_item_id,
      'min',trim_scale(min_value)::text,'max',trim_scale(max_value)::text,'version',revision));
END;
$$;

-- ---------------------------------------------------------------- reads (stock.read)
CREATE FUNCTION inventory.list_warehouses(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('warehouses',(SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id',w.id,'code',w.code,'name',w.name,'kind',w.kind,'status',w.status,'version',w.version,
    'managerId',w.manager_id,
    'balances',(SELECT count(*) FROM inventory.stock_balances b WHERE b.tenant_id=w.tenant_id
      AND b.branch_id=w.branch_id AND b.warehouse_id=w.id),
    'hasStock',EXISTS (SELECT FROM inventory.stock_balances b WHERE b.tenant_id=w.tenant_id
      AND b.branch_id=w.branch_id AND b.warehouse_id=w.id AND (b.qty>0 OR b.reserved>0 OR b.quarantined>0))
  ) ORDER BY w.status,w.code,w.id),'[]'::jsonb)
    FROM inventory.warehouses w WHERE w.tenant_id=p_tenant_id AND w.branch_id=p_branch_id));
END;
$$;

CREATE FUNCTION inventory.list_stock_items(
  p_tenant_id uuid,p_branch_id uuid,p_after_sku text,p_after_id uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  rows jsonb;
  total integer;
  last_row record;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  IF (p_after_sku IS NULL) <> (p_after_id IS NULL) THEN RAISE EXCEPTION 'inventory_invalid' USING ERRCODE='PT422'; END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',x.id,'sku',x.sku,'name',x.name,'kind',x.kind,
    'unit',x.unit_code,'trackLots',x.track_lots,'status',x.status,'version',x.version) ORDER BY x.sku,x.id),'[]'::jsonb),
    count(*) INTO rows,total
  FROM (SELECT i.*,u.code unit_code FROM inventory.stock_items i JOIN inventory.units u ON u.id=i.base_unit_id
    WHERE i.tenant_id=p_tenant_id AND (p_after_sku IS NULL OR (i.sku,i.id)>(p_after_sku,p_after_id))
    ORDER BY i.sku,i.id LIMIT page_size+1) x;
  IF total>page_size THEN
    rows := rows-page_size;
    SELECT i.sku,i.id INTO last_row FROM inventory.stock_items i WHERE i.id=(rows->(page_size-1)->>'id')::uuid;
    RETURN jsonb_build_object('items',rows,'next',jsonb_build_object('sku',last_row.sku,'id',last_row.id));
  END IF;
  RETURN jsonb_build_object('items',rows,'next',NULL);
END;
$$;

CREATE FUNCTION inventory.list_lots(p_tenant_id uuid,p_branch_id uuid,p_item_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR p_item_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'stock.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('lots',(SELECT COALESCE(jsonb_agg(jsonb_build_object('id',l.id,'lotCode',l.lot_code,
    'status',l.status,'expiryDate',l.expiry_date,'manufacturedAt',l.manufactured_at,'receivedAt',l.received_at,
    'version',l.version) ORDER BY l.expiry_date NULLS LAST,l.received_at,l.id),'[]'::jsonb)
    FROM inventory.lots l WHERE l.tenant_id=p_tenant_id AND l.stock_item_id=p_item_id));
END;
$$;

-- BRD-052: available = physical - reserved - quarantined; a lot that is not active or is expired has zero availability.
CREATE FUNCTION inventory.list_stock_balances(
  p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_after_id uuid,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  page_size integer := least(greatest(COALESCE(p_limit,50),1),100);
  local_date date;
  rows jsonb;
  total integer;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'stock.read',p_branch_id)
    OR api.has_permission(p_tenant_id,'warehouses.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'inventory_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT (statement_timestamp() AT TIME ZONE b.timezone)::date INTO local_date FROM core.branches b
  WHERE b.tenant_id=p_tenant_id AND b.id=p_branch_id;
  SELECT COALESCE(jsonb_agg(x.entry ORDER BY x.sku,x.id),'[]'::jsonb),count(*) INTO rows,total FROM (
    SELECT i.sku,b.id,jsonb_build_object('id',b.id,'warehouseId',b.warehouse_id,'itemId',b.stock_item_id,'sku',i.sku,
      'name',i.name,'unit',u.code,'lotId',b.lot_id,'lotCode',l.lot_code,'lotStatus',l.status,
      'expiryDate',l.expiry_date,
      'expired',COALESCE(l.expiry_date<local_date,false),
      'qty',trim_scale(b.qty)::text,'reserved',trim_scale(b.reserved)::text,'quarantined',trim_scale(b.quarantined)::text,
      'available',trim_scale(CASE WHEN b.lot_id IS NOT NULL AND (l.status<>'active' OR COALESCE(l.expiry_date<local_date,false))
        THEN 0 ELSE b.qty-b.reserved-b.quarantined END)::text,
      'min',trim_scale(lim.min_qty)::text,'max',trim_scale(lim.max_qty)::text) entry
    FROM inventory.stock_balances b
    JOIN inventory.stock_items i ON i.tenant_id=b.tenant_id AND i.id=b.stock_item_id
    JOIN inventory.units u ON u.id=i.base_unit_id
    LEFT JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
    LEFT JOIN inventory.stock_limits lim ON lim.tenant_id=b.tenant_id AND lim.branch_id=b.branch_id
      AND lim.warehouse_id=b.warehouse_id AND lim.stock_item_id=b.stock_item_id
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
      AND (p_warehouse_id IS NULL OR b.warehouse_id=p_warehouse_id)
      AND (p_after_id IS NULL OR (i.sku,b.id)>((SELECT i2.sku FROM inventory.stock_balances b2
        JOIN inventory.stock_items i2 ON i2.tenant_id=b2.tenant_id AND i2.id=b2.stock_item_id
        WHERE b2.tenant_id=p_tenant_id AND b2.id=p_after_id),p_after_id))
    ORDER BY i.sku,b.id LIMIT page_size+1) x;
  IF total>page_size THEN
    RETURN jsonb_build_object('balances',rows-page_size,'next',rows->(page_size-1)->>'id');
  END IF;
  RETURN jsonb_build_object('balances',rows,'next',NULL);
END;
$$;

-- ---------------------------------------------------------------- ownership, grants and API wrappers
-- Wrappers in api.* run as the caller and reach the commands through this schema; its tables stay closed to the caller.
GRANT USAGE ON SCHEMA inventory TO authenticated;
GRANT tavora_inventory_writer TO postgres;
GRANT CREATE ON SCHEMA inventory TO tavora_inventory_writer;
ALTER FUNCTION inventory.inv_gate(uuid,uuid,text,boolean,uuid,text,bytea) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.inv_actor(uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.inv_finish(uuid,uuid,uuid,text,bytea,jsonb) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.inv_audit(uuid,uuid,uuid,text,text,uuid,jsonb,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.inv_hash(jsonb) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.inv_decimal(text) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.convert_quantity(text,text,text) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.create_warehouse(uuid,uuid,text,text,text,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.update_warehouse(uuid,uuid,uuid,bigint,text,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.archive_warehouse(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.create_stock_item(uuid,uuid,text,text,text,text,boolean,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.archive_stock_item(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.create_lot(uuid,uuid,uuid,text,date,timestamptz,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.set_lot_status(uuid,uuid,uuid,uuid,bigint,text,text,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.open_stock_balance(uuid,uuid,uuid,uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.set_stock_limits(uuid,uuid,uuid,uuid,text,text,bigint,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_warehouses(uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_stock_items(uuid,uuid,text,uuid,integer) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_lots(uuid,uuid,uuid) OWNER TO tavora_inventory_writer;
ALTER FUNCTION inventory.list_stock_balances(uuid,uuid,uuid,uuid,integer) OWNER TO tavora_inventory_writer;
REVOKE CREATE ON SCHEMA inventory FROM tavora_inventory_writer;
REVOKE ALL ON FUNCTION inventory.inv_gate(uuid,uuid,text,boolean,uuid,text,bytea),
  inventory.inv_actor(uuid),inventory.inv_finish(uuid,uuid,uuid,text,bytea,jsonb),
  inventory.inv_audit(uuid,uuid,uuid,text,text,uuid,jsonb,uuid),inventory.inv_hash(jsonb),inventory.inv_decimal(text),
  inventory.convert_quantity(text,text,text),
  inventory.create_warehouse(uuid,uuid,text,text,text,uuid,uuid),
  inventory.update_warehouse(uuid,uuid,uuid,bigint,text,uuid,uuid),
  inventory.archive_warehouse(uuid,uuid,uuid,bigint,uuid),
  inventory.create_stock_item(uuid,uuid,text,text,text,text,boolean,uuid),
  inventory.archive_stock_item(uuid,uuid,uuid,bigint,uuid),
  inventory.create_lot(uuid,uuid,uuid,text,date,timestamptz,uuid),
  inventory.set_lot_status(uuid,uuid,uuid,uuid,bigint,text,text,uuid),
  inventory.open_stock_balance(uuid,uuid,uuid,uuid,uuid,uuid),
  inventory.set_stock_limits(uuid,uuid,uuid,uuid,text,text,bigint,uuid),
  inventory.list_warehouses(uuid,uuid),inventory.list_stock_items(uuid,uuid,text,uuid,integer),
  inventory.list_lots(uuid,uuid,uuid),inventory.list_stock_balances(uuid,uuid,uuid,uuid,integer)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.convert_quantity(text,text,text),
  inventory.create_warehouse(uuid,uuid,text,text,text,uuid,uuid),
  inventory.update_warehouse(uuid,uuid,uuid,bigint,text,uuid,uuid),
  inventory.archive_warehouse(uuid,uuid,uuid,bigint,uuid),
  inventory.create_stock_item(uuid,uuid,text,text,text,text,boolean,uuid),
  inventory.archive_stock_item(uuid,uuid,uuid,bigint,uuid),
  inventory.create_lot(uuid,uuid,uuid,text,date,timestamptz,uuid),
  inventory.set_lot_status(uuid,uuid,uuid,uuid,bigint,text,text,uuid),
  inventory.open_stock_balance(uuid,uuid,uuid,uuid,uuid,uuid),
  inventory.set_stock_limits(uuid,uuid,uuid,uuid,text,text,bigint,uuid),
  inventory.list_warehouses(uuid,uuid),inventory.list_stock_items(uuid,uuid,text,uuid,integer),
  inventory.list_lots(uuid,uuid,uuid),inventory.list_stock_balances(uuid,uuid,uuid,uuid,integer) TO authenticated;
REVOKE tavora_inventory_writer FROM postgres;

CREATE FUNCTION api.convert_quantity(p_qty text,p_from text,p_to text)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.convert_quantity(p_qty,p_from,p_to) $$;
CREATE FUNCTION api.create_warehouse(p_tenant_id uuid,p_branch_id uuid,p_code text,p_name text,p_kind text,p_manager_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.create_warehouse(p_tenant_id,p_branch_id,p_code,p_name,p_kind,p_manager_id,p_operation_id) $$;
CREATE FUNCTION api.update_warehouse(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_expected_version bigint,p_name text,p_manager_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.update_warehouse(p_tenant_id,p_branch_id,p_warehouse_id,p_expected_version,p_name,p_manager_id,p_operation_id) $$;
CREATE FUNCTION api.archive_warehouse(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.archive_warehouse(p_tenant_id,p_branch_id,p_warehouse_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.create_stock_item(p_tenant_id uuid,p_branch_id uuid,p_sku text,p_name text,p_unit_code text,p_kind text,p_track_lots boolean,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.create_stock_item(p_tenant_id,p_branch_id,p_sku,p_name,p_unit_code,p_kind,p_track_lots,p_operation_id) $$;
CREATE FUNCTION api.archive_stock_item(p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.archive_stock_item(p_tenant_id,p_branch_id,p_item_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.create_lot(p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_lot_code text,p_expiry_date date,p_manufactured_at timestamptz,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.create_lot(p_tenant_id,p_branch_id,p_item_id,p_lot_code,p_expiry_date,p_manufactured_at,p_operation_id) $$;
CREATE FUNCTION api.set_lot_status(p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_lot_id uuid,p_expected_version bigint,p_status text,p_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.set_lot_status(p_tenant_id,p_branch_id,p_item_id,p_lot_id,p_expected_version,p_status,p_reason,p_operation_id) $$;
CREATE FUNCTION api.open_stock_balance(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_lot_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.open_stock_balance(p_tenant_id,p_branch_id,p_warehouse_id,p_item_id,p_lot_id,p_operation_id) $$;
CREATE FUNCTION api.set_stock_limits(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_item_id uuid,p_min text,p_max text,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.set_stock_limits(p_tenant_id,p_branch_id,p_warehouse_id,p_item_id,p_min,p_max,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.list_warehouses(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.list_warehouses(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.list_stock_items(p_tenant_id uuid,p_branch_id uuid,p_after_sku text,p_after_id uuid,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.list_stock_items(p_tenant_id,p_branch_id,p_after_sku,p_after_id,p_limit) $$;
CREATE FUNCTION api.list_lots(p_tenant_id uuid,p_branch_id uuid,p_item_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.list_lots(p_tenant_id,p_branch_id,p_item_id) $$;
CREATE FUNCTION api.list_stock_balances(p_tenant_id uuid,p_branch_id uuid,p_warehouse_id uuid,p_after_id uuid,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT inventory.list_stock_balances(p_tenant_id,p_branch_id,p_warehouse_id,p_after_id,p_limit) $$;
REVOKE ALL ON FUNCTION api.convert_quantity(text,text,text),
  api.create_warehouse(uuid,uuid,text,text,text,uuid,uuid),
  api.update_warehouse(uuid,uuid,uuid,bigint,text,uuid,uuid),
  api.archive_warehouse(uuid,uuid,uuid,bigint,uuid),
  api.create_stock_item(uuid,uuid,text,text,text,text,boolean,uuid),
  api.archive_stock_item(uuid,uuid,uuid,bigint,uuid),
  api.create_lot(uuid,uuid,uuid,text,date,timestamptz,uuid),
  api.set_lot_status(uuid,uuid,uuid,uuid,bigint,text,text,uuid),
  api.open_stock_balance(uuid,uuid,uuid,uuid,uuid,uuid),
  api.set_stock_limits(uuid,uuid,uuid,uuid,text,text,bigint,uuid),
  api.list_warehouses(uuid,uuid),api.list_stock_items(uuid,uuid,text,uuid,integer),
  api.list_lots(uuid,uuid,uuid),api.list_stock_balances(uuid,uuid,uuid,uuid,integer)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.convert_quantity(text,text,text),
  api.create_warehouse(uuid,uuid,text,text,text,uuid,uuid),
  api.update_warehouse(uuid,uuid,uuid,bigint,text,uuid,uuid),
  api.archive_warehouse(uuid,uuid,uuid,bigint,uuid),
  api.create_stock_item(uuid,uuid,text,text,text,text,boolean,uuid),
  api.archive_stock_item(uuid,uuid,uuid,bigint,uuid),
  api.create_lot(uuid,uuid,uuid,text,date,timestamptz,uuid),
  api.set_lot_status(uuid,uuid,uuid,uuid,bigint,text,text,uuid),
  api.open_stock_balance(uuid,uuid,uuid,uuid,uuid,uuid),
  api.set_stock_limits(uuid,uuid,uuid,uuid,text,text,bigint,uuid),
  api.list_warehouses(uuid,uuid),api.list_stock_items(uuid,uuid,text,uuid,integer),
  api.list_lots(uuid,uuid,uuid),api.list_stock_balances(uuid,uuid,uuid,uuid,integer) TO authenticated;
