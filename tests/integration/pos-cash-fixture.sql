-- Synthetic register for the disposable POS browser test.
INSERT INTO sales.cash_registers (tenant_id,branch_id,code)
VALUES (:'tenant'::uuid,:'branch'::uuid,'POS-E2E')
RETURNING id;
