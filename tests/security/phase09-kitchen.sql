-- RD-09 (FR-06, AT-X14, AT-06): kitchen stations, routing, tickets, preparation, consumption, feed and isolation.
-- One transaction, rolled back. A = owner, B = cook (kds.read/operate, no manage or recover).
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
  SELECT api.onboard_company('09000000-0000-4000-8000-000000000001',
    'Kitchen tests','kitchen-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  at_now timestamptz := statement_timestamp();
  drinks uuid;
  food uuid;
  rule uuid;
  product uuid;
  variant uuid;
BEGIN
  drinks := api.create_catalog_item(t,'categories','Bebidas');
  PERFORM api.change_catalog_lifecycle(t,'categories',drinks,1,'activate');
  food := api.create_catalog_item(t,'categories','Alimentos');
  PERFORM api.change_catalog_lifecycle(t,'categories',food,1,'activate');
  rule := api.create_publication_tax_rule(t,'KDS-DEMO','Regla sintética','Solo pruebas','transfer','0.16',false);
  product := api.create_catalog_item(t,'products','Agua',drinks,'KDS-AGUA','stocked');
  variant := api.create_catalog_item(t,'variants','Botella',product,'KDS-AGUA-B');
  PERFORM api.schedule_variant_revision(t,variant,NULL,1,at_now,'MXN','20.00');
  PERFORM api.schedule_variant_revision(t,variant,b,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(t,b,variant,3,rule,'pos');
  PERFORM set_config('test.v_drink',variant::text,true);
  PERFORM set_config('test.cat_drinks',drinks::text,true);
  product := api.create_catalog_item(t,'products','Sándwich',food,'KDS-SAND','stocked');
  variant := api.create_catalog_item(t,'variants','Pieza',product,'KDS-SAND-P');
  PERFORM api.schedule_variant_revision(t,variant,NULL,1,at_now,'MXN','80.00');
  PERFORM api.schedule_variant_revision(t,variant,b,2,at_now,p_channel=>'pos',p_enabled=>true);
  PERFORM api.publish_variant(t,b,variant,3,rule,'pos');
  PERFORM set_config('test.v_food',variant::text,true);
  PERFORM set_config('test.cat_food',food::text,true);
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  warehouse uuid;
  item uuid;
  balance uuid;
  v text;
BEGIN
  INSERT INTO inventory.warehouses (tenant_id,branch_id,code,name,kind,status)
  VALUES (t,b,'POS','Almacén sintético','sale','active') RETURNING id INTO warehouse;
  FOREACH v IN ARRAY ARRAY['drink','food'] LOOP
    INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status)
    SELECT t,'KDS-' || v,'Insumo ' || v,id,'resale','active' FROM inventory.units WHERE code='EA' RETURNING id INTO item;
    INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,qty)
    VALUES (t,b,warehouse,item,50) RETURNING id INTO balance;
    INSERT INTO inventory.stock_valuations (tenant_id,branch_id,warehouse_id,stock_item_id,qty)
    VALUES (t,b,warehouse,item,50);
    INSERT INTO inventory.pos_stock_sources (tenant_id,branch_id,variant_id,balance_id)
    VALUES (t,b,current_setting('test.v_' || v)::uuid,balance);
  END LOOP;
END;
$$;
-- Helper: a confirmed order of the given variants ('drink','food') by the owner; returns the order id.
CREATE FUNCTION pg_temp.confirm_order(p_kinds text[]) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  lines jsonb := '[]'::jsonb;
  k text;
  draft uuid;
BEGIN
  FOREACH k IN ARRAY p_kinds LOOP
    lines := lines || jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),
      'variantId',current_setting('test.v_' || k),'quantity','2','modifierIds','[]'::jsonb));
  END LOOP;
  draft := api.save_order_draft(pg_temp.tb(),pg_temp.br(),gen_random_uuid(),lines);
  PERFORM api.confirm_pos_order(pg_temp.tb(),pg_temp.br(),draft,1,gen_random_uuid());
  RETURN draft;
END;
$$;

