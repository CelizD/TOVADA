-- RD-11.03 (FR-12, FR-13, FR-14, BRD-020, BRD-052, FE-022, FE-024, SECX-019): production orders.
-- FEFO consumption of the ingredients, output at real cost, no double deduction (stored sub-recipe from its stock,
-- virtual one expanded), cost snapshot, idempotency, all-or-nothing, isolation, permissions, immutability and audit.
-- One transaction, rolled back. A = owner of tenant 1. B = owner of tenant 2, then a reader of tenant 1.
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
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000031','Prod A','prod-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000032','Prod B','prod-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;

SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM set_config('test.wh',api.create_warehouse(t,b,'ALM1','Almacén','storage',NULL,gen_random_uuid())->>'warehouseId',true);
  PERFORM set_config('test.flour',api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.sugar',api.create_stock_item(t,b,'AZU-001','Azúcar','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.milk',api.create_stock_item(t,b,'LEC-001','Leche','l','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.dough_item',api.create_stock_item(t,b,'MAS-001','Masa base','kg','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.bread_item',api.create_stock_item(t,b,'PAN-001','Pan','EA','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.cake_item',api.create_stock_item(t,b,'PAS-001','Pastel','EA','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.nat_item',api.create_stock_item(t,b,'NAT-001','Natilla','EA','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.b_flour',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('flour'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_sugar',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('sugar'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_milk',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_dough',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('dough_item'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_bread',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('bread_item'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_cake',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('cake_item'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_nat',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('nat_item'),NULL,gen_random_uuid())->>'balanceId',true);
  -- Flour averages 25 per kg; sugar 30; milk arrives without cost.
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','20','Compra 1',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','30','Compra 2',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_sugar'),'5','30','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_milk'),'5',NULL,'Donación',gen_random_uuid());
END;
$$;

-- Recipes: dough (10 kg: flour 100 g net at 80 % yield, sugar 500 g), bread (20 EA: 2 kg dough stored, sugar 100 g),
-- cake (1 EA: 500 g of dough, virtual), natilla (4 EA: milk, sugar) and an unpublished draft.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  v uuid;
  row_v bigint;
BEGIN
  v := (api.create_recipe(t,b,'Masa base',NULL,pg_temp.cfg('dough_item'),'10','kg',gen_random_uuid())->>'versionId')::uuid;
  r := api.set_recipe_draft(t,b,v,1,'10','kg',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','100','unit','g','yield','0.8'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','500','unit','g')),'[]',gen_random_uuid());
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.dough_v',v::text,true);

  v := (api.create_recipe(t,b,'Pan',NULL,pg_temp.cfg('bread_item'),'20','EA',gen_random_uuid())->>'versionId')::uuid;
  r := api.set_recipe_draft(t,b,v,1,'20','EA',NULL,
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','100','unit','g')),
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('dough_v'),'qty','2','unit','kg','mode','stored')),gen_random_uuid());
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.bread_v',v::text,true);

  v := (api.create_recipe(t,b,'Pastel',NULL,pg_temp.cfg('cake_item'),'1','EA',gen_random_uuid())->>'versionId')::uuid;
  r := api.set_recipe_draft(t,b,v,1,'1','EA',NULL,'[]',
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('dough_v'),'qty','500','unit','g','mode','virtual')),gen_random_uuid());
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.cake_v',v::text,true);

  v := (api.create_recipe(t,b,'Natilla',NULL,pg_temp.cfg('nat_item'),'4','EA',gen_random_uuid())->>'versionId')::uuid;
  r := api.set_recipe_draft(t,b,v,1,'4','EA',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('milk'),'qty','2','unit','l'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','100','unit','g')),'[]',gen_random_uuid());
  PERFORM set_config('test.nat_draft',v::text,true);
END;
$$;

-- Isolation.
SELECT pg_temp.act('b');
DO $$
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1',NULL,%L)$q$,
    pg_temp.tb(),pg_temp.br(),pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_production_orders(%L,%L,NULL,NULL,10)$q$,pg_temp.tb(),pg_temp.br()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_production_order(%L,%L,%L)$q$,pg_temp.tb(),pg_temp.br(),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.production_orders');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.production_order_lines');
END;
$$;

