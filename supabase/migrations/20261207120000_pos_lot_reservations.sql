-- RD-06.03: reserve traceable resale stock in FEFO order without changing confirmed history.
CREATE TABLE inventory.lots (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  stock_item_id uuid NOT NULL,
  lot_code text NOT NULL CHECK (btrim(lot_code)<>''),
  expiry_date date,
  manufactured_at timestamptz,
  received_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','quarantined','recalled')),
  UNIQUE (tenant_id,stock_item_id,id),
  UNIQUE (tenant_id,stock_item_id,lot_code),
  FOREIGN KEY (tenant_id,stock_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);
ALTER TABLE inventory.stock_items ADD UNIQUE (tenant_id,id,track_lots);
ALTER TABLE inventory.stock_balances
  DROP CONSTRAINT stock_balances_tenant_id_branch_id_warehouse_id_stock_item__key,
  ADD COLUMN lot_id uuid,
  ADD COLUMN track_lots boolean NOT NULL DEFAULT false,
  ADD CONSTRAINT stock_balance_lot_required CHECK (track_lots=(lot_id IS NOT NULL)),
  ADD FOREIGN KEY (tenant_id,stock_item_id,track_lots) REFERENCES inventory.stock_items(tenant_id,id,track_lots),
  ADD FOREIGN KEY (tenant_id,stock_item_id,lot_id) REFERENCES inventory.lots(tenant_id,stock_item_id,id),
  ADD UNIQUE NULLS NOT DISTINCT (tenant_id,branch_id,warehouse_id,stock_item_id,lot_id);
CREATE INDEX stock_balance_lot ON inventory.stock_balances(tenant_id,stock_item_id,lot_id)
  WHERE lot_id IS NOT NULL;

ALTER TABLE inventory.lots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.lots FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON inventory.lots TO tavora_order_writer;
CREATE POLICY confirm_lot_read ON inventory.lots FOR SELECT TO tavora_order_writer
  USING (EXISTS (
    SELECT FROM inventory.stock_balances b
    WHERE b.tenant_id=lots.tenant_id AND b.stock_item_id=lots.stock_item_id AND b.lot_id=lots.id
  ));
ALTER POLICY confirm_item_read ON inventory.stock_items
  USING (status='active' AND EXISTS (
    SELECT FROM inventory.stock_balances b
    WHERE b.tenant_id=stock_items.tenant_id AND b.stock_item_id=stock_items.id
  ));

CREATE FUNCTION inventory.reserve_pos_order(
  p_tenant_id uuid,p_branch_id uuid,p_order_id uuid,p_local_date date,p_line_count integer
) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  demands jsonb;
  locked_balances uuid[];
  demand record;
  stock record;
  remaining numeric;
  allocation numeric;
BEGIN
  SELECT jsonb_agg(jsonb_build_object('line_id',line.id,'qty',line.quantity,
    'warehouse_id',anchor.warehouse_id,'item_id',anchor.stock_item_id,'track_lots',item.track_lots)
    ORDER BY line.position)
  INTO demands
  FROM sales.order_lines line
  JOIN catalog.variants v ON v.tenant_id=line.tenant_id AND v.id=line.variant_id
  JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.type='stocked'
  JOIN inventory.pos_stock_sources source
    ON source.tenant_id=line.tenant_id AND source.branch_id=line.branch_id AND source.variant_id=line.variant_id
  JOIN inventory.stock_balances anchor
    ON anchor.tenant_id=source.tenant_id AND anchor.branch_id=source.branch_id AND anchor.id=source.balance_id
  JOIN inventory.warehouses w ON w.tenant_id=anchor.tenant_id AND w.branch_id=anchor.branch_id AND w.id=anchor.warehouse_id
  JOIN inventory.stock_items item ON item.tenant_id=anchor.tenant_id AND item.id=anchor.stock_item_id
  JOIN inventory.units u ON u.id=item.base_unit_id AND u.code='EA'
  WHERE line.tenant_id=p_tenant_id AND line.branch_id=p_branch_id AND line.order_id=p_order_id
    AND jsonb_array_length(line.snapshot->'modifiers')=0;
  IF jsonb_array_length(demands) IS DISTINCT FROM p_line_count THEN
    RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
  END IF;

  -- Lock balances as a group in UUID order, then allocate stock in expiry order.
  SELECT array_agg(locked.id) INTO locked_balances FROM (
    SELECT b.id FROM inventory.stock_balances b
    WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND EXISTS (
    SELECT FROM jsonb_to_recordset(demands) d(warehouse_id uuid,item_id uuid)
    WHERE d.warehouse_id=b.warehouse_id AND d.item_id=b.stock_item_id
  )
    ORDER BY b.id FOR UPDATE OF b
  ) locked;

  FOR demand IN
    SELECT (entry->>'line_id')::uuid line_id,(entry->>'qty')::numeric qty,
      (entry->>'warehouse_id')::uuid warehouse_id,(entry->>'item_id')::uuid item_id,
      (entry->>'track_lots')::boolean track_lots
    FROM jsonb_array_elements(demands) WITH ORDINALITY d(entry,position) ORDER BY position
  LOOP
    remaining := demand.qty;
    FOR stock IN
      SELECT b.id,b.qty-b.reserved-b.quarantined available
      FROM inventory.stock_balances b
      LEFT JOIN inventory.lots l ON l.tenant_id=b.tenant_id AND l.stock_item_id=b.stock_item_id AND l.id=b.lot_id
      WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id
        AND b.id=ANY(locked_balances)
        AND b.warehouse_id=demand.warehouse_id AND b.stock_item_id=demand.item_id
        AND b.qty>b.reserved+b.quarantined
        AND ((NOT demand.track_lots AND b.lot_id IS NULL)
          OR (demand.track_lots AND l.status='active'
            AND (l.expiry_date IS NULL OR l.expiry_date>=p_local_date)))
      ORDER BY l.expiry_date NULLS LAST,l.received_at,l.id,b.id
    LOOP
      allocation := least(remaining,stock.available);
      UPDATE inventory.stock_balances b SET reserved=b.reserved+allocation
      WHERE b.tenant_id=p_tenant_id AND b.branch_id=p_branch_id AND b.id=stock.id
        AND b.qty-b.reserved-b.quarantined>=allocation;
      IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_insufficient_stock' USING ERRCODE='PT409'; END IF;
      INSERT INTO inventory.stock_reservations (tenant_id,branch_id,balance_id,order_line_id,qty)
      VALUES (p_tenant_id,p_branch_id,stock.id,demand.line_id,allocation);
      remaining := remaining-allocation;
      EXIT WHEN remaining=0;
    END LOOP;
    IF remaining>0 THEN RAISE EXCEPTION 'order_confirm_insufficient_stock' USING ERRCODE='PT409'; END IF;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION inventory.reserve_pos_order(uuid,uuid,uuid,date,integer)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.reserve_pos_order(uuid,uuid,uuid,date,integer)
  TO tavora_order_writer;

GRANT tavora_order_writer TO postgres;
GRANT CREATE ON SCHEMA sales TO tavora_order_writer;
SET ROLE tavora_order_writer;
CREATE OR REPLACE FUNCTION sales.confirm_pos_order(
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
  serial bigint;
  result_folio text;
  confirmed_version bigint;
  operating_day date;
  local_date date;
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
  SELECT core.operating_date(statement_timestamp(),b.timezone,b.business_cutoff),
    (statement_timestamp() AT TIME ZONE b.timezone)::date INTO STRICT operating_day,local_date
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

  PERFORM inventory.reserve_pos_order(p_tenant_id,p_branch_id,p_order_id,local_date,jsonb_array_length(lines));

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
RESET ROLE;
REVOKE CREATE ON SCHEMA sales FROM tavora_order_writer;
REVOKE tavora_order_writer FROM postgres;
