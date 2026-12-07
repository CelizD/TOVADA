-- RD-06.03 / AT-11: reserve an explicitly published direct recipe and snapshot its version.
CREATE TABLE inventory.recipes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  name text NOT NULL CHECK (btrim(name)<>''),
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,variant_id),
  FOREIGN KEY (tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,id)
);

CREATE TABLE inventory.recipe_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  recipe_id uuid NOT NULL,
  revision integer NOT NULL CHECK (revision>0),
  yield_qty numeric(20,6) NOT NULL CHECK (yield_qty>0),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published')),
  published_at timestamptz,
  UNIQUE (tenant_id,id),
  UNIQUE (tenant_id,recipe_id,revision),
  CHECK ((status='published')=(published_at IS NOT NULL)),
  FOREIGN KEY (tenant_id,recipe_id) REFERENCES inventory.recipes(tenant_id,id)
);

CREATE TABLE inventory.recipe_lines (
  tenant_id uuid NOT NULL,
  recipe_version_id uuid NOT NULL,
  stock_item_id uuid NOT NULL,
  unit_id uuid NOT NULL REFERENCES inventory.units(id),
  qty numeric(20,6) NOT NULL CHECK (qty>0),
  PRIMARY KEY (tenant_id,recipe_version_id,stock_item_id),
  FOREIGN KEY (tenant_id,recipe_version_id) REFERENCES inventory.recipe_versions(tenant_id,id),
  FOREIGN KEY (tenant_id,stock_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);

CREATE TABLE inventory.modifier_recipe_adjustments (
  tenant_id uuid NOT NULL,
  recipe_version_id uuid NOT NULL,
  option_id uuid NOT NULL,
  target_item_id uuid NOT NULL,
  replacement_item_id uuid NOT NULL,
  operation text NOT NULL CHECK (operation='replace'),
  qty numeric(20,6) NOT NULL CHECK (qty>0),
  unit_id uuid NOT NULL REFERENCES inventory.units(id),
  PRIMARY KEY (tenant_id,recipe_version_id,option_id,target_item_id),
  CHECK (target_item_id<>replacement_item_id),
  FOREIGN KEY (tenant_id,recipe_version_id,target_item_id)
    REFERENCES inventory.recipe_lines(tenant_id,recipe_version_id,stock_item_id),
  FOREIGN KEY (tenant_id,option_id) REFERENCES catalog.modifier_options(tenant_id,id),
  FOREIGN KEY (tenant_id,replacement_item_id) REFERENCES inventory.stock_items(tenant_id,id)
);

CREATE TABLE inventory.pos_recipe_sources (
  tenant_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  recipe_version_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  PRIMARY KEY (tenant_id,branch_id,variant_id),
  FOREIGN KEY (tenant_id,variant_id) REFERENCES catalog.variants(tenant_id,id),
  FOREIGN KEY (tenant_id,recipe_version_id) REFERENCES inventory.recipe_versions(tenant_id,id),
  FOREIGN KEY (tenant_id,branch_id,warehouse_id) REFERENCES inventory.warehouses(tenant_id,branch_id,id)
);
CREATE INDEX recipe_line_stock_item ON inventory.recipe_lines(tenant_id,stock_item_id);
CREATE INDEX recipe_line_unit ON inventory.recipe_lines(unit_id);
CREATE INDEX recipe_adjustment_target ON inventory.modifier_recipe_adjustments(tenant_id,recipe_version_id,target_item_id);
CREATE INDEX recipe_adjustment_option ON inventory.modifier_recipe_adjustments(tenant_id,option_id);
CREATE INDEX recipe_adjustment_replacement ON inventory.modifier_recipe_adjustments(tenant_id,replacement_item_id);
CREATE INDEX recipe_adjustment_unit ON inventory.modifier_recipe_adjustments(unit_id);
CREATE INDEX recipe_source_version ON inventory.pos_recipe_sources(tenant_id,recipe_version_id);
CREATE INDEX recipe_source_warehouse ON inventory.pos_recipe_sources(tenant_id,branch_id,warehouse_id);
CREATE INDEX stock_balance_item_tracking ON inventory.stock_balances(tenant_id,stock_item_id,track_lots);

ALTER TABLE sales.order_lines ADD COLUMN recipe_version_id uuid,
  ADD FOREIGN KEY (tenant_id,recipe_version_id) REFERENCES inventory.recipe_versions(tenant_id,id);
CREATE INDEX order_lines_recipe_version ON sales.order_lines(tenant_id,recipe_version_id)
  WHERE recipe_version_id IS NOT NULL;

CREATE FUNCTION inventory.protect_recipe_version() RETURNS trigger
LANGUAGE plpgsql SET search_path = ''
AS $$
BEGIN
  IF OLD.status='published' THEN
    RAISE EXCEPTION 'published_recipe_is_immutable' USING ERRCODE='PT409';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER published_recipe_version BEFORE UPDATE OR DELETE ON inventory.recipe_versions
  FOR EACH ROW EXECUTE FUNCTION inventory.protect_recipe_version();

CREATE FUNCTION inventory.protect_recipe_components() RETURNS trigger
LANGUAGE plpgsql SET search_path = ''
AS $$
DECLARE
  version_id uuid;
  recipe_tenant uuid;
  version_status text;
BEGIN
  IF TG_OP='UPDATE'
    AND (NEW.recipe_version_id<>OLD.recipe_version_id OR NEW.tenant_id<>OLD.tenant_id) THEN
    RAISE EXCEPTION 'recipe_component_scope_is_immutable' USING ERRCODE='PT409';
  END IF;
  IF TG_OP='DELETE' THEN
    version_id := OLD.recipe_version_id;
    recipe_tenant := OLD.tenant_id;
  ELSE
    version_id := NEW.recipe_version_id;
    recipe_tenant := NEW.tenant_id;
  END IF;
  SELECT v.status INTO version_status FROM inventory.recipe_versions v
  WHERE v.tenant_id=recipe_tenant AND v.id=version_id FOR UPDATE;
  IF version_status='published' THEN RAISE EXCEPTION 'published_recipe_is_immutable' USING ERRCODE='PT409'; END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER published_recipe_lines BEFORE INSERT OR UPDATE OR DELETE ON inventory.recipe_lines
  FOR EACH ROW EXECUTE FUNCTION inventory.protect_recipe_components();
CREATE TRIGGER published_recipe_adjustments BEFORE INSERT OR UPDATE OR DELETE ON inventory.modifier_recipe_adjustments
  FOR EACH ROW EXECUTE FUNCTION inventory.protect_recipe_components();
REVOKE ALL ON FUNCTION inventory.protect_recipe_version(),inventory.protect_recipe_components()
  FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE inventory.recipes ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.recipe_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.recipe_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.modifier_recipe_adjustments ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.pos_recipe_sources ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.recipes,inventory.recipe_versions,inventory.recipe_lines,
  inventory.modifier_recipe_adjustments,inventory.pos_recipe_sources FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON inventory.recipes,inventory.recipe_versions,inventory.recipe_lines,
  inventory.modifier_recipe_adjustments,inventory.pos_recipe_sources TO tavora_order_writer;

CREATE POLICY confirm_recipe_source_read ON inventory.pos_recipe_sources FOR SELECT TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id));
CREATE POLICY confirm_recipe_version_read ON inventory.recipe_versions FOR SELECT TO tavora_order_writer
  USING (status='published' AND EXISTS (SELECT FROM inventory.pos_recipe_sources s
    WHERE s.tenant_id=recipe_versions.tenant_id AND s.recipe_version_id=recipe_versions.id));
