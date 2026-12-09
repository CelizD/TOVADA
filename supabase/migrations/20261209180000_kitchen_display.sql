-- RD-09 (FR-06, AT-X14, AT-06): kitchen stations, category routing, tickets emitted in the confirmation transaction,
-- preparation states with a once-only minimal consumption of the stock reservation, recovery feed and metrics.
-- Decisions of the owner of 2026-12-09 (ADR-021): routing by catalog category with a default station; tickets are
-- emitted in the same transaction that confirms the order; sales.orders.status is NOT extended (the order's kitchen
-- state is derived from its tickets); consumption only marks consumed_qty of the reservation; polling by durable
-- cursor instead of Realtime; later changes to a sent order (BRD-025) are deferred.

INSERT INTO core.permissions (code,description) VALUES
  ('stations.manage','Configurar estaciones de cocina, enrutamiento y asignaciones'),
  ('kds.read','Consultar tickets de las estaciones asignadas'),
  ('kds.operate','Aceptar, iniciar, terminar y entregar tickets de cocina'),
  ('kds.recover','Recuperar un ticket de cocina por error, con motivo');
CREATE POLICY onboarding_read_kds_permissions ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code IN ('stations.manage','kds.read','kds.operate','kds.recover'));
CREATE OR REPLACE FUNCTION core.grant_cash_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id,role_id,permission_id,created_by)
  SELECT NEW.tenant_id,NEW.id,id,NEW.created_by FROM core.permissions
  WHERE code IN ('cash.read','cash.open','cash.adjust','cash.close','payments.capture',
    'refunds.request','refunds.approve','refunds.execute','finance.read','finance.post',
    'tables.read','tables.manage','tables.assign','reservations.read','reservations.write',
    'reservations.override','stations.manage','kds.read','kds.operate','kds.recover')
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active'
  AND p.code IN ('stations.manage','kds.read','kds.operate','kds.recover')
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE TABLE sales.kitchen_stations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  name text NOT NULL CHECK (name = btrim(name) AND char_length(name) BETWEEN 1 AND 60),
  is_default boolean NOT NULL DEFAULT false,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  UNIQUE (tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);
CREATE UNIQUE INDEX kitchen_station_name ON sales.kitchen_stations(tenant_id,branch_id,lower(name))
  WHERE status='active';
CREATE UNIQUE INDEX kitchen_station_default ON sales.kitchen_stations(tenant_id,branch_id)
  WHERE is_default AND status='active';

CREATE TABLE sales.station_routes (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  category_id uuid NOT NULL,
  station_id uuid NOT NULL,
  PRIMARY KEY (tenant_id,branch_id,category_id),
  FOREIGN KEY (tenant_id,branch_id,station_id) REFERENCES sales.kitchen_stations(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,category_id) REFERENCES catalog.categories(tenant_id,id)
);

CREATE TABLE sales.station_members (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  station_id uuid NOT NULL,
  membership_id uuid NOT NULL,
  PRIMARY KEY (tenant_id,station_id,membership_id),
  FOREIGN KEY (tenant_id,branch_id,station_id) REFERENCES sales.kitchen_stations(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,membership_id) REFERENCES core.memberships(tenant_id,id)
);

CREATE TABLE sales.kitchen_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  order_id uuid NOT NULL,
  station_id uuid NOT NULL,
  folio text NOT NULL,
  status text NOT NULL DEFAULT 'new' CHECK (status IN ('new','accepted','in_progress','ready','delivered')),
  priority integer NOT NULL DEFAULT 0 CHECK (priority BETWEEN 0 AND 2),
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  accepted_at timestamptz,
  started_at timestamptz,
  ready_at timestamptz,
  delivered_at timestamptz,
  UNIQUE (tenant_id,branch_id,id),
  UNIQUE (tenant_id,order_id,station_id),
  FOREIGN KEY (tenant_id,branch_id,order_id) REFERENCES sales.orders(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,station_id) REFERENCES sales.kitchen_stations(tenant_id,branch_id,id)
);
CREATE INDEX kitchen_ticket_queue ON sales.kitchen_tickets(tenant_id,branch_id,station_id,status,created_at);
CREATE INDEX kitchen_ticket_order ON sales.kitchen_tickets(tenant_id,order_id);

CREATE TABLE sales.kitchen_ticket_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  ticket_id uuid NOT NULL,
  order_line_id uuid NOT NULL,
  position integer NOT NULL CHECK (position BETWEEN 1 AND 200),
  name text NOT NULL,
  quantity numeric(20,6) NOT NULL CHECK (quantity > 0),
  modifiers jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(modifiers)='array'),
  UNIQUE (tenant_id,ticket_id,order_line_id),
  FOREIGN KEY (tenant_id,branch_id,ticket_id) REFERENCES sales.kitchen_tickets(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,order_line_id) REFERENCES sales.order_lines(tenant_id,branch_id,id)
);

CREATE TABLE sales.kitchen_ticket_events (
  seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  ticket_id uuid NOT NULL,
  station_id uuid NOT NULL,
  event text NOT NULL CHECK (event IN ('created','accepted','started','ready','delivered','recovered','prioritized')),
  from_status text,
  to_status text,
  actor_id uuid,
  reason text,
  occurred_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  FOREIGN KEY (tenant_id,branch_id,ticket_id) REFERENCES sales.kitchen_tickets(tenant_id,branch_id,id)
);
CREATE INDEX kitchen_event_feed ON sales.kitchen_ticket_events(tenant_id,branch_id,seq);

CREATE TABLE sales.kitchen_operation_receipts (
  tenant_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  command text NOT NULL,
  request_hash bytea NOT NULL CHECK (octet_length(request_hash)=32),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (tenant_id,operation_id)
);

REVOKE ALL ON sales.kitchen_stations,sales.station_routes,sales.station_members,sales.kitchen_tickets,
  sales.kitchen_ticket_lines,sales.kitchen_ticket_events,sales.kitchen_operation_receipts
  FROM PUBLIC,anon,authenticated,service_role;