-- A branch without stations has no kitchen: confirming still works and emits nothing.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
SELECT set_config('test.o0',pg_temp.confirm_order(ARRAY['drink'])::text,true);
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM sales.kitchen_tickets WHERE tenant_id=pg_temp.tb())<>0 THEN
    RAISE EXCEPTION 'Tickets were emitted without stations';
  END IF;
END;
$$;

-- Nobody outside the tenant reaches anything.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.create_kitchen_station(%L,%L,'Barra',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.list_kitchen_tickets(%L,%L,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.kitchen_feed(%L,%L,0,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.kitchen_config(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.kitchen_tickets');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.kitchen_stations');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.kitchen_ticket_events');
END;
$$;
RESET ROLE;

-- RD-09.01 stations, routing and assignments (owner).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  bar jsonb;
  kitchen jsonb;
  cfg jsonb;
BEGIN
  bar := api.create_kitchen_station(t,b,'Barra',false,op);
  IF api.create_kitchen_station(t,b,'Barra',false,op) IS DISTINCT FROM bar THEN RAISE EXCEPTION 'Replay differs'; END IF;
  IF (bar->>'isDefault')<>'true' THEN RAISE EXCEPTION 'The first station must be the default one: %',bar; END IF;
  PERFORM pg_temp.expect('PT409','kds_idempotency_conflict',format($q$SELECT api.create_kitchen_station(%L,%L,'Otra',false,%L)$q$,t,b,op));
  PERFORM pg_temp.expect('PT409','kds_name_taken',format($q$SELECT api.create_kitchen_station(%L,%L,' barra ',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.create_kitchen_station(%L,%L,'   ',false,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.create_kitchen_station(%L,%L,'Parrilla',false,NULL)$q$,t,b));
  kitchen := api.create_kitchen_station(t,b,'Cocina',false,gen_random_uuid());
  IF (kitchen->>'isDefault')<>'false' THEN RAISE EXCEPTION 'Second station must not be default: %',kitchen; END IF;
  PERFORM set_config('test.st_bar',bar->>'stationId',true);
  PERFORM set_config('test.st_kitchen',kitchen->>'stationId',true);
  PERFORM api.set_station_route(t,b,pg_temp.cfg('cat_food'),(kitchen->>'stationId')::uuid,gen_random_uuid());
  PERFORM pg_temp.expect('PT404','kds_not_found',format($q$SELECT api.set_station_route(%L,%L,%L,%L,%L)$q$,t,b,gen_random_uuid(),kitchen->>'stationId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','kds_not_found',format($q$SELECT api.set_station_route(%L,%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('cat_food'),gen_random_uuid(),gen_random_uuid()));
  cfg := api.kitchen_config(t,b);
  IF jsonb_array_length(cfg->'stations')<>2 OR jsonb_array_length(cfg->'routes')<>1 THEN RAISE EXCEPTION 'Config wrong: %',cfg; END IF;
  -- Default and in-use stations cannot be archived; a spare one can.
  PERFORM pg_temp.expect('PT409','kds_station_default',format($q$SELECT api.archive_kitchen_station(%L,%L,%L,1,%L)$q$,t,b,bar->>'stationId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','kds_station_in_use',format($q$SELECT api.archive_kitchen_station(%L,%L,%L,1,%L)$q$,t,b,kitchen->>'stationId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','kds_version_conflict',format($q$SELECT api.archive_kitchen_station(%L,%L,%L,7,%L)$q$,t,b,kitchen->>'stationId',gen_random_uuid()));
END;
$$;
RESET ROLE;

-- B becomes a cook (not assigned to any station yet).
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'cook','Cocina','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions WHERE code IN ('kds.read','kds.operate');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
  PERFORM set_config('test.member_b',membership::text,true);
END;
$$;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('PT404','kds_not_found',format($q$SELECT api.assign_station_member(%L,%L,%L,%L,true,%L)$q$,t,b,pg_temp.cfg('st_kitchen'),gen_random_uuid(),gen_random_uuid()));
  PERFORM api.assign_station_member(t,b,pg_temp.cfg('st_kitchen'),pg_temp.cfg('member_b'),true,gen_random_uuid());
  PERFORM api.assign_station_member(t,b,pg_temp.cfg('st_kitchen'),pg_temp.cfg('member_b'),true,gen_random_uuid());
  IF jsonb_array_length((api.kitchen_config(t,b)->'stations'->1->'members'))<>1
    AND jsonb_array_length((api.kitchen_config(t,b)->'stations'->0->'members'))<>1 THEN
    RAISE EXCEPTION 'Member not assigned';
  END IF;
  -- Orders: one with a drink and a food line (two stations) and a second drink-only order.
  PERFORM set_config('test.o1',pg_temp.confirm_order(ARRAY['drink','food'])::text,true);
  PERFORM set_config('test.o2',pg_temp.confirm_order(ARRAY['drink'])::text,true);
END;
$$;
RESET ROLE;

-- RD-09.02 emission: one ticket per station, deduplicated, sanitized, no cost/PII.
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  IF (SELECT count(*) FROM sales.kitchen_tickets WHERE tenant_id=t AND order_id=pg_temp.cfg('o1'))<>2 THEN
    RAISE EXCEPTION 'AT-X14: an order with a drink and a food line must create two tickets';
  END IF;
  IF (SELECT count(*) FROM sales.kitchen_tickets WHERE tenant_id=t)<>3 THEN RAISE EXCEPTION 'Unexpected ticket count'; END IF;
  IF NOT EXISTS (SELECT FROM sales.kitchen_tickets k JOIN sales.kitchen_ticket_lines l ON l.ticket_id=k.id
    WHERE k.order_id=pg_temp.cfg('o1') AND k.station_id=pg_temp.cfg('st_kitchen') AND l.name='Sándwich · Pieza' AND l.quantity=2)
    OR NOT EXISTS (SELECT FROM sales.kitchen_tickets k JOIN sales.kitchen_ticket_lines l ON l.ticket_id=k.id
    WHERE k.order_id=pg_temp.cfg('o1') AND k.station_id=pg_temp.cfg('st_bar') AND l.name='Agua · Botella') THEN
    RAISE EXCEPTION 'Lines were not routed to the right stations: %',(SELECT jsonb_agg(jsonb_build_object('s',k.station_id,'n',l.name,'q',l.quantity)) FROM sales.kitchen_tickets k JOIN sales.kitchen_ticket_lines l ON l.ticket_id=k.id WHERE k.order_id=pg_temp.cfg('o1'));
  END IF;
  IF EXISTS (SELECT FROM ops.outbox_events e WHERE e.tenant_id=t AND e.aggregate_type='kitchen_ticket'
    AND (SELECT count(*) FROM jsonb_object_keys(e.payload) k WHERE k NOT IN ('ticketId','orderId','stationId','status','version'))>0) THEN
    RAISE EXCEPTION 'Kitchen outbox payload carries unexpected fields';
  END IF;
END;
$$;

-- Visibility by assignment: B only sees the kitchen station, the owner sees both.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  listing jsonb;
BEGIN
  listing := api.list_kitchen_tickets(t,b,NULL,NULL,50);
  IF jsonb_array_length(listing->'items')<>1 OR listing->'items'->0->>'stationName'<>'Cocina'
    OR listing->'items'->0->>'orderKitchenStatus'<>'new' THEN
    RAISE EXCEPTION 'Cook visibility wrong: %',listing;
  END IF;
  IF EXISTS (SELECT FROM jsonb_object_keys(listing->'items'->0) k WHERE k NOT IN ('id','orderId','folio','stationId',
    'stationName','status','priority','version','createdAt','elapsedSeconds','orderKitchenStatus','lines')) THEN
    RAISE EXCEPTION 'Ticket projection is not sanitized: %',listing->'items'->0;
  END IF;
  PERFORM set_config('test.tk_food',listing->'items'->0->>'id',true);
  PERFORM set_config('test.tk_food_v',listing->'items'->0->>'version',true);
  IF jsonb_array_length(api.kitchen_config(t,b)->'stations')<>1 THEN RAISE EXCEPTION 'Cook sees other stations in config'; END IF;
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.assign_station_member(%L,%L,%L,%L,true,%L)$q$,t,b,pg_temp.cfg('st_bar'),pg_temp.cfg('member_b'),gen_random_uuid()));
  IF jsonb_array_length(api.kitchen_feed(t,b,0,100)->'items')<>1 THEN RAISE EXCEPTION 'Cook sees other stations in the feed'; END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  -- The cook's view must hide the bar ticket even by id.
  PERFORM set_config('test.tk_bar',(SELECT id::text FROM sales.kitchen_tickets
    WHERE tenant_id=pg_temp.tb() AND order_id=pg_temp.cfg('o1') AND station_id=pg_temp.cfg('st_bar')),true);
  PERFORM set_config('test.tk_bar_o2',(SELECT id::text FROM sales.kitchen_tickets
    WHERE tenant_id=pg_temp.tb() AND order_id=pg_temp.cfg('o2')),true);
END;
$$;
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM pg_temp.expect('PT404','kds_not_found',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',1,NULL,%L)$q$,pg_temp.tb(),pg_temp.br(),current_setting('test.tk_bar'),gen_random_uuid()));
END;
$$;
RESET ROLE;

-- RD-09.03 preparation. AT-X14: the order is ready only when both stations finish.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  bar uuid := current_setting('test.tk_bar')::uuid;
  op uuid := gen_random_uuid();
  v jsonb;
BEGIN
  PERFORM pg_temp.expect('PT409','kds_state',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'ready',1,NULL,%L)$q$,t,b,bar,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'new',1,NULL,%L)$q$,t,b,bar,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','kds_version_conflict',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',9,NULL,%L)$q$,t,b,bar,gen_random_uuid()));
  v := api.transition_kitchen_ticket(t,b,bar,'accepted',1,NULL,gen_random_uuid());
  IF v->>'status'<>'accepted' OR v->>'orderKitchenStatus'<>'new' THEN RAISE EXCEPTION 'Accept wrong: %',v; END IF;
  -- Two cooks starting the same ticket: the second one loses and nothing is consumed twice (BRD-027).
  v := api.transition_kitchen_ticket(t,b,bar,'in_progress',2,NULL,op);
  IF api.transition_kitchen_ticket(t,b,bar,'in_progress',2,NULL,op) IS DISTINCT FROM v THEN RAISE EXCEPTION 'Replay differs'; END IF;
  IF (v->>'consumedReservations')::int<>1 OR v->>'orderKitchenStatus'<>'in_progress' THEN RAISE EXCEPTION 'Start wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','kds_version_conflict',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',2,NULL,%L)$q$,t,b,bar,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','kds_idempotency_conflict',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'ready',3,NULL,%L)$q$,t,b,bar,op));
  v := api.transition_kitchen_ticket(t,b,bar,'ready',3,NULL,gen_random_uuid());
  IF v->>'orderKitchenStatus'<>'in_progress' THEN
    RAISE EXCEPTION 'AT-X14: the order must not be ready while the other station has not finished: %',v;
  END IF;
  IF api.order_kitchen_status(t,b,pg_temp.cfg('o1'))->>'status'<>'in_progress' THEN RAISE EXCEPTION 'Order status wrong'; END IF;
  -- The second station finishes: now the order is ready.
  v := api.transition_kitchen_ticket(t,b,current_setting('test.tk_food')::uuid,'in_progress',current_setting('test.tk_food_v')::bigint,NULL,gen_random_uuid());
  v := api.transition_kitchen_ticket(t,b,current_setting('test.tk_food')::uuid,'ready',(v->>'version')::bigint,NULL,gen_random_uuid());
  IF v->>'orderKitchenStatus'<>'ready' THEN RAISE EXCEPTION 'AT-X14: order should be ready: %',v; END IF;
  -- Deliver one station: the order is ready until both are delivered.
  v := api.transition_kitchen_ticket(t,b,bar,'delivered',4,NULL,gen_random_uuid());
  IF v->>'orderKitchenStatus'<>'ready' THEN RAISE EXCEPTION 'Order must stay ready: %',v; END IF;
END;
$$;
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  -- Consumption happened once, for the lines of the started tickets only.
  IF (SELECT count(*) FROM inventory.stock_reservations r JOIN sales.order_lines l ON l.id=r.order_line_id
      WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o1') AND r.consumed_qty=r.qty AND r.qty=2)<>2 THEN
    RAISE EXCEPTION 'Reservations of the started tickets were not consumed exactly once';
  END IF;
  IF EXISTS (SELECT FROM inventory.stock_reservations r JOIN sales.order_lines l ON l.id=r.order_line_id
      WHERE r.tenant_id=t AND l.order_id=pg_temp.cfg('o2') AND r.consumed_qty<>0) THEN
    RAISE EXCEPTION 'An unstarted ticket consumed its reservation';
  END IF;
  -- RD-10.02: the consumption left the stock ledger and the projection moved with it, exactly once per line.
  IF (SELECT count(*) FROM inventory.stock_movements m JOIN sales.order_lines l ON l.id=m.source_id
      WHERE m.tenant_id=t AND m.kind='consumption' AND l.order_id=pg_temp.cfg('o1') AND m.qty_delta=-2)<>2 THEN
    RAISE EXCEPTION 'The kitchen consumption is not in the ledger';
  END IF;
  IF EXISTS (SELECT FROM inventory.stock_movements m JOIN sales.order_lines l ON l.id=m.source_id
      WHERE m.tenant_id=t AND l.order_id=pg_temp.cfg('o2')) THEN
    RAISE EXCEPTION 'An unstarted ticket wrote a movement';
  END IF;
  IF (SELECT sum(b.qty) FROM inventory.stock_balances b WHERE b.tenant_id=t)<>96 THEN
    RAISE EXCEPTION 'The projection did not drop by the consumed quantity: %',
      (SELECT sum(b.qty) FROM inventory.stock_balances b WHERE b.tenant_id=t);
  END IF;
END;
$$;

-- Recovery needs kds.recover and a reason; it never consumes again.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',3,'Error de cocina',%L)$q$,
    pg_temp.tb(),pg_temp.br(),current_setting('test.tk_food'),gen_random_uuid()));
