-- RD-08 (FR-04, FR-05, AT-04, AT-05): areas, tables, table sessions and reservations. One transaction, rolled back.
-- A = owner, B = waiter (tables.read/assign, reservations.read/write, no manage or override).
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
-- Shorthand: runs a dining command as the current actor and returns its JSON.
CREATE FUNCTION pg_temp.tb() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.tenant')::uuid $$;
CREATE FUNCTION pg_temp.br() RETURNS uuid LANGUAGE sql AS $$ SELECT current_setting('test.branch')::uuid $$;

SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('08000000-0000-4000-8000-000000000001',
    'Dining tests','dining-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
RESET ROLE;

-- Nobody outside the tenant reaches anything.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.create_dining_area(%L,%L,'Salón',%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.dining_floor(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.list_reservations(%L,%L,NULL,NULL,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.open_table_session(%L,%L,%L,2,NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.reservations');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.dining_tables');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.table_sessions');
END;
$$;
RESET ROLE;

-- RD-08.01 areas and tables (owner).
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  area jsonb;
  tbl jsonb;
  v jsonb;
BEGIN
  area := api.create_dining_area(t,b,'Terraza',op);
  IF api.create_dining_area(t,b,'Terraza',op) IS DISTINCT FROM area THEN RAISE EXCEPTION 'Replay differs'; END IF;
  PERFORM pg_temp.expect('PT409','dining_idempotency_conflict',format($q$SELECT api.create_dining_area(%L,%L,'Otra',%L)$q$,t,b,op));
  PERFORM pg_temp.expect('PT409','dining_name_taken',format($q$SELECT api.create_dining_area(%L,%L,' terraza ',%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_dining_area(%L,%L,'  ',%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_dining_area(%L,%L,'Salón',NULL)$q$,t,b));
  PERFORM set_config('test.area',area->>'areaId',true);
  PERFORM set_config('test.t1',(api.create_dining_table(t,b,(area->>'areaId')::uuid,'T1',4,gen_random_uuid())->>'tableId'),true);
  PERFORM set_config('test.t2',(api.create_dining_table(t,b,(area->>'areaId')::uuid,'T2',2,gen_random_uuid())->>'tableId'),true);
  PERFORM set_config('test.t3',(api.create_dining_table(t,b,(area->>'areaId')::uuid,'T3',6,gen_random_uuid())->>'tableId'),true);
  PERFORM pg_temp.expect('PT409','dining_name_taken',format($q$SELECT api.create_dining_table(%L,%L,%L,'t1',2,%L)$q$,t,b,area->>'areaId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_dining_table(%L,%L,%L,'T9',0,%L)$q$,t,b,area->>'areaId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_dining_table(%L,%L,%L,'T9',51,%L)$q$,t,b,area->>'areaId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','dining_not_found',format($q$SELECT api.create_dining_table(%L,%L,%L,'T9',2,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  v := api.update_dining_table(t,b,current_setting('test.t2')::uuid,1,NULL,3,gen_random_uuid());
  IF v->>'version'<>'2' THEN RAISE EXCEPTION 'Update version wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','dining_version_conflict',format($q$SELECT api.update_dining_table(%L,%L,%L,1,NULL,5,%L)$q$,t,b,current_setting('test.t2'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.update_dining_table(%L,%L,%L,2,NULL,NULL,%L)$q$,t,b,current_setting('test.t2'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','dining_area_in_use',format($q$SELECT api.archive_dining_area(%L,%L,%L,1,%L)$q$,t,b,area->>'areaId',gen_random_uuid()));
  v := api.dining_floor(t,b);
  IF jsonb_array_length(v->'areas')<>1 OR jsonb_array_length(v->'tables')<>3
    OR EXISTS (SELECT FROM jsonb_array_elements(v->'tables') x WHERE x->>'state'<>'free') THEN
    RAISE EXCEPTION 'Floor plan wrong: %',v;
  END IF;
END;
$$;
RESET ROLE;

-- B becomes a waiter; an order exists for table sessions to carry.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'waiter','Mesero','tenant','active')
  RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions
  WHERE code IN ('tables.read','tables.assign','reservations.read','reservations.write');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
  PERFORM set_config('test.member_b',membership::text,true);
  PERFORM set_config('test.member_a',(SELECT m.id::text FROM core.memberships m
    WHERE m.tenant_id=t AND m.user_id=(current_setting('test.claims_a')::jsonb->>'sub')::uuid),true);
  INSERT INTO sales.orders (tenant_id,branch_id,channel,currency,business_date,created_by,draft_key,draft_hash)
  VALUES (t,pg_temp.br(),'pos','MXN',current_date,current_setting('test.member_a')::uuid,gen_random_uuid(),sha256('o1'::bytea)),
    (t,pg_temp.br(),'pos','MXN',current_date,current_setting('test.member_a')::uuid,gen_random_uuid(),sha256('o2'::bytea));
  PERFORM set_config('test.o1',(SELECT id::text FROM sales.orders WHERE tenant_id=t ORDER BY draft_hash LIMIT 1),true);
END;
$$;

-- RD-08.02 table sessions; AT-04: the same table cannot be assigned twice.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  t1 uuid := current_setting('test.t1')::uuid;
  t2 uuid := current_setting('test.t2')::uuid;
  t3 uuid := current_setting('test.t3')::uuid;
  op uuid := gen_random_uuid();
  s jsonb;
  v jsonb;
BEGIN
  -- A waiter cannot administer the plan.
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.create_dining_area(%L,%L,'Salón',%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.archive_dining_table(%L,%L,%L,1,%L)$q$,t,b,t1,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.set_reservation_policy(%L,%L,30,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','table_capacity',format($q$SELECT api.open_table_session(%L,%L,%L,4,NULL,%L)$q$,t,b,t2,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.open_table_session(%L,%L,%L,0,NULL,%L)$q$,t,b,t1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.open_table_session(%L,%L,%L,2,%L,%L)$q$,t,b,t1,gen_random_uuid(),gen_random_uuid()));
  s := api.open_table_session(t,b,t1,4,current_setting('test.member_b')::uuid,op);
  IF api.open_table_session(t,b,t1,4,current_setting('test.member_b')::uuid,op) IS DISTINCT FROM s THEN
    RAISE EXCEPTION 'Replay of the same opening differs';
  END IF;
  PERFORM pg_temp.expect('PT409','dining_idempotency_conflict',format($q$SELECT api.open_table_session(%L,%L,%L,3,NULL,%L)$q$,t,b,t1,op));
  PERFORM set_config('test.s1',s->>'sessionId',true);
  -- Another attempt (another device, another key) loses.
  PERFORM pg_temp.expect('PT409','table_occupied',format($q$SELECT api.open_table_session(%L,%L,%L,2,NULL,%L)$q$,t,b,t1,gen_random_uuid()));
  v := api.assign_table_server(t,b,(s->>'sessionId')::uuid,1,NULL,gen_random_uuid());
  IF v->>'version'<>'2' THEN RAISE EXCEPTION 'Server assignment version wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','dining_version_conflict',format($q$SELECT api.assign_table_server(%L,%L,%L,1,NULL,%L)$q$,t,b,s->>'sessionId',gen_random_uuid()));
  -- Transfer: capacity, occupancy, then success; the vacated table needs cleaning.
  PERFORM pg_temp.expect('PT422','table_capacity',format($q$SELECT api.transfer_table_session(%L,%L,%L,2,%L,%L)$q$,t,b,s->>'sessionId',t2,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.transfer_table_session(%L,%L,%L,2,%L,%L)$q$,t,b,s->>'sessionId',t1,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','dining_version_conflict',format($q$SELECT api.transfer_table_session(%L,%L,%L,1,%L,%L)$q$,t,b,s->>'sessionId',t3,gen_random_uuid()));
  v := api.transfer_table_session(t,b,(s->>'sessionId')::uuid,2,t3,gen_random_uuid());
  IF v->>'tableId'<>t3::text OR v->>'version'<>'3' THEN RAISE EXCEPTION 'Transfer wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','table_not_ready',format($q$SELECT api.open_table_session(%L,%L,%L,2,NULL,%L)$q$,t,b,t1,gen_random_uuid()));
  v := api.dining_floor(t,b);
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(v->'tables') x WHERE x->>'id'=t3::text AND x->>'state'='occupied')
    OR NOT EXISTS (SELECT FROM jsonb_array_elements(v->'tables') x WHERE x->>'id'=t1::text AND x->>'state'='cleaning') THEN
    RAISE EXCEPTION 'Floor states after transfer wrong: %',v;
  END IF;
  PERFORM api.mark_table_ready(t,b,t1,(SELECT (x->>'version')::bigint FROM jsonb_array_elements(v->'tables') x WHERE x->>'id'=t1::text),gen_random_uuid());
  PERFORM pg_temp.expect('PT409','table_state',format($q$SELECT api.mark_table_ready(%L,%L,%L,%s,%L)$q$,t,b,t1,
    (SELECT (x->>'version')::bigint FROM jsonb_array_elements(api.dining_floor(t,b)->'tables') x WHERE x->>'id'=t1::text),gen_random_uuid()));
  -- Another session moving into the now occupied table loses too.
  PERFORM pg_temp.expect('PT409','table_occupied',format($q$SELECT api.transfer_table_session(%L,%L,%L,1,%L,%L)$q$,t,b,
    api.open_table_session(t,b,t1,2,NULL,gen_random_uuid())->>'sessionId',t3,gen_random_uuid()));
  -- Orders: only real ones of this branch, and only once.
  PERFORM pg_temp.expect('PT404','dining_not_found',format($q$SELECT api.attach_order_to_session(%L,%L,%L,%L,%L)$q$,t,b,s->>'sessionId',gen_random_uuid(),gen_random_uuid()));
  v := api.attach_order_to_session(t,b,(s->>'sessionId')::uuid,current_setting('test.o1')::uuid,gen_random_uuid());
  PERFORM pg_temp.expect('PT409','order_already_attached',format($q$SELECT api.attach_order_to_session(%L,%L,%L,%L,%L)$q$,t,b,
    (SELECT (x->'session'->>'id') FROM jsonb_array_elements(api.dining_floor(t,b)->'tables') x WHERE x->>'id'=t1::text),
    current_setting('test.o1'),gen_random_uuid()));
  v := api.close_table_session(t,b,(s->>'sessionId')::uuid,3,gen_random_uuid());
  IF v->>'status'<>'closed' THEN RAISE EXCEPTION 'Close wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','table_session_closed',format($q$SELECT api.close_table_session(%L,%L,%L,4,%L)$q$,t,b,s->>'sessionId',gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','table_session_closed',format($q$SELECT api.assign_table_server(%L,%L,%L,4,NULL,%L)$q$,t,b,s->>'sessionId',gen_random_uuid()));
END;
$$;
RESET ROLE;

-- RD-08.03 reservations; AT-05: no overlap without an explicit, recorded override.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  t2 uuid := current_setting('test.t2')::uuid;
  day timestamptz := date_trunc('hour',statement_timestamp())+interval '1 day';
  r1 jsonb;
  r2 jsonb;
  v jsonb;
  page jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Ana',NULL,NULL,%L)$q$,t,b,t2,day+interval '2 hours',day,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Ana','abc',NULL,%L)$q$,t,b,t2,day,day+interval '2 hours',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','table_capacity',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,4,'Ana',NULL,NULL,%L)$q$,t,b,t2,day,day+interval '2 hours',gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Ana',NULL,NULL,%L)$q$,t,b,t2,day-interval '3 days',day-interval '2 days',gen_random_uuid()));
  r1 := api.create_reservation(t,b,t2,day,day+interval '2 hours',2,'Ana Pérez','+52 664 555 0100',NULL,gen_random_uuid());
  IF r1->>'status'<>'requested' THEN RAISE EXCEPTION 'Reservation wrong: %',r1; END IF;
  -- AT-05: overlapping reservation of the same table is refused; touching intervals are fine.
  PERFORM pg_temp.expect('PT409','reservation_overlap',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Beto',NULL,NULL,%L)$q$,t,b,t2,day+interval '1 hour',day+interval '3 hours',gen_random_uuid()));
  -- The waiter has no override permission, so an overlap with a reason is forbidden for them.
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Beto',NULL,'Cliente frecuente',%L)$q$,t,b,t2,day+interval '1 hour',day+interval '3 hours',gen_random_uuid()));
  r2 := api.create_reservation(t,b,t2,day+interval '2 hours',day+interval '4 hours',2,'Beto','664 555 0101',NULL,gen_random_uuid());
  PERFORM set_config('test.r1',r1->>'reservationId',true);
  PERFORM set_config('test.r2',r2->>'reservationId',true);
  PERFORM pg_temp.expect('PT409','reservation_overlap',format($q$SELECT api.update_reservation(%L,%L,%L,1,%L,%L,%L)$q$,t,b,r2->>'reservationId',day+interval '1 hour',day+interval '3 hours',gen_random_uuid()));
  v := api.update_reservation(t,b,(r2->>'reservationId')::uuid,1,day+interval '3 hours',day+interval '5 hours',gen_random_uuid());
  IF v->>'version'<>'2' THEN RAISE EXCEPTION 'Update wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','dining_version_conflict',format($q$SELECT api.confirm_reservation(%L,%L,%L,5,%L)$q$,t,b,r1->>'reservationId',gen_random_uuid()));
  v := api.confirm_reservation(t,b,(r1->>'reservationId')::uuid,1,gen_random_uuid());
  IF v->>'status'<>'confirmed' OR v->>'version'<>'2' THEN RAISE EXCEPTION 'Confirm wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','reservation_state',format($q$SELECT api.confirm_reservation(%L,%L,%L,2,%L)$q$,t,b,r1->>'reservationId',gen_random_uuid()));
  -- Detail and agenda carry the contact for those who may read reservations.
  IF api.reservation_detail(t,b,(r1->>'reservationId')::uuid)->>'contactName'<>'Ana Pérez' THEN
    RAISE EXCEPTION 'Detail wrong';
  END IF;
  page := api.list_reservations(t,b,NULL,NULL,NULL,NULL,1);
  IF jsonb_array_length(page->'items')<>1 OR page->'next' IS NULL THEN RAISE EXCEPTION 'First page wrong: %',page; END IF;
  page := api.list_reservations(t,b,NULL,NULL,(page->'next'->>'startAt')::timestamptz,(page->'next'->>'id')::uuid,1);
  IF jsonb_array_length(page->'items')<>1 OR jsonb_typeof(page->'next')<>'null' THEN RAISE EXCEPTION 'Second page wrong: %',page; END IF;
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.list_reservations(%L,%L,%L,%L,NULL,NULL,10)$q$,t,b,day+interval '1 day',day));
  -- Cancelling frees the slot (BRD-034).
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.cancel_reservation(%L,%L,%L,3,'ab',%L)$q$,t,b,r2->>'reservationId',gen_random_uuid()));
  v := api.cancel_reservation(t,b,(r2->>'reservationId')::uuid,2,'Cliente canceló',gen_random_uuid());
  IF v->>'status'<>'cancelled' THEN RAISE EXCEPTION 'Cancel wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','reservation_state',format($q$SELECT api.cancel_reservation(%L,%L,%L,3,'Cliente canceló',%L)$q$,t,b,r2->>'reservationId',gen_random_uuid()));
  PERFORM api.create_reservation(t,b,t2,day+interval '3 hours',day+interval '5 hours',2,'Carla',NULL,NULL,gen_random_uuid());
END;
$$;
RESET ROLE;

-- The owner may authorize an overlap with a reason; it is audited and the intervals coexist.
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  t2 uuid := current_setting('test.t2')::uuid;
  day timestamptz := date_trunc('hour',statement_timestamp())+interval '1 day';
  v jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Dani',NULL,'Sin choque',%L)$q$,t,b,t2,day+interval '6 hours',day+interval '7 hours',gen_random_uuid()));
  v := api.create_reservation(t,b,t2,day+interval '30 minutes',day+interval '90 minutes',2,'Eva','664 555 0102','Evento autorizado por gerencia',gen_random_uuid());
  IF v->>'status'<>'requested' THEN RAISE EXCEPTION 'Override reservation wrong: %',v; END IF;
  IF (api.reservation_detail(t,b,(v->>'reservationId')::uuid)->>'overlapAuthorized')<>'true' THEN
    RAISE EXCEPTION 'Override flag missing';
  END IF;
  -- A later normal request cannot overlap the authorized one either.
  PERFORM pg_temp.expect('PT409','reservation_overlap',format($q$SELECT api.create_reservation(%L,%L,%L,%L,%L,2,'Fer',NULL,NULL,%L)$q$,t,b,t2,day+interval '45 minutes',day+interval '60 minutes',gen_random_uuid()));
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='dining.override')<>1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='reservation.cancel')<>1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='dining.transfer')<>1 THEN
    RAISE EXCEPTION 'Dining audit trail is incomplete';
  END IF;
  -- Events carry no contact data. The phone is matched with its separators: a bare '664' also appears by chance inside random UUIDs.
  IF EXISTS (SELECT FROM ops.outbox_events WHERE tenant_id=pg_temp.tb() AND aggregate_type='reservation'
    AND (payload::text ILIKE '%Ana%' OR payload::text LIKE '%664 555%' OR payload::text LIKE '%555 01%')) THEN
    RAISE EXCEPTION 'Reservation events leak contact data';
  END IF;
END;
$$;

-- Arrival, seating, completion, tolerance and no-show.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  t1 uuid := current_setting('test.t1')::uuid;
  t2 uuid := current_setting('test.t2')::uuid;
  t3 uuid := current_setting('test.t3')::uuid;
  at_now timestamptz := statement_timestamp();
  live jsonb;
  seated jsonb;
  carla uuid;
  hugo jsonb;
  v jsonb;
BEGIN
  -- A reservation in progress now reserves T3: walk-ins cannot sit there.
  live := api.create_reservation(t,b,t3,at_now-interval '1 hour',at_now+interval '1 hour',4,'Gina',NULL,NULL,gen_random_uuid());
  PERFORM api.confirm_reservation(t,b,(live->>'reservationId')::uuid,1,gen_random_uuid());
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.dining_floor(t,b)->'tables') x
    WHERE x->>'id'=t3::text AND x->>'state'='cleaning') THEN
    RAISE EXCEPTION 'T3 should still be cleaning after its session closed: %',api.dining_floor(t,b);
  END IF;
  PERFORM pg_temp.expect('PT409','table_not_ready',format($q$SELECT api.seat_reservation(%L,%L,%L,%L,2,%L)$q$,t,b,live->>'reservationId',t3,gen_random_uuid()));
  PERFORM api.mark_table_ready(t,b,t3,(SELECT (x->>'version')::bigint FROM jsonb_array_elements(api.dining_floor(t,b)->'tables') x WHERE x->>'id'=t3::text),gen_random_uuid());
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(api.dining_floor(t,b)->'tables') x
    WHERE x->>'id'=t3::text AND x->>'state'='reserved') THEN RAISE EXCEPTION 'Table is not shown as reserved'; END IF;
  PERFORM pg_temp.expect('PT409','table_reserved',format($q$SELECT api.open_table_session(%L,%L,%L,2,NULL,%L)$q$,t,b,t3,gen_random_uuid()));
  -- Seating moves the reservation into a table session; closing the session completes it.
  PERFORM pg_temp.expect('PT409','dining_version_conflict',format($q$SELECT api.seat_reservation(%L,%L,%L,%L,1,%L)$q$,t,b,live->>'reservationId',t3,gen_random_uuid()));
  seated := api.seat_reservation(t,b,(live->>'reservationId')::uuid,t3,2,gen_random_uuid());
  IF seated->>'status'<>'seated' OR seated->>'tableId'<>t3::text THEN RAISE EXCEPTION 'Seat wrong: %',seated; END IF;
  PERFORM pg_temp.expect('PT409','reservation_state',format($q$SELECT api.seat_reservation(%L,%L,%L,%L,3,%L)$q$,t,b,live->>'reservationId',t3,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','reservation_state',format($q$SELECT api.cancel_reservation(%L,%L,%L,3,'Ya sentados',%L)$q$,t,b,live->>'reservationId',gen_random_uuid()));
  PERFORM api.close_table_session(t,b,(seated->>'sessionId')::uuid,1,gen_random_uuid());
  IF api.reservation_detail(t,b,(live->>'reservationId')::uuid)->>'status'<>'completed' THEN
    RAISE EXCEPTION 'Closing the session must complete the reservation';
  END IF;
  -- Seating a different table must be free and ready.
  carla := (SELECT (x->>'id')::uuid FROM jsonb_array_elements(api.list_reservations(t,b,NULL,NULL,NULL,NULL,100)->'items') x
    WHERE x->>'contactName'='Carla');
  PERFORM api.confirm_reservation(t,b,carla,1,gen_random_uuid());
  PERFORM pg_temp.expect('PT409','table_occupied',format($q$SELECT api.seat_reservation(%L,%L,%L,%L,2,%L)$q$,t,b,carla,t1,gen_random_uuid()));
  -- No-show only after the tolerance (15 minutes by default, then the configured one).
  hugo := api.create_reservation(t,b,t2,at_now-interval '1 hour',at_now+interval '1 hour',2,'Hugo',NULL,NULL,gen_random_uuid());
  PERFORM pg_temp.expect('PT409','reservation_state',format($q$SELECT api.mark_reservation_no_show(%L,%L,%L,1,%L)$q$,t,b,hugo->>'reservationId',gen_random_uuid()));
  PERFORM api.confirm_reservation(t,b,(hugo->>'reservationId')::uuid,1,gen_random_uuid());
  v := api.mark_reservation_no_show(t,b,(hugo->>'reservationId')::uuid,2,gen_random_uuid());
  IF v->>'status'<>'no_show' THEN RAISE EXCEPTION 'No-show wrong: %',v; END IF;
  IF (api.current_reservation_policy(t,b)->>'toleranceMinutes')<>'15' OR (api.current_reservation_policy(t,b)->>'isDefault')<>'true' THEN
    RAISE EXCEPTION 'Default policy wrong: %',api.current_reservation_policy(t,b);
  END IF;
  -- The slot is free again after the no-show.
  hugo := api.create_reservation(t,b,t2,at_now-interval '1 hour',at_now+interval '1 hour',2,'Hugo 2',NULL,NULL,gen_random_uuid());
  PERFORM api.confirm_reservation(t,b,(hugo->>'reservationId')::uuid,1,gen_random_uuid());
  PERFORM set_config('test.hugo2',hugo->>'reservationId',true);
END;
$$;
RESET ROLE;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  t2 uuid := current_setting('test.t2')::uuid;
  v jsonb;
  op uuid := gen_random_uuid();
  extra jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','dining_invalid',format($q$SELECT api.set_reservation_policy(%L,%L,241,%L)$q$,t,b,gen_random_uuid()));
  v := api.set_reservation_policy(t,b,120,op);
  IF api.set_reservation_policy(t,b,120,op) IS DISTINCT FROM v THEN RAISE EXCEPTION 'Policy replay differs'; END IF;
  IF (api.current_reservation_policy(t,b)->>'toleranceMinutes')<>'120' THEN RAISE EXCEPTION 'Policy not applied'; END IF;
  PERFORM pg_temp.expect('PT409','reservation_too_early',format($q$SELECT api.mark_reservation_no_show(%L,%L,%L,2,%L)$q$,t,b,current_setting('test.hugo2'),gen_random_uuid()));
  -- Archiving: not with live reservations; yes for an unused table, which frees its code.
  PERFORM pg_temp.expect('PT409','table_in_use',format($q$SELECT api.archive_dining_table(%L,%L,%L,%s,%L)$q$,t,b,t2,
    (SELECT (x->>'version')::bigint FROM jsonb_array_elements(api.dining_floor(t,b)->'tables') x WHERE x->>'id'=t2::text),gen_random_uuid()));
  extra := api.create_dining_table(t,b,current_setting('test.area')::uuid,'T4',2,gen_random_uuid());
  v := api.archive_dining_table(t,b,(extra->>'tableId')::uuid,1,gen_random_uuid());
  IF v->>'status'<>'archived' THEN RAISE EXCEPTION 'Archive wrong: %',v; END IF;
  PERFORM pg_temp.expect('PT409','dining_archived',format($q$SELECT api.update_dining_table(%L,%L,%L,2,NULL,3,%L)$q$,t,b,extra->>'tableId',gen_random_uuid()));
  PERFORM api.create_dining_table(t,b,current_setting('test.area')::uuid,'T4',2,gen_random_uuid());
  IF jsonb_array_length(api.dining_floor(t,b)->'tables')<>4 THEN RAISE EXCEPTION 'Archived table still in the plan'; END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='reservation.no_show')<>1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='dining.policy')<>1
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=pg_temp.tb() AND action='dining.archive')<>1 THEN
    RAISE EXCEPTION 'Late dining audit trail is incomplete';
  END IF;
