-- RD-10.01 (FR-14, FR-15, FR-17, AT-15, AT-17, BRD-052/054/055/059): warehouses, items, lots, balances, limits.
-- One transaction, rolled back. A = owner of tenant 1. B = owner of a second tenant (isolation), then a reader
-- (stock.read only) of tenant 1.
BEGIN;
SELECT set_config('test.claims_a',:'catalog_claims_a',true),set_config('test.claims_b',:'catalog_claims_b',true);
CREATE FUNCTION pg_temp.act(who text) RETURNS void LANGUAGE sql
AS $$ SELECT set_config('request.jwt.claims',current_setting('test.claims_' || who),true) $$;
CREATE FUNCTION pg_temp.expect(p_state text,p_message text,p_stmt text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_stmt;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE<>p_state OR (p_message IS NOT NULL AND SQLERRM<>p_message) THEN
      RAISE EXCEPTION 'Expected % / % but got % / % for: %',p_state,p_message,SQLSTATE,SQLERRM,p_stmt;
    END IF;
    RETURN;
  END;
  RAISE EXCEPTION 'Statement unexpectedly succeeded: %',p_stmt;
END;
$$;
CREATE FUNCTION pg_temp.tb() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.tenant')::uuid $$;
CREATE FUNCTION pg_temp.br() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.branch')::uuid $$;
CREATE FUNCTION pg_temp.cfg(k text) RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.' || k)::uuid $$;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('10000000-0000-4000-8000-000000000001',
    'Inventory tests A','inventory-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('10000000-0000-4000-8000-000000000002',
    'Inventory tests B','inventory-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;
RESET ROLE;

-- Isolation: neither owner reaches the other tenant, and the tables are closed to direct access.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.create_warehouse(%L,%L,'X1','Almacén','storage',NULL,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.create_stock_item(%L,%L,'X-1','Harina','kg','ingredient',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_warehouses(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_stock_balances(%L,%L,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.warehouses');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.stock_limits');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.inventory_operation_receipts');
  PERFORM pg_temp.expect('42501',NULL,'INSERT INTO inventory.lots (tenant_id,stock_item_id,lot_code) VALUES (gen_random_uuid(),gen_random_uuid(),''L'')');
  PERFORM pg_temp.expect('42501',NULL,format($q$SELECT inventory.inv_gate(%L,%L,'stock.manage',true,%L,'x','\x00')$q$,t,b,gen_random_uuid()));
END;
$$;
RESET ROLE;

-- Conversions inside one dimension only (BRD-055).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF api.convert_quantity('1.5','kg','g')<>'1500' THEN RAISE EXCEPTION 'kg to g'; END IF;
  IF api.convert_quantity('250','ml','l')<>'0.25' THEN RAISE EXCEPTION 'ml to l'; END IF;
  PERFORM pg_temp.expect('PT422','inventory_unit_mismatch',$q$SELECT api.convert_quantity('1','g','ml')$q$);
  PERFORM pg_temp.expect('PT422','inventory_invalid',$q$SELECT api.convert_quantity('1e3','g','kg')$q$);
  PERFORM pg_temp.expect('PT404','inventory_not_found',$q$SELECT api.convert_quantity('1','g','oz')$q$);
END;
$$;

-- Warehouses (RD-10.01, FR-15).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  created jsonb;
  updated jsonb;
  listed jsonb;
BEGIN
  created := api.create_warehouse(t,b,'ALM1','Almacén central','storage',NULL,op);
  IF api.create_warehouse(t,b,'ALM1','Almacén central','storage',NULL,op) IS DISTINCT FROM created THEN
    RAISE EXCEPTION 'Replay differs';
  END IF;
  IF (created->>'version')<>'1' OR (created->>'status')<>'active' THEN RAISE EXCEPTION 'Created: %',created; END IF;
  PERFORM pg_temp.expect('PT409','inventory_idempotency_conflict',format($q$SELECT api.create_warehouse(%L,%L,'ALM2','Otro','storage',NULL,%L)$q$,t,b,op));
  PERFORM pg_temp.expect('PT409','inventory_name_taken',format($q$SELECT api.create_warehouse(%L,%L,'ALM1','Otro nombre','storage',NULL,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_name_taken',format($q$SELECT api.create_warehouse(%L,%L,'ALM9','  almacén CENTRAL ','storage',NULL,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_warehouse(%L,%L,'ALM3','Mal tipo','spaceship',NULL,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_warehouse(%L,%L,'bad code!','Mal código','storage',NULL,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_warehouse(%L,%L,'ALM4','Gerente ajeno','storage',%L,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_warehouse(%L,%L,'ALM5','x','storage',NULL,NULL)$q$,t,b));
  PERFORM set_config('test.wh1',created->>'warehouseId',true);
  updated := api.update_warehouse(t,b,pg_temp.cfg('wh1'),1,'Almacén principal',NULL,gen_random_uuid());
  IF (updated->>'version')<>'2' THEN RAISE EXCEPTION 'Updated: %',updated; END IF;
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.update_warehouse(%L,%L,%L,1,'Otra vez',NULL,%L)$q$,t,b,pg_temp.cfg('wh1'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.update_warehouse(%L,%L,%L,1,'Nada',NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  created := api.create_warehouse(t,b,'COC','Cocina','kitchen',NULL,gen_random_uuid());
  PERFORM set_config('test.wh2',created->>'warehouseId',true);
  listed := api.list_warehouses(t,b);
  IF jsonb_array_length(listed->'warehouses')<>2 THEN RAISE EXCEPTION 'Listing: %',listed; END IF;
END;
$$;

-- Items (tenant master data) and lots (FR-17).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  flour jsonb;
  milk jsonb;
  lot jsonb;
  op uuid := gen_random_uuid();
BEGIN
  flour := api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,op);
  IF api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,op) IS DISTINCT FROM flour THEN
    RAISE EXCEPTION 'Replay differs';
  END IF;
  PERFORM set_config('test.flour',flour->>'itemId',true);
  milk := api.create_stock_item(t,b,'LEC-001','Leche','l','ingredient',true,gen_random_uuid());
  PERFORM set_config('test.milk',milk->>'itemId',true);
  PERFORM pg_temp.expect('PT409','inventory_name_taken',format($q$SELECT api.create_stock_item(%L,%L,'HAR-001','Otra','kg','ingredient',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_stock_item(%L,%L,'X-2','Mal unidad','parsec','ingredient',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_stock_item(%L,%L,'X-3','Mal tipo','kg','magic',false,%L)$q$,t,b,gen_random_uuid()));
  -- A lot belongs to an item that tracks lots.
  PERFORM pg_temp.expect('PT409','inventory_item_not_lot_tracked',format($q$SELECT api.create_lot(%L,%L,%L,'L1',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.create_lot(%L,%L,%L,'L1',NULL,NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.create_lot(%L,%L,%L,'L2',DATE '2026-01-01',TIMESTAMPTZ '2026-02-01 00:00+00',%L)$q$,t,b,pg_temp.cfg('milk'),gen_random_uuid()));
  lot := api.create_lot(t,b,pg_temp.cfg('milk'),'L-NEAR',(statement_timestamp() AT TIME ZONE 'America/Tijuana')::date + 3,NULL,gen_random_uuid());
  PERFORM set_config('test.lot_near',lot->>'lotId',true);
  lot := api.create_lot(t,b,pg_temp.cfg('milk'),'L-FAR',(statement_timestamp() AT TIME ZONE 'America/Tijuana')::date + 30,NULL,gen_random_uuid());
  PERFORM set_config('test.lot_far',lot->>'lotId',true);
  lot := api.create_lot(t,b,pg_temp.cfg('milk'),'L-OLD',(statement_timestamp() AT TIME ZONE 'America/Tijuana')::date - 1,NULL,gen_random_uuid());
  PERFORM set_config('test.lot_old',lot->>'lotId',true);
  PERFORM pg_temp.expect('PT409','inventory_name_taken',format($q$SELECT api.create_lot(%L,%L,%L,'L-FAR',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('milk'),gen_random_uuid()));
  IF jsonb_array_length(api.list_lots(t,b,pg_temp.cfg('milk'))->'lots')<>3 THEN RAISE EXCEPTION 'Lot listing'; END IF;
  -- FEFO order of the listing: nearest expiry first.
  IF (api.list_lots(t,b,pg_temp.cfg('milk'))->'lots'->0->>'lotCode')<>'L-OLD'
    OR (api.list_lots(t,b,pg_temp.cfg('milk'))->'lots'->2->>'lotCode')<>'L-FAR' THEN
    RAISE EXCEPTION 'Lots are not listed by expiry';
  END IF;
  -- Items listing and keyset pagination.
  IF jsonb_array_length(api.list_stock_items(t,b,NULL,NULL,10)->'items')<>2 THEN RAISE EXCEPTION 'Item listing'; END IF;
  IF (api.list_stock_items(t,b,NULL,NULL,1)->'next'->>'sku')<>'HAR-001' THEN RAISE EXCEPTION 'Item cursor'; END IF;
  IF (api.list_stock_items(t,b,'HAR-001',pg_temp.cfg('flour'),1)->'items'->0->>'sku')<>'LEC-001'
    OR jsonb_typeof(api.list_stock_items(t,b,'HAR-001',pg_temp.cfg('flour'),1)->'next')<>'null' THEN
    RAISE EXCEPTION 'Item second page';
  END IF;
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.list_stock_items(%L,%L,'HAR-001',NULL,10)$q$,t,b));
END;
$$;

-- Lot status: active <-> quarantined, recalled is terminal, reason required, audited (AT-17).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  lot uuid := pg_temp.cfg('lot_near');
  item uuid := pg_temp.cfg('milk');
  changed jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_lot_status(%L,%L,%L,%L,1,'quarantined','x',%L)$q$,t,b,item,lot,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_lot_status(%L,%L,%L,%L,1,'sold','Motivo válido',%L)$q$,t,b,item,lot,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.set_lot_status(%L,%L,%L,%L,1,'active','Ya está activo',%L)$q$,t,b,item,lot,gen_random_uuid()));
  changed := api.set_lot_status(t,b,item,lot,1,'quarantined','Revisión de proveedor',gen_random_uuid());
  IF (changed->>'status')<>'quarantined' OR (changed->>'version')<>'2' THEN RAISE EXCEPTION 'Changed: %',changed; END IF;
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.set_lot_status(%L,%L,%L,%L,1,'active','Liberar',%L)$q$,t,b,item,lot,gen_random_uuid()));
  changed := api.set_lot_status(t,b,item,lot,2,'active','Liberado tras revisión',gen_random_uuid());
  changed := api.set_lot_status(t,b,item,lot,3,'recalled','Retiro del proveedor',gen_random_uuid());
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.set_lot_status(%L,%L,%L,%L,4,'active','Reabrir',%L)$q$,t,b,item,lot,gen_random_uuid()));
  -- The second lot stays quarantined for the availability checks below.
  PERFORM api.set_lot_status(t,b,item,pg_temp.cfg('lot_far'),1,'quarantined','Muestra pendiente',gen_random_uuid());
END;
$$;

-- Balances open at zero, once, only in an active warehouse, with the lot rule of the item.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  opened jsonb;
  op uuid := gen_random_uuid();
BEGIN
  opened := api.open_stock_balance(t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),NULL,op);
  IF api.open_stock_balance(t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),NULL,op) IS DISTINCT FROM opened THEN
    RAISE EXCEPTION 'Replay differs';
  END IF;
  PERFORM set_config('test.bal_flour',opened->>'balanceId',true);
  PERFORM pg_temp.expect('PT409','inventory_name_taken',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,NULL,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,NULL,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('milk'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),pg_temp.cfg('lot_far'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('milk'),pg_temp.cfg('lot_near'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,NULL,%L)$q$,t,b,gen_random_uuid(),pg_temp.cfg('flour'),gen_random_uuid()));
  opened := api.open_stock_balance(t,b,pg_temp.cfg('wh1'),pg_temp.cfg('milk'),pg_temp.cfg('lot_far'),gen_random_uuid());
  PERFORM set_config('test.bal_far',opened->>'balanceId',true);
  opened := api.open_stock_balance(t,b,pg_temp.cfg('wh1'),pg_temp.cfg('milk'),pg_temp.cfg('lot_old'),gen_random_uuid());
  PERFORM set_config('test.bal_old',opened->>'balanceId',true);
  opened := api.open_stock_balance(t,b,pg_temp.cfg('wh2'),pg_temp.cfg('flour'),NULL,gen_random_uuid());
  PERFORM set_config('test.bal_wh2',opened->>'balanceId',true);
END;
$$;

-- Limits: optional min/max, ordered, versioned.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  first_set jsonb;
BEGIN
  first_set := api.set_stock_limits(t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),'5','50.5',NULL,gen_random_uuid());
  IF (first_set->>'version')<>'1' OR (first_set->>'max')<>'50.5' THEN RAISE EXCEPTION 'First limits: %',first_set; END IF;
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'5','60',NULL,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'5','60',7,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'10','5',1,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'-1','5',1,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'1.1234567','5',1,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  first_set := api.set_stock_limits(t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),'5',NULL,1,gen_random_uuid());
  IF (first_set->>'version')<>'2' OR first_set->'max' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'Second limits: %',first_set;
  END IF;