-- Guards: legal transitions, optimistic versions, immutable identity, append-only events, whoever writes.
CREATE FUNCTION sales.guard_kitchen_ticket() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF NEW.id<>OLD.id OR NEW.tenant_id<>OLD.tenant_id OR NEW.branch_id<>OLD.branch_id OR NEW.order_id<>OLD.order_id
    OR NEW.station_id<>OLD.station_id OR NEW.folio<>OLD.folio OR NEW.created_at<>OLD.created_at THEN
    RAISE EXCEPTION 'kds_immutable' USING ERRCODE='42501';
  END IF;
  IF NEW.version<>OLD.version+1 THEN RAISE EXCEPTION 'kds_version_conflict' USING ERRCODE='PT409'; END IF;
  IF NEW.status<>OLD.status AND NOT (
    (OLD.status='new' AND NEW.status IN ('accepted','in_progress'))
    OR (OLD.status='accepted' AND NEW.status='in_progress')
    OR (OLD.status='in_progress' AND NEW.status='ready')
    OR (OLD.status='ready' AND NEW.status IN ('delivered','in_progress'))
    OR (OLD.status='delivered' AND NEW.status='ready')) THEN
    RAISE EXCEPTION 'kds_state' USING ERRCODE='PT409';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER kitchen_ticket_guard BEFORE UPDATE ON sales.kitchen_tickets
  FOR EACH ROW EXECUTE FUNCTION sales.guard_kitchen_ticket();

CREATE FUNCTION sales.guard_kitchen_station() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
  IF NEW.id<>OLD.id OR NEW.tenant_id<>OLD.tenant_id OR NEW.branch_id<>OLD.branch_id OR NEW.name<>OLD.name
    OR NEW.created_at<>OLD.created_at THEN
    RAISE EXCEPTION 'kds_immutable' USING ERRCODE='42501';
  END IF;
  IF OLD.status='archived' THEN RAISE EXCEPTION 'kds_archived' USING ERRCODE='PT409'; END IF;
  IF NEW.version<>OLD.version+1 THEN RAISE EXCEPTION 'kds_version_conflict' USING ERRCODE='PT409'; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER kitchen_station_guard BEFORE UPDATE ON sales.kitchen_stations
  FOR EACH ROW EXECUTE FUNCTION sales.guard_kitchen_station();

CREATE FUNCTION sales.forbid_kitchen_change() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$ BEGIN RAISE EXCEPTION 'kds_records_immutable' USING ERRCODE='42501'; END; $$;
CREATE TRIGGER kitchen_station_no_delete BEFORE DELETE ON sales.kitchen_stations
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_kitchen_change();
CREATE TRIGGER kitchen_ticket_no_delete BEFORE DELETE ON sales.kitchen_tickets
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_kitchen_change();
CREATE TRIGGER kitchen_line_immutable BEFORE UPDATE OR DELETE ON sales.kitchen_ticket_lines
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_kitchen_change();
CREATE TRIGGER kitchen_event_immutable BEFORE UPDATE OR DELETE ON sales.kitchen_ticket_events
  FOR EACH ROW EXECUTE FUNCTION sales.forbid_kitchen_change();
REVOKE ALL ON FUNCTION sales.guard_kitchen_ticket(),sales.guard_kitchen_station(),sales.forbid_kitchen_change()
  FROM PUBLIC,anon,authenticated,service_role;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='tavora_kds_writer') THEN
    CREATE ROLE tavora_kds_writer NOLOGIN;
  END IF;
END;
$$;
GRANT authenticated TO tavora_kds_writer;
GRANT USAGE ON SCHEMA ops,inventory,catalog TO tavora_kds_writer;
GRANT SELECT,INSERT ON sales.kitchen_stations,sales.station_routes,sales.station_members,sales.kitchen_tickets,
  sales.kitchen_ticket_lines,sales.kitchen_ticket_events,sales.kitchen_operation_receipts TO tavora_kds_writer;
GRANT UPDATE ON sales.kitchen_stations,sales.kitchen_tickets,sales.station_routes TO tavora_kds_writer;
GRANT DELETE ON sales.station_routes,sales.station_members TO tavora_kds_writer;
GRANT SELECT (id,tenant_id,branch_id,order_id,position,variant_id,quantity,snapshot) ON sales.order_lines TO tavora_kds_writer;
GRANT SELECT (id,tenant_id,product_id) ON catalog.variants TO tavora_kds_writer;
GRANT SELECT (id,tenant_id,category_id) ON catalog.products TO tavora_kds_writer;
GRANT SELECT (id,tenant_id) ON catalog.categories TO tavora_kds_writer;
GRANT SELECT (tenant_id,membership_id,branch_id) ON core.branch_memberships TO tavora_kds_writer;
GRANT SELECT (id,tenant_id,branch_id,order_line_id,qty,consumed_qty,released_qty) ON inventory.stock_reservations
  TO tavora_kds_writer;
GRANT UPDATE (consumed_qty) ON inventory.stock_reservations TO tavora_kds_writer;
GRANT INSERT ON ops.outbox_events TO tavora_kds_writer;
GRANT INSERT (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,
  request_id) ON ops.audit_events TO tavora_kds_writer;

ALTER TABLE sales.kitchen_stations ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.station_routes ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.station_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.kitchen_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.kitchen_ticket_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.kitchen_ticket_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.kitchen_operation_receipts ENABLE ROW LEVEL SECURITY;

-- Every access of the writer role is bound to the permissions of the command that needs it.
CREATE POLICY kds_station_read ON sales.kitchen_stations FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.read',branch_id)
    OR api.has_permission(tenant_id,'kds.operate',branch_id) OR api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY kds_station_insert ON sales.kitchen_stations FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_station_update ON sales.kitchen_stations FOR UPDATE TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_route_read ON sales.station_routes FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.read',branch_id)
    OR api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY kds_route_insert ON sales.station_routes FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_route_update ON sales.station_routes FOR UPDATE TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_route_delete ON sales.station_routes FOR DELETE TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_member_read ON sales.station_members FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.read',branch_id)
    OR api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_member_insert ON sales.station_members FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_member_delete ON sales.station_members FOR DELETE TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_ticket_read ON sales.kitchen_tickets FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.read',branch_id)
    OR api.has_permission(tenant_id,'kds.operate',branch_id) OR api.has_permission(tenant_id,'orders.confirm',branch_id)
    OR api.has_permission(tenant_id,'orders.read',branch_id));