END;
$$;

-- Isolation between tenants: B owns a second company that A cannot touch, and ids never cross.
SELECT pg_temp.act('b');
SET LOCAL ROLE authenticated;
WITH onboard AS (
  SELECT api.onboard_company('08000000-0000-4000-8000-000000000002',
    'Dining tests B','dining-b','Norte','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant_b',info->>'tenantId',true),set_config('test.branch_b',info->>'branchId',true) FROM onboard;
RESET ROLE;
SELECT pg_temp.act('a');
SET LOCAL ROLE authenticated;
DO $$
DECLARE
  tb uuid := current_setting('test.tenant_b')::uuid;
  bb uuid := current_setting('test.branch_b')::uuid;
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.dining_floor(%L,%L)$q$,tb,bb));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.create_dining_area(%L,%L,'X',%L)$q$,tb,bb,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.list_reservations(%L,%L,NULL,NULL,NULL,NULL,10)$q$,tb,bb));
  -- Own tenant, other tenant's table id: the table does not exist for the caller.
  PERFORM pg_temp.expect('PT404','dining_not_found',format($q$SELECT api.open_table_session(%L,%L,%L,2,NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  -- Own tenant with the other tenant's branch is not authorized.
  PERFORM pg_temp.expect('42501','dining_forbidden',format($q$SELECT api.dining_floor(%L,%L)$q$,t,bb));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.reservations');
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM sales.dining_operation_receipts');
END;
$$;
RESET ROLE;

-- Database invariants hold whoever writes (superuser here): exclusion, one open session, immutability.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  t2 uuid := current_setting('test.t2')::uuid;
  member uuid := current_setting('test.member_a')::uuid;
BEGIN
  PERFORM pg_temp.expect('23P01',NULL,format($q$INSERT INTO sales.reservations (tenant_id,branch_id,table_id,start_at,end_at,party_size,contact_name,created_by)
    SELECT tenant_id,branch_id,table_id,start_at,end_at,party_size,'Duplicado',%L FROM sales.reservations
    WHERE tenant_id=%L AND table_id=%L AND status IN ('requested','confirmed') AND NOT overlap_authorized LIMIT 1$q$,member,t,t2));
  PERFORM pg_temp.expect('23505',NULL,format($q$INSERT INTO sales.table_sessions (tenant_id,branch_id,table_id,opened_by,party_size)
    SELECT tenant_id,branch_id,table_id,opened_by,party_size FROM sales.table_sessions
    WHERE tenant_id=%L AND status='open' LIMIT 1$q$,t));
  PERFORM pg_temp.expect('PT409','table_session_closed',format($q$UPDATE sales.table_sessions SET version=version+1 WHERE id=%L$q$,current_setting('test.s1')));
  PERFORM pg_temp.expect('42501','dining_records_immutable',format($q$DELETE FROM sales.reservations WHERE id=%L$q$,current_setting('test.r1')));
  PERFORM pg_temp.expect('42501','dining_records_immutable',format($q$DELETE FROM sales.table_sessions WHERE id=%L$q$,current_setting('test.s1')));
  PERFORM pg_temp.expect('PT409','reservation_state',format($q$UPDATE sales.reservations SET status='seated',version=version+1 WHERE id=(SELECT id FROM sales.reservations WHERE tenant_id=%L AND status='requested' LIMIT 1)$q$,t));
  PERFORM pg_temp.expect('42501','reservation_immutable',format($q$UPDATE sales.reservations SET contact_name='Otro',version=version+1 WHERE id=%L$q$,current_setting('test.r1')));
END;
$$;

-- Least privilege: nothing reachable by anon, commands owned by the restricted role.
DO $$
DECLARE
  bad text;
BEGIN
  SELECT string_agg(p.proname,',') INTO bad FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname IN ('sales','api') AND (p.proname LIKE '%dining%' OR p.proname LIKE '%reservation%' OR p.proname LIKE '%table_%')
    AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'));
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Dining functions executable by anon or service_role: %',bad; END IF;
  SELECT string_agg(p.proname,',') INTO bad FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='sales' AND p.prosecdef AND (p.proname LIKE '%dining%' OR p.proname LIKE '%reservation%'
    OR p.proname LIKE '%table_%') AND pg_get_userbyid(p.proowner)<>'tavora_dining_writer';
  IF bad IS NOT NULL THEN RAISE EXCEPTION 'Dining definer functions with a wrong owner: %',bad; END IF;
  IF EXISTS (SELECT FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='api' AND p.proname IN ('create_reservation','open_table_session','dining_floor') AND p.prosecdef) THEN
    RAISE EXCEPTION 'API wrappers must be SECURITY INVOKER';
  END IF;
  IF has_function_privilege('authenticated','sales.dining_gate(uuid,uuid,text,uuid,text,bytea)','EXECUTE') THEN
    RAISE EXCEPTION 'Internal helper is executable by authenticated';
  END IF;
END;
$$;
ROLLBACK;