END;
$$;
RESET ROLE;

-- Stock exists only through movements (RD-10.02); here it is planted as the table owner to exercise the reads.
UPDATE inventory.stock_balances SET qty=20,reserved=5 WHERE id=pg_temp.cfg('bal_flour');
UPDATE inventory.stock_balances SET qty=10 WHERE id=pg_temp.cfg('bal_far');
UPDATE inventory.stock_balances SET qty=4 WHERE id=pg_temp.cfg('bal_old');

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  listed jsonb;
  entry jsonb;
  next_id text;
BEGIN
  listed := api.list_stock_balances(t,b,pg_temp.cfg('wh1'),NULL,50);
  IF jsonb_array_length(listed->'balances')<>3 THEN RAISE EXCEPTION 'Balances: %',listed; END IF;
  -- Flour: 20 physical, 5 reserved, available 15 (BRD-052); limits carried along.
  SELECT e INTO entry FROM jsonb_array_elements(listed->'balances') e WHERE e->>'sku'='HAR-001';
  IF entry->>'qty'<>'20' OR entry->>'reserved'<>'5' OR entry->>'available'<>'15' OR entry->>'min'<>'5' THEN
    RAISE EXCEPTION 'Flour balance: %',entry;
  END IF;
  -- A quarantined lot and an expired lot have zero availability although they hold stock (AT-17 / AT-X15).
  SELECT e INTO entry FROM jsonb_array_elements(listed->'balances') e WHERE e->>'lotCode'='L-FAR';
  IF entry->>'qty'<>'10' OR entry->>'available'<>'0' OR entry->>'lotStatus'<>'quarantined' THEN
    RAISE EXCEPTION 'Quarantined lot: %',entry;
  END IF;
  SELECT e INTO entry FROM jsonb_array_elements(listed->'balances') e WHERE e->>'lotCode'='L-OLD';
  IF entry->>'available'<>'0' OR (entry->>'expired')<>'true' THEN RAISE EXCEPTION 'Expired lot: %',entry; END IF;
  -- Warehouse filter and keyset pagination by (sku, id).
  IF jsonb_array_length(api.list_stock_balances(t,b,pg_temp.cfg('wh2'),NULL,50)->'balances')<>1 THEN
    RAISE EXCEPTION 'Warehouse filter';
  END IF;
  listed := api.list_stock_balances(t,b,pg_temp.cfg('wh1'),NULL,2);
  next_id := listed->>'next';
  IF jsonb_array_length(listed->'balances')<>2 OR next_id IS NULL THEN RAISE EXCEPTION 'Page one: %',listed; END IF;
  listed := api.list_stock_balances(t,b,pg_temp.cfg('wh1'),next_id::uuid,2);
  IF jsonb_array_length(listed->'balances')<>1 OR jsonb_typeof(listed->'next')<>'null' THEN
    RAISE EXCEPTION 'Page two: %',listed;
  END IF;
  -- AT-15 / BRD-059: warehouses and items with stock are not archived.
  PERFORM pg_temp.expect('PT409','inventory_warehouse_in_use',format($q$SELECT api.archive_warehouse(%L,%L,%L,2,%L)$q$,t,b,pg_temp.cfg('wh1'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_item_in_use',format($q$SELECT api.archive_stock_item(%L,%L,%L,1,%L)$q$,t,b,pg_temp.cfg('flour'),gen_random_uuid()));
END;
$$;
RESET ROLE;

-- A reservation alone also blocks the archive (stock at zero but reserved is rejected by the balance check, so use
-- the quarantined column to cover the third condition).
UPDATE inventory.stock_balances SET qty=0,reserved=0,quarantined=0 WHERE id=pg_temp.cfg('bal_wh2');
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  archived jsonb;
  op uuid := gen_random_uuid();
BEGIN
  archived := api.archive_warehouse(t,b,pg_temp.cfg('wh2'),1,op);
  IF (archived->>'status')<>'archived' OR (archived->>'version')<>'2' THEN RAISE EXCEPTION 'Archived: %',archived; END IF;
  IF api.archive_warehouse(t,b,pg_temp.cfg('wh2'),1,op) IS DISTINCT FROM archived THEN RAISE EXCEPTION 'Replay differs'; END IF;
  PERFORM pg_temp.expect('PT409','inventory_archived',format($q$SELECT api.archive_warehouse(%L,%L,%L,2,%L)$q$,t,b,pg_temp.cfg('wh2'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_archived',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,NULL,%L)$q$,t,b,pg_temp.cfg('wh2'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_archived',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'1','2',NULL,%L)$q$,t,b,pg_temp.cfg('wh2'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_archived',format($q$SELECT api.update_warehouse(%L,%L,%L,2,'Nuevo nombre',NULL,%L)$q$,t,b,pg_temp.cfg('wh2'),gen_random_uuid()));
  -- Its name is released for a new warehouse; the archived record stays.
  PERFORM api.create_warehouse(t,b,'COC2','Cocina','kitchen',NULL,gen_random_uuid());
  -- An item without stock can be archived.
  PERFORM api.create_stock_item(t,b,'AZU-001','Azúcar','kg','ingredient',false,gen_random_uuid());
END;
$$;
RESET ROLE;

-- B joins tenant 1 as a reader (stock.read at tenant scope): it can read, never write (FR-14 permissions).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'stock_reader','Lector','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions WHERE code='stock.read';
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
END;
$$;
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  IF jsonb_array_length(api.list_warehouses(t,b)->'warehouses')<>3 THEN RAISE EXCEPTION 'Reader cannot list warehouses'; END IF;
  IF jsonb_array_length(api.list_stock_balances(t,b,NULL,NULL,50)->'balances')<>4 THEN RAISE EXCEPTION 'Reader cannot read balances'; END IF;
  IF jsonb_array_length(api.list_stock_items(t,b,NULL,NULL,50)->'items')<>3 THEN RAISE EXCEPTION 'Reader cannot list items'; END IF;
  IF jsonb_array_length(api.list_lots(t,b,pg_temp.cfg('milk'))->'lots')<>3 THEN RAISE EXCEPTION 'Reader cannot list lots'; END IF;
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.create_warehouse(%L,%L,'RD','Lector','storage',NULL,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.update_warehouse(%L,%L,%L,2,'Hack',NULL,%L)$q$,t,b,pg_temp.cfg('wh1'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.archive_warehouse(%L,%L,%L,2,%L)$q$,t,b,pg_temp.cfg('wh1'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.create_stock_item(%L,%L,'RD-1','Lector','kg','ingredient',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.set_lot_status(%L,%L,%L,%L,1,'quarantined','Sin permiso',%L)$q$,t,b,pg_temp.cfg('milk'),pg_temp.cfg('lot_far'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.open_stock_balance(%L,%L,%L,%L,NULL,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.set_stock_limits(%L,%L,%L,%L,'1','2',2,%L)$q$,t,b,pg_temp.cfg('wh1'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.stock_limits');
END;
$$;
RESET ROLE;

-- Audit trail of the commands (read as the table owner: callers cannot read it).
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action LIKE 'inventory.warehouse%')<>5 THEN
    RAISE EXCEPTION 'Warehouse audit trail incomplete: %',(SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action LIKE 'inventory.warehouse%');
  END IF;
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.lot_status'
    AND changes->>'reason' IS NOT NULL)<>4 THEN
    RAISE EXCEPTION 'Lot status changes must be audited with their reason';
  END IF;
END;
$$;

-- The writer role cannot rewrite what its commands never touch.
DO $$
BEGIN
  IF has_column_privilege('tavora_inventory_writer','inventory.stock_balances','quarantined','UPDATE')
    OR has_table_privilege('tavora_inventory_writer','inventory.stock_movements','UPDATE')
    OR has_table_privilege('tavora_inventory_writer','inventory.stock_movements','DELETE')
    OR has_column_privilege('tavora_inventory_writer','inventory.stock_items','sku','UPDATE')
    OR has_column_privilege('tavora_inventory_writer','inventory.lots','expiry_date','UPDATE')
    OR has_table_privilege('tavora_inventory_writer','inventory.warehouses','DELETE')
    OR has_table_privilege('tavora_inventory_writer','inventory.lots','DELETE') THEN
    RAISE EXCEPTION 'The inventory writer role is too powerful';
  END IF;
  IF has_function_privilege('authenticated','inventory.inv_gate(uuid,uuid,text,boolean,uuid,text,bytea)','EXECUTE')
    OR has_function_privilege('anon','inventory.create_warehouse(uuid,uuid,text,text,text,uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','api.list_warehouses(uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Inventory functions are over-exposed';
  END IF;
END;
$$;
ROLLBACK;