CREATE POLICY kds_ticket_insert ON sales.kitchen_tickets FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY kds_ticket_update ON sales.kitchen_tickets FOR UPDATE TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'kds.operate',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_line_read ON sales.kitchen_ticket_lines FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.read',branch_id)
    OR api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_line_insert ON sales.kitchen_ticket_lines FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY kds_event_read ON sales.kitchen_ticket_events FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.read',branch_id)
    OR api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_event_insert ON sales.kitchen_ticket_events FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id) OR api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_receipt_read ON sales.kitchen_operation_receipts FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_receipt_insert ON sales.kitchen_operation_receipts FOR INSERT TO tavora_kds_writer
  WITH CHECK (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_line_source_read ON sales.order_lines FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY kds_variant_read ON catalog.variants FOR SELECT TO tavora_kds_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=variants.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY kds_product_read ON catalog.products FOR SELECT TO tavora_kds_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=products.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY kds_category_read ON catalog.categories FOR SELECT TO tavora_kds_writer
  USING (EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=categories.tenant_id
    AND m.user_id=(SELECT auth.uid()) AND m.status='active'));
CREATE POLICY kds_branch_member_read ON core.branch_memberships FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'stations.manage',branch_id));
CREATE POLICY kds_reservation_read ON inventory.stock_reservations FOR SELECT TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_reservation_consume ON inventory.stock_reservations FOR UPDATE TO tavora_kds_writer
  USING (api.has_permission(tenant_id,'kds.operate',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'kds.operate',branch_id));
CREATE POLICY kds_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_kds_writer
  WITH CHECK (aggregate_type='kitchen_ticket'
    AND (api.has_permission(tenant_id,'orders.confirm',branch_id) OR api.has_permission(tenant_id,'kds.operate',branch_id)));
