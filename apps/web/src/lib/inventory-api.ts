import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import { apiError } from './api-error';
import { authorize, readJson, requestIdFor, success } from './orders-api';

const uuid = z.uuid().transform((id) => id.toLowerCase());
const version = z.number().int().positive();
const expected = z.number().int().positive();
const decimal = z.string().regex(/^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/);
// Costs and values keep up to 8 decimals (numeric(28,8) in the ledger and the valuation); quantities keep 6.
const costDecimal = z.string().regex(/^(0|[1-9][0-9]{0,19})(\.[0-9]{1,8})?$/);
const positiveDecimal = z
  .string()
  .regex(/^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/)
  .refine((value) => Number(value) > 0);
const signedDecimal = z
  .string()
  .regex(/^-?(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/);
const code = z.string().regex(/^[A-Za-z0-9_-]{1,20}$/);
const sku = z.string().regex(/^[A-Za-z0-9._-]{1,40}$/);
const name = z.string().trim().min(1).max(80);

type Permission =
  | 'warehouses.manage'
  | 'stock.manage'
  | 'stock.move'
  | 'stock.adjust'
  | 'stock.approve'
  | 'recipes.manage'
  | 'recipes.publish';

export function inventoryError(error: {
  code: string;
  message: string;
}): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT404':
      return 'NOT_FOUND';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      if (error.message === 'inventory_version_conflict')
        return 'VERSION_CONFLICT';
      if (error.message === 'inventory_idempotency_conflict')
        return 'IDEMPOTENCY_CONFLICT';
      return 'INVALID_STATE';
    default:
      return 'DEPENDENCY_UNAVAILABLE';
  }
}

type Built = { rpc: string; args: Record<string, unknown> };
type Definition<B extends z.ZodType> = {
  permission: Permission;
  body: B;
  result: z.ZodType;
  status: 200 | 201;
  build: (id: string | null, body: z.infer<B>, key: string) => Built;
};
function define<B extends z.ZodType>(definition: Definition<B>) {
  return definition as unknown as Definition<z.ZodType>;
}

const status = z.enum(['active', 'archived']);
const warehouseResult = z.looseObject({ warehouseId: uuid, status, version });
const itemResult = z.looseObject({ itemId: uuid, status, version });
const lotResult = z.looseObject({
  lotId: uuid,
  status: z.enum(['active', 'quarantined', 'recalled']),
  version,
});
const movementResult = z.looseObject({
  movementId: uuid,
  balanceId: uuid,
  kind: z.enum(['receipt', 'issue']),
  qtyDelta: signedDecimal,
  balanceQty: decimal,
});
const fefoResult = z.looseObject({
  warehouseId: uuid,
  itemId: uuid,
  qty: decimal,
  movements: z
    .array(
      z.looseObject({
        movementId: uuid,
        balanceId: uuid,
        lotCode: z.string().nullable(),
        qtyDelta: signedDecimal,
      }),
    )
    .min(1),
  costKnown: z.boolean(),
  costTotal: costDecimal.nullable(),
});
const policyVersion = z.number().int().min(0);
const money = z.string().regex(/^(0|[1-9][0-9]{0,17})(\.[0-9]{1,2})?$/);
const wasteReason = z.enum([
  'expired',
  'damaged',
  'spoiled',
  'preparation_error',
  'lost',
  'other',
]);
const policyResult = z.looseObject({
  autoApproveValue: money,
  expiryAlertDays: z.number().int().min(1).max(90),
  version: policyVersion,
});
const adjustmentResult = z.looseObject({
  adjustmentId: uuid,
  status: z.enum(['pending', 'applied', 'rejected']),
  version,
});
const countResult = z.looseObject({
  countId: uuid,
  status: z.enum(['open', 'closed']),
});
const recipeResult = z.looseObject({
  versionId: uuid,
  status: z.enum(['draft', 'published', 'discarded']),
});
const unitCode = z.enum(['g', 'kg', 'ml', 'l', 'EA']);
const ingredientYield = positiveDecimal.refine((value) => Number(value) <= 1);
const recipeLine = z.strictObject({
  itemId: uuid,
  qty: positiveDecimal,
  unit: unitCode,
  yield: ingredientYield.optional(),
});
const recipeSubrecipe = z.strictObject({
  versionId: uuid,
  qty: positiveDecimal,
  unit: unitCode,
  mode: z.enum(['stored', 'virtual']),
});
const productionResult = z.looseObject({
  orderId: uuid,
  costComplete: z.boolean(),
});
const withVersion = z.strictObject({ expectedVersion: expected });

