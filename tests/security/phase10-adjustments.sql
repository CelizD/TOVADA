-- RD-10.04 (FR-14, BRD-052, BRD-056, SECX-019): counts, adjustments and waste with approval by another person, tenant
-- threshold, automatic application, expiry alerts, reconciliation, isolation and privileges.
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
    'Adjustment tests A','adjustment-a','Centro','MXN','America/Tijuana','04:00') info
)
SELECT set_config('test.tenant',info->>'tenantId',true),set_config('test.branch',info->>'branchId',true) FROM onboard;
SELECT pg_temp.act('b');
WITH onboard AS (
  SELECT api.onboard_company('10000000-0000-4000-8000-000000000012',
    'Adjustment tests B','adjustment-b','Norte','MXN','America/Tijuana','04:00') info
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
  PERFORM set_config('test.lot_ok',api.create_lot(t,b,pg_temp.cfg('milk'),'OK',today+20,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_soon',api.create_lot(t,b,pg_temp.cfg('milk'),'SOON',today+3,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.lot_old',api.create_lot(t,b,pg_temp.cfg('milk'),'OLD',today-1,NULL,gen_random_uuid())->>'lotId',true);
  PERFORM set_config('test.b_flour',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('flour'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_ok',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_ok'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_soon',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_soon'),gen_random_uuid())->>'balanceId',true);
  PERFORM set_config('test.b_old',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('milk'),pg_temp.cfg('lot_old'),gen_random_uuid())->>'balanceId',true);
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_flour'),'10','5','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_ok'),'4','2','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_soon'),'2','2','Compra',gen_random_uuid());
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_old'),'3',NULL,'Vencida en bodega',gen_random_uuid());
END;
$$;

-- Isolation: the other tenant's owner reaches nothing.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.request_adjustment(%L,%L,%L,'waste','1','damaged','Prueba',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.decide_adjustment(%L,%L,%L,'approve',1,NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.open_stock_count(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('wh'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.set_stock_policy(%L,%L,'10',7,0,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_adjustments(%L,%L,NULL,NULL,NULL,10)$q$,t,b));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.list_expiry_alerts(%L,%L,NULL)$q$,t,b));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.reconcile_inventory(%L,%L)$q$,t,b));
  PERFORM pg_temp.expect('42501',NULL,'SELECT count(*) FROM inventory.stock_adjustments');
  PERFORM pg_temp.expect('42501',NULL,format($q$SELECT inventory.apply_adjustment(%L,%L,%L,%L,false,NULL,%L)$q$,t,b,gen_random_uuid(),gen_random_uuid(),gen_random_uuid()));
END;
$$;

-- B joins tenant 1 as an approver (stock.approve and stock.read), never as an adjuster.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b_user uuid := (current_setting('test.claims_b')::jsonb->>'sub')::uuid;
  membership uuid;
  role_id uuid;
BEGIN
  RESET ROLE;
  INSERT INTO core.memberships (tenant_id,user_id,status) VALUES (t,b_user,'active') RETURNING id INTO membership;
  INSERT INTO core.roles (tenant_id,code,name,scope,status) VALUES (t,'stock_approver','Aprobador','tenant','active') RETURNING id INTO role_id;
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
  SELECT t,role_id,id FROM core.permissions WHERE code IN ('stock.approve','stock.read');
  INSERT INTO core.branch_memberships (tenant_id,membership_id,branch_id) VALUES (t,membership,pg_temp.br());
  INSERT INTO core.membership_roles (tenant_id,membership_id,role_id) VALUES (t,membership,role_id);
  SET LOCAL ROLE authenticated;
END;
$$;