CREATE POLICY audit_kds ON ops.audit_events FOR INSERT TO tavora_kds_writer
  WITH CHECK (action IN ('kds.config','kds.recover')
    AND resource_type IN ('kitchen_stations','station_routes','station_members','kitchen_tickets')
    AND result='applied' AND reason_code='kds' AND actor_user_id=(SELECT auth.uid()) AND session_id IS NOT NULL
    AND EXISTS (SELECT FROM core.memberships m WHERE m.tenant_id=audit_events.tenant_id
      AND m.id=audit_events.actor_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
    AND (api.has_permission(tenant_id,'stations.manage',branch_id) OR api.has_permission(tenant_id,'kds.recover',branch_id)));

-- ---------------------------------------------------------------- helpers
CREATE FUNCTION sales.kitchen_gate(
  p_tenant_id uuid,p_branch_id uuid,p_permission text,p_operation_id uuid,p_command text,p_hash bytea
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  prior record;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,p_permission,p_branch_id) THEN
    RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_operation_id IS NULL THEN RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.kitchen:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.command,r.request_hash,r.result INTO prior FROM sales.kitchen_operation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF prior.command<>p_command OR prior.request_hash<>p_hash THEN
      RAISE EXCEPTION 'kds_idempotency_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN prior.result;
  END IF;
  RETURN NULL;
END;
$$;

CREATE FUNCTION sales.kitchen_actor(p_tenant_id uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  actor uuid;
BEGIN
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501'; END IF;
  RETURN actor;
END;
$$;

CREATE FUNCTION sales.kitchen_finish(
  p_tenant_id uuid,p_branch_id uuid,p_operation_id uuid,p_command text,p_hash bytea,p_result jsonb
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  INSERT INTO sales.kitchen_operation_receipts (tenant_id,branch_id,operation_id,command,request_hash,result)
  VALUES (p_tenant_id,p_branch_id,p_operation_id,p_command,p_hash,p_result);
  RETURN p_result;
END;
$$;

CREATE FUNCTION sales.kitchen_hash(p_values jsonb) RETURNS bytea LANGUAGE sql IMMUTABLE SET search_path=''
AS $$ SELECT sha256(convert_to(p_values::text,'UTF8')) $$;

-- Station queues are visible to managers and to assigned members holding a KDS permission.
CREATE FUNCTION sales.kitchen_can_see(p_tenant_id uuid,p_branch_id uuid,p_station_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
  SELECT api.has_permission(p_tenant_id,'stations.manage',p_branch_id)
    OR ((api.has_permission(p_tenant_id,'kds.read',p_branch_id) OR api.has_permission(p_tenant_id,'kds.operate',p_branch_id))
      AND EXISTS (SELECT FROM sales.station_members sm
        JOIN core.memberships m ON m.tenant_id=sm.tenant_id AND m.id=sm.membership_id
        WHERE sm.tenant_id=p_tenant_id AND sm.branch_id=p_branch_id AND sm.station_id=p_station_id
          AND m.user_id=(SELECT auth.uid()) AND m.status='active'))
$$;

-- The feed order equals the commit order: events of a branch are written under one transaction-scoped lock.
CREATE FUNCTION sales.kitchen_event(
  p_tenant_id uuid,p_branch_id uuid,p_ticket_id uuid,p_station_id uuid,p_event text,p_from text,p_to text,
  p_actor uuid,p_reason text
) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.kitchen-feed:' || p_branch_id,0));
  INSERT INTO sales.kitchen_ticket_events (tenant_id,branch_id,ticket_id,station_id,event,from_status,to_status,actor_id,reason)
  VALUES (p_tenant_id,p_branch_id,p_ticket_id,p_station_id,p_event,p_from,p_to,p_actor,p_reason);
END;
$$;

CREATE FUNCTION sales.order_kitchen_state(p_tenant_id uuid,p_order_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
  SELECT CASE WHEN count(*)=0 THEN 'none'
    WHEN bool_and(t.status='delivered') THEN 'delivered'
    WHEN bool_and(t.status IN ('ready','delivered')) THEN 'ready'
    WHEN bool_or(t.status IN ('in_progress','ready','delivered')) THEN 'in_progress'
    ELSE 'new' END
  FROM sales.kitchen_tickets t WHERE t.tenant_id=p_tenant_id AND t.order_id=p_order_id
$$;

-- ---------------------------------------------------------------- emission (RD-09.02)
CREATE FUNCTION sales.emit_kitchen_tickets() RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  def uuid;
  actor uuid;
  line record;
  ticket uuid;
BEGIN
  SELECT s.id INTO def FROM sales.kitchen_stations s
  WHERE s.tenant_id=NEW.tenant_id AND s.branch_id=NEW.branch_id AND s.is_default AND s.status='active';
  -- A branch without stations has no kitchen screen: confirming the order must keep working.
  IF def IS NULL THEN RETURN NULL; END IF;
  SELECT m.id INTO actor FROM core.memberships m
  WHERE m.tenant_id=NEW.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  FOR line IN
    SELECT l.id,l.position,l.quantity,l.snapshot,COALESCE(st.id,def) station_id
    FROM sales.order_lines l
    JOIN catalog.variants v ON v.tenant_id=l.tenant_id AND v.id=l.variant_id
    JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id
    LEFT JOIN sales.station_routes r ON r.tenant_id=l.tenant_id AND r.branch_id=l.branch_id AND r.category_id=p.category_id
    LEFT JOIN sales.kitchen_stations st ON st.tenant_id=r.tenant_id AND st.branch_id=r.branch_id AND st.id=r.station_id
      AND st.status='active'
    WHERE l.tenant_id=NEW.tenant_id AND l.branch_id=NEW.branch_id AND l.order_id=NEW.id
    ORDER BY l.position
  LOOP
    SELECT t.id INTO ticket FROM sales.kitchen_tickets t
    WHERE t.tenant_id=NEW.tenant_id AND t.order_id=NEW.id AND t.station_id=line.station_id;
    IF NOT FOUND THEN
      ticket := gen_random_uuid();
      INSERT INTO sales.kitchen_tickets (id,tenant_id,branch_id,order_id,station_id,folio)
      VALUES (ticket,NEW.tenant_id,NEW.branch_id,NEW.id,line.station_id,NEW.folio);
      PERFORM sales.kitchen_event(NEW.tenant_id,NEW.branch_id,ticket,line.station_id,'created',NULL,'new',actor,NULL);
      INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
      VALUES (NEW.tenant_id,NEW.branch_id,'kitchen.ticket_created','kitchen_ticket',ticket,1,NEW.id,
        jsonb_build_object('ticketId',ticket,'orderId',NEW.id,'stationId',line.station_id,'status','new','version',1));
    END IF;
    INSERT INTO sales.kitchen_ticket_lines (tenant_id,branch_id,ticket_id,order_line_id,position,name,quantity,modifiers)
    VALUES (NEW.tenant_id,NEW.branch_id,ticket,line.id,line.position,COALESCE(line.snapshot->>'name','—'),line.quantity,
      COALESCE((SELECT jsonb_agg(m.value->>'name') FROM jsonb_array_elements(COALESCE(line.snapshot->'modifiers','[]'::jsonb)) m(value)),'[]'::jsonb))
    ON CONFLICT (tenant_id,ticket_id,order_line_id) DO NOTHING;
  END LOOP;
  RETURN NULL;
END;
$$;
CREATE TRIGGER kitchen_emit AFTER UPDATE OF status ON sales.orders
  FOR EACH ROW WHEN (OLD.status='draft' AND NEW.status='confirmed')
  EXECUTE FUNCTION sales.emit_kitchen_tickets();
REVOKE ALL ON FUNCTION sales.emit_kitchen_tickets() FROM PUBLIC,anon,authenticated,service_role;

-- ---------------------------------------------------------------- configuration (RD-09.01)
CREATE FUNCTION sales.create_kitchen_station(
  p_tenant_id uuid,p_branch_id uuid,p_name text,p_is_default boolean,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('create_station',p_branch_id,btrim(p_name),COALESCE(p_is_default,false)));
  prior jsonb;
  station uuid := gen_random_uuid();
  make_default boolean;
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'stations.manage',p_operation_id,'create_station',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 60 THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  -- The first station of a branch is always the default one, so no line is ever left without a queue.
  make_default := COALESCE(p_is_default,false) OR NOT EXISTS (SELECT FROM sales.kitchen_stations s
    WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.status='active');
  IF make_default THEN
    UPDATE sales.kitchen_stations SET is_default=false,version=version+1
    WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND is_default AND status='active';
  END IF;
  INSERT INTO sales.kitchen_stations (id,tenant_id,branch_id,name,is_default)
  VALUES (station,p_tenant_id,p_branch_id,btrim(p_name),make_default);
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'create_station',hash,
    jsonb_build_object('stationId',station,'isDefault',make_default,'version',1));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'kds_name_taken' USING ERRCODE='PT409';
END;
$$;

CREATE FUNCTION sales.archive_kitchen_station(
  p_tenant_id uuid,p_branch_id uuid,p_station_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('archive_station',p_branch_id,p_station_id,p_expected_version));
  prior jsonb;
  actor uuid;
  st record;
  revision bigint;
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'stations.manage',p_operation_id,'archive_station',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_station_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.kitchen_actor(p_tenant_id);
  SELECT s.* INTO st FROM sales.kitchen_stations s
  WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.id=p_station_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404'; END IF;
  IF st.status<>'active' THEN RAISE EXCEPTION 'kds_archived' USING ERRCODE='PT409'; END IF;
  IF st.version<>p_expected_version THEN RAISE EXCEPTION 'kds_version_conflict' USING ERRCODE='PT409'; END IF;
  IF st.is_default THEN RAISE EXCEPTION 'kds_station_default' USING ERRCODE='PT409'; END IF;
  IF EXISTS (SELECT FROM sales.station_routes r WHERE r.tenant_id=p_tenant_id AND r.station_id=p_station_id)
    OR EXISTS (SELECT FROM sales.kitchen_tickets t WHERE t.tenant_id=p_tenant_id AND t.station_id=p_station_id
      AND t.status<>'delivered') THEN
    RAISE EXCEPTION 'kds_station_in_use' USING ERRCODE='PT409';
  END IF;
  UPDATE sales.kitchen_stations SET status='archived',version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_station_id RETURNING version INTO STRICT revision;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'kds.config','kitchen_stations',p_station_id,'applied','kds',
    jsonb_build_object('before',jsonb_build_object('status','active'),'after',jsonb_build_object('status','archived')),
    p_operation_id);
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'archive_station',hash,
    jsonb_build_object('stationId',p_station_id,'status','archived','version',revision));
END;
$$;

CREATE FUNCTION sales.set_station_route(
  p_tenant_id uuid,p_branch_id uuid,p_category_id uuid,p_station_id uuid,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('set_route',p_branch_id,p_category_id,p_station_id));
  prior jsonb;
  actor uuid;
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'stations.manage',p_operation_id,'set_route',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_category_id IS NULL THEN RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422'; END IF;
  actor := sales.kitchen_actor(p_tenant_id);
  IF NOT EXISTS (SELECT FROM catalog.categories c WHERE c.tenant_id=p_tenant_id AND c.id=p_category_id) THEN
    RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404';
  END IF;
  IF p_station_id IS NULL THEN
    DELETE FROM sales.station_routes WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND category_id=p_category_id;
  ELSE
    IF NOT EXISTS (SELECT FROM sales.kitchen_stations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
        AND s.id=p_station_id AND s.status='active') THEN
      RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404';
    END IF;
    INSERT INTO sales.station_routes (tenant_id,branch_id,category_id,station_id)
    VALUES (p_tenant_id,p_branch_id,p_category_id,p_station_id)
    ON CONFLICT (tenant_id,branch_id,category_id) DO UPDATE SET station_id=EXCLUDED.station_id;
  END IF;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'kds.config','station_routes',p_category_id,'applied','kds',
    jsonb_build_object('after',jsonb_build_object('stationId',p_station_id)),p_operation_id);
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'set_route',hash,
    jsonb_build_object('categoryId',p_category_id,'stationId',p_station_id));