-- Dough, 2 batches: flour 2 x 125 g = 0.25 kg (6.25), sugar 1 kg (30); 20 kg out at 36.25 / 20 = 1.8125.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  r jsonb;
  r2 jsonb;
  g jsonb;
BEGIN
  -- Validation first.
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'0',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1','0',%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1e2',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  -- The output balance must belong to the finished item; the version must exist and be published.
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1',NULL,%L)$q$,t,b,gen_random_uuid(),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_recipe_not_published',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1',NULL,%L)$q$,t,b,pg_temp.cfg('nat_draft'),pg_temp.cfg('wh'),pg_temp.cfg('b_nat'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),gen_random_uuid(),pg_temp.cfg('b_dough'),gen_random_uuid()));
  -- All or nothing: 1000 batches need far more flour than exists.
  PERFORM pg_temp.expect('PT409','inventory_insufficient_stock',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1000',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  IF (SELECT count(*) FROM api.list_stock_movements(t,b,NULL,NULL,NULL,100) x) IS NULL THEN NULL; END IF;
  g := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,50);
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(g->'valuations') x WHERE x->>'itemId'=pg_temp.cfg('flour')::text AND x->>'qty'='20' AND x->>'value'<>'0') THEN
    RAISE EXCEPTION 'Failed production changed the stock: %',g;
  END IF;

  r := api.produce(t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),'2',NULL,op);
  IF (r->>'costComplete')::boolean IS NOT TRUE OR r->>'totalCost'<>'36.25' OR r->>'unitCost'<>'1.8125'
    OR r->>'actualQty'<>'20' OR r->>'plannedQty'<>'20' OR (r->>'lines')::int<>2 THEN
    RAISE EXCEPTION 'Dough order: %',r;
  END IF;
  PERFORM set_config('test.order_dough',r->>'orderId',true);
  -- Same operation and payload: same result and no second consumption. Other payload: conflict.
  r2 := api.produce(t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),'2',NULL,op);
  IF r2<>r THEN RAISE EXCEPTION 'Replay differs: % vs %',r,r2; END IF;
  PERFORM pg_temp.expect('PT409','inventory_idempotency_conflict',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'3',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),op));

  g := api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,50);
  -- Flour 20 - 0.25, sugar 5 - 1, dough 20 kg at 1.8125.
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(g->'valuations') x WHERE x->>'itemId'=pg_temp.cfg('flour')::text AND x->>'qty'='19.75')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'valuations') x WHERE x->>'itemId'=pg_temp.cfg('sugar')::text AND x->>'qty'='4')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'valuations') x WHERE x->>'itemId'=pg_temp.cfg('dough_item')::text
      AND x->>'qty'='20' AND x->>'value'='36.25' AND x->>'averageCost'='1.8125') THEN
    RAISE EXCEPTION 'Stock after dough: %',g;
  END IF;
  g := api.get_production_order(t,b,(r->>'orderId')::uuid);
  IF g->>'status'<>'completed' OR g->>'totalCost'<>'36.25' OR g->>'outputSku'<>'MAS-001' OR jsonb_array_length(g->'lines')<>2
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='HAR-001' AND x->>'qty'='0.25' AND x->>'costTotal'='6.25')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='AZU-001' AND x->>'qty'='1' AND x->>'costTotal'='30') THEN
    RAISE EXCEPTION 'Order read: %',g;
  END IF;
END;
$$;

-- Real output below the plan: the loss stays in the unit cost (19 kg out of 20 planned).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  r := api.produce(t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),'2','19',gen_random_uuid());
  IF r->>'plannedQty'<>'20' OR r->>'actualQty'<>'19' OR r->>'totalCost'<>'36.25' OR r->>'unitCost'<>'1.90789474' THEN
    RAISE EXCEPTION 'Loss in cost: %',r;
  END IF;
  -- Dough now: 39 kg worth 72.5000 (36.25 + round(19*1.90789474,8) = 36.25000006).
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,50)->'valuations') x
    WHERE x->>'itemId'=pg_temp.cfg('dough_item')::text AND x->>'qty'='39' AND (x->>'value')::numeric BETWEEN 72.49999 AND 72.50001) THEN
    RAISE EXCEPTION 'Dough valuation';
  END IF;
END;
$$;