-- Policy: defaults, versioned update, validation.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  p jsonb;
BEGIN
  p := api.get_stock_policy(t,b);
  IF p->>'autoApproveValue'<>'0' OR (p->>'expiryAlertDays')::int<>7 OR (p->>'version')::int<>0 THEN RAISE EXCEPTION 'Default policy: %',p; END IF;
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.set_stock_policy(%L,%L,'20.50',7,3,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_stock_policy(%L,%L,'-1',7,0,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_stock_policy(%L,%L,'1.234',7,0,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.set_stock_policy(%L,%L,'1',91,0,%L)$q$,t,b,gen_random_uuid()));
  p := api.set_stock_policy(t,b,'0',7,0,gen_random_uuid());
  IF (p->>'version')::int<>1 THEN RAISE EXCEPTION 'Policy version: %',p; END IF;
END;
$$;

-- Above the threshold (zero): a request waits; nothing moves; validation of the request.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
  op uuid := gen_random_uuid();
  l jsonb;
BEGIN
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.request_adjustment(%L,%L,%L,'waste','-1','damaged','Derrame',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.request_adjustment(%L,%L,%L,'waste','1',NULL,'Derrame',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.request_adjustment(%L,%L,%L,'adjustment','1','damaged','Hallazgo',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.request_adjustment(%L,%L,%L,'adjustment','0','','Hallazgo',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.request_adjustment(%L,%L,%L,'adjustment','1',NULL,'ab',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.request_adjustment(%L,%L,%L,'adjustment','1',NULL,'Hallazgo',%L)$q$,t,b,gen_random_uuid(),gen_random_uuid()));
  r := api.request_adjustment(t,b,pg_temp.cfg('b_flour'),'waste','2','damaged','Derrame en bodega',op);
  IF r->>'status'<>'pending' OR (r->>'autoApplied')::boolean OR (r->>'version')::int<>1 THEN RAISE EXCEPTION 'Waste should wait: %',r; END IF;
  PERFORM set_config('test.adj1',r->>'adjustmentId',true);
  IF api.request_adjustment(t,b,pg_temp.cfg('b_flour'),'waste','2','damaged','Derrame en bodega',op) IS DISTINCT FROM r THEN RAISE EXCEPTION 'Replay must return the stored result'; END IF;
  PERFORM pg_temp.expect('PT409','inventory_idempotency_conflict',format($q$SELECT api.request_adjustment(%L,%L,%L,'waste','3','damaged','Derrame en bodega',%L)$q$,t,b,pg_temp.cfg('b_flour'),op));
  l := api.list_adjustments(t,b,'pending',NULL,NULL,10);
  IF jsonb_array_length(l->'adjustments')<>1 OR l->'adjustments'->0->>'estimatedValue'<>'10' OR l->'adjustments'->0->>'qtyDelta'<>'-2' THEN
    RAISE EXCEPTION 'Pending list: %',l;
  END IF;
  -- The requester can never decide it, whatever role they hold.
  PERFORM pg_temp.expect('42501','inventory_self_approval',format($q$SELECT api.decide_adjustment(%L,%L,%L,'approve',1,NULL,%L)$q$,t,b,pg_temp.cfg('adj1'),gen_random_uuid()));
END;
$$;

-- B approves: a person who is not the requester and holds stock.approve; B cannot request.
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  op uuid := gen_random_uuid();
  r jsonb;
BEGIN
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.request_adjustment(%L,%L,%L,'waste','1','damaged','Sin permiso',%L)$q$,t,b,pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.open_stock_count(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('wh'),gen_random_uuid()));
  PERFORM pg_temp.expect('42501','inventory_forbidden',format($q$SELECT api.set_stock_policy(%L,%L,'10',7,1,%L)$q$,t,b,gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_version_conflict',format($q$SELECT api.decide_adjustment(%L,%L,%L,'approve',7,NULL,%L)$q$,t,b,pg_temp.cfg('adj1'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.decide_adjustment(%L,%L,%L,'reject',1,NULL,%L)$q$,t,b,pg_temp.cfg('adj1'),gen_random_uuid()));
  r := api.decide_adjustment(t,b,pg_temp.cfg('adj1'),'approve',1,NULL,op);
  IF r->>'status'<>'applied' OR r->>'movementId' IS NULL OR (r->>'version')::int<>2 THEN RAISE EXCEPTION 'Approval: %',r; END IF;
  IF api.decide_adjustment(t,b,pg_temp.cfg('adj1'),'approve',1,NULL,op) IS DISTINCT FROM r THEN RAISE EXCEPTION 'Approval replay'; END IF;
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.decide_adjustment(%L,%L,%L,'approve',2,NULL,%L)$q$,t,b,pg_temp.cfg('adj1'),gen_random_uuid()));
  -- The ledger holds the waste at the average cost, and the balance followed.
  IF (SELECT x->>'kind' FROM jsonb_array_elements(api.list_stock_movements(t,b,NULL,pg_temp.cfg('flour'),NULL,1)->'movements') x)<>'waste'
    OR (SELECT x->>'costTotal' FROM jsonb_array_elements(api.list_stock_movements(t,b,NULL,pg_temp.cfg('flour'),NULL,1)->'movements') x)<>'10' THEN
    RAISE EXCEPTION 'Waste movement is wrong';
  END IF;
  IF (SELECT x->>'qty' FROM jsonb_array_elements(api.list_stock_valuation(t,b,NULL,NULL,NULL,10)->'valuations') x WHERE x->>'sku'='HAR-001')<>'8' THEN
    RAISE EXCEPTION 'Flour should be 8 after the waste';
  END IF;
END;
$$;

-- Rejection keeps the stock and the reason; a second adjustment (found stock) is rejected.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  r := api.request_adjustment(t,b,pg_temp.cfg('b_flour'),'adjustment','1',NULL,'Posible hallazgo',gen_random_uuid());
  PERFORM set_config('test.adj2',r->>'adjustmentId',true);
END;
$$;
SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  r := api.decide_adjustment(t,b,pg_temp.cfg('adj2'),'reject',1,'Sin evidencia del hallazgo',gen_random_uuid());
  IF r->>'status'<>'rejected' OR r->'movementId' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'Rejection: %',r; END IF;
  IF (SELECT x->>'qty' FROM jsonb_array_elements(api.list_stock_valuation(t,b,NULL,NULL,NULL,10)->'valuations') x WHERE x->>'sku'='HAR-001')<>'8' THEN
    RAISE EXCEPTION 'A rejection must not move stock';
  END IF;
  IF jsonb_array_length(api.list_adjustments(t,b,'rejected',NULL,NULL,10)->'adjustments')<>1 THEN RAISE EXCEPTION 'Rejected list'; END IF;
END;
$$;

-- Automatic application: a positive threshold and a known value; unknown value always waits.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  PERFORM api.set_stock_policy(t,b,'5',7,1,gen_random_uuid());
  r := api.request_adjustment(t,b,pg_temp.cfg('b_flour'),'waste','1','spoiled','Caducidad de mezcla',gen_random_uuid());
  IF r->>'status'<>'applied' OR NOT (r->>'autoApplied')::boolean OR r->>'movementId' IS NULL THEN RAISE EXCEPTION 'Small waste should apply: %',r; END IF;
  -- 3 litres of the expired lot are worth 6 (average 2), above the threshold of 5: they wait for a person.
  r := api.request_adjustment(t,b,pg_temp.cfg('b_old'),'waste','3','expired','Leche vencida',gen_random_uuid());
  IF r->>'status'<>'pending' THEN RAISE EXCEPTION 'A value above the threshold must wait: %',r; END IF;
  PERFORM set_config('test.adj_old',r->>'adjustmentId',true);
  -- An item without any known cost cannot be valued, so even a tiny waste waits for a person.
  PERFORM set_config('test.salt',api.create_stock_item(t,b,'SAL-001','Sal','kg','ingredient',false,gen_random_uuid())->>'itemId',true);
  PERFORM set_config('test.b_salt',api.open_stock_balance(t,b,pg_temp.cfg('wh'),pg_temp.cfg('salt'),NULL,gen_random_uuid())->>'balanceId',true);
  PERFORM api.receive_stock(t,b,pg_temp.cfg('b_salt'),'2',NULL,'Donación',gen_random_uuid());
  r := api.request_adjustment(t,b,pg_temp.cfg('b_salt'),'waste','1','lost','Extravío de sal',gen_random_uuid());
  IF r->>'status'<>'pending' THEN RAISE EXCEPTION 'Unknown value must wait: %',r; END IF;
  PERFORM set_config('test.adj_salt',r->>'adjustmentId',true);
  -- More than the stock that is free cannot be wasted, even by a person who approves (checked at the decision).
  r := api.request_adjustment(t,b,pg_temp.cfg('b_soon'),'waste','9','damaged','Exceso imposible',gen_random_uuid());
  PERFORM set_config('test.adj_big',r->>'adjustmentId',true);
END;
$$;

-- Expiry alerts before the expired lot is discarded: expired and expiring show, the distant lot does not.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  a jsonb;
BEGIN
  a := api.list_expiry_alerts(t,b,NULL);
  IF (a->>'alertDays')::int<>7 OR jsonb_array_length(a->'alerts')<>2
    OR a->'alerts'->0->>'lotCode'<>'OLD' OR a->'alerts'->0->>'level'<>'expired' OR a->'alerts'->0->>'available'<>'0'
    OR a->'alerts'->1->>'lotCode'<>'SOON' OR a->'alerts'->1->>'level'<>'expiring' OR a->'alerts'->1->>'daysLeft'<>'3' THEN
    RAISE EXCEPTION 'Expiry alerts: %',a;
  END IF;
  PERFORM api.set_stock_policy(t,b,'5',30,2,gen_random_uuid());
  IF jsonb_array_length(api.list_expiry_alerts(t,b,NULL)->'alerts')<>3 THEN RAISE EXCEPTION 'A wider window should show the OK lot'; END IF;
  PERFORM api.set_stock_policy(t,b,'5',7,3,gen_random_uuid());
END;
$$;

SELECT pg_temp.act('b');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  r := api.decide_adjustment(t,b,pg_temp.cfg('adj_old'),'approve',1,NULL,gen_random_uuid());
  IF r->>'status'<>'applied' THEN RAISE EXCEPTION 'Waste of an expired lot must be possible: %',r; END IF;
  PERFORM pg_temp.expect('PT409','inventory_insufficient_stock',format($q$SELECT api.decide_adjustment(%L,%L,%L,'approve',1,NULL,%L)$q$,t,b,pg_temp.cfg('adj_big'),gen_random_uuid()));
  IF (SELECT x->>'status' FROM jsonb_array_elements(api.list_adjustments(t,b,NULL,NULL,NULL,50)->'adjustments') x WHERE x->>'id'=current_setting('test.adj_big'))<>'pending' THEN
    RAISE EXCEPTION 'A failed approval must leave the request pending';
  END IF;
  r := api.decide_adjustment(t,b,pg_temp.cfg('adj_big'),'reject',1,'Cantidad imposible',gen_random_uuid());
  r := api.decide_adjustment(t,b,pg_temp.cfg('adj_salt'),'reject',1,'Se localizó la sal',gen_random_uuid());
END;
$$;

-- Counts: snapshot, one open count per warehouse, differences become adjustments, stale counts are refused.
SELECT pg_temp.act('a');
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  c jsonb;
  r jsonb;
  g jsonb;
BEGIN
  c := api.open_stock_count(t,b,pg_temp.cfg('wh'),gen_random_uuid());
  IF (c->>'lines')::int<>5 OR c->>'status'<>'open' THEN RAISE EXCEPTION 'Count snapshot: %',c; END IF;
  PERFORM set_config('test.count1',c->>'countId',true);
  PERFORM pg_temp.expect('PT409','inventory_count_open',format($q$SELECT api.open_stock_count(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('wh'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.record_count_line(%L,%L,%L,%L,'-1',%L)$q$,t,b,pg_temp.cfg('count1'),pg_temp.cfg('b_flour'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT404','inventory_not_found',format($q$SELECT api.record_count_line(%L,%L,%L,%L,'1',%L)$q$,t,b,pg_temp.cfg('count1'),gen_random_uuid(),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.close_stock_count(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('count1'),gen_random_uuid()));
  -- Flour is 6 free (8 - 1 - ...): count it at 5 kg; the milk lines stay uncounted and untouched.
  g := api.get_stock_count(t,b,pg_temp.cfg('count1'));
  IF (SELECT x->>'expectedQty' FROM jsonb_array_elements(g->'lines') x WHERE x->>'sku'='HAR-001')<>'7' THEN RAISE EXCEPTION 'Expected flour 7: %',g; END IF;
  PERFORM api.record_count_line(t,b,pg_temp.cfg('count1'),pg_temp.cfg('b_flour'),'6',gen_random_uuid());
  r := api.close_stock_count(t,b,pg_temp.cfg('count1'),gen_random_uuid());
  IF r->>'status'<>'closed' OR (r->>'adjustments')::int<>1 OR (r->>'autoApplied')::int<>1 OR (r->>'pending')::int<>0 THEN
    RAISE EXCEPTION 'Count closing: %',r;
  END IF;
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.close_stock_count(%L,%L,%L,%L)$q$,t,b,pg_temp.cfg('count1'),gen_random_uuid()));
  PERFORM pg_temp.expect('PT409','inventory_invalid_state',format($q$SELECT api.record_count_line(%L,%L,%L,%L,'1',%L)$q$,t,b,pg_temp.cfg('count1'),pg_temp.cfg('b_flour'),gen_random_uuid()));
  IF (SELECT x->>'qty' FROM jsonb_array_elements(api.list_stock_valuation(t,b,NULL,NULL,NULL,10)->'valuations') x WHERE x->>'sku'='HAR-001')<>'6' THEN
    RAISE EXCEPTION 'The count should leave 6 kg';
  END IF;
  IF jsonb_array_length(api.list_adjustments(t,b,NULL,pg_temp.cfg('count1'),NULL,10)->'adjustments')<>1 THEN RAISE EXCEPTION 'Count adjustments filter'; END IF;
  -- A second count goes stale when the stock moves after it was opened.
  c := api.open_stock_count(t,b,pg_temp.cfg('wh'),gen_random_uuid());
  PERFORM api.record_count_line(t,b,(c->>'countId')::uuid,pg_temp.cfg('b_flour'),'5',gen_random_uuid());
  PERFORM api.issue_stock(t,b,pg_temp.cfg('b_flour'),'1','Salida durante el conteo',gen_random_uuid());
  PERFORM pg_temp.expect('PT409','inventory_count_stale',format($q$SELECT api.close_stock_count(%L,%L,%L,%L)$q$,t,b,c->>'countId',gen_random_uuid()));
END;
$$;

-- Reconciliation and consistency after all the movements; checks never repair anything.
DO $$
DECLARE
  t uuid := pg_temp.tb();
  b uuid := pg_temp.br();
  r jsonb;
BEGIN
  r := api.reconcile_inventory(t,b);
  IF NOT (r->>'consistent')::boolean OR (r->>'pendingAdjustments')::int<>0 THEN RAISE EXCEPTION 'Reconciliation: %',r; END IF;
  IF jsonb_array_length(api.list_adjustments(t,b,NULL,NULL,NULL,2)->'adjustments')<>2
    OR (api.list_adjustments(t,b,NULL,NULL,NULL,2)->>'next') IS NULL THEN RAISE EXCEPTION 'Adjustment paging'; END IF;
  PERFORM pg_temp.expect('PT422','inventory_invalid',format($q$SELECT api.list_adjustments(%L,%L,'bogus',NULL,NULL,5)$q$,t,b));
END;
$$;

-- Rows that decided are history; events and audit carry no values; the roles are not over-powered.
RESET ROLE;
DO $$
DECLARE
  t uuid := pg_temp.tb();
BEGIN
  BEGIN
    UPDATE inventory.stock_adjustments SET reason='Reescrito' WHERE id=pg_temp.cfg('adj1');
    RAISE EXCEPTION 'A decided adjustment was rewritten';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  BEGIN
    DELETE FROM inventory.stock_adjustments WHERE id=pg_temp.cfg('adj2');
    RAISE EXCEPTION 'A decided adjustment was deleted';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  BEGIN
    UPDATE inventory.stock_adjustments SET status='applied',decided_by=requested_by,auto_applied=false,
      decided_at=now(),movement_id=gen_random_uuid() WHERE id=pg_temp.cfg('adj_big');
    RAISE EXCEPTION 'Self-approval slipped past the constraint';
  EXCEPTION WHEN SQLSTATE 'PT409' OR check_violation THEN NULL;
  END;
  IF EXISTS (SELECT FROM ops.outbox_events WHERE tenant_id=t AND aggregate_type='stock_adjustment'
    AND payload::text ~* '"(unit_?cost|cost_?total|cost|value|estimated_?value)"') THEN RAISE EXCEPTION 'Outbox payload leaks value'; END IF;
  IF (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='stock.adjustment_requested')<5
    OR (SELECT count(*) FROM ops.outbox_events WHERE tenant_id=t AND event_type='stock.adjustment_decided')<5 THEN
    RAISE EXCEPTION 'Adjustment events are missing';
  END IF;
  IF EXISTS (SELECT FROM ops.audit_events WHERE tenant_id=t AND action LIKE 'inventory.adjustment%'
    AND changes::text ~* '"(unit_?cost|cost_?total|cost|value|estimated_?value|estimatedValue)"') THEN RAISE EXCEPTION 'Audit leaks value'; END IF;
  IF (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.adjustment_decide')<4
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action IN ('inventory.count_open','inventory.count_close'))<3
    OR (SELECT count(*) FROM ops.audit_events WHERE tenant_id=t AND action='inventory.policy')<4 THEN
    RAISE EXCEPTION 'Audit trail is incomplete';
  END IF;
  IF has_function_privilege('authenticated','inventory.apply_adjustment(uuid,uuid,uuid,uuid,boolean,text,uuid)','EXECUTE')
    OR has_function_privilege('authenticated','inventory.new_adjustment(uuid,uuid,uuid,uuid,text,numeric,text,text,uuid,numeric,uuid)','EXECUTE')
    OR has_function_privilege('anon','api.decide_adjustment(uuid,uuid,uuid,text,bigint,text,uuid)','EXECUTE')
    OR has_table_privilege('authenticated','inventory.stock_adjustments','SELECT')
    OR has_table_privilege('authenticated','inventory.stock_counts','SELECT')
    OR has_table_privilege('tavora_kds_writer','inventory.stock_adjustments','SELECT') THEN
    RAISE EXCEPTION 'Adjustment objects are over-exposed';
  END IF;
END;
$$;
ROLLBACK;
