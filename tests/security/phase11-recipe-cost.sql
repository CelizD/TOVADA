-- RD-11.02 (FR-12, FR-13, FE-023, FE-024, FT-09, BRD-055): theoretical cost and ingredient yield of a recipe version.
-- Weighted average from the branch valuation, unknown cost never counted as zero, sub-recipes stored/virtual,
-- permissions (recipes + stock.read), isolation, audit without cost and privileges. One transaction, rolled back.
-- A = owner of tenant 1. B = owner of tenant 2, later a member of tenant 1 with limited permissions.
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
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000021','Cost A','cost-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000022','Cost B','cost-b','Norte','MXN','America/Tijuana','04:00') info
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
  -- Flour averages 25 per kg; sugar costs 30; milk arrives without cost.
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','20','Compra 1',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','30','Compra 2',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_sugar'),'5','30','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_milk'),'5',NULL,'Donación',gen_random_uuid());
END;
$$;

-- Isolation.
SELECT pg_temp.act('b');
DO $$
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_recipe_cost(%L,%L,%L)$q$,pg_temp.tb(),pg_temp.br(),gen_random_uuid()));
END;
$$;

-- Dough: 10 kg yield. 100 g net of flour at 80% yield needs 125 g gross (FT-09); 500 g of sugar.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  v uuid;
  c jsonb;
BEGIN
  r := api.create_recipe(t,b,'Masa base',NULL,pg_temp.cfg('dough_item'),'10','kg',gen_random_uuid());
  v := (r->>'versionId')::uuid;
  PERFORM set_config('test.dough_v',v::text,true);
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','100','unit','g','yield','0'))::text,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_recipe_draft(%L,%L,%L,1,'10','kg',NULL,%L::jsonb,'[]',%L)$q$,t,b,v,
    jsonb_build_array(jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','100','unit','g','yield','1.2'))::text,gen_random_uuid()));
  r := api.set_recipe_draft(t,b,v,1,'10','kg',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','100','unit','g','yield','0.8'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','500','unit','g')),'[]',gen_random_uuid());
  c := api.get_recipe_version(t,b,v);
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(c->'lines') x WHERE x->>'sku'='HAR-001' AND x->>'yield'='0.8')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(c->'lines') x WHERE x->>'sku'='AZU-001' AND x->>'yield'='1') THEN
    RAISE EXCEPTION 'Yield read: %',c;
  END IF;
  -- A draft can be costed: flour 125 g * 25/kg = 3.125, sugar 500 g * 30/kg = 15.
  c := api.get_recipe_cost(t,b,v);
  IF c->>'status'<>'draft' OR c->>'total'<>'18.125' OR (c->>'complete')::boolean IS NOT TRUE OR c->>'costPerYield'<>'1.8125' THEN
    RAISE EXCEPTION 'Cost: %',c;
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(c->'lines') x WHERE x->>'sku'='HAR-001' AND x->>'grossQty'='125'
      AND x->>'cost'='3.125' AND x->>'unitCost'='25' AND x->>'source'='inventory') THEN
    RAISE EXCEPTION 'Flour line: %',c;
  END IF;
  r := api.publish_recipe(t,b,v,(api.get_recipe_version(t,b,v)->>'rowVersion')::bigint,gen_random_uuid());
  c := api.get_recipe_cost(t,b,v);
  IF c->>'status'<>'published' OR c->>'total'<>'18.125' THEN RAISE EXCEPTION 'Published cost: %',c; END IF;
  -- A revision keeps the ingredient yield.
  r := api.new_recipe_revision(t,b,(api.get_recipe_version(t,b,v)->>'recipeId')::uuid,gen_random_uuid());
  c := api.get_recipe_cost(t,b,(r->>'versionId')::uuid);
  IF c->>'total'<>'18.125' OR c->>'status'<>'draft' THEN RAISE EXCEPTION 'Revision cost: %',c; END IF;
  PERFORM api.discard_recipe_draft(t,b,(r->>'versionId')::uuid,(r->>'rowVersion')::bigint,gen_random_uuid());
END;
$$;

-- Unknown cost is not zero: milk without cost makes the result incomplete and hides the per-yield figure.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v uuid;
  c jsonb;
BEGIN
  v := (api.create_recipe(t,b,'Natilla',NULL,pg_temp.cfg('nat_item'),'4','EA',gen_random_uuid())->>'versionId')::uuid;
  PERFORM api.set_recipe_draft(t,b,v,1,'4','EA',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('milk'),'qty','2','unit','l'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','100','unit','g')),'[]',gen_random_uuid());
  c := api.get_recipe_cost(t,b,v);
  IF (c->>'complete')::boolean IS NOT FALSE OR c->>'total'<>'3' OR jsonb_typeof(c->'costPerYield')<>'null' THEN
    RAISE EXCEPTION 'Incomplete cost: %',c;
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(c->'lines') x WHERE x->>'sku'='LEC-001' AND jsonb_typeof(x->'cost')='null' AND x->>'source'='unknown') THEN
    RAISE EXCEPTION 'Milk line: %',c;
  END IF;
