-- RD-10.03 (FR-14, BRD-052, FE-022, SECX-019): weighted-average valuation per item and warehouse, FEFO issue by item,
-- unknown cost kept unknown, valuation check, isolation and privileges.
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
    'Valuation tests A','valuation-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('10000000-0000-4000-8000-000000000012',
    'Valuation tests B','valuation-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;


SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  today date := (statement_timestamp() AT TIME ZONE 'America/Tijuana')::date;
BEGIN
  PERFORM set_config('test.wh',api.create_warehouse(t,b,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId',true);
  PERFORM set_config('test.flour',api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.milk',api.create_stock_item(t,b,'LEC-001','Leche','l','ingredient',true,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.lot_soon',api.create_lot(t,b,pg_temp.cfg('milk'),'SOON',today+5,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_ok',api.create_lot(t,b,pg_temp.cfg('milk'),'OK',today+20,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_old',api.create_lot(t,b,pg_temp.cfg('milk'),'OLD',today-1,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_q',api.create_lot(t,b,pg_temp.cfg('milk'),'Q',today+30,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.b_flour',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('flour'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_soon',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_soon'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_ok',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_ok'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_old',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_old'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_q',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_q'),gen_random_uuid())->>'balanceId',true);
END;
$$;

-- Isolation: the other tenant's owner reaches nothing and the internals stay closed.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.issue_stock_fefo(%L,%L,%L,%L,'1','Prueba',%L)$q$,t,b,pg_temp.cfg('wh'),pg_temp.cfg('flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_stock_valuation(%L,%L,NULL,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.valuation_check(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.stock_valuations');
  PERFORM pg_temp.expect('42501',NULL,format($q$SELECT inventory.apply_valuation(%L,%L,%L,%L,1,1,true)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
END;
$$;

-- Weighted average on flour: 10 @ 5 and 10 @ 7 give 20 units worth 120 (average 6).
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v jsonb;
  m jsonb;
BEGIN
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','5','Compra 1',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','7','Compra 2',gen_random_uuid());
  v := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,10)->'valuations'->0;
  IF v->>'qty'<>'20' OR v->>'costedQty'<>'20' OR v->>'value'<>'120' OR v->>'averageCost'<>'6' OR v->>'unknownCostQty'<>'0' THEN
    RAISE EXCEPTION 'Weighted average after receipts is wrong: %',v;
  END IF;
  -- An issue leaves at the average cost.
  PERFORM api.issue_stock(t,b,pg_temp.cfg('b_flour'),'4','Merma de prueba',gen_random_uuid());
  m := api.list_stock_movements(t,b,NULL,pg_temp.cfg('flour'),NULL,1)->'movements'->0;
  IF m->>'unitCost'<>'6' OR m->>'costKnown'<>'true' THEN RAISE EXCEPTION 'Issue should leave at 6: %',m; END IF;
  IF m->>'costTotal'<>'24' THEN
    RAISE EXCEPTION 'Issue cost_total should be 24: %',m;
  END IF;
  v := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,10)->'valuations'->0;
  IF v->>'qty'<>'16' OR v->>'value'<>'96' OR v->>'averageCost'<>'6' THEN RAISE EXCEPTION 'After issue: %',v; END IF;
  -- Units received without a cost stay unvalued: they dilute nothing and the average stays 6.
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'4',NULL,'Donación',gen_random_uuid());
  v := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,10)->'valuations'->0;
  IF v->>'qty'<>'20' OR v->>'costedQty'<>'16' OR v->>'unknownCostQty'<>'4' OR v->>'value'<>'96' OR v->>'averageCost'<>'6' THEN
    RAISE EXCEPTION 'Unknown-cost receipt should stay unvalued: %',v;
  END IF;
  PERFORM api.issue_stock(t,b,pg_temp.cfg('b_flour'),'5','Uso de prueba',gen_random_uuid());
  v := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,10)->'valuations'->0;
  IF v->>'qty'<>'15' OR v->>'costedQty'<>'12' OR v->>'value'<>'72' THEN RAISE EXCEPTION 'Proportional issue: %',v; END IF;
  -- The last unit out absorbs the residue: the value returns to zero exactly.
  PERFORM api.issue_stock(t,b,pg_temp.cfg('b_flour'),'15','Vaciado de prueba',gen_random_uuid());
  v := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,10)->'valuations'->0;
  IF v->>'qty'<>'0' OR v->>'costedQty'<>'0' OR v->>'value'<>'0' OR v->'averageCost' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'Emptied item should carry no value: %',v;
  END IF;
  -- Unknown cost stays unknown: an issue with nothing costed records no cost, never zero.
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'3',NULL,'Sin costo',gen_random_uuid());
  PERFORM api.issue_stock(t,b,pg_temp.cfg('b_flour'),'1','Sin costo conocido',gen_random_uuid());
  m := api.list_stock_movements(t,b,NULL,pg_temp.cfg('flour'),NULL,1)->'movements'->0;
  IF m->>'costKnown'<>'false' OR m->'unitCost' IS DISTINCT FROM 'null'::jsonb
    OR m->'costTotal' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'Unknown cost must stay unknown: %',m;
  END IF;
END;
$$;

-- FEFO by item: soonest expiry first; expired and quarantined lots never serve.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  r jsonb;
  v jsonb;
