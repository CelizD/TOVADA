-- RD-06.03: atomic POS confirmation for stocked variants with a configured balance.
INSERT INTO core.permissions (code,description) VALUES ('orders.confirm','Confirmar pedidos');
CREATE POLICY onboarding_read_order_confirmation_permission ON core.permissions FOR SELECT TO tavora_onboarder
  USING (code='orders.confirm');

CREATE OR REPLACE FUNCTION core.grant_catalog_owner_permissions()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  INSERT INTO core.role_permissions (tenant_id, role_id, permission_id, created_by)
  SELECT NEW.tenant_id, NEW.id, id, NEW.created_by FROM core.permissions
  WHERE code IN ('categories.read','categories.write','products.read','products.write','variants.read','variants.write',
                 'modifier-groups.read','modifier-groups.write','prices.publish',
                 'tax-rules.read','tax-rules.write','products.publish','orders.create','orders.read','orders.confirm');
  RETURN NULL;
END;
$$;
INSERT INTO core.role_permissions (tenant_id,role_id,permission_id)
SELECT r.tenant_id,r.id,p.id FROM core.roles r CROSS JOIN core.permissions p
WHERE r.code='owner' AND r.scope='tenant' AND r.status='active' AND p.code='orders.confirm'
ON CONFLICT (tenant_id,role_id,permission_id) DO NOTHING;

CREATE TABLE inventory.units (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  dimension text NOT NULL,
  factor numeric(20,8) NOT NULL CHECK (factor > 0)
);
INSERT INTO inventory.units (code,dimension,factor) VALUES ('EA','count',1);

CREATE TABLE inventory.warehouses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  code text NOT NULL,
  name text NOT NULL,
  kind text NOT NULL,
  status text NOT NULL CHECK (status IN ('active','archived')),
  UNIQUE (tenant_id,branch_id,id),
  UNIQUE (tenant_id,branch_id,code),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);
CREATE TABLE inventory.stock_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES core.tenants(id),
  sku text NOT NULL,
  name text NOT NULL,
  base_unit_id uuid NOT NULL REFERENCES inventory.units(id),
  kind text NOT NULL,
  valuation_method text NOT NULL DEFAULT 'weighted_average',
  track_lots boolean NOT NULL DEFAULT false,
  status text NOT NULL CHECK (status IN ('active','archived')),
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,sku)
);

CREATE TABLE inventory.stock_balances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  stock_item_id uuid NOT NULL,
  qty numeric(20,6) NOT NULL CHECK (qty >= 0),
  reserved numeric(20,6) NOT NULL DEFAULT 0 CHECK (reserved >= 0),
  quarantined numeric(20,6) NOT NULL DEFAULT 0 CHECK (quarantined >= 0),
  UNIQUE (tenant_id,branch_id,id),
  UNIQUE (tenant_id,branch_id,warehouse_id,stock_item_id),
  CHECK (reserved + quarantined <= qty),
  FOREIGN KEY (tenant_id,branch_id,warehouse_id) REFERENCES inventory.warehouses(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,stock_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);

CREATE TABLE inventory.pos_stock_sources (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  balance_id uuid NOT NULL,
  PRIMARY KEY (tenant_id,branch_id,variant_id),
  FOREIGN KEY (tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,id),
  FOREIGN KEY (tenant_id,branch_id,balance_id) REFERENCES inventory.stock_balances(tenant_id,branch_id,id)
);
CREATE INDEX pos_stock_source_balance ON inventory.pos_stock_sources(tenant_id,branch_id,balance_id);

ALTER TABLE sales.order_lines ADD UNIQUE (tenant_id,branch_id,id);
CREATE TABLE inventory.stock_reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  balance_id uuid NOT NULL,
  order_line_id uuid NOT NULL,
  qty numeric(20,6) NOT NULL CHECK (qty > 0),
  consumed_qty numeric(20,6) NOT NULL DEFAULT 0 CHECK (consumed_qty >= 0),
  released_qty numeric(20,6) NOT NULL DEFAULT 0 CHECK (released_qty >= 0),
  status text NOT NULL DEFAULT 'reserved' CHECK (status='reserved'),
  UNIQUE (tenant_id,branch_id,order_line_id,balance_id),
  CHECK (consumed_qty + released_qty <= qty),
  FOREIGN KEY (tenant_id,branch_id,balance_id) REFERENCES inventory.stock_balances(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,branch_id,order_line_id) REFERENCES sales.order_lines(tenant_id,branch_id,id)
);
CREATE INDEX stock_reservation_balance ON inventory.stock_reservations(tenant_id,branch_id,balance_id);