END;
$$;

-- Sub-recipes. Stored without stock cost falls back to the recipe; with cost in stock it uses the stock; virtual follows the recipe.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v uuid;
  c jsonb;
  dough uuid := pg_temp.cfg('dough_v');
BEGIN
  v := (api.create_recipe(t,b,'Pan',NULL,pg_temp.cfg('bread_item'),'20','EA',gen_random_uuid())->>'versionId')::uuid;
  PERFORM api.set_recipe_draft(t,b,v,1,'20','EA',NULL,'[]',jsonb_build_array(
    jsonb_build_object('versionId',dough,'qty','2','unit','kg','mode','stored')),gen_random_uuid());
  c := api.get_recipe_cost(t,b,v);
  -- 2 kg of a 10 kg batch costing 18.125 = 3.625
  IF c->>'total'<>'3.625' OR c->'lines'->0->>'source'<>'recipe' OR c->'lines'->0->>'kind'<>'subrecipe' OR c->>'costPerYield'<>'0.18125' THEN
    RAISE EXCEPTION 'Stored fallback: %',c;
  END IF;
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_dough'),'5','4','Producción',gen_random_uuid());
  c := api.get_recipe_cost(t,b,v);
  IF c->>'total'<>'8' OR c->'lines'->0->>'source'<>'inventory' THEN RAISE EXCEPTION 'Stored from stock: %',c; END IF;

  v := (api.create_recipe(t,b,'Pastel',NULL,pg_temp.cfg('cake_item'),'1','EA',gen_random_uuid())->>'versionId')::uuid;
  PERFORM api.set_recipe_draft(t,b,v,1,'1','EA',NULL,'[]',jsonb_build_array(
    jsonb_build_object('versionId',dough,'qty','500','unit','g','mode','virtual')),gen_random_uuid());
  c := api.get_recipe_cost(t,b,v);
  -- 500 g of the 10 kg batch = 5% of 18.125 even if the dough has stock at another cost.
  IF c->>'total'<>'0.90625' OR c->'lines'->0->>'source'<>'recipe' OR c->>'costPerYield'<>'0.90625' THEN
    RAISE EXCEPTION 'Virtual: %',c;
  END IF;
  PERFORM set_config('test.cake_v',v::text,true);
END;
$$;

-- B joins tenant 1 with recipes.read only, then also stock.read.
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
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'recipe_reader','Lector de recetas','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id) SELECT t,role_id,id FROM core.permissions WHERE code IN ('recipes.read');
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
BEGIN
  -- The recipe is readable, its cost is not without stock.read.
  PERFORM api.get_recipe_version(t,b,pg_temp.cfg('dough_v'));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_recipe_cost(%L,%L,%L)$q$,t,b,pg_temp.cfg('dough_v')));
  RESET ROLE;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,pg_temp.cfg('reader_role'),id FROM core.permissions WHERE code='stock.read';
  SET LOCAL ROLE authenticated;
  IF api.get_recipe_cost(t,b,pg_temp.cfg('dough_v'))->>'total'<>'18.125' THEN RAISE EXCEPTION 'Reader with stock.read'; END IF;
  -- Stock alone is not enough either.
  RESET ROLE;
  DELETE FROM core.role_permissions WHERE role_id=pg_temp.cfg('reader_role') AND permission_id=(SELECT id FROM core.permissions WHERE code='recipes.read');
  SET LOCAL ROLE authenticated;
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_recipe_cost(%L,%L,%L)$q$,t,b,pg_temp.cfg('dough_v')));
END;
$$;

-- Other branch of the same tenant is not authorized, unknown versions are not found, audit carries no cost, privileges.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.get_recipe_cost(%L,%L,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_recipe_cost(%L,NULL,%L)$q$,t,pg_temp.cfg('dough_v')));
  RESET ROLE;
  IF EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action LIKE 'inventory.recipe%'
    AND changes::text ~* '"(unit_?cost|cost_?total|cost|value)"') THEN RAISE EXCEPTION 'Audit leaks cost'; END IF;
  IF has_function_privilege('authenticated','inventory.recipe_cost(uuid,uuid,uuid,integer)','EXECUTE')
    OR has_function_privilege('anon','api.get_recipe_cost(uuid,uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','inventory.get_recipe_cost(uuid,uuid,uuid)','EXECUTE')
    OR NOT has_function_privilege('authenticated','api.get_recipe_cost(uuid,uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Costing functions have wrong privileges';
  END IF;
END;
$$;
ROLLBACK;