CREATE POLICY confirm_recipe_read ON inventory.recipes FOR SELECT TO tavora_order_writer
  USING (EXISTS (SELECT FROM inventory.recipe_versions v WHERE v.tenant_id=recipes.tenant_id AND v.recipe_id=recipes.id));
CREATE POLICY confirm_recipe_line_read ON inventory.recipe_lines FOR SELECT TO tavora_order_writer
  USING (EXISTS (SELECT FROM inventory.recipe_versions v WHERE v.tenant_id=recipe_lines.tenant_id AND v.id=recipe_lines.recipe_version_id));
CREATE POLICY confirm_recipe_adjustment_read ON inventory.modifier_recipe_adjustments FOR SELECT TO tavora_order_writer
  USING (EXISTS (SELECT FROM inventory.recipe_versions v WHERE v.tenant_id=modifier_recipe_adjustments.tenant_id
    AND v.id=modifier_recipe_adjustments.recipe_version_id));

GRANT UPDATE (recipe_version_id) ON sales.order_lines TO tavora_order_writer;
CREATE POLICY confirm_order_recipe_snapshot ON sales.order_lines FOR UPDATE TO tavora_order_writer
  USING (api.has_permission(tenant_id,'orders.confirm',branch_id)
    AND EXISTS (SELECT FROM sales.orders o WHERE o.tenant_id=order_lines.tenant_id
      AND o.branch_id=order_lines.branch_id AND o.id=order_lines.order_id AND o.status='draft'))
  WITH CHECK (api.has_permission(tenant_id,'orders.confirm',branch_id) AND recipe_version_id IS NOT NULL);