-- Bread: dough comes from its stock (not from flour again). 2 kg * ~1.8479 + 0.1 kg sugar.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  flour_before numeric;
  g jsonb;
BEGIN
  flour_before := (SELECT (x->>'qty')::numeric FROM jsonb_array_elements(api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,50)->'valuations') x
    WHERE x->>'itemId'=pg_temp.cfg('flour')::text);
  r := api.produce(t,b,pg_temp.cfg('bread_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_bread'),'1',NULL,gen_random_uuid());
  g := api.get_production_order(t,b,(r->>'orderId')::uuid);
  IF jsonb_array_length(g->'lines')<>2
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='MAS-001' AND x->>'qty'='2')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='AZU-001' AND x->>'qty'='0.1')
    OR EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='HAR-001') THEN
    RAISE EXCEPTION 'Stored sub-recipe must use the dough stock only: %',g;
  END IF;
  IF (SELECT (x->>'qty')::numeric FROM jsonb_array_elements(api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,50)->'valuations') x
      WHERE x->>'itemId'=pg_temp.cfg('flour')::text)<>flour_before THEN
    RAISE EXCEPTION 'Flour was deducted twice';
  END IF;
  IF (r->>'costComplete')::boolean IS NOT TRUE OR r->>'actualQty'<>'20' THEN RAISE EXCEPTION 'Bread: %',r; END IF;
  -- 2 kg of dough at 72.50000006 / 39 = 1.85897436 per kg (3.71794872) plus 3 of sugar.
  IF (r->>'totalCost')::numeric NOT BETWEEN 6.7179 AND 6.7180 THEN RAISE EXCEPTION 'Bread cost: %',r; END IF;
END;
$$;

-- Cake: a virtual sub-recipe expands into the ingredients of the dough, in proportion (5 % of the batch).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  g jsonb;
BEGIN
  r := api.produce(t,b,pg_temp.cfg('cake_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_cake'),'1',NULL,gen_random_uuid());
  g := api.get_production_order(t,b,(r->>'orderId')::uuid);
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='HAR-001' AND x->>'qty'='0.00625')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='AZU-001' AND x->>'qty'='0.025')
    OR EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='MAS-001') THEN
    RAISE EXCEPTION 'Virtual sub-recipe: %',g;
  END IF;
  -- 0.00625 kg * 25 + 0.025 kg * 30 = 0.90625, rounded per line to 8 decimals.
  IF r->>'totalCost'<>'0.90625' OR r->>'unitCost'<>'0.90625' THEN RAISE EXCEPTION 'Cake cost: %',r; END IF;
END;
$$;

-- Unknown cost stays unknown: the milk has no cost, so the order is incomplete and the output has no cost.
-- (The natilla draft is published here to produce it.)
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  g jsonb;
  v uuid := pg_temp.cfg('nat_draft');
BEGIN
  r := api.get_recipe_version(t,b,v);
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  r := api.produce(t,b,v,pg_temp.cfg('wh'),pg_temp.cfg('b_nat'),'1',NULL,gen_random_uuid());
  IF (r->>'costComplete')::boolean IS NOT FALSE OR jsonb_typeof(r->'totalCost')<>'null' OR jsonb_typeof(r->'unitCost')<>'null' THEN
    RAISE EXCEPTION 'Incomplete cost must be null: %',r;
  END IF;
  g := api.get_production_order(t,b,(r->>'orderId')::uuid);
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='LEC-001' AND (x->>'costKnown')::boolean IS FALSE AND jsonb_typeof(x->'costTotal')='null')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='AZU-001' AND (x->>'costKnown')::boolean) THEN
    RAISE EXCEPTION 'Natilla lines: %',g;
  END IF;
  -- The output keeps unknown cost in the valuation instead of a made-up one.
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.list_stock_valuation(t,b,pg_temp.cfg('wh'),NULL,NULL,50)->'valuations') x
    WHERE x->>'itemId'=pg_temp.cfg('nat_item')::text AND x->>'qty'='4' AND x->>'costedQty'='0' AND x->>'value'='0') THEN
    RAISE EXCEPTION 'Natilla valuation';
  END IF;
END;
$$;