ALTER TABLE sales.orders DROP CONSTRAINT orders_status_check,
  ADD COLUMN folio text,
  ADD COLUMN confirmed_at timestamptz,
  ADD CONSTRAINT orders_status_check CHECK (
    (status='draft' AND folio IS NULL AND confirmed_at IS NULL)
    OR (status='confirmed' AND folio IS NOT NULL AND confirmed_at IS NOT NULL)
  );
CREATE UNIQUE INDEX order_folio_key ON sales.orders(tenant_id,branch_id,folio) WHERE folio IS NOT NULL;

CREATE TABLE sales.order_folio_series (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  series text NOT NULL,
  last_value bigint NOT NULL CHECK (last_value > 0),
  PRIMARY KEY (tenant_id,branch_id,series),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);

CREATE TABLE sales.order_confirmation_receipts (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  order_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  draft_version bigint NOT NULL CHECK (draft_version > 0),
  version bigint NOT NULL CHECK (version=draft_version+1),
  actor_id uuid NOT NULL,
  PRIMARY KEY (tenant_id,operation_id),
  UNIQUE (tenant_id,branch_id,order_id),
  FOREIGN KEY (tenant_id,branch_id,order_id) REFERENCES sales.orders(tenant_id,branch_id,id),
  FOREIGN KEY (tenant_id,actor_id) REFERENCES core.memberships(tenant_id,id)
);

CREATE TABLE ops.outbox_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  event_type text NOT NULL,
  aggregate_type text NOT NULL,
  aggregate_id uuid NOT NULL,
  aggregate_version bigint NOT NULL CHECK (aggregate_version>0),
  schema_version integer NOT NULL DEFAULT 1 CHECK (schema_version>0),
  correlation_id uuid NOT NULL,
  payload jsonb NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  available_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts>=0),
  published_at timestamptz,
  UNIQUE (tenant_id,aggregate_type,aggregate_id,aggregate_version,event_type),
  FOREIGN KEY (tenant_id,branch_id) REFERENCES core.branches(tenant_id,id)
);
CREATE INDEX outbox_pending ON ops.outbox_events(available_at,id) WHERE published_at IS NULL;

ALTER TABLE inventory.units ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.warehouses ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.pos_stock_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.order_folio_series ENABLE ROW LEVEL SECURITY;
ALTER TABLE sales.order_confirmation_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ops.outbox_events ENABLE ROW LEVEL SECURITY;

GRANT USAGE ON SCHEMA inventory,ops TO tavora_order_writer;
GRANT SELECT ON inventory.units,inventory.warehouses,inventory.stock_items,inventory.stock_balances,
  inventory.pos_stock_sources,sales.order_confirmation_receipts,sales.order_folio_series TO tavora_order_writer;
GRANT SELECT (id,quantity,variant_id) ON sales.order_lines TO tavora_order_writer;
GRANT UPDATE (reserved) ON inventory.stock_balances TO tavora_order_writer;
GRANT UPDATE (status,folio,business_date,confirmed_at) ON sales.orders TO tavora_order_writer;
GRANT UPDATE (last_value) ON sales.order_folio_series TO tavora_order_writer;
GRANT INSERT ON inventory.stock_reservations,sales.order_confirmation_receipts,sales.order_folio_series,ops.outbox_events
  TO tavora_order_writer;