END;
$$;

CREATE FUNCTION sales.assign_station_member(
  p_tenant_id uuid,p_branch_id uuid,p_station_id uuid,p_membership_id uuid,p_assigned boolean,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('assign_member',p_branch_id,p_station_id,p_membership_id,p_assigned));
  prior jsonb;
  actor uuid;
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'stations.manage',p_operation_id,'assign_member',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_station_id IS NULL OR p_membership_id IS NULL OR p_assigned IS NULL THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.kitchen_actor(p_tenant_id);
  IF NOT EXISTS (SELECT FROM sales.kitchen_stations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id
      AND s.id=p_station_id AND s.status='active')
    OR NOT EXISTS (SELECT FROM core.branch_memberships bm WHERE bm.tenant_id=p_tenant_id AND bm.branch_id=p_branch_id
      AND bm.membership_id=p_membership_id) THEN
    RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404';
  END IF;
  IF p_assigned THEN
    INSERT INTO sales.station_members (tenant_id,branch_id,station_id,membership_id)
    VALUES (p_tenant_id,p_branch_id,p_station_id,p_membership_id) ON CONFLICT DO NOTHING;
  ELSE
    DELETE FROM sales.station_members WHERE tenant_id=p_tenant_id AND station_id=p_station_id
      AND membership_id=p_membership_id;
  END IF;
  INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
  VALUES (p_tenant_id,p_branch_id,actor,'kds.config','station_members',p_station_id,'applied','kds',
    jsonb_build_object('after',jsonb_build_object('membershipId',p_membership_id,'assigned',p_assigned)),p_operation_id);
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'assign_member',hash,
    jsonb_build_object('stationId',p_station_id,'membershipId',p_membership_id,'assigned',p_assigned));
END;
$$;

CREATE FUNCTION sales.kitchen_config(p_tenant_id uuid,p_branch_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  manage boolean;
BEGIN
  manage := p_branch_id IS NOT NULL AND api.has_permission(p_tenant_id,'stations.manage',p_branch_id);
  IF p_branch_id IS NULL OR NOT (manage OR api.has_permission(p_tenant_id,'kds.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'kds.operate',p_branch_id)) THEN
    RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object(
    'stations',(SELECT COALESCE(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'isDefault',s.is_default,
      'version',s.version,'members',CASE WHEN manage THEN
        (SELECT COALESCE(jsonb_agg(sm.membership_id ORDER BY sm.membership_id),'[]'::jsonb) FROM sales.station_members sm
          WHERE sm.tenant_id=s.tenant_id AND sm.station_id=s.id) ELSE '[]'::jsonb END)
      ORDER BY s.name,s.id),'[]'::jsonb)
      FROM sales.kitchen_stations s WHERE s.tenant_id=p_tenant_id AND s.branch_id=p_branch_id AND s.status='active'
        AND sales.kitchen_can_see(s.tenant_id,s.branch_id,s.id)),
    'routes',(SELECT COALESCE(jsonb_agg(jsonb_build_object('categoryId',r.category_id,'stationId',r.station_id)
      ORDER BY r.category_id),'[]'::jsonb) FROM sales.station_routes r
      WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND sales.kitchen_can_see(r.tenant_id,r.branch_id,r.station_id)));
END;
$$;

-- ---------------------------------------------------------------- preparation (RD-09.03)
CREATE FUNCTION sales.transition_kitchen_ticket(
  p_tenant_id uuid,p_branch_id uuid,p_ticket_id uuid,p_target text,p_expected_version bigint,p_reason text,
  p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('transition',p_branch_id,p_ticket_id,p_target,p_expected_version,
    NULLIF(btrim(COALESCE(p_reason,'')),'')));
  prior jsonb;
  actor uuid;
  tk record;
  backward boolean;
  revision bigint;
  consumed integer := 0;
  event_name text;
  reason text := NULLIF(btrim(COALESCE(p_reason,'')),'');
  now_at timestamptz := statement_timestamp();
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'kds.operate',p_operation_id,'transition',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_ticket_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1
    OR p_target NOT IN ('accepted','in_progress','ready','delivered') THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.kitchen_actor(p_tenant_id);
  SELECT t.* INTO tk FROM sales.kitchen_tickets t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_ticket_id FOR UPDATE;
  IF NOT FOUND OR NOT sales.kitchen_can_see(p_tenant_id,p_branch_id,tk.station_id) THEN
    RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404';
  END IF;
  IF tk.version<>p_expected_version THEN RAISE EXCEPTION 'kds_version_conflict' USING ERRCODE='PT409'; END IF;
  backward := (tk.status='ready' AND p_target='in_progress') OR (tk.status='delivered' AND p_target='ready');
  IF NOT backward AND NOT (
    (tk.status='new' AND p_target IN ('accepted','in_progress'))
    OR (tk.status='accepted' AND p_target='in_progress')
    OR (tk.status='in_progress' AND p_target='ready')
    OR (tk.status='ready' AND p_target='delivered')) THEN
    RAISE EXCEPTION 'kds_state' USING ERRCODE='PT409';
  END IF;
  IF backward THEN
    IF NOT api.has_permission(p_tenant_id,'kds.recover',p_branch_id) THEN
      RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
    END IF;
    IF reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 300 THEN
      RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
    END IF;
  END IF;
  -- First start of the ticket: the reservation of its lines is consumed once; recovery never consumes again.
  IF p_target='in_progress' AND tk.started_at IS NULL THEN
    UPDATE inventory.stock_reservations r SET consumed_qty=r.qty-r.released_qty
    WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.consumed_qty=0 AND r.qty-r.released_qty>0
      AND r.order_line_id IN (SELECT l.order_line_id FROM sales.kitchen_ticket_lines l
        WHERE l.tenant_id=p_tenant_id AND l.ticket_id=p_ticket_id);
    GET DIAGNOSTICS consumed = ROW_COUNT;
  END IF;
  UPDATE sales.kitchen_tickets SET status=p_target,version=version+1,
    accepted_at=CASE WHEN p_target='accepted' THEN now_at ELSE accepted_at END,
    started_at=CASE WHEN p_target='in_progress' AND started_at IS NULL THEN now_at ELSE started_at END,
    ready_at=CASE WHEN p_target='ready' THEN now_at WHEN backward AND p_target='in_progress' THEN NULL ELSE ready_at END,
    delivered_at=CASE WHEN p_target='delivered' THEN now_at WHEN backward AND p_target='ready' THEN NULL ELSE delivered_at END
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_ticket_id RETURNING version INTO STRICT revision;
  event_name := CASE WHEN backward THEN 'recovered' WHEN p_target='accepted' THEN 'accepted'
    WHEN p_target='in_progress' THEN 'started' WHEN p_target='ready' THEN 'ready' ELSE 'delivered' END;
  PERFORM sales.kitchen_event(p_tenant_id,p_branch_id,p_ticket_id,tk.station_id,event_name,tk.status,p_target,actor,reason);
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'kitchen.ticket_' || event_name,'kitchen_ticket',p_ticket_id,revision,p_operation_id,
    jsonb_build_object('ticketId',p_ticket_id,'orderId',tk.order_id,'stationId',tk.station_id,'status',p_target,'version',revision));
  IF backward THEN
    INSERT INTO ops.audit_events (tenant_id,branch_id,actor_id,action,resource_type,resource_id,result,reason_code,changes,request_id)
    VALUES (p_tenant_id,p_branch_id,actor,'kds.recover','kitchen_tickets',p_ticket_id,'applied','kds',
      jsonb_build_object('before',jsonb_build_object('status',tk.status),'after',jsonb_build_object('status',p_target,'reason',reason)),
      p_operation_id);
  END IF;
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'transition',hash,
    jsonb_build_object('ticketId',p_ticket_id,'status',p_target,'version',revision,'consumedReservations',consumed,
      'orderKitchenStatus',sales.order_kitchen_state(p_tenant_id,tk.order_id)));