BEGIN
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_soon'),'4','3','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_ok'),'3','2','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_old'),'5',NULL,'Vencido en bodega',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_q'),'2',NULL,'En revisión',gen_random_uuid());
  PERFORM api.set_lot_status(t,b,pg_temp.cfg('milk'),pg_temp.cfg('lot_q'),1,'quarantined','Muestra pendiente',gen_random_uuid());
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.issue_stock_fefo(%L,%L,%L,%L,'0','Salida',%L)$q$,t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.issue_stock_fefo(%L,%L,%L,%L,'1',NULL,%L)$q$,t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.issue_stock_fefo(%L,%L,%L,%L,'1','Salida',%L)$q$,t,b,gen_random_uuid(),pg_temp.cfg('milk'),gen_random_uuid()));
  -- 6 litres: 4 from SOON, then 2 from OK.
  r := api.issue_stock_fefo(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),'6','Consumo por vencimiento',op);
  IF jsonb_array_length(r->'movements')<>2 OR r->'movements'->0->>'lotCode'<>'SOON' OR r->'movements'->0->>'qtyDelta'<>'-4'
    OR r->'movements'->1->>'lotCode'<>'OK' OR r->'movements'->1->>'qtyDelta'<>'-2' THEN
    RAISE EXCEPTION 'FEFO order is wrong: %',r;
  END IF;
  IF r->>'costKnown'<>'true' OR r->>'costTotal'<>'7.71428571' THEN RAISE EXCEPTION 'FEFO cost is wrong: %',r; END IF;
  v := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,10);
  IF (SELECT x FROM jsonb_array_elements(v->'valuations') x WHERE x->>'sku'='LEC-001')->>'qty'<>'8'
    OR (SELECT x FROM jsonb_array_elements(v->'valuations') x WHERE x->>'sku'='LEC-001')->>'value'<>'10.28571429'
    OR (SELECT x FROM jsonb_array_elements(v->'valuations') x WHERE x->>'sku'='LEC-001')->>'costedQty'<>'4' THEN
    RAISE EXCEPTION 'Milk valuation after FEFO is wrong: %',v;
  END IF;
  -- Replaying the same operation changes nothing; another payload with the same key conflicts.
  IF api.issue_stock_fefo(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),'6','Consumo por vencimiento',op) IS DISTINCT FROM r THEN
    RAISE EXCEPTION 'FEFO replay must return the stored result';
  END IF;
  PERFORM pg_temp.expect('PT409','inventory_idempotency_conflict',format($q$SELECT api.issue_stock_fefo(%L,%L,%L,%L,'5','Consumo por vencimiento',%L)$q$,t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),op));
  IF jsonb_array_length(r->'movements')<>2 THEN RAISE EXCEPTION 'Replay posted again'; END IF;
  -- Only 1 litre is usable now (OK); the expired and quarantined litres do not serve, and nothing partial is posted.
  PERFORM pg_temp.expect('PT409','inventory_insufficient_stock',format($q$SELECT api.issue_stock_fefo(%L,%L,%L,%L,'2','Consumo',%L)$q$,t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),gen_random_uuid()));
  IF (SELECT x->>'qty' FROM jsonb_array_elements(api.list_stock_valuation(t,b,NULL,NULL,NULL,10)->'valuations') x WHERE x->>'sku'='LEC-001')<>'8' THEN
    RAISE EXCEPTION 'Failed FEFO issue left a partial effect';
  END IF;
  r := api.issue_stock_fefo(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),'1','Último litro usable',gen_random_uuid());
  IF jsonb_array_length(r->'movements')<>1 OR r->'movements'->0->>'lotCode'<>'OK' THEN RAISE EXCEPTION 'Last litre: %',r; END IF;
END;
$$;

-- Checks: valuation agrees with balances; reads page with a stable cursor; ledger still consistent.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  p1 jsonb;
  p2 jsonb;
BEGIN
  IF (api.valuation_check(t,b)->>'consistent')<>'true' OR (api.ledger_check(t,b)->>'consistent')<>'true' THEN
    RAISE EXCEPTION 'Projection and valuation must agree: % %',api.valuation_check(t,b),api.ledger_check(t,b);
  END IF;
  p1 := api.list_stock_valuation(t,b,NULL,NULL,NULL,1);
  IF jsonb_array_length(p1->'valuations')<>1 OR p1->'next' IS NULL OR jsonb_typeof(p1->'next')<>'object' THEN
    RAISE EXCEPTION 'First page should carry a cursor: %',p1;
  END IF;
  p2 := api.list_stock_valuation(t,b,NULL,(p1->'next'->>'warehouseId')::uuid,(p1->'next'->>'itemId')::uuid,1);
  IF jsonb_array_length(p2->'valuations')<>1 OR p2->'valuations'->0->>'itemId'=p1->'valuations'->0->>'itemId' OR p2->'next' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'Second page is wrong: %',p2;
  END IF;
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.list_stock_valuation(%L,%L,NULL,%L,NULL,5)$q$,t,b,gen_random_uuid()));
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF EXISTS (SELECT FROM ops.outbox_events WHERE tenant_id=pg_temp.tb() AND event_type='stock.moved'
    AND payload::text ~* '"(unit_?cost|cost_?total|cost|value)"') THEN RAISE EXCEPTION 'Outbox payload leaks cost'; END IF;
  IF EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='inventory.issue'
    AND changes::text ~* '"(unit_?cost|cost_?total|cost|value)"') THEN RAISE EXCEPTION 'Audit leaks cost'; END IF;
  IF has_function_privilege('authenticated','inventory.apply_valuation(uuid,uuid,uuid,uuid,numeric,numeric,boolean)','EXECUTE')
    OR has_function_privilege('anon','api.issue_stock_fefo(uuid,uuid,uuid,uuid,text,text,uuid)','EXECUTE')
    OR has_table_privilege('authenticated','inventory.stock_valuations','SELECT')
    OR has_table_privilege('tavora_kds_writer','inventory.stock_valuations','SELECT') THEN
    RAISE EXCEPTION 'Valuation objects are over-exposed';
  END IF;
END;
$$;
ROLLBACK;