END;
$$;
RESET ROLE;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  food uuid := current_setting('test.tk_food')::uuid;
  v jsonb;
  ver bigint;
BEGIN
  SELECT (x->>'version')::bigint INTO ver FROM jsonb_array_elements(api.list_kitchen_tickets(t,b,pg_temp.cfg('st_kitchen'),'ready',10)->'items') x WHERE x->>'id'=food::text;
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',%s,'ab',%L)$q$,t,b,food,ver,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',%s,NULL,%L)$q$,t,b,food,ver,gen_random_uuid()));
  v := api.transition_kitchen_ticket(t,b,food,'in_progress',ver,'Se quemó, se rehace',gen_random_uuid());
  IF v->>'status'<>'in_progress' OR (v->>'consumedReservations')::int<>0 THEN RAISE EXCEPTION 'Recovery wrong: %',v; END IF;
  v := api.transition_kitchen_ticket(t,b,food,'ready',(v->>'version')::bigint,NULL,gen_random_uuid());
  v := api.transition_kitchen_ticket(t,b,food,'delivered',(v->>'version')::bigint,NULL,gen_random_uuid());
END;
$$;
RESET ROLE;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  prio jsonb;
BEGIN
  IF api.order_kitchen_status(t,b,pg_temp.cfg('o1'))->>'status'<>'delivered' THEN RAISE EXCEPTION 'Order should be delivered'; END IF;
  -- Priority orders the queue; delivered tickets cannot be reprioritized.
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.set_kitchen_ticket_priority(%L,%L,%L,1,3,%L)$q$,t,b,pg_temp.cfg('tk_bar_o2'),gen_random_uuid()));
  prio := api.set_kitchen_ticket_priority(t,b,current_setting('test.tk_bar_o2')::uuid,1,2,gen_random_uuid());
  IF prio->>'priority'<>'2' THEN RAISE EXCEPTION 'Priority wrong: %',prio; END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  PERFORM set_config('test.food_version',(SELECT version::text FROM sales.kitchen_tickets WHERE id=current_setting('test.tk_food')::uuid),true);