CREATE FUNCTION inventory.prepared_pos_demands(p_tenant_id uuid,p_branch_id uuid,p_order_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = ''
AS $$
DECLARE
  line record;
  component record;
  selected uuid[];
  count_components integer;
  demand_qty numeric;
  demands jsonb := '[]'::jsonb;
BEGIN
  FOR line IN
    SELECT l.id,l.quantity,l.snapshot,rv.id version_id,rv.yield_qty,w.id warehouse_id
    FROM sales.order_lines l
    JOIN catalog.variants v ON v.tenant_id=l.tenant_id AND v.id=l.variant_id
    JOIN catalog.products p ON p.tenant_id=v.tenant_id AND p.id=v.product_id AND p.type='prepared'
    LEFT JOIN inventory.pos_recipe_sources s ON s.tenant_id=l.tenant_id AND s.branch_id=l.branch_id AND s.variant_id=l.variant_id
    LEFT JOIN inventory.recipe_versions rv ON rv.tenant_id=s.tenant_id AND rv.id=s.recipe_version_id
    LEFT JOIN inventory.recipes r ON r.tenant_id=rv.tenant_id AND r.id=rv.recipe_id AND r.variant_id=l.variant_id
    LEFT JOIN inventory.warehouses w ON w.tenant_id=s.tenant_id AND w.branch_id=s.branch_id AND w.id=s.warehouse_id AND r.id IS NOT NULL
    WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id
    ORDER BY l.position
  LOOP
    IF line.version_id IS NULL OR line.warehouse_id IS NULL THEN
      RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
    END IF;
    SELECT ARRAY(SELECT (m.value->>'id')::uuid FROM jsonb_array_elements(line.snapshot->'modifiers') m(value))
    INTO selected;
    IF cardinality(selected)<>(SELECT count(DISTINCT id) FROM unnest(selected) AS option_id(id))
      OR EXISTS (SELECT FROM unnest(selected) AS option_id(id) WHERE NOT EXISTS (
        SELECT FROM inventory.modifier_recipe_adjustments a
        WHERE a.tenant_id=p_tenant_id AND a.recipe_version_id=line.version_id AND a.option_id=option_id.id
      ))
      OR EXISTS (SELECT FROM inventory.modifier_recipe_adjustments a
        WHERE a.tenant_id=p_tenant_id AND a.recipe_version_id=line.version_id AND a.option_id=ANY(selected)
        GROUP BY a.target_item_id HAVING count(*)>1) THEN
      RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
    END IF;

    count_components := 0;
    FOR component IN
      SELECT COALESCE(a.replacement_item_id,c.stock_item_id) item_id,
        COALESCE(a.qty,c.qty) recipe_qty,COALESCE(a.unit_id,c.unit_id) unit_id,i.base_unit_id,i.track_lots
      FROM inventory.recipe_lines c
      LEFT JOIN inventory.modifier_recipe_adjustments a
        ON a.tenant_id=c.tenant_id AND a.recipe_version_id=c.recipe_version_id
        AND a.target_item_id=c.stock_item_id AND a.option_id=ANY(selected)
      LEFT JOIN inventory.stock_items i ON i.tenant_id=c.tenant_id AND i.id=COALESCE(a.replacement_item_id,c.stock_item_id)
      WHERE c.tenant_id=p_tenant_id AND c.recipe_version_id=line.version_id
    LOOP
      count_components := count_components + 1;
      demand_qty := component.recipe_qty*line.quantity/line.yield_qty;
      IF component.base_unit_id IS DISTINCT FROM component.unit_id
        OR demand_qty<=0 OR demand_qty>99999999999999.999999
        OR round(demand_qty,6)*line.yield_qty<>component.recipe_qty*line.quantity THEN
        RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409';
      END IF;
      demands := demands || jsonb_build_array(jsonb_build_object('line_id',line.id,'qty',round(demand_qty,6),
        'warehouse_id',line.warehouse_id,'item_id',component.item_id,'track_lots',component.track_lots));
    END LOOP;
    IF count_components=0 THEN RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409'; END IF;
    UPDATE sales.order_lines l SET recipe_version_id=line.version_id
    WHERE l.tenant_id=p_tenant_id AND l.branch_id=p_branch_id AND l.order_id=p_order_id AND l.id=line.id;
    IF NOT FOUND THEN RAISE EXCEPTION 'order_confirm_stock_source_required' USING ERRCODE='PT409'; END IF;
  END LOOP;
  RETURN demands;
END;
$$;
REVOKE ALL ON FUNCTION inventory.prepared_pos_demands(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION inventory.prepared_pos_demands(uuid,uuid,uuid) TO tavora_order_writer;

CREATE OR REPLACE FUNCTION inventory.reserve_pos_order(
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
  demands := COALESCE(demands,'[]'::jsonb) || inventory.prepared_pos_demands(p_tenant_id,p_branch_id,p_order_id);
  IF (SELECT count(DISTINCT entry->>'line_id') FROM jsonb_array_elements(demands) d(entry))<>p_line_count THEN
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
    SELECT (entry->>'line_id')::uuid line_id,sum((entry->>'qty')::numeric) qty,
      (entry->>'warehouse_id')::uuid warehouse_id,(entry->>'item_id')::uuid item_id,
      (entry->>'track_lots')::boolean track_lots
    FROM jsonb_array_elements(demands) WITH ORDINALITY d(entry,position)
    GROUP BY 1,3,4,5 ORDER BY min(position)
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