CREATE POLICY order_confirm_read ON sales.orders FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY order_confirm_update ON sales.orders FOR UPDATE TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id))
  WITH CHECK (status='confirmed' AND api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_units_read ON inventory.units FOR SELECT TO tavora_order_writer USING (true);
CREATE POLICY confirm_warehouse_read ON inventory.warehouses FOR SELECT TO tavora_order_writer
  USING (status='active' AND api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_item_read ON inventory.stock_items FOR SELECT TO tavora_order_writer
  USING (status='active' AND NOT track_lots AND EXISTS (
    SELECT FROM inventory.stock_balances b
    WHERE b.tenant_id=stock_items.tenant_id AND b.stock_item_id=stock_items.id
  ));
CREATE POLICY confirm_balance_read ON inventory.stock_balances FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_balance_update ON inventory.stock_balances FOR UPDATE TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_source_read ON inventory.pos_stock_sources FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_reserve ON inventory.stock_reservations FOR INSERT TO tavora_order_writer
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_folio_series ON sales.order_folio_series TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id))
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_receipt_read ON sales.order_confirmation_receipts FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_receipt_insert ON sales.order_confirmation_receipts FOR INSERT TO tavora_order_writer
  WITH CHECK (
    api.has_permission(tenant_id,'orders.confirm',branch_id)
    AND actor_id IN (SELECT m.id FROM core.memberships m
      WHERE m.tenant_id=order_confirmation_receipts.tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active')
  );
CREATE POLICY confirm_outbox_insert ON ops.outbox_events FOR INSERT TO tavora_order_writer
  WITH CHECK (event_type='order.confirmed' AND aggregate_type='order'
    AND api.has_permission(tenant_id,'orders.confirm',branch_id));

CREATE FUNCTION sales.confirm_pos_order(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  previous record;
  target record;
  actor uuid;
  lines jsonb;
  snapshot jsonb;
  quote jsonb;
  stock record;
  stock_scope jsonb;
  count_items integer;
  serial bigint;
  result_folio text;
  confirmed_version bigint;
  operating_day date;
BEGIN
  IF p_branch_id IS NULL OR NOT api.has_permission(p_tenant_id,'orders.confirm',p_branch_id)
      OR NOT api.has_permission(p_tenant_id,'orders.create',p_branch_id) THEN
    RAISE EXCEPTION 'order_confirm_forbidden' USING ERRCODE='42501';
  END IF;
  IF p_order_id IS NULL OR p_operation_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'order_confirm_invalid' USING ERRCODE='PT422';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('sales.order-confirm:' || p_tenant_id || ':' || p_operation_id,0));
  SELECT r.order_id,r.draft_version,r.version INTO previous FROM sales.order_confirmation_receipts r
  WHERE r.tenant_id=p_tenant_id AND r.branch_id=p_branch_id AND r.operation_id=p_operation_id;
  IF FOUND THEN
    IF previous.order_id<>p_order_id OR previous.draft_version<>p_expected_version THEN
      RAISE EXCEPTION 'order_confirm_key_conflict' USING ERRCODE='PT409';
    END IF;
    RETURN jsonb_build_object('orderId',p_order_id,'status','confirmed','version',previous.version::text);
  END IF;

  SELECT o.status,o.version,o.currency INTO target FROM sales.orders o
  WHERE o.tenant_id=p_tenant_id AND o.branch_id=p_branch_id AND o.id=p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_not_found' USING ERRCODE='PT404'; END IF;
  IF target.status<>'draft' THEN RAISE EXCEPTION 'order_confirm_invalid_state' USING ERRCODE='PT409'; END IF;
  IF target.version<>p_expected_version THEN RAISE EXCEPTION 'order_confirm_version_conflict' USING ERRCODE='PT409'; END IF;
  SELECT m.id INTO STRICT actor FROM core.memberships m
  WHERE m.tenant_id=p_tenant_id AND m.user_id=(SELECT auth.uid()) AND m.status='active';
  SELECT core.operating_date(statement_timestamp(),b.timezone,b.business_cutoff) INTO STRICT operating_day
  FROM core.branches b WHERE b.tenant_id=p_tenant_id AND b.id=p_branch_id AND b.status='active';

  SELECT jsonb_agg(l.snapshot ORDER BY l.position),
    jsonb_agg(jsonb_build_object('id',l.snapshot->'id','variantId',l.variant_id,
      'quantity',l.snapshot->'quantity','modifierIds',COALESCE((
        SELECT jsonb_agg(m.value->'id' ORDER BY m.position)
        FROM jsonb_array_elements(l.snapshot->'modifiers') WITH ORDINALITY m(value,position)
      ),'[]'::jsonb)) ORDER BY l.position)
  INTO snapshot,lines FROM sales.order_lines l
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id;
  IF snapshot IS NULL THEN RAISE EXCEPTION 'order_confirm_invalid' USING ERRCODE='PT422'; END IF;

  BEGIN
    quote := api.pos_quote_inputs(p_tenant_id,p_branch_id,lines);
  EXCEPTION WHEN SQLSTATE 'PT422' THEN
    RAISE EXCEPTION 'order_confirm_offer_changed' USING ERRCODE='PT409';
  END;
  IF quote->>'currency'<>target.currency OR quote->'lines' IS DISTINCT FROM snapshot THEN
    RAISE EXCEPTION 'order_confirm_offer_changed' USING ERRCODE='PT409';
  END IF;

  SELECT count(*),jsonb_agg(jsonb_build_object('line',l.id,'balance',b.id,'qty',l.quantity))
  INTO count_items,stock_scope
  FROM sales.order_lines l
  JOIN catalog.variants v ON v.tenant_id=l.tenant_id AND v.id=l.variant_id
  JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.type='stocked'
  JOIN inventory.pos_stock_sources source ON source.tenant_id=l.tenant_id AND source.branch_id=l.branch_id AND source.variant_id=l.variant_id
  JOIN inventory.stock_balances b ON b.tenant_id=source.tenant_id AND b.branch_id=source.branch_id AND b.id=source.balance_id
  JOIN inventory.warehouses w ON w.tenant_id=b.tenant_id AND w.branch_id=b.branch_id AND w.id=b.warehouse_id
  JOIN inventory.stock_items item ON item.tenant_id=b.tenant_id AND item.id=b.stock_item_id
  JOIN inventory.units u ON u.id=item.base_unit_id AND u.code='EA'
  WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id
    AND jsonb_array_length(l.snapshot->'modifiers')=0;
  IF count_items<>jsonb_array_length(lines) THEN
    RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
  END IF;

  -- Acquire all stock row locks in UUID order. Each balance includes every line using it.
  FOR stock IN SELECT (x.value->>'balance')::uuid id,sum((x.value->>'qty')::numeric) qty
    FROM jsonb_array_elements(stock_scope) x(value) GROUP BY 1 ORDER BY 1
  LOOP
    UPDATE inventory.stock_balances b SET reserved=b.reserved+stock.qty
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=stock.id
      AND b.qty-b.reserved-b.quarantined>=stock.qty;
    IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_insufficient_stock' USING ERRCODE='PT409'; END IF;
  END LOOP;

  INSERT INTO inventory.stock_reservations (tenant_id,branch_id,balance_id,order_line_id,qty)
  SELECT p_tenant_id,p_branch_id,(x.value->>'balance')::uuid,(x.value->>'line')::uuid,(x.value->>'qty')::numeric
  FROM jsonb_array_elements(stock_scope) x(value);

  INSERT INTO sales.order_folio_series (tenant_id,branch_id,series,last_value)
  VALUES (p_tenant_id,p_branch_id,'POS',1)
  ON CONFLICT (tenant_id,branch_id,series) DO UPDATE SET last_value=sales.order_folio_series.last_value+1
  RETURNING last_value INTO serial;
  result_folio := 'POS-' || serial;
  confirmed_version := p_expected_version+1;
  UPDATE sales.orders
  SET status='confirmed',version=confirmed_version,folio=result_folio,business_date=operating_day,confirmed_at=statement_timestamp()
  WHERE tenant_id=p_tenant_id AND branch_id=p_branch_id AND id=p_order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_invalid_state' USING ERRCODE='PT409'; END IF;

  INSERT INTO sales.order_confirmation_receipts (tenant_id,branch_id,order_id,operation_id,draft_version,version,actor_id)
  VALUES (p_tenant_id,p_branch_id,p_order_id,p_operation_id,p_expected_version,confirmed_version,actor)
  ON CONFLICT (tenant_id,operation_id) DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_invalid' USING ERRCODE='PT422'; END IF;
  INSERT INTO ops.outbox_events (tenant_id,branch_id,event_type,aggregate_type,aggregate_id,aggregate_version,correlation_id,payload)
  VALUES (p_tenant_id,p_branch_id,'order.confirmed','order',p_order_id,confirmed_version,p_operation_id,
    jsonb_build_object('orderId',p_order_id,'status','confirmed','version',confirmed_version));

  RETURN jsonb_build_object('orderId',p_order_id,'status','confirmed','version',confirmed_version::text);
EXCEPTION WHEN no_data_found THEN
  RAISE EXCEPTION 'order_confirm_forbidden' USING ERRCODE='42501';
END;
$$;
GRANT tavora_order_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_order_writer;
ALTER FUNCTION sales.confirm_pos_order(uuid,uuid,uuid,bigint,uuid) OWNER TO tavora_order_writer;
REVOKE CREATE ON SCHEMA sales FROM tavora_order_writer;
REVOKE tavora_order_writer FROM postgres;
REVOKE ALL ON FUNCTION sales.confirm_pos_order(uuid,uuid,uuid,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sales.confirm_pos_order(uuid,uuid,uuid,bigint,uuid) TO authenticated;

CREATE FUNCTION api.confirm_pos_order(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_expected_version bigint,p_operation_id uuid
) RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$ SELECT sales.confirm_pos_order(p_tenant_id,p_branch_id,p_order_id,p_expected_version,p_operation_id) $$;
REVOKE ALL ON FUNCTION api.confirm_pos_order(uuid,uuid,uuid,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION api.confirm_pos_order(uuid,uuid,uuid,bigint,uuid) TO authenticated;