END;
$$;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM pg_temp.expect('PT409','kds_state',format($q$SELECT api.set_kitchen_ticket_priority(%L,%L,%L,%s,1,%L)$q$,
    pg_temp.tb(),pg_temp.br(),current_setting('test.tk_food'),current_setting('test.food_version'),gen_random_uuid()));
END;
$$;
RESET ROLE;

-- RD-09.04 recovery feed: strictly increasing cursor, pagination, no gaps, visibility by assignment.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  page jsonb;
  cursor bigint := 0;
  seen integer := 0;
  last bigint := 0;
  total integer;
BEGIN
  SELECT count(*) INTO total FROM jsonb_array_elements(api.kitchen_feed(t,b,0,200)->'items');
  IF total<10 THEN RAISE EXCEPTION 'The feed is missing events: %',total; END IF;
  LOOP
    page := api.kitchen_feed(t,b,cursor,3);
    EXIT WHEN jsonb_array_length(page->'items')=0;
    IF (SELECT min((x->>'seq')::bigint) FROM jsonb_array_elements(page->'items') x)<=cursor THEN
      RAISE EXCEPTION 'Feed repeated events';
    END IF;
    IF (SELECT min((x->>'seq')::bigint) FROM jsonb_array_elements(page->'items') x)<=last THEN
      RAISE EXCEPTION 'Feed is not ordered';
    END IF;
    seen := seen+jsonb_array_length(page->'items');
    last := (page->>'latestSeq')::bigint;
    cursor := last;
    EXIT WHEN NOT (page->>'hasMore')::boolean;
  END LOOP;
  IF seen<>total THEN RAISE EXCEPTION 'Paginated feed lost events (% of %)',seen,total; END IF;
  IF (api.kitchen_feed(t,b,last,10)->>'latestSeq')::bigint<>last THEN RAISE EXCEPTION 'The cursor moved without events'; END IF;
  PERFORM pg_temp.expect('PT422','kds_invalid',format($q$SELECT api.kitchen_feed(%L,%L,-1,10)$q$,t,b));
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.kitchen_feed(t,b,0,200)->'items') x WHERE x->>'event'='recovered') THEN
    RAISE EXCEPTION 'The recovery is not visible in the feed';
  END IF;
  page := api.kitchen_metrics(t,b);
  IF (page->>'tickets')::int<2 OR page->'prepP95Seconds' IS NULL OR jsonb_typeof(page->'prepP95Seconds')<>'number' THEN
    RAISE EXCEPTION 'Metrics wrong: %',page;
  END IF;
