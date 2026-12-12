-- RD-11.04 (FR-12, FR-13, FR-14, BRD-027, FE-023, AT-12, AT-X08): the POS reserves what a recipe really needs.
-- Ingredient yield (gross = net / yield), stored sub-recipes from the stock of their finished item, virtual ones
-- expanded in proportion, nothing counted twice, all or nothing, consumption of the reservations by the kitchen with
-- real cost, a cashier without stock permissions, isolation and privileges. One transaction, rolled back.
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
  SELECT api.onboard_company('11000000-0000-4000-8000-000000000041','POS expansion','pos-exp','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;

-- Catalog: one prepared product with two variants (bread with a stored dough, cake with a virtual one).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  category uuid;
  product uuid;
  v1 uuid;
  v2 uuid;
  tax_rule uuid;
  at_now timestamptz := statement_timestamp();
BEGIN
  category := api.create_catalog_item(t,'categories','Panadería');
  PERFORM api.change_catalog_lifecycle(t,'categories',category,1,'activate');
  product := api.create_catalog_item(t,'products','Pan',category,'PAN-P','prepared');
  v1 := api.create_catalog_item(t,'variants','Pan chico',product,'PAN-1');
  v2 := api.create_catalog_item(t,'variants','Pastel',product,'PAS-1');
  tax_rule := api.create_publication_tax_rule(t,'EXP-DEMO','Regla sintética','Solo pruebas','transfer','0.16',false);
  PERFORM api.schedule_variant_revision(t,v1,NULL,1,at_now,'MXN','30.00');
  PERFORM api.schedule_variant_revision(t,v1,b,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(t,b,v1,3,tax_rule,'pos');
  PERFORM api.schedule_variant_revision(t,v2,NULL,1,at_now,'MXN','80.00');
  PERFORM api.schedule_variant_revision(t,v2,b,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(t,b,v2,3,tax_rule,'pos');
  PERFORM set_config('test.v_bread',v1::text,true);
  PERFORM set_config('test.v_cake',v2::text,true);

  PERFORM set_config('test.wh',api.create_warehouse(t,b,'ALM1','Almacén','kitchen',NULL,gen_random_uuid())->>'warehouseId',true);
  PERFORM set_config('test.flour',api.create_stock_item(t,b,'HAR-001','Harina','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.sugar',api.create_stock_item(t,b,'AZU-001','Azúcar','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.dough_item',api.create_stock_item(t,b,'MAS-001','Masa base','kg','finished',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.b_flour',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('flour'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_sugar',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('sugar'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_dough',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('dough_item'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'20','25','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_sugar'),'10','30','Compra',gen_random_uuid());
END;
$$;

-- Dough (10 kg: flour 100 g net at 80 %, sugar 500 g), then two batches are produced: 20 kg at 1.8125 per kg.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  v uuid;
  r jsonb;
BEGIN
  r := api.create_recipe(t,b,'Masa base',NULL,pg_temp.cfg('dough_item'),'10','kg',gen_random_uuid());
  v := (r->>'versionId')::uuid;
  PERFORM set_config('test.dough_recipe',r->>'recipeId',true);
  r := api.set_recipe_draft(t,b,v,1,'10','kg',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','100','unit','g','yield','0.8'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','500','unit','g')),'[]',gen_random_uuid());
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.dough_v',v::text,true);
  r := api.produce(t,b,v,pg_temp.cfg('wh'),pg_temp.cfg('b_dough'),'2',NULL,gen_random_uuid());
  IF r->>'unitCost'<>'1.8125' THEN RAISE EXCEPTION 'Dough: %',r; END IF;
  PERFORM set_config('test.po_before',api.get_production_order(t,b,(r->>'orderId')::uuid)::text,true);
  PERFORM set_config('test.po',r->>'orderId',true);

  -- Bread (1 EA): flour 0.1 kg net at 80 %, sugar 0.05 kg and 0.2 kg of dough from stock.
  r := api.create_recipe(t,b,'Pan chico',pg_temp.cfg('v_bread'),NULL,'1','EA',gen_random_uuid());
  v := (r->>'versionId')::uuid;
  PERFORM set_config('test.bread_recipe',r->>'recipeId',true);
  r := api.set_recipe_draft(t,b,v,1,'1','EA',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','0.1','unit','kg','yield','0.8'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','0.05','unit','kg')),
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('dough_v'),'qty','0.2','unit','kg','mode','stored')),gen_random_uuid());
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.bread_v',v::text,true);

  -- Cake (1 EA): only 500 g of the dough, virtual (5 % of a batch).
  v := (api.create_recipe(t,b,'Pastel',pg_temp.cfg('v_cake'),NULL,'1','EA',gen_random_uuid())->>'versionId')::uuid;
  r := api.set_recipe_draft(t,b,v,1,'1','EA',NULL,'[]',
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('dough_v'),'qty','500','unit','g','mode','virtual')),gen_random_uuid());
  PERFORM api.publish_recipe(t,b,v,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.cake_v',v::text,true);
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  INSERT INTO inventory.pos_recipe_sources (tenant_id,branch_id,variant_id,recipe_version_id,warehouse_id)
  VALUES (t,b,pg_temp.cfg('v_bread'),pg_temp.cfg('bread_v'),pg_temp.cfg('wh')),
    (t,b,pg_temp.cfg('v_cake'),pg_temp.cfg('cake_v'),pg_temp.cfg('wh'));
END;
$$;

-- Drafts and confirmation as the owner.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM set_config('test.o_bread',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_bread'),'quantity','2','modifierIds','[]'::jsonb)))::text,true);
  PERFORM set_config('test.o_cake',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_cake'),'quantity','1','modifierIds','[]'::jsonb)))::text,true);
  PERFORM set_config('test.o_big',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_bread'),'quantity','100','modifierIds','[]'::jsonb)))::text,true);
  PERFORM set_config('test.o_cashier',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_bread'),'quantity','1','modifierIds','[]'::jsonb)))::text,true);
  -- 100 breads need 20 kg of dough but only 20 - 0 are free once the first order holds 0.4: refused, nothing held.
  PERFORM api.confirm_pos_order(t,b,pg_temp.cfg('o_bread'),1,gen_random_uuid());
END;
$$;
RESET ROLE;

-- 2 breads: flour 2 x 0.125 = 0.25, sugar 0.1 and dough 0.4 (the flour of the dough is NOT reserved again).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  actual jsonb;
BEGIN
  SELECT jsonb_object_agg(i.sku,r.qty) INTO actual FROM inventory.stock_reservations r
  JOIN inventory.stock_balances sb ON sb.tenant_id=r.tenant_id AND sb.branch_id=r.branch_id AND sb.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.id=r.order_line_id
  WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o_bread');
  IF actual IS DISTINCT FROM '{"AZU-001":0.100000,"HAR-001":0.250000,"MAS-001":0.400000}'::jsonb THEN
    RAISE EXCEPTION 'Bread reservations: %',actual;
  END IF;
END;
$$;

-- Cake: the virtual dough is expanded into its ingredients (flour 0.00625, sugar 0.025) and the dough stock is untouched.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
SELECT api.confirm_pos_order(pg_temp.tb(),pg_temp.br(),pg_temp.cfg('o_cake'),1,gen_random_uuid())->>'status' AS status \gset
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  actual jsonb;
BEGIN
  SELECT jsonb_object_agg(i.sku,r.qty) INTO actual FROM inventory.stock_reservations r
  JOIN inventory.stock_balances sb ON sb.tenant_id=r.tenant_id AND sb.branch_id=r.branch_id AND sb.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.id=r.order_line_id
  WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o_cake');
  IF actual IS DISTINCT FROM '{"AZU-001":0.025000,"HAR-001":0.006250}'::jsonb THEN
    RAISE EXCEPTION 'Cake reservations: %',actual;
  END IF;
END;
$$;

-- All or nothing: 100 breads need 20 kg of dough, 0.4 are already held; the order stays a draft with no reservation.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  before integer;
BEGIN
  RESET ROLE;
  before := (SELECT count(*) FROM inventory.stock_reservations WHERE tenant_id=t);
  SET LOCAL ROLE authenticated;
  PERFORM pg_temp.expect('PT409','order_confirm_insufficient_stock',format($q$SELECT api.confirm_pos_order(%L,%L,%L,1,%L)$q$,t,b,pg_temp.cfg('o_big'),gen_random_uuid()));
  RESET ROLE;
  IF (SELECT count(*) FROM inventory.stock_reservations WHERE tenant_id=t)<>before
    OR (SELECT status FROM sales.orders WHERE tenant_id=t AND id=pg_temp.cfg('o_big'))<>'draft' THEN
    RAISE EXCEPTION 'A refused order left reservations or changed state';
  END IF;
  SET LOCAL ROLE authenticated;
END;
$$;
RESET ROLE;

-- AT-12 / AT-X08: new revisions of the bread and of the dough are published AFTER the sale was confirmed and before the
-- kitchen consumes it. The sale keeps the revision it was confirmed with, its reservations do not move, and the history
-- of the production (version, lines, cost) is exactly what it was.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  rev jsonb;
  r jsonb;
  v1_total text;
  v2_total text;
BEGIN
  v1_total := api.get_recipe_cost(t,b,pg_temp.cfg('dough_v'))->>'total';
  rev := api.new_recipe_revision(t,b,pg_temp.cfg('bread_recipe'),gen_random_uuid());
  r := api.set_recipe_draft(t,b,(rev->>'versionId')::uuid,1,'1','EA',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','0.5','unit','kg','yield','0.8'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','0.05','unit','kg')),
    jsonb_build_array(jsonb_build_object('versionId',pg_temp.cfg('dough_v'),'qty','0.2','unit','kg','mode','stored')),gen_random_uuid());
  PERFORM api.publish_recipe(t,b,(rev->>'versionId')::uuid,(r->>'rowVersion')::bigint,gen_random_uuid());
  PERFORM set_config('test.bread_v2',rev->>'versionId',true);
  rev := api.new_recipe_revision(t,b,pg_temp.cfg('dough_recipe'),gen_random_uuid());
  r := api.set_recipe_draft(t,b,(rev->>'versionId')::uuid,1,'10','kg',NULL,jsonb_build_array(
    jsonb_build_object('itemId',pg_temp.cfg('flour'),'qty','200','unit','g','yield','0.8'),
    jsonb_build_object('itemId',pg_temp.cfg('sugar'),'qty','500','unit','g')),'[]',gen_random_uuid());
  PERFORM api.publish_recipe(t,b,(rev->>'versionId')::uuid,(r->>'rowVersion')::bigint,gen_random_uuid());
  v2_total := api.get_recipe_cost(t,b,(rev->>'versionId')::uuid)->>'total';
  IF v1_total IS NULL OR v2_total IS NULL OR v1_total=v2_total THEN
    RAISE EXCEPTION 'The new dough revision must cost differently (% vs %)',v1_total,v2_total;
  END IF;
  IF api.get_recipe_cost(t,b,pg_temp.cfg('dough_v'))->>'total' IS DISTINCT FROM v1_total THEN
    RAISE EXCEPTION 'Revision 1 of the dough changed its cost';
  END IF;
  -- The finished production keeps its version, its lines and its cost.
  IF api.get_production_order(t,b,pg_temp.cfg('po')) IS DISTINCT FROM current_setting('test.po_before')::jsonb THEN
    RAISE EXCEPTION 'A later revision changed the production history';
  END IF;
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  actual jsonb;
BEGIN
  SELECT jsonb_object_agg(i.sku,r.qty) INTO actual FROM inventory.stock_reservations r
  JOIN inventory.stock_balances sb ON sb.tenant_id=r.tenant_id AND sb.branch_id=r.branch_id AND sb.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.id=r.order_line_id
  WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o_bread');
  IF actual IS DISTINCT FROM '{"AZU-001":0.100000,"HAR-001":0.250000,"MAS-001":0.400000}'::jsonb THEN
    RAISE EXCEPTION 'A later revision moved the reservations of a confirmed sale: %',actual;
  END IF;
  IF EXISTS (SELECT FROM sales.order_lines l WHERE l.tenant_id=t AND l.order_id=pg_temp.cfg('o_bread')
    AND l.recipe_version_id IS DISTINCT FROM pg_temp.cfg('bread_v')) THEN
    RAISE EXCEPTION 'The confirmed line must keep the revision it was confirmed with';
  END IF;
END;
$$;

-- The kitchen consumes the reservations of the bread: ingredients and dough leave once, the dough at its real cost.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  actor uuid;
  lines uuid[];
  consumed integer;
  q jsonb;
BEGIN
  PERFORM pg_temp.act('a');
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=t AND m.user_id=(current_setting('test.claims_a')::jsonb->>'sub')::uuid;
  SELECT array_agg(l.id) INTO lines FROM sales.order_lines l WHERE l.tenant_id=t AND l.order_id=pg_temp.cfg('o_bread');
  -- The KDS consumes as the owner of that command; postgres is not a superuser on the managed platform, so it joins the role for this block.
  EXECUTE 'GRANT tavora_kds_writer TO postgres';
  SET LOCAL ROLE tavora_kds_writer;
  consumed := inventory.consume_reservations(t,b,actor,lines,gen_random_uuid());
  RESET ROLE;
  EXECUTE 'REVOKE tavora_kds_writer FROM postgres';
  IF consumed<>3 THEN RAISE EXCEPTION 'Consumed % reservations',consumed; END IF;
  SELECT jsonb_object_agg(i.sku,jsonb_build_array(sb.qty,sb.reserved)) INTO q FROM inventory.stock_balances sb
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id WHERE sb.tenant_id=t;
  -- flour 20 - 0.25 (production) - 0.25 (bread) = 19.5 with 0.00625 still held for the cake; sugar 10 - 1 - 0.1;
  -- dough 20 - 0.4 = 19.6.
  IF q IS DISTINCT FROM '{"HAR-001":[19.500000,0.006250],"AZU-001":[8.900000,0.025000],"MAS-001":[19.600000,0.000000]}'::jsonb THEN
    RAISE EXCEPTION 'Balances after consumption: %',q;
  END IF;
  IF NOT EXISTS (SELECT FROM inventory.stock_movements m JOIN inventory.stock_balances sb ON sb.tenant_id=m.tenant_id AND sb.id=m.balance_id
    WHERE m.tenant_id=t AND m.kind='consumption' AND sb.stock_item_id=pg_temp.cfg('dough_item') AND m.qty_delta=-0.4
      AND m.cost_known AND m.cost_total=0.725) THEN
    RAISE EXCEPTION 'Dough consumption must carry its cost (0.4 kg x 1.8125)';
  END IF;
  -- Consuming again does nothing (BRD-027).
  EXECUTE 'GRANT tavora_kds_writer TO postgres';
  SET LOCAL ROLE tavora_kds_writer;
  IF inventory.consume_reservations(t,b,actor,lines,gen_random_uuid())<>0 THEN RAISE EXCEPTION 'Consumed twice'; END IF;
  RESET ROLE;
  EXECUTE 'REVOKE tavora_kds_writer FROM postgres';
  IF (api.ledger_check(t,b)) IS NULL THEN NULL; END IF;
END;
$$;

-- A cashier with no stock permissions confirms through the same path (the plan is read by definers, not by the cashier).
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'cashier_exp','Cajero','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions WHERE code IN ('orders.create','orders.read','orders.confirm')
    OR (code LIKE '%.read' AND code NOT LIKE 'stock%' AND code NOT LIKE 'recipes%' AND code NOT LIKE 'warehouses%'
      AND code NOT LIKE 'finance%' AND code NOT LIKE 'cash%');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
END;
$$;
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  d uuid;
BEGIN
  d := api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_bread'),'quantity','1','modifierIds','[]'::jsonb)));
  IF api.confirm_pos_order(t,b,d,1,gen_random_uuid())->>'status' IS DISTINCT FROM 'confirmed' THEN
    RAISE EXCEPTION 'The cashier could not confirm';
  END IF;
  PERFORM set_config('test.o_cashier2',d::text,true);
  -- The cashier still cannot read the stock plan or the recipe commands.
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.get_recipe_cost(%L,%L,%L)$q$,t,b,pg_temp.cfg('bread_v')));
  PERFORM pg_temp.expect('42501',NULL,format($q$SELECT inventory.recipe_sub_plan(%L,%L)$q$,t,pg_temp.cfg('bread_v')));
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  actual jsonb;
BEGIN
  SELECT jsonb_object_agg(i.sku,r.qty) INTO actual FROM inventory.stock_reservations r
  JOIN inventory.stock_balances sb ON sb.tenant_id=r.tenant_id AND sb.branch_id=r.branch_id AND sb.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.id=r.order_line_id
  WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o_cashier2');
  IF actual IS DISTINCT FROM '{"AZU-001":0.050000,"HAR-001":0.125000,"MAS-001":0.200000}'::jsonb THEN
    RAISE EXCEPTION 'Cashier reservations: %',actual;
  END IF;
  IF has_function_privilege('authenticated','inventory.recipe_sub_plan(uuid,uuid)','EXECUTE')
    OR has_function_privilege('anon','inventory.recipe_sub_plan(uuid,uuid)','EXECUTE')
    OR NOT has_function_privilege('tavora_order_writer','inventory.recipe_sub_plan(uuid,uuid)','EXECUTE')
    OR has_function_privilege('tavora_kds_writer','inventory.recipe_sub_plan(uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'recipe_sub_plan has wrong privileges';
  END IF;
END;
$$;
-- The owner repoints the product to revision 2: a sale confirmed before keeps revision 1, a sale confirmed after uses 2.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM set_config('test.o_old',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_bread'),'quantity','1','modifierIds','[]'::jsonb)))::text,true);
  PERFORM set_config('test.o_new',api.save_order_draft(t,b,gen_random_uuid(),jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'variantId',pg_temp.cfg('v_bread'),'quantity','1','modifierIds','[]'::jsonb)))::text,true);
  PERFORM api.confirm_pos_order(t,b,pg_temp.cfg('o_old'),1,gen_random_uuid());
END;
$$;
RESET ROLE;
UPDATE inventory.pos_recipe_sources SET recipe_version_id=current_setting('test.bread_v2')::uuid
WHERE tenant_id=current_setting('test.tenant')::uuid AND variant_id=current_setting('test.v_bread')::uuid;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
SELECT api.confirm_pos_order(pg_temp.tb(),pg_temp.br(),pg_temp.cfg('o_new'),1,gen_random_uuid())->>'status' AS status \gset
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  old_res jsonb;
  new_res jsonb;
BEGIN
  SELECT jsonb_object_agg(i.sku,r.qty) INTO old_res FROM inventory.stock_reservations r
  JOIN inventory.stock_balances sb ON sb.tenant_id=r.tenant_id AND sb.branch_id=r.branch_id AND sb.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.id=r.order_line_id
  WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o_old');
  SELECT jsonb_object_agg(i.sku,r.qty) INTO new_res FROM inventory.stock_reservations r
  JOIN inventory.stock_balances sb ON sb.tenant_id=r.tenant_id AND sb.branch_id=r.branch_id AND sb.id=r.balance_id
  JOIN inventory.stock_items i ON i.tenant_id=sb.tenant_id AND i.id=sb.stock_item_id
  JOIN sales.order_lines l ON l.tenant_id=r.tenant_id AND l.id=r.order_line_id
  WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o_new');
  -- Revision 1: flour 0.1 / 0.8 = 0.125. Revision 2: flour 0.5 / 0.8 = 0.625.
  IF old_res IS DISTINCT FROM '{"AZU-001":0.050000,"HAR-001":0.125000,"MAS-001":0.200000}'::jsonb THEN
    RAISE EXCEPTION 'Sale confirmed before the change: %',old_res;
  END IF;
  IF new_res IS DISTINCT FROM '{"AZU-001":0.050000,"HAR-001":0.625000,"MAS-001":0.200000}'::jsonb THEN
    RAISE EXCEPTION 'Sale confirmed after the change: %',new_res;
  END IF;
  IF NOT EXISTS (SELECT FROM sales.order_lines l WHERE l.tenant_id=t AND l.order_id=pg_temp.cfg('o_old') AND l.recipe_version_id=pg_temp.cfg('bread_v'))
    OR NOT EXISTS (SELECT FROM sales.order_lines l WHERE l.tenant_id=t AND l.order_id=pg_temp.cfg('o_new') AND l.recipe_version_id=current_setting('test.bread_v2')::uuid) THEN
    RAISE EXCEPTION 'Each line must keep the revision it was confirmed with';
  END IF;
END;
$$;
ROLLBACK;