END;
$$;

CREATE FUNCTION sales.set_kitchen_ticket_priority(
  p_tenant_id uuid,p_branch_id uuid,p_ticket_id uuid,p_expected_version bigint,p_priority integer,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  hash bytea := sales.kitchen_hash(jsonb_build_array('priority',p_branch_id,p_ticket_id,p_expected_version,p_priority));
  prior jsonb;
  actor uuid;
  tk record;
  revision bigint;
BEGIN
  prior := sales.kitchen_gate(p_tenant_id,p_branch_id,'kds.operate',p_operation_id,'priority',hash);
  IF prior IS NOT NULL THEN RETURN prior; END IF;
  IF p_ticket_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1
    OR p_priority IS NULL OR p_priority NOT BETWEEN 0 AND 2 THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  actor := sales.kitchen_actor(p_tenant_id);
  SELECT t.* INTO tk FROM sales.kitchen_tickets t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.id=p_ticket_id FOR UPDATE;
  IF NOT FOUND OR NOT sales.kitchen_can_see(p_tenant_id,p_branch_id,tk.station_id) THEN
    RAISE EXCEPTION 'kds_not_found' USING ERRCODE='PT404';
  END IF;
  IF tk.version<>p_expected_version THEN RAISE EXCEPTION 'kds_version_conflict' USING ERRCODE='PT409'; END IF;
  IF tk.status='delivered' THEN RAISE EXCEPTION 'kds_state' USING ERRCODE='PT409'; END IF;
  UPDATE sales.kitchen_tickets SET priority=p_priority,version=version+1
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_ticket_id RETURNING version INTO STRICT revision;
  PERFORM sales.kitchen_event(p_tenant_id,p_branch_id,p_ticket_id,tk.station_id,'prioritized',tk.status,tk.status,actor,NULL);
  RETURN sales.kitchen_finish(p_tenant_id,p_branch_id,p_operation_id,'priority',hash,
    jsonb_build_object('ticketId',p_ticket_id,'status',tk.status,'priority',p_priority,'version',revision));
END;
$$;

-- ---------------------------------------------------------------- reads, recovery and metrics (RD-09.04)
CREATE FUNCTION sales.list_kitchen_tickets(
  p_tenant_id uuid,p_branch_id uuid,p_station_id uuid,p_status text,p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  size integer := LEAST(GREATEST(COALESCE(p_limit,100),1),200);
  at_now timestamptz := statement_timestamp();
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'kds.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'kds.operate',p_branch_id)
      OR api.has_permission(p_tenant_id,'stations.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('new','accepted','in_progress','ready','delivered') THEN
    RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422';
  END IF;
  RETURN jsonb_build_object('serverTime',at_now,'lateAfterSeconds',900,'items',(
    SELECT COALESCE(jsonb_agg(x.item ORDER BY x.priority DESC,x.created_at,x.id),'[]'::jsonb) FROM (
      SELECT t.id,t.priority,t.created_at,jsonb_build_object('id',t.id,'orderId',t.order_id,'folio',t.folio,
        'stationId',t.station_id,'stationName',s.name,'status',t.status,'priority',t.priority,'version',t.version,
        'createdAt',t.created_at,'elapsedSeconds',floor(extract(epoch FROM at_now-t.created_at))::integer,
        'orderKitchenStatus',sales.order_kitchen_state(t.tenant_id,t.order_id),
        'lines',(SELECT COALESCE(jsonb_agg(jsonb_build_object('id',l.id,'name',l.name,'quantity',trim_scale(l.quantity)::text,
          'modifiers',l.modifiers) ORDER BY l.position),'[]'::jsonb) FROM sales.kitchen_ticket_lines l
          WHERE l.tenant_id=t.tenant_id AND l.ticket_id=t.id)) item
      FROM sales.kitchen_tickets t JOIN sales.kitchen_stations s ON s.tenant_id=t.tenant_id AND s.branch_id=t.branch_id AND s.id=t.station_id
      WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id
        AND (p_station_id IS NULL OR t.station_id=p_station_id)
        AND (CASE WHEN p_status IS NULL THEN t.status<>'delivered' ELSE t.status=p_status END)
        AND sales.kitchen_can_see(t.tenant_id,t.branch_id,t.station_id)
      ORDER BY t.priority DESC,t.created_at,t.id LIMIT size) x));
END;
$$;

CREATE FUNCTION sales.kitchen_feed(p_tenant_id uuid,p_branch_id uuid,p_after bigint,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  size integer := LEAST(GREATEST(COALESCE(p_limit,100),1),200);
  rows jsonb;
  total integer;
  last_seq bigint;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'kds.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'kds.operate',p_branch_id)
      OR api.has_permission(p_tenant_id,'stations.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_after IS NULL OR p_after<0 THEN RAISE EXCEPTION 'kds_invalid' USING ERRCODE='PT422'; END IF;
  SELECT COALESCE(jsonb_agg(x.item ORDER BY x.seq),'[]'::jsonb),count(*),max(x.seq) INTO rows,total,last_seq FROM (
    SELECT e.seq,jsonb_build_object('seq',e.seq,'event',e.event,'ticketId',e.ticket_id,'stationId',e.station_id,
      'fromStatus',e.from_status,'toStatus',e.to_status,'occurredAt',e.occurred_at) item
    FROM sales.kitchen_ticket_events e
    WHERE e.tenant_id=p_tenant_id AND e.branch_id=p_branch_id AND e.seq>p_after
      AND sales.kitchen_can_see(e.tenant_id,e.branch_id,e.station_id)
    ORDER BY e.seq LIMIT size+1) x;
  RETURN jsonb_build_object('serverTime',statement_timestamp(),
    'items',CASE WHEN total>size THEN rows-size ELSE rows END,
    'hasMore',total>size,
    'latestSeq',CASE WHEN total>size THEN (rows->(size-1)->>'seq')::bigint ELSE COALESCE(last_seq,p_after) END);
END;
$$;

CREATE FUNCTION sales.kitchen_metrics(p_tenant_id uuid,p_branch_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE
  result jsonb;
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'kds.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'stations.manage',p_branch_id)) THEN
    RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
  END IF;
  SELECT jsonb_build_object('serverTime',statement_timestamp(),'windowHours',24,
    'tickets',count(*),
    'waitP50Seconds',round(percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM t.started_at-t.created_at))::numeric,1),
    'waitP95Seconds',round(percentile_cont(0.95) WITHIN GROUP (ORDER BY extract(epoch FROM t.started_at-t.created_at))::numeric,1),
    'prepP50Seconds',round(percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM t.ready_at-t.started_at))::numeric,1),
    'prepP95Seconds',round(percentile_cont(0.95) WITHIN GROUP (ORDER BY extract(epoch FROM t.ready_at-t.started_at))::numeric,1))
  INTO result
  FROM sales.kitchen_tickets t
  WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.created_at>statement_timestamp()-interval '24 hours'
    AND t.started_at IS NOT NULL AND t.ready_at IS NOT NULL
    AND sales.kitchen_can_see(t.tenant_id,t.branch_id,t.station_id);
  RETURN result;
END;
$$;

CREATE FUNCTION sales.order_kitchen_status(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF p_branch_id IS NULL OR NOT (api.has_permission(p_tenant_id,'orders.read',p_branch_id)
      OR api.has_permission(p_tenant_id,'kds.read',p_branch_id)) THEN
    RAISE EXCEPTION 'kds_forbidden' USING ERRCODE='42501';
  END IF;
  RETURN jsonb_build_object('orderId',p_order_id,'status',sales.order_kitchen_state(p_tenant_id,p_order_id),
    'stations',(SELECT COALESCE(jsonb_agg(jsonb_build_object('stationId',t.station_id,'status',t.status)
      ORDER BY t.station_id),'[]'::jsonb) FROM sales.kitchen_tickets t
      WHERE t.tenant_id=p_tenant_id AND t.branch_id=p_branch_id AND t.order_id=p_order_id));
END;
$$;

-- ---------------------------------------------------------------- ownership, grants and API wrappers
GRANT tavora_kds_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_kds_writer;
ALTER FUNCTION sales.create_kitchen_station(uuid,uuid,text,boolean,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.archive_kitchen_station(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.set_station_route(uuid,uuid,uuid,uuid,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.assign_station_member(uuid,uuid,uuid,uuid,boolean,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_config(uuid,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.transition_kitchen_ticket(uuid,uuid,uuid,text,bigint,text,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.set_kitchen_ticket_priority(uuid,uuid,uuid,bigint,integer,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.list_kitchen_tickets(uuid,uuid,uuid,text,integer) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_feed(uuid,uuid,bigint,integer) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_metrics(uuid,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.order_kitchen_status(uuid,uuid,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_gate(uuid,uuid,text,uuid,text,bytea) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_actor(uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_finish(uuid,uuid,uuid,text,bytea,jsonb) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_hash(jsonb) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_can_see(uuid,uuid,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.kitchen_event(uuid,uuid,uuid,uuid,text,text,text,uuid,text) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.order_kitchen_state(uuid,uuid) OWNER TO tavora_kds_writer;
ALTER FUNCTION sales.emit_kitchen_tickets() OWNER TO tavora_kds_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_kds_writer;
-- Changed while postgres is still a member of the owner role (a non-owner REVOKE removes nothing).
REVOKE ALL ON FUNCTION sales.create_kitchen_station(uuid,uuid,text,boolean,uuid),
  sales.archive_kitchen_station(uuid,uuid,uuid,bigint,uuid),
  sales.set_station_route(uuid,uuid,uuid,uuid,uuid),
  sales.assign_station_member(uuid,uuid,uuid,uuid,boolean,uuid),
  sales.kitchen_config(uuid,uuid),
  sales.transition_kitchen_ticket(uuid,uuid,uuid,text,bigint,text,uuid),
  sales.set_kitchen_ticket_priority(uuid,uuid,uuid,bigint,integer,uuid),
  sales.list_kitchen_tickets(uuid,uuid,uuid,text,integer),
  sales.kitchen_feed(uuid,uuid,bigint,integer),
  sales.kitchen_metrics(uuid,uuid),
  sales.order_kitchen_status(uuid,uuid,uuid),
  sales.kitchen_gate(uuid,uuid,text,uuid,text,bytea),
  sales.kitchen_actor(uuid),
  sales.kitchen_finish(uuid,uuid,uuid,text,bytea,jsonb),
  sales.kitchen_hash(jsonb),
  sales.kitchen_can_see(uuid,uuid,uuid),
  sales.kitchen_event(uuid,uuid,uuid,uuid,text,text,text,uuid,text),
  sales.order_kitchen_state(uuid,uuid),
  sales.emit_kitchen_tickets()
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.create_kitchen_station(uuid,uuid,text,boolean,uuid),
  sales.archive_kitchen_station(uuid,uuid,uuid,bigint,uuid),
  sales.set_station_route(uuid,uuid,uuid,uuid,uuid),
  sales.assign_station_member(uuid,uuid,uuid,uuid,boolean,uuid),
  sales.kitchen_config(uuid,uuid),
  sales.transition_kitchen_ticket(uuid,uuid,uuid,text,bigint,text,uuid),
  sales.set_kitchen_ticket_priority(uuid,uuid,uuid,bigint,integer,uuid),
  sales.list_kitchen_tickets(uuid,uuid,uuid,text,integer),
  sales.kitchen_feed(uuid,uuid,bigint,integer),
  sales.kitchen_metrics(uuid,uuid),
  sales.order_kitchen_status(uuid,uuid,uuid) TO authenticated;
REVOKE tavora_kds_writer FROM postgres;

CREATE FUNCTION api.create_kitchen_station(p_tenant_id uuid,p_branch_id uuid,p_name text,p_is_default boolean,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.create_kitchen_station(p_tenant_id,p_branch_id,p_name,p_is_default,p_operation_id) $$;
CREATE FUNCTION api.archive_kitchen_station(p_tenant_id uuid,p_branch_id uuid,p_station_id uuid,p_expected_version bigint,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.archive_kitchen_station(p_tenant_id,p_branch_id,p_station_id,p_expected_version,p_operation_id) $$;
CREATE FUNCTION api.set_station_route(p_tenant_id uuid,p_branch_id uuid,p_category_id uuid,p_station_id uuid,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.set_station_route(p_tenant_id,p_branch_id,p_category_id,p_station_id,p_operation_id) $$;
CREATE FUNCTION api.assign_station_member(p_tenant_id uuid,p_branch_id uuid,p_station_id uuid,p_membership_id uuid,p_assigned boolean,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.assign_station_member(p_tenant_id,p_branch_id,p_station_id,p_membership_id,p_assigned,p_operation_id) $$;
CREATE FUNCTION api.kitchen_config(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.kitchen_config(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.transition_kitchen_ticket(p_tenant_id uuid,p_branch_id uuid,p_ticket_id uuid,p_target text,p_expected_version bigint,p_reason text,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.transition_kitchen_ticket(p_tenant_id,p_branch_id,p_ticket_id,p_target,p_expected_version,p_reason,p_operation_id) $$;
CREATE FUNCTION api.set_kitchen_ticket_priority(p_tenant_id uuid,p_branch_id uuid,p_ticket_id uuid,p_expected_version bigint,p_priority integer,p_operation_id uuid)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.set_kitchen_ticket_priority(p_tenant_id,p_branch_id,p_ticket_id,p_expected_version,p_priority,p_operation_id) $$;
CREATE FUNCTION api.list_kitchen_tickets(p_tenant_id uuid,p_branch_id uuid,p_station_id uuid,p_status text,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.list_kitchen_tickets(p_tenant_id,p_branch_id,p_station_id,p_status,p_limit) $$;
CREATE FUNCTION api.kitchen_feed(p_tenant_id uuid,p_branch_id uuid,p_after bigint,p_limit integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.kitchen_feed(p_tenant_id,p_branch_id,p_after,p_limit) $$;
CREATE FUNCTION api.kitchen_metrics(p_tenant_id uuid,p_branch_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.kitchen_metrics(p_tenant_id,p_branch_id) $$;
CREATE FUNCTION api.order_kitchen_status(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT sales.order_kitchen_status(p_tenant_id,p_branch_id,p_order_id) $$;
REVOKE ALL ON FUNCTION api.create_kitchen_station(uuid,uuid,text,boolean,uuid),
  api.archive_kitchen_station(uuid,uuid,uuid,bigint,uuid),
  api.set_station_route(uuid,uuid,uuid,uuid,uuid),
  api.assign_station_member(uuid,uuid,uuid,uuid,boolean,uuid),
  api.kitchen_config(uuid,uuid),
  api.transition_kitchen_ticket(uuid,uuid,uuid,text,bigint,text,uuid),
  api.set_kitchen_ticket_priority(uuid,uuid,uuid,bigint,integer,uuid),
  api.list_kitchen_tickets(uuid,uuid,uuid,text,integer),
  api.kitchen_feed(uuid,uuid,bigint,integer),
  api.kitchen_metrics(uuid,uuid),
  api.order_kitchen_status(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.create_kitchen_station(uuid,uuid,text,boolean,uuid),
  api.archive_kitchen_station(uuid,uuid,uuid,bigint,uuid),
  api.set_station_route(uuid,uuid,uuid,uuid,uuid),
  api.assign_station_member(uuid,uuid,uuid,uuid,boolean,uuid),
  api.kitchen_config(uuid,uuid),
  api.transition_kitchen_ticket(uuid,uuid,uuid,text,bigint,text,uuid),
  api.set_kitchen_ticket_priority(uuid,uuid,uuid,bigint,integer,uuid),
  api.list_kitchen_tickets(uuid,uuid,uuid,text,integer),
  api.kitchen_feed(uuid,uuid,bigint,integer),
  api.kitchen_metrics(uuid,uuid),
  api.order_kitchen_status(uuid,uuid,uuid) TO authenticated;