END;
$$;
RESET ROLE;
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT FROM jsonb_array_elements(api.kitchen_feed(pg_temp.tb(),pg_temp.br(),0,200)->'items') x
    WHERE x->>'stationId'=current_setting('test.st_bar')) THEN
    RAISE EXCEPTION 'The cook received events of an unassigned station';
  END IF;
  IF (api.kitchen_metrics(pg_temp.tb(),pg_temp.br())->>'tickets')::int<>1 THEN
    RAISE EXCEPTION 'The cook metrics must cover only the assigned station';
  END IF;
END;
$$;
RESET ROLE;

-- Audit and outbox: configuration and recovery are audited, without personal data or amounts.
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='kds.recover')<>1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='kds.config')<3 THEN
    RAISE EXCEPTION 'Kitchen audit trail is incomplete';
  END IF;
  IF (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='kitchen.ticket_created')<>3
    OR NOT EXISTS (SELECT FROM ops.outbox_events WHERE tenant_id=t AND event_type='kitchen.ticket_recovered') THEN
    RAISE EXCEPTION 'Kitchen outbox events are incomplete';
  END IF;
END;
$$;

-- Another company's identity: B's own tenant cannot reach A's kitchen.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('09000000-0000-4000-8000-000000000002',
    'Kitchen tests B','kitchen-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;