export const inventoryCommands = {
  createWarehouse: define({
    permission: 'warehouses.manage',
    body: z.strictObject({
      code,
      name,
      kind: z.enum(['storage', 'kitchen', 'bar', 'retail']),
      managerId: uuid.nullable().default(null),
    }),
    result: warehouseResult,
    status: 201,
    build: (
      _id,
      b: { code: string; name: string; kind: string; managerId: string | null },
      key,
    ) => ({
      rpc: 'create_warehouse',
      args: {
        p_code: b.code,
        p_name: b.name,
        p_kind: b.kind,
        p_manager_id: b.managerId,
        p_operation_id: key,
      },
    }),
  }),
  updateWarehouse: define({
    permission: 'warehouses.manage',
    body: z.strictObject({
      expectedVersion: expected,
      name,
      managerId: uuid.nullable().default(null),
    }),
    result: warehouseResult,
    status: 200,
    build: (
      id,
      b: { expectedVersion: number; name: string; managerId: string | null },
      key,
    ) => ({
      rpc: 'update_warehouse',
      args: {
        p_warehouse_id: id,
        p_expected_version: b.expectedVersion,
        p_name: b.name,
        p_manager_id: b.managerId,
        p_operation_id: key,
      },
    }),
  }),
  archiveWarehouse: define({
    permission: 'warehouses.manage',
    body: withVersion,
    result: warehouseResult,
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'archive_warehouse',
      args: {
        p_warehouse_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  createItem: define({
    permission: 'stock.manage',
    body: z.strictObject({
      sku,
      name: z.string().trim().min(1).max(120),
      unit: z.enum(['g', 'kg', 'ml', 'l', 'EA']),
      kind: z.enum(['ingredient', 'supply', 'packaging', 'resale', 'finished']),
      trackLots: z.boolean(),
    }),
    result: itemResult,
    status: 201,
    build: (
      _id,
      b: {
        sku: string;
        name: string;
        unit: string;
        kind: string;
        trackLots: boolean;
      },
      key,
    ) => ({
      rpc: 'create_stock_item',
      args: {
        p_sku: b.sku,
        p_name: b.name,
        p_unit_code: b.unit,
        p_kind: b.kind,
        p_track_lots: b.trackLots,
        p_operation_id: key,
      },
    }),
  }),
  archiveItem: define({
    permission: 'stock.manage',
    body: withVersion,
    result: itemResult,
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'archive_stock_item',
      args: {
        p_item_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  createLot: define({
    permission: 'stock.manage',
    body: z.strictObject({
      itemId: uuid,
      lotCode: z.string().trim().min(1).max(40),
      expiryDate: z.iso.date().nullable().default(null),
      manufacturedAt: z.iso.datetime({ offset: true }).nullable().default(null),
    }),
    result: lotResult,
    status: 201,
    build: (
      _id,
      b: {
        itemId: string;
        lotCode: string;
        expiryDate: string | null;
        manufacturedAt: string | null;
      },
      key,
    ) => ({
      rpc: 'create_lot',
      args: {
        p_item_id: b.itemId,
        p_lot_code: b.lotCode,
        p_expiry_date: b.expiryDate,
        p_manufactured_at: b.manufacturedAt,
        p_operation_id: key,
      },
    }),
  }),
  setLotStatus: define({
    permission: 'stock.manage',
    body: z.strictObject({
      itemId: uuid,
      expectedVersion: expected,
      status: z.enum(['active', 'quarantined', 'recalled']),
      reason: z.string().trim().min(3).max(200),
    }),
    result: lotResult,
    status: 200,
    build: (
      id,
      b: {
        itemId: string;
        expectedVersion: number;
        status: string;
        reason: string;
      },
      key,
    ) => ({
      rpc: 'set_lot_status',
      args: {
        p_item_id: b.itemId,
        p_lot_id: id,
        p_expected_version: b.expectedVersion,
        p_status: b.status,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  openBalance: define({
    permission: 'warehouses.manage',
    body: z.strictObject({
      warehouseId: uuid,
      itemId: uuid,
      lotId: uuid.nullable().default(null),
    }),
    result: z.looseObject({ balanceId: uuid, qty: decimal }),
    status: 201,
    build: (
      _id,
      b: { warehouseId: string; itemId: string; lotId: string | null },
      key,
    ) => ({
      rpc: 'open_stock_balance',
      args: {
        p_warehouse_id: b.warehouseId,
        p_item_id: b.itemId,
        p_lot_id: b.lotId,
        p_operation_id: key,
      },
    }),
  }),
  setLimits: define({
    permission: 'warehouses.manage',
    body: z.strictObject({
      warehouseId: uuid,
      itemId: uuid,
      min: decimal.nullable().default(null),
      max: decimal.nullable().default(null),
      expectedVersion: expected.nullable().default(null),
    }),
    result: z.looseObject({
      warehouseId: uuid,
      itemId: uuid,
      min: decimal.nullable(),
      max: decimal.nullable(),
      version,
    }),
    status: 200,
    build: (
      _id,
      b: {
        warehouseId: string;
        itemId: string;
        min: string | null;
        max: string | null;
        expectedVersion: number | null;
      },
      key,
    ) => ({
      rpc: 'set_stock_limits',
      args: {
        p_warehouse_id: b.warehouseId,
        p_item_id: b.itemId,
        p_min: b.min,
        p_max: b.max,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  receiveStock: define({
    permission: 'stock.move',
    body: z.strictObject({
      balanceId: uuid,
      qty: positiveDecimal,
      unitCost: decimal.nullable().default(null),
      reason: z.string().trim().min(3).max(200).nullable().default(null),
    }),
    result: movementResult,
    status: 201,
    build: (
      _id,
      b: {
        balanceId: string;
        qty: string;
        unitCost: string | null;
        reason: string | null;
      },
      key,
    ) => ({
      rpc: 'receive_stock',
      args: {
        p_balance_id: b.balanceId,
        p_qty: b.qty,
        p_unit_cost: b.unitCost,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  issueStock: define({
    permission: 'stock.move',
    body: z.strictObject({
      balanceId: uuid,
      qty: positiveDecimal,
      reason: z.string().trim().min(3).max(200),
    }),
    result: movementResult,
    status: 201,
    build: (
      _id,
      b: { balanceId: string; qty: string; reason: string },
      key,
    ) => ({
      rpc: 'issue_stock',
      args: {
        p_balance_id: b.balanceId,
        p_qty: b.qty,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  setStockPolicy: define({
    permission: 'stock.manage',
    body: z.strictObject({
      autoApproveValue: money,
      expiryAlertDays: z.number().int().min(1).max(90),
      expectedVersion: policyVersion,
    }),
    result: policyResult,
    status: 200,
    build: (
      _id,
      b: {
        autoApproveValue: string;
        expiryAlertDays: number;
        expectedVersion: number;
      },
      key,
    ) => ({
      rpc: 'set_stock_policy',
      args: {
        p_auto_approve_value: b.autoApproveValue,
        p_expiry_alert_days: b.expiryAlertDays,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  requestAdjustment: define({
    permission: 'stock.adjust',
    body: z.strictObject({
      balanceId: uuid,
      kind: z.enum(['adjustment', 'waste']),
      qty: signedDecimal,
      wasteReason: wasteReason.nullable().default(null),
      reason: z.string().trim().min(3).max(200),
    }),
    result: adjustmentResult,
    status: 201,
    build: (
      _id,
      b: {
        balanceId: string;
        kind: string;
        qty: string;
        wasteReason: string | null;
        reason: string;
      },
      key,
    ) => ({
      rpc: 'request_adjustment',
      args: {
        p_balance_id: b.balanceId,
        p_kind: b.kind,
        p_qty: b.qty,
        p_waste_reason: b.wasteReason,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  decideAdjustment: define({
    permission: 'stock.approve',
    body: z.strictObject({
      decision: z.enum(['approve', 'reject']),
      expectedVersion: expected,
      reason: z.string().trim().min(3).max(200).nullable().default(null),
    }),
    result: adjustmentResult,
    status: 200,
    build: (
      id,
      b: { decision: string; expectedVersion: number; reason: string | null },
      key,
    ) => ({
      rpc: 'decide_adjustment',
      args: {
        p_adjustment_id: id,
        p_decision: b.decision,
        p_expected_version: b.expectedVersion,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  openStockCount: define({
    permission: 'stock.adjust',
    body: z.strictObject({ warehouseId: uuid }),
    result: countResult,
    status: 201,
    build: (_id, b: { warehouseId: string }, key) => ({
      rpc: 'open_stock_count',
      args: { p_warehouse_id: b.warehouseId, p_operation_id: key },
    }),
  }),
  recordCountLine: define({
    permission: 'stock.adjust',
    body: z.strictObject({ balanceId: uuid, countedQty: decimal }),
    result: z.looseObject({
      countId: uuid,
      balanceId: uuid,
      countedQty: decimal,
    }),
    status: 200,
    build: (id, b: { balanceId: string; countedQty: string }, key) => ({
      rpc: 'record_count_line',
      args: {
        p_count_id: id,
        p_balance_id: b.balanceId,
        p_counted_qty: b.countedQty,
        p_operation_id: key,
      },
    }),
  }),
  closeStockCount: define({
    permission: 'stock.adjust',
    body: z.strictObject({}),
    result: countResult,
    status: 200,
    build: (id, _b: object, key) => ({
      rpc: 'close_stock_count',
      args: { p_count_id: id, p_operation_id: key },
    }),
  }),
  createRecipe: define({
    permission: 'recipes.manage',
    body: z
      .strictObject({
        name,
        variantId: uuid.nullable().default(null),
        outputItemId: uuid.nullable().default(null),
        yieldQty: positiveDecimal,
        yieldUnit: unitCode,
      })
      .refine((b) => b.variantId !== null || b.outputItemId !== null),
    result: recipeResult,
    status: 201,
    build: (
      _id,
      b: {
        name: string;
        variantId: string | null;
        outputItemId: string | null;
        yieldQty: string;
        yieldUnit: string;
      },
      key,
    ) => ({
      rpc: 'create_recipe',
      args: {
        p_name: b.name,
        p_variant_id: b.variantId,
        p_output_item_id: b.outputItemId,
        p_yield_qty: b.yieldQty,
        p_yield_unit: b.yieldUnit,
        p_operation_id: key,
      },
    }),
  }),
  setRecipeDraft: define({
    permission: 'recipes.manage',
    body: z.strictObject({
      expectedVersion: expected,
      yieldQty: positiveDecimal,
      yieldUnit: unitCode,
      instructions: z.string().max(2000).nullable().default(null),
      lines: z.array(recipeLine).max(60),
      subrecipes: z.array(recipeSubrecipe).max(30).default([]),
    }),
    result: recipeResult,
    status: 200,
    build: (
      id,
      b: {
        expectedVersion: number;
        yieldQty: string;
        yieldUnit: string;
        instructions: string | null;
        lines: unknown[];
        subrecipes: unknown[];
      },
      key,
    ) => ({
      rpc: 'set_recipe_draft',
      args: {
        p_version_id: id,
        p_expected_version: b.expectedVersion,
        p_yield_qty: b.yieldQty,
        p_yield_unit: b.yieldUnit,
        p_instructions: b.instructions,
        p_lines: b.lines,
        p_subrecipes: b.subrecipes,
        p_operation_id: key,
      },
    }),
  }),
  newRecipeRevision: define({
    permission: 'recipes.manage',
    body: z.strictObject({}),
    result: recipeResult,
    status: 201,
    build: (id, _b: object, key) => ({
      rpc: 'new_recipe_revision',
      args: { p_recipe_id: id, p_operation_id: key },
    }),
  }),
  publishRecipe: define({
    permission: 'recipes.publish',
    body: withVersion,
    result: recipeResult,
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'publish_recipe',
      args: {
        p_version_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  discardRecipeDraft: define({
    permission: 'recipes.manage',
    body: withVersion,
    result: recipeResult,
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'discard_recipe_draft',
      args: {
        p_version_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  issueStockFefo: define({
    permission: 'stock.move',
    body: z.strictObject({
      warehouseId: uuid,
      itemId: uuid,
      qty: positiveDecimal,
      reason: z.string().trim().min(3).max(200),
    }),
    result: fefoResult,
    status: 201,
    build: (
      _id,
      b: { warehouseId: string; itemId: string; qty: string; reason: string },
      key,
    ) => ({
      rpc: 'issue_stock_fefo',
      args: {
        p_warehouse_id: b.warehouseId,
        p_item_id: b.itemId,
        p_qty: b.qty,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  produce: define({
    permission: 'stock.move',
    body: z.strictObject({
      versionId: uuid,
      sourceWarehouseId: uuid,
      outputBalanceId: uuid,
      batches: positiveDecimal,
      actualQty: positiveDecimal.optional(),
    }),
    result: productionResult,
    status: 201,
    build: (
      _id,
      b: {
        versionId: string;
        sourceWarehouseId: string;
        outputBalanceId: string;
        batches: string;
        actualQty?: string | undefined;
      },
      key,
    ) => ({
      rpc: 'produce',
      args: {
        p_version_id: b.versionId,
        p_source_warehouse_id: b.sourceWarehouseId,
        p_output_balance_id: b.outputBalanceId,
        p_batches: b.batches,
        p_actual_qty: b.actualQty ?? null,
        p_operation_id: key,
      },
    }),
  }),
};
export type InventoryCommand = keyof typeof inventoryCommands;

export async function inventoryCommandRoute(
  request: Request,
  command: InventoryCommand,
  rawId: string | null,
) {
  const requestId = requestIdFor(request);
  const definition = inventoryCommands[command];
  let id: string | null = null;
  if (rawId !== null) {
    const parsed = uuid.safeParse(rawId);
    if (!parsed.success) return apiError('NOT_FOUND', requestId);
    id = parsed.data;
  }
  const authorized = await authorize(
    request,
    requestId,
    definition.permission,
    true,
  );
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const raw = await readJson(request, requestId);
  if (raw.error) return raw.error;
  const body = definition.body.safeParse(raw.data);
  if (!body.success) return apiError('VALIDATION_FAILED', requestId);
  const built = definition.build(id, body.data, key.data);
  const { data, error } = await authorized.api.rpc(built.rpc, {
    ...authorized.scope,
    ...built.args,
  });
  if (error) return apiError(inventoryError(error), requestId);
  const parsed = definition.result.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId, definition.status);
}

export const inventoryWarehouses = z.object({
  warehouses: z.array(
    z.object({
      id: uuid,
      code: z.string(),
      name: z.string(),
      kind: z.string(),
      status,
      version,
      managerId: uuid.nullable(),
      balances: z.number().int().min(0),
      hasStock: z.boolean(),
    }),
  ),
});
export const inventoryItems = z.object({
  items: z.array(
    z.object({
      id: uuid,
      sku: z.string(),
      name: z.string(),
      kind: z.string(),
      unit: z.string(),
      trackLots: z.boolean(),
      status,
      version,
    }),
  ),
  next: z.object({ sku: z.string(), id: uuid }).nullable(),
});
export const inventoryLots = z.object({
  lots: z.array(
    z.object({
      id: uuid,
      lotCode: z.string(),
      status: z.enum(['active', 'quarantined', 'recalled']),
      expiryDate: z.iso.date().nullable(),
      manufacturedAt: z.string().nullable(),
      receivedAt: z.string(),
      version,
    }),
  ),
});
export const inventoryBalances = z.object({
  balances: z.array(
    z.object({
      id: uuid,
      warehouseId: uuid,
      itemId: uuid,
      sku: z.string(),
      name: z.string(),
      unit: z.string(),
      lotId: uuid.nullable(),
      lotCode: z.string().nullable(),
      lotStatus: z.enum(['active', 'quarantined', 'recalled']).nullable(),
      expiryDate: z.iso.date().nullable(),
      expired: z.boolean(),
      qty: decimal,
      reserved: decimal,
      quarantined: decimal,
      available: decimal,
      min: decimal.nullable(),
      max: decimal.nullable(),
    }),
  ),
  next: uuid.nullable(),
});

export const inventoryMovements = z.object({
  movements: z.array(
    z.object({
      seq: z.number().int().positive(),
      id: uuid,
      balanceId: uuid,
      warehouseId: uuid,
      itemId: uuid,
      sku: z.string(),
      lotCode: z.string().nullable(),
      kind: z.enum([
        'opening',
        'receipt',
        'issue',
        'consumption',
        'adjustment',
        'waste',
        'production_out',
        'production_in',
      ]),
      qtyDelta: signedDecimal,
      balanceAfter: decimal,
      costKnown: z.boolean(),
      unitCost: costDecimal.nullable(),
      costTotal: costDecimal.nullable(),
      sourceType: z.enum([
        'opening',
        'manual',
        'order_line',
        'adjustment',
        'production',
      ]),
      sourceId: uuid.nullable(),
      reason: z.string().nullable(),
      createdAt: z.string(),
    }),
  ),
  next: z.number().int().positive().nullable(),
});
export const inventoryLedgerCheck = z.object({
  checkedBalances: z.number().int().min(0),
  consistent: z.boolean(),
  mismatches: z.array(
    z.object({ balanceId: uuid, qty: decimal, ledgerQty: signedDecimal }),
  ),
});

export const inventoryValuation = z.object({
  valuations: z.array(
    z.object({
      warehouseId: uuid,
      itemId: uuid,
      sku: z.string(),
      qty: decimal,
      costedQty: decimal,
      unknownCostQty: decimal,
      value: costDecimal,
      averageCost: costDecimal.nullable(),
    }),
  ),
  next: z.object({ warehouseId: uuid, itemId: uuid }).nullable(),
});
export const inventoryValuationCheck = z.object({
  checkedItems: z.number().int().min(0),
  consistent: z.boolean(),
  mismatches: z.array(
    z.object({
      warehouseId: uuid,
      itemId: uuid,
      valuationQty: decimal,
      balanceQty: decimal,
    }),
  ),
});

export const inventoryPolicy = z.object({
  autoApproveValue: money,
  expiryAlertDays: z.number().int().min(1).max(90),
  version: policyVersion,
});
export const inventoryAdjustments = z.object({
  adjustments: z.array(
    z.object({
      seq: z.number().int().positive(),
      id: uuid,
      balanceId: uuid,
      sku: z.string(),
      lotCode: z.string().nullable(),
      kind: z.enum(['adjustment', 'waste']),
      qtyDelta: signedDecimal,
      wasteReason: wasteReason.nullable(),
      reason: z.string(),
      countId: uuid.nullable(),
      status: z.enum(['pending', 'applied', 'rejected']),
      autoApplied: z.boolean(),
      requestedBy: uuid,
      requestedAt: z.string(),
      decidedBy: uuid.nullable(),
      decidedAt: z.string().nullable(),
      decisionReason: z.string().nullable(),
      estimatedValue: z.string().nullable(),
      movementId: uuid.nullable(),
      version,
    }),
  ),
  next: z.number().int().positive().nullable(),
});
export const inventoryCount = z.object({
  countId: uuid,
  warehouseId: uuid,
  status: z.enum(['open', 'closed']),
  version,
  openedAt: z.string(),
  closedAt: z.string().nullable(),
  lines: z.array(
    z.object({
      balanceId: uuid,
      sku: z.string(),
      lotCode: z.string().nullable(),
      expectedQty: decimal,
      countedQty: decimal.nullable(),
    }),
  ),
});
export const inventoryExpiryAlerts = z.object({
  alertDays: z.number().int().min(1).max(90),
  alerts: z.array(
    z.object({
      balanceId: uuid,
      warehouseId: uuid,
      itemId: uuid,
      sku: z.string(),
      lotCode: z.string(),
      lotStatus: z.enum(['active', 'quarantined', 'recalled']),
      expiryDate: z.string(),
      daysLeft: z.number().int(),
      qty: decimal,
      available: decimal,
      level: z.enum(['expired', 'expiring']),
    }),
  ),
});
export const inventoryReconciliation = z.object({
  ledger: inventoryLedgerCheck,
  valuation: inventoryValuationCheck,
  pendingAdjustments: z.number().int().min(0),
  consistent: z.boolean(),
});

export const inventoryRecipes = z.object({
  recipes: z.array(
    z.object({
      id: uuid,
      name: z.string(),
      variantId: uuid.nullable(),
      outputItemId: uuid.nullable(),
      draft: z
        .object({
          versionId: uuid,
          revision: z.number().int(),
          rowVersion: version,
        })
        .nullable(),
      published: z
        .object({
          versionId: uuid,
          revision: z.number().int(),
          publishedAt: z.string(),
        })
        .nullable(),
    }),
  ),
  next: z.object({ name: z.string(), id: uuid }).nullable(),
});
const costLine = z.discriminatedUnion('kind', [
  z.object({
    kind: z.literal('item'),
    itemId: uuid,
    sku: z.string(),
    name: z.string(),
    qty: decimal,
    yield: decimal,
    grossQty: decimal,
    unit: z.string(),
    unitCost: costDecimal.nullable(),
    cost: costDecimal.nullable(),
    source: z.enum(['inventory', 'unknown']),
  }),
  z.object({
    kind: z.literal('subrecipe'),
    versionId: uuid,
    name: z.string(),
    revision: z.number().int().positive(),
    mode: z.enum(['stored', 'virtual']),
    qty: decimal,
    unit: z.string(),
    cost: costDecimal.nullable(),
    source: z.enum(['inventory', 'recipe', 'unknown']),
  }),
]);
export const inventoryProductionOrder = z.object({
  orderId: uuid,
  versionId: uuid,
  recipeName: z.string(),
  revision: z.number().int().positive(),
  outputItemId: uuid,
  outputSku: z.string(),
  outputName: z.string(),
  sourceWarehouseId: uuid,
  outputBalanceId: uuid,
  batches: decimal,
  plannedQty: decimal,
  actualQty: decimal,
  costComplete: z.boolean(),
  totalCost: costDecimal.nullable(),
  unitCost: costDecimal.nullable(),
  status: z.literal('completed'),
  createdAt: z.string(),
  lines: z.array(
    z.object({
      itemId: uuid,
      sku: z.string(),
      name: z.string(),
      qty: decimal,
      costKnown: z.boolean(),
      costTotal: costDecimal.nullable(),
    }),
  ),
});
export const inventoryProductionOrders = z.object({
  orders: z.array(
    z.object({
      orderId: uuid,
      versionId: uuid,
      outputItemId: uuid,
      outputSku: z.string(),
      outputName: z.string(),
      batches: decimal,
      actualQty: decimal,
      costComplete: z.boolean(),
      totalCost: costDecimal.nullable(),
      unitCost: costDecimal.nullable(),
      createdAt: z.string(),
    }),
  ),
  next: z.object({ createdAt: z.string(), id: uuid }).nullable(),
});
export const inventoryRecipeCost = z.object({
  versionId: uuid,
  recipeId: uuid,
  name: z.string(),
  status: z.enum(['draft', 'published']),
  yieldQty: decimal,
  yieldUnit: z.string().nullable(),
  total: costDecimal,
  complete: z.boolean(),
  costPerYield: costDecimal.nullable(),
  lines: z.array(costLine),
});
export const inventoryRecipeVersion = z.object({
  versionId: uuid,
  recipeId: uuid,
  name: z.string(),
  variantId: uuid.nullable(),
  outputItemId: uuid.nullable(),
  revision: z.number().int().positive(),
  status: z.enum(['draft', 'published']),
  rowVersion: version,
  yieldQty: decimal,
  yieldUnit: z.string().nullable(),
  instructions: z.string().nullable(),
  publishedAt: z.string().nullable(),
  versions: z.array(
    z.object({
      versionId: uuid,
      revision: z.number().int(),
      status: z.enum(['draft', 'published']),
    }),
  ),
  lines: z.array(
    z.object({
      itemId: uuid,
      sku: z.string(),
      name: z.string(),
      qty: decimal,
      yield: decimal,
      unit: z.string(),
    }),
  ),
  subrecipes: z.array(
    z.object({
      versionId: uuid,
      recipeId: uuid,
      name: z.string(),
      revision: z.number().int(),
      qty: decimal,
      unit: z.string(),
      mode: z.enum(['stored', 'virtual']),
    }),
  ),
});

async function read(
  request: Request,
  rpc: string,
  schema: z.ZodType,
  args: (query: URLSearchParams) => Record<string, unknown> | null,
  rawId: string | null = null,
  idArg?: string,
) {
  const requestId = requestIdFor(request);
  let id: string | null = null;
  if (rawId !== null) {
    const parsed = uuid.safeParse(rawId);
    if (!parsed.success) return apiError('NOT_FOUND', requestId);
    id = parsed.data;
  }
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const extra = args(new URL(request.url).searchParams);
  if (extra === null) return apiError('VALIDATION_FAILED', requestId);
  const { data, error } = await authorized.api.rpc(rpc, {
    ...authorized.scope,
    ...(idArg && id ? { [idArg]: id } : {}),
    ...extra,
  });
  if (error) return apiError(inventoryError(error), requestId);
  const parsed = schema.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId);
}

const limit = z.coerce.number().int().min(1).max(100).default(50);

export function warehousesRoute(request: Request) {
  return read(request, 'list_warehouses', inventoryWarehouses, () => ({}));
}
export function itemsRoute(request: Request) {
  return read(request, 'list_stock_items', inventoryItems, (q) => {
    const parsed = z
      .strictObject({
        afterSku: z.string().max(40).optional(),
        afterId: uuid.optional(),
        limit,
      })
      .safeParse(Object.fromEntries(q));
    if (!parsed.success) return null;
    if (
      (parsed.data.afterSku === undefined) !==
      (parsed.data.afterId === undefined)
    )
      return null;
    return {
      p_after_sku: parsed.data.afterSku ?? null,
      p_after_id: parsed.data.afterId ?? null,
      p_limit: parsed.data.limit,
    };
  });
}
export function lotsRoute(request: Request, rawId: string) {
  return read(
    request,
    'list_lots',
    inventoryLots,
    () => ({}),
    rawId,
    'p_item_id',
  );
}
export function balancesRoute(request: Request) {
  return read(request, 'list_stock_balances', inventoryBalances, (q) => {
    const parsed = z
      .strictObject({
        warehouse: uuid.optional(),
        after: uuid.optional(),
        limit,
      })
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? {
          p_warehouse_id: parsed.data.warehouse ?? null,
          p_after_id: parsed.data.after ?? null,
          p_limit: parsed.data.limit,
        }
      : null;
  });
}

export function movementsRoute(request: Request) {
  return read(request, 'list_stock_movements', inventoryMovements, (q) => {
    const parsed = z
      .strictObject({
        warehouse: uuid.optional(),
        item: uuid.optional(),
        after: z.coerce.number().int().min(1).optional(),
        limit,
      })
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? {
          p_warehouse_id: parsed.data.warehouse ?? null,
          p_item_id: parsed.data.item ?? null,
          p_after_seq: parsed.data.after ?? null,
          p_limit: parsed.data.limit,
        }
      : null;
  });
}
export function ledgerCheckRoute(request: Request) {
  return read(request, 'ledger_check', inventoryLedgerCheck, () => ({}));
}

export function valuationRoute(request: Request) {
  return read(request, 'list_stock_valuation', inventoryValuation, (q) => {
    const parsed = z
      .strictObject({
        warehouse: uuid.optional(),
        afterWarehouse: uuid.optional(),
        afterItem: uuid.optional(),
        limit,
      })
      .refine(
        (v) => (v.afterWarehouse === undefined) === (v.afterItem === undefined),
      )
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? {
          p_warehouse_id: parsed.data.warehouse ?? null,
          p_after_warehouse: parsed.data.afterWarehouse ?? null,
          p_after_item: parsed.data.afterItem ?? null,
          p_limit: parsed.data.limit,
        }
      : null;
  });
}
export function valuationCheckRoute(request: Request) {
  return read(request, 'valuation_check', inventoryValuationCheck, () => ({}));
}

export function policyRoute(request: Request) {
  return read(request, 'get_stock_policy', inventoryPolicy, () => ({}));
}
export function adjustmentsRoute(request: Request) {
  return read(request, 'list_adjustments', inventoryAdjustments, (q) => {
    const parsed = z
      .strictObject({
        status: z.enum(['pending', 'applied', 'rejected']).optional(),
        count: uuid.optional(),
        after: z.coerce.number().int().min(1).optional(),
        limit,
      })
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? {
          p_status: parsed.data.status ?? null,
          p_count_id: parsed.data.count ?? null,
          p_after_seq: parsed.data.after ?? null,
          p_limit: parsed.data.limit,
        }
      : null;
  });
}
export function countRoute(request: Request, rawId: string) {
  return read(
    request,
    'get_stock_count',
    inventoryCount,
    () => ({}),
    rawId,
    'p_count_id',
  );
}
export function expiryAlertsRoute(request: Request) {
  return read(request, 'list_expiry_alerts', inventoryExpiryAlerts, (q) => {
    const parsed = z
      .strictObject({ warehouse: uuid.optional() })
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? { p_warehouse_id: parsed.data.warehouse ?? null }
      : null;
  });
}
export function reconciliationRoute(request: Request) {
  return read(
    request,
    'reconcile_inventory',
    inventoryReconciliation,
    () => ({}),
  );
}

export function recipesRoute(request: Request) {
  return read(request, 'list_recipes', inventoryRecipes, (q) => {
    const parsed = z
      .strictObject({
        afterName: z.string().max(120).optional(),
        afterId: uuid.optional(),
        limit,
      })
      .safeParse(Object.fromEntries(q));
    if (!parsed.success) return null;
    if (
      (parsed.data.afterName === undefined) !==
      (parsed.data.afterId === undefined)
    )
      return null;
    return {
      p_after_name: parsed.data.afterName ?? null,
      p_after_id: parsed.data.afterId ?? null,
      p_limit: parsed.data.limit,
    };
  });
}
export function recipeVersionRoute(request: Request, rawId: string) {
  return read(
    request,
    'get_recipe_version',
    inventoryRecipeVersion,
    () => ({}),
    rawId,
    'p_version_id',
  );
}
export function recipeCostRoute(request: Request, rawId: string) {
  return read(
    request,
    'get_recipe_cost',
    inventoryRecipeCost,
    () => ({}),
    rawId,
    'p_version_id',
  );
}
export function productionOrdersRoute(request: Request) {
  return read(
    request,
    'list_production_orders',
    inventoryProductionOrders,
    (q) => {
      const parsed = z
        .strictObject({
          afterCreatedAt: z.iso.datetime({ offset: true }).optional(),
          afterId: uuid.optional(),
          limit,
        })
        .safeParse(Object.fromEntries(q));
      if (!parsed.success) return null;
      if (
        (parsed.data.afterCreatedAt === undefined) !==
        (parsed.data.afterId === undefined)
      )
        return null;
      return {
        p_after_created: parsed.data.afterCreatedAt ?? null,
        p_after_id: parsed.data.afterId ?? null,
        p_limit: parsed.data.limit,
      };
    },
  );
}
export function productionOrderRoute(request: Request, rawId: string) {
  return read(
    request,
    'get_production_order',
    inventoryProductionOrder,
    () => ({}),
    rawId,
    'p_order_id',
  );
}
