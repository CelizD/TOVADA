-- Synthetic shelf stock for the disposable POS browser test.
BEGIN;
WITH warehouse AS (
  INSERT INTO inventory.warehouses (tenant_id,branch_id,code,name,kind,status)
  VALUES (:'tenant'::uuid,:'branch'::uuid,'POS-TEST','Almacén E2E','sale','active')
  RETURNING id
), item AS (
  INSERT INTO inventory.stock_items (tenant_id,sku,name,base_unit_id,kind,status)
  SELECT :'tenant'::uuid,'BOTELLA-TEST','Botella sintética',id,'resale','active'
  FROM inventory.units WHERE code='EA'
  RETURNING id
), balance AS (
  INSERT INTO inventory.stock_balances (tenant_id,branch_id,warehouse_id,stock_item_id,qty,quarantined)
  SELECT :'tenant'::uuid,:'branch'::uuid,w.id,i.id,4,1 FROM warehouse w CROSS JOIN item i
  RETURNING id
)
INSERT INTO inventory.pos_stock_sources (tenant_id,branch_id,variant_id,balance_id)
SELECT :'tenant'::uuid,:'branch'::uuid,:'variant'::uuid,id FROM balance;
COMMIT;