DO $$
DECLARE
  tb uuid := current_setting('test.tenant_b')::uuid;
  bb uuid := current_setting('test.branch_b')::uuid;
BEGIN
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.list_kitchen_tickets(%L,%L,NULL,NULL,10)$q$,pg_temp.tb(),bb));
  PERFORM pg_temp.expect('42501','kds_forbidden',format($q$SELECT api.kitchen_feed(%L,%L,0,10)$q$,tb,pg_temp.br()));
  PERFORM pg_temp.expect('PT404','kds_not_found',format($q$SELECT api.transition_kitchen_ticket(%L,%L,%L,'in_progress',1,NULL,%L)$q$,tb,bb,current_setting('test.tk_bar_o2'),gen_random_uuid()));
  IF jsonb_array_length(api.list_kitchen_tickets(tb,bb,NULL,NULL,10)->'items')<>0 THEN RAISE EXCEPTION 'Other tenant sees tickets'; END IF;
END;
$$;
RESET ROLE;

-- Database invariants hold whoever writes (superuser here): transitions, immutability, deletes.
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  PERFORM pg_temp.expect('PT409','kds_state',format($q$UPDATE sales.kitchen_tickets SET status='delivered',version=version+1 WHERE id=%L$q$,current_setting('test.tk_bar_o2')));
  PERFORM pg_temp.expect('PT409','kds_version_conflict',format($q$UPDATE sales.kitchen_tickets SET priority=1 WHERE id=%L$q$,current_setting('test.tk_bar_o2')));
  PERFORM pg_temp.expect('42501','kds_immutable',format($q$UPDATE sales.kitchen_tickets SET folio='X',version=version+1 WHERE id=%L$q$,current_setting('test.tk_bar_o2')));
  PERFORM pg_temp.expect('42501','kds_records_immutable',format($q$DELETE FROM sales.kitchen_tickets WHERE id=%L$q$,current_setting('test.tk_bar_o2')));
  PERFORM pg_temp.expect('42501','kds_records_immutable',format($q$UPDATE sales.kitchen_ticket_events SET reason='x' WHERE tenant_id=%L$q$,t));
  PERFORM pg_temp.expect('42501','kds_records_immutable',format($q$DELETE FROM sales.kitchen_ticket_lines WHERE tenant_id=%L$q$,t));
  PERFORM pg_temp.expect('23505',NULL,format($q$INSERT INTO sales.kitchen_tickets (tenant_id,branch_id,order_id,station_id,folio)
    SELECT tenant_id,branch_id,order_id,station_id,folio FROM sales.kitchen_tickets WHERE id=%L$q$,current_setting('test.tk_bar_o2')));
END;
$$;

-- Least privilege: nothing reachable by anon, commands owned by the restricted role.
DO $$
DECLARE
  bad text;
BEGIN
  SELECT string_agg(p.proname,',') INTO bad FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname IN ('sales','api') AND (p.proname LIKE '%kitchen%' OR p.proname LIKE '%station%')
    AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Kitchen functions executable by anon or service_role: %',bad; END IF;
  SELECT string_agg(p.proname,',') INTO bad FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='sales' AND p.prosecdef AND (p.proname LIKE '%kitchen%' OR p.proname LIKE '%station%')
    AND pg_get_userbyid(p.proowner)<>'tavora_kds_writer';
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Kitchen definer functions with a wrong owner: %',bad; END IF;
  IF has_function_privilege('authenticated','sales.kitchen_gate(uuid,uuid,text,uuid,text,bytea)','EXECUTE')
    OR has_function_privilege('authenticated','sales.emit_kitchen_tickets()','EXECUTE') THEN
    RAISE EXCEPTION 'Internal kitchen helpers are executable by authenticated';
  END IF;
END;
$$;
ROLLBACK;