-- The ledger and the valuation still agree, and the movements show production with its source.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  IF (api.ledger_check(t,b)->>'consistent')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Ledger: %',api.ledger_check(t,b); END IF;
  IF (api.valuation_check(t,b)->>'consistent')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'Valuation: %',api.valuation_check(t,b); END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.list_stock_movements(t,b,NULL,pg_temp.cfg('dough_item'),NULL,100)->'movements') x
    WHERE x->>'kind'='production_in' AND x->>'sourceType'='production' AND x->>'sourceId'=current_setting('test.order_dough')) THEN
    RAISE EXCEPTION 'Production movement not listed';
  END IF;
  IF jsonb_array_length(api.list_production_orders(t,b,NULL,NULL,2)->'orders')<>2
    OR api.list_production_orders(t,b,NULL,NULL,2)->'next' IS NULL
    OR jsonb_typeof(api.list_production_orders(t,b,NULL,NULL,50)->'next')<>'null'
    OR jsonb_array_length(api.list_production_orders(t,b,NULL,NULL,50)->'orders')<>5 THEN
    RAISE EXCEPTION 'Order listing: %',api.list_production_orders(t,b,NULL,NULL,50);
  END IF;
END;
$$;

-- B joins tenant 1 as a reader (stock.read) and cannot produce; with stock.move it can.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  RESET ROLE;
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'prod_reader','Lector','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id) SELECT t,role_id,id FROM core.permissions WHERE code IN ('stock.read','recipes.read');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
  PERFORM set_config('test.reader_role',role_id::text,true);
  SET LOCAL ROLE authenticated;
END;
$$;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  PERFORM api.list_production_orders(t,b,NULL,NULL,10);
  PERFORM api.get_production_order(t,b,pg_temp.cfg('order_dough'));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.produce(%L,%L,%L,%L,%L,'1',NULL,%L)$q$,t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),gen_random_uuid()));
  RESET ROLE;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,pg_temp.cfg('reader_role'),id FROM core.permissions WHERE code='stock.move';
  SET LOCAL ROLE authenticated;
  r := api.produce(t,b,pg_temp.cfg('dough_v'),pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),'1',NULL,gen_random_uuid());
  IF r->>'unitCost' IS NULL THEN RAISE EXCEPTION 'Operator production: %',r; END IF;
END;
$$;

-- Immutability (even for the table owner), audit without costs and privileges.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  RESET ROLE;
  PERFORM pg_temp.expect('PT409','production_order_immutable',format($q$UPDATE inventory.production_orders SET unit_cost=0 WHERE id=%L$q$,pg_temp.cfg('order_dough')));
  PERFORM pg_temp.expect('PT409','production_order_immutable',format($q$DELETE FROM inventory.production_orders WHERE id=%L$q$,pg_temp.cfg('order_dough')));
  PERFORM pg_temp.expect('PT409','production_order_immutable',format($q$UPDATE inventory.production_order_lines SET qty=1 WHERE order_id=%L$q$,pg_temp.cfg('order_dough')));
  PERFORM pg_temp.expect('PT409','production_order_immutable','TRUNCATE inventory.production_orders CASCADE');
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.production')<6 THEN
    RAISE EXCEPTION 'Production audit is incomplete';
  END IF;
  IF EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action='inventory.production'
    AND changes::text ~* '"(unit_?cost|cost_?total|total_?cost|cost|value)"') THEN RAISE EXCEPTION 'Audit leaks cost'; END IF;
  IF has_function_privilege('authenticated','inventory.production_plan(uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','api.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid)','EXECUTE')
    OR has_function_privilege('anon','inventory.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid)','EXECUTE')
    OR has_table_privilege('authenticated','inventory.production_orders','SELECT')
    OR has_table_privilege('authenticated','inventory.production_order_lines','INSERT')
    OR has_table_privilege('tavora_order_writer','inventory.production_orders','SELECT')
    OR has_table_privilege('tavora_kds_writer','inventory.production_orders','INSERT')
    OR has_table_privilege('tavora_inventory_writer','inventory.production_orders','UPDATE')
    OR has_table_privilege('tavora_inventory_writer','inventory.production_orders','DELETE')
    OR NOT has_function_privilege('authenticated','api.produce(uuid,uuid,uuid,uuid,uuid,text,text,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Production objects have wrong privileges';
  END IF;
END;
$$;
ROLLBACK;
