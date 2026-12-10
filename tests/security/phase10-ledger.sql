-- RD-10.02 (FR-14, AT-14, AT-17, AT-X04, AT-X15, BRD-052/053/056, SECX-019): immutable movement ledger, manual receipts
-- and issues, lot availability, projection check, outbox, audit and isolation.
-- One transaction, rolled back. A = owner of tenant 1. B = owner of tenant 2, then a reader (stock.read) of tenant 1.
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
  SELECT api.onboard_company('10000000-0000-4000-8000-000000000011',
    'Ledger tests A','ledger-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('10000000-0000-4000-8000-000000000012',
    'Ledger tests B','ledger-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;

-- Fixture through the commands of RD-10.01: one warehouse, a plain item and a lot-tracked item with three lots.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  today date := (statement_timestamp() AT TIME ZONE 'America/Tijuana')::date;
  v jsonb;
BEGIN
  PERFORM set_config('test.wh',api.create_warehouse(t,b,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId',true);
  PERFORM set_config('test.flour',api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.milk',api.create_stock_item(t,b,'LEC-001','Leche','l','ingredient',true,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.lot_ok',api.create_lot(t,b,pg_temp.cfg('milk'),'OK',today+20,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_old',api.create_lot(t,b,pg_temp.cfg('milk'),'OLD',today-1,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_q',api.create_lot(t,b,pg_temp.cfg('milk'),'Q',today+20,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_r',api.create_lot(t,b,pg_temp.cfg('milk'),'R',today+20,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.b_flour',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('flour'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_ok',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_ok'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_old',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_old'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_q',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_q'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_r',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_r'),gen_random_uuid())->>'balanceId',true);
END;
$$;

-- Isolation first: the other tenant's owner reaches nothing and the ledger table is closed.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.receive_stock(%L,%L,%L,'1',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.issue_stock(%L,%L,%L,'1','Prueba',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_stock_movements(%L,%L,NULL,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.ledger_check(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.stock_movements');
  PERFORM pg_temp.expect('42501',NULL,'INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type) VALUES (gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),''receipt'',1,1,''manual'')');
  PERFORM pg_temp.expect('42501',NULL,format($q$SELECT inventory.consume_reservations(%L,%L,%L,ARRAY[]::uuid[],%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,format($q$SELECT inventory.post_movement(%L,%L,%L,'receipt',1,0,0,false,'manual',NULL,NULL,%L,NULL)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
END;
$$;

-- Receipts (entry): idempotent, validated, only into a usable warehouse, item and lot.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  v jsonb;
BEGIN
  v := api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','5.5','Compra de prueba',op);
  IF v->>'balanceQty'<>'10' OR v->>'qtyDelta'<>'10' OR v->>'kind'<>'receipt' THEN RAISE EXCEPTION 'Receipt: %',v; END IF;
  IF api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','5.5','Compra de prueba',op) IS DISTINCT FROM v THEN
    RAISE EXCEPTION 'Replay differs';
  END IF;
  IF (SELECT balance_qty FROM (SELECT (api.list_stock_balances(t,b,NULL,NULL,50)->'balances') x) q,
    LATERAL (SELECT e->>'qty' balance_qty FROM jsonb_array_elements(q.x) e WHERE e->>'sku'='HAR-001') r)<>'10' THEN
    RAISE EXCEPTION 'The replay applied the receipt twice';
  END IF;
  PERFORM pg_temp.expect('PT409','inventory_idempotency_conflict',format($q$SELECT api.receive_stock(%L,%L,%L,'11','5.5','Compra de prueba',%L)$q$,t,b,pg_temp.cfg('b_flour'),op));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.receive_stock(%L,%L,%L,'0',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.receive_stock(%L,%L,%L,'-1',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.receive_stock(%L,%L,%L,'1.1234567',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.receive_stock(%L,%L,%L,'1e3',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.receive_stock(%L,%L,%L,'1','-3',NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.receive_stock(%L,%L,%L,'1',NULL,'ab',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.receive_stock(%L,%L,%L,'1',NULL,NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  -- A receipt without cost is recorded as unknown cost.
  v := api.receive_stock(t,b,pg_temp.cfg('b_ok'),'20',NULL,NULL,gen_random_uuid());
  v := api.receive_stock(t,b,pg_temp.cfg('b_old'),'6',NULL,NULL,gen_random_uuid());
  v := api.receive_stock(t,b,pg_temp.cfg('b_q'),'8',NULL,NULL,gen_random_uuid());
  PERFORM api.set_lot_status(t,b,pg_temp.cfg('milk'),pg_temp.cfg('lot_q'),1,'quarantined','Muestra pendiente',gen_random_uuid());
  PERFORM api.set_lot_status(t,b,pg_temp.cfg('milk'),pg_temp.cfg('lot_r'),1,'recalled','Retiro del proveedor',gen_random_uuid());
  -- A recalled lot receives nothing; a quarantined lot may still receive (stock arrives in quarantine).
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.receive_stock(%L,%L,%L,'1',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_r'),gen_random_uuid()));
  v := api.receive_stock(t,b,pg_temp.cfg('b_q'),'1',NULL,'Llega en cuarentena',gen_random_uuid());
END;
$$;

-- Issues (exit): reason required, nothing negative, reservations are respected, lots must be usable (AT-14, AT-17).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.issue_stock(%L,%L,%L,'1',NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.issue_stock(%L,%L,%L,'1','  ',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  v := api.issue_stock(t,b,pg_temp.cfg('b_flour'),'4','Uso interno',gen_random_uuid());
  IF v->>'balanceQty'<>'6' OR v->>'qtyDelta'<>'-4' THEN RAISE EXCEPTION 'Issue: %',v; END IF;
  PERFORM pg_temp.expect('PT409','inventory_insufficient_stock',format($q$SELECT api.issue_stock(%L,%L,%L,'6.000001','Demasiado',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_lot_unavailable',format($q$SELECT api.issue_stock(%L,%L,%L,'1','Lote vencido',%L)$q$,t,b,pg_temp.cfg('b_old'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_lot_unavailable',format($q$SELECT api.issue_stock(%L,%L,%L,'1','Lote en cuarentena',%L)$q$,t,b,pg_temp.cfg('b_q'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_lot_unavailable',format($q$SELECT api.issue_stock(%L,%L,%L,'1','Lote retirado',%L)$q$,t,b,pg_temp.cfg('b_r'),gen_random_uuid()));
  v := api.issue_stock(t,b,pg_temp.cfg('b_ok'),'5','Producción de prueba',gen_random_uuid());
  IF v->>'balanceQty'<>'15' THEN RAISE EXCEPTION 'Lot issue: %',v; END IF;
END;
$$;
RESET ROLE;

-- A reservation holds stock: only the unreserved part may leave (BRD-052). Planted as the table owner.
UPDATE inventory.stock_balances SET reserved=5 WHERE id=pg_temp.cfg('b_flour');
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v jsonb;
BEGIN
  PERFORM pg_temp.expect('PT409','inventory_insufficient_stock',format($q$SELECT api.issue_stock(%L,%L,%L,'1.5','Reservado',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  v := api.issue_stock(t,b,pg_temp.cfg('b_flour'),'1','Lo libre sale',gen_random_uuid());
  IF v->>'balanceQty'<>'5' THEN RAISE EXCEPTION 'Free stock issue: %',v; END IF;
  PERFORM pg_temp.expect('PT409','inventory_insufficient_stock',format($q$SELECT api.issue_stock(%L,%L,%L,'0.000001','Todo reservado',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
END;
$$;
RESET ROLE;
UPDATE inventory.stock_balances SET reserved=0 WHERE id=pg_temp.cfg('b_flour');

-- The projection equals the ledger (BRD-056, TD-11); a drift is reported, never hidden.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  checked jsonb := api.ledger_check(t,b);
BEGIN
  IF checked->>'consistent'<>'true' OR (checked->>'checkedBalances')::int<>5 THEN RAISE EXCEPTION 'Ledger check: %',checked; END IF;
END;
$$;
RESET ROLE;
UPDATE inventory.stock_balances SET qty=qty+1 WHERE id=pg_temp.cfg('b_flour');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  checked jsonb := api.ledger_check(pg_temp.tb(),pg_temp.br());
BEGIN
  IF checked->>'consistent'<>'false' OR jsonb_array_length(checked->'mismatches')<>1
    OR checked->'mismatches'->0->>'balanceId'<>pg_temp.cfg('b_flour')::text THEN
    RAISE EXCEPTION 'Drift not reported: %',checked;
  END IF;
END;
$$;
RESET ROLE;
UPDATE inventory.stock_balances SET qty=qty-1 WHERE id=pg_temp.cfg('b_flour');

-- Immutability and guards, even for the table owner (SECX-019, SECX-064).
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  PERFORM pg_temp.expect('PT409','stock_movement_immutable',format($q$UPDATE inventory.stock_movements SET qty_delta=-qty_delta WHERE tenant_id=%L$q$,t));
  PERFORM pg_temp.expect('PT409','stock_movement_immutable',format($q$DELETE FROM inventory.stock_movements WHERE tenant_id=%L$q$,t));
  PERFORM pg_temp.expect('PT409','stock_movement_immutable','TRUNCATE inventory.stock_movements');
  -- A movement whose balance_after disagrees with the balance is refused, and so are impossible signs.
  PERFORM pg_temp.expect('PT409','stock_movement_balance_mismatch',format($q$INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type) VALUES (%L,%L,%L,'receipt',1,999,'manual')$q$,t,pg_temp.br(),pg_temp.cfg('b_flour')));
  PERFORM pg_temp.expect('23514',NULL,format($q$INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type) VALUES (%L,%L,%L,'receipt',-1,5,'manual')$q$,t,pg_temp.br(),pg_temp.cfg('b_flour')));
  PERFORM pg_temp.expect('23514',NULL,format($q$INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type) VALUES (%L,%L,%L,'issue',-1,5,'manual')$q$,t,pg_temp.br(),pg_temp.cfg('b_flour')));
  PERFORM pg_temp.expect('23514',NULL,format($q$INSERT INTO inventory.stock_movements (tenant_id,branch_id,balance_id,kind,qty_delta,balance_after,source_type) VALUES (%L,%L,%L,'consumption',-1,5,'manual')$q$,t,pg_temp.br(),pg_temp.cfg('b_flour')));
  PERFORM pg_temp.expect('23514',NULL,format($q$UPDATE inventory.stock_balances SET qty=-1 WHERE id=%L$q$,pg_temp.cfg('b_flour')));
END;
$$;

-- Reads: newest first, filters, keyset pagination, unknown cost is not shown as zero.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  page jsonb;
  total integer;
BEGIN
  page := api.list_stock_movements(t,b,NULL,NULL,NULL,100);
  total := jsonb_array_length(page->'movements');
  IF total<>8 THEN RAISE EXCEPTION 'Expected 8 movements, got %: %',total,page; END IF;
  IF (page->'movements'->0->>'seq')::bigint<=(page->'movements'->1->>'seq')::bigint THEN RAISE EXCEPTION 'Not newest first'; END IF;
  IF jsonb_typeof(page->'next')<>'null' THEN RAISE EXCEPTION 'Unexpected cursor'; END IF;
  page := api.list_stock_movements(t,b,NULL,pg_temp.cfg('flour'),NULL,100);
  IF jsonb_array_length(page->'movements')<>3 THEN RAISE EXCEPTION 'Item filter: %',page; END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(page->'movements') e WHERE e->>'kind'='receipt' AND e->>'unitCost'='5.5' AND (e->>'costKnown')='true') THEN
    RAISE EXCEPTION 'Known cost missing';
  END IF;
  IF EXISTS (SELECT FROM jsonb_array_elements(page->'movements') e WHERE (e->>'costKnown')='false' AND e->'unitCost' IS DISTINCT FROM 'null'::jsonb) THEN
    RAISE EXCEPTION 'Unknown cost shown as a value';
  END IF;
  page := api.list_stock_movements(t,b,pg_temp.cfg('wh'),NULL,NULL,3);
  IF jsonb_array_length(page->'movements')<>3 OR (page->>'next')::bigint<>(page->'movements'->2->>'seq')::bigint THEN
    RAISE EXCEPTION 'Page one: %',page;
  END IF;
  page := api.list_stock_movements(t,b,pg_temp.cfg('wh'),NULL,(page->>'next')::bigint,100);
  IF jsonb_array_length(page->'movements')<>5 THEN RAISE EXCEPTION 'Page two: %',page; END IF;
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.list_stock_movements(%L,%L,NULL,NULL,0,10)$q$,t,b));
END;
$$;
RESET ROLE;

-- Outbox and audit carry identifiers and quantities, never costs (BRD-008).
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  IF (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='stock.moved')<>8 THEN
    RAISE EXCEPTION 'stock.moved events: %',(SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='stock.moved');
  END IF;
  IF EXISTS (SELECT FROM ops.outbox_events WHERE tenant_id=t AND event_type='stock.moved' AND payload::text ~* 'cost|5\.5') THEN
    RAISE EXCEPTION 'The outbox payload carries a cost';
  END IF;
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.receipt')<>5
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.issue')<>3 THEN
    RAISE EXCEPTION 'Receipt/issue audit trail incomplete';
  END IF;
  IF EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action IN ('inventory.receipt','inventory.issue')
    AND changes::text ~* 'unitCost|5\.5') THEN
    RAISE EXCEPTION 'The audit trail carries a cost';
  END IF;
END;
$$;

-- B joins tenant 1 as a reader (stock.read): reads the ledger, never moves stock.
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
  IF jsonb_array_length(api.list_stock_movements(t,b,NULL,NULL,NULL,100)->'movements')<>8 THEN RAISE EXCEPTION 'Reader cannot read the ledger'; END IF;
  IF api.ledger_check(t,b)->>'consistent'<>'true' THEN RAISE EXCEPTION 'Reader cannot check the ledger'; END IF;
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.receive_stock(%L,%L,%L,'1',NULL,NULL,%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.issue_stock(%L,%L,%L,'1','Sin permiso',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.stock_movements');
END;
$$;
RESET ROLE;

-- Archiving cannot slip past stock that exists only in the ledger (AT-15 with real movements).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('PT409','inventory_warehouse_in_use',format($q$SELECT api.archive_warehouse(%L,%L,%L,1,%L)$q$,t,b,pg_temp.cfg('wh'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_item_in_use',format($q$SELECT api.archive_stock_item(%L,%L,%L,1,%L)$q$,t,b,pg_temp.cfg('flour'),gen_random_uuid()));
END;
$$;
RESET ROLE;

-- Roles are not over-powered: no direct rewrite of movements, no execution of internals by callers.
DO $$
BEGIN
  IF has_function_privilege('authenticated','inventory.consume_reservations(uuid,uuid,uuid,uuid[],uuid)','EXECUTE')
    OR has_function_privilege('authenticated','inventory.post_movement(uuid,uuid,uuid,text,numeric,numeric,numeric,boolean,text,uuid,text,uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','api.receive_stock(uuid,uuid,uuid,text,text,text,uuid)','EXECUTE')
    OR NOT has_function_privilege('tavora_kds_writer','inventory.consume_reservations(uuid,uuid,uuid,uuid[],uuid)','EXECUTE')
    OR has_column_privilege('tavora_kds_writer','inventory.stock_reservations','consumed_qty','UPDATE') THEN
    RAISE EXCEPTION 'Ledger functions are over-exposed';
  END IF;
END;
$$;
ROLLBACK;
