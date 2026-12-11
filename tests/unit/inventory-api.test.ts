import { expect, test } from 'vitest';
import {
  inventoryBalances,
  inventoryCommands,
  inventoryError,
  inventoryItems,
  inventoryAdjustments,
  inventoryCount,
  inventoryExpiryAlerts,
  inventoryLedgerCheck,
  inventoryPolicy,
  inventoryRecipes,
  inventoryProductionOrder,
  inventoryProductionOrders,
  inventoryRecipeCost,
  inventoryRecipeVersion,
  inventoryReconciliation,
  inventoryValuation,
  inventoryValuationCheck,
  inventoryMovements,
  type InventoryCommand,
} from '../../apps/web/src/lib/inventory-api';

const id = '11111111-1111-4111-8111-111111111111';
const other = '22222222-2222-4222-8222-222222222222';
const key = '33333333-3333-4333-8333-333333333333';

test('database errors map to canonical codes', () => {
  expect(
    inventoryError({ code: '42501', message: 'inventory_forbidden' }),
  ).toBe('FORBIDDEN');
  expect(
    inventoryError({ code: 'PT404', message: 'inventory_not_found' }),
  ).toBe('NOT_FOUND');
  expect(inventoryError({ code: 'PT422', message: 'inventory_invalid' })).toBe(
    'VALIDATION_FAILED',
  );
  expect(
    inventoryError({ code: 'PT409', message: 'inventory_version_conflict' }),
  ).toBe('VERSION_CONFLICT');
  expect(
    inventoryError({
      code: 'PT409',
      message: 'inventory_idempotency_conflict',
    }),
  ).toBe('IDEMPOTENCY_CONFLICT');
  for (const message of [
    'inventory_warehouse_in_use',
    'inventory_item_in_use',
    'inventory_archived',
    'inventory_invalid_state',
    'inventory_name_taken',
    'inventory_item_not_lot_tracked',
    'inventory_insufficient_stock',
    'inventory_lot_unavailable',
    'stock_movement_immutable',
  ])
    expect(inventoryError({ code: 'PT409', message })).toBe('INVALID_STATE');
  expect(inventoryError({ code: 'XX000', message: 'boom' })).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
});

const valid: Record<InventoryCommand, unknown> = {
  createWarehouse: { code: 'ALM1', name: 'Central', kind: 'storage' },
  updateWarehouse: { expectedVersion: 1, name: 'Principal' },
  archiveWarehouse: { expectedVersion: 1 },
  createItem: {
    sku: 'HAR-001',
    name: 'Harina',
    unit: 'kg',
    kind: 'ingredient',
    trackLots: false,
  },
  archiveItem: { expectedVersion: 1 },
  createLot: { itemId: id, lotCode: 'L-1' },
  setLotStatus: {
    itemId: id,
    expectedVersion: 1,
    status: 'quarantined',
    reason: 'Revisión',
  },
  openBalance: { warehouseId: id, itemId: other },
  setLimits: { warehouseId: id, itemId: other, min: '5', max: '50.5' },
  receiveStock: { balanceId: id, qty: '10', unitCost: '5.5' },
  issueStock: { balanceId: id, qty: '2.5', reason: 'Uso interno' },
  setStockPolicy: {
    autoApproveValue: '20.50',
    expiryAlertDays: 7,
    expectedVersion: 0,
  },
  requestAdjustment: {
    balanceId: id,
    kind: 'waste',
    qty: '2',
    wasteReason: 'damaged',
    reason: 'Derrame en bodega',
  },
  decideAdjustment: { decision: 'approve', expectedVersion: 1 },
  openStockCount: { warehouseId: id },
  recordCountLine: { balanceId: id, countedQty: '6.5' },
  closeStockCount: {},
  createRecipe: {
    name: 'Masa base',
    outputItemId: id,
    yieldQty: '10',
    yieldUnit: 'kg',
  },
  setRecipeDraft: {
    expectedVersion: 1,
    yieldQty: '10',
    yieldUnit: 'kg',
    instructions: 'Mezclar y reposar',
    lines: [{ itemId: id, qty: '6', unit: 'kg' }],
    subrecipes: [{ versionId: other, qty: '2', unit: 'kg', mode: 'stored' }],
  },
  newRecipeRevision: {},
  publishRecipe: { expectedVersion: 2 },
  discardRecipeDraft: { expectedVersion: 1 },
  produce: {
    versionId: id,
    sourceWarehouseId: other,
    outputBalanceId: id,
    batches: '2',
  },
  issueStockFefo: {
    warehouseId: id,
    itemId: other,
    qty: '2.5',
    reason: 'Uso interno',
  },
};

test('every command accepts its contract and rejects extra or missing fields', () => {
  for (const name of Object.keys(inventoryCommands) as InventoryCommand[]) {
    const command = inventoryCommands[name];
    expect(command.body.safeParse(valid[name]).success, name).toBe(true);
    expect(
      command.body.safeParse({ ...(valid[name] as object), extra: 1 }).success,
      name,
    ).toBe(false);
    // A command whose contract is an empty body has nothing to be missing.
    if (Object.keys(valid[name] as object).length > 0)
      expect(command.body.safeParse({}).success, name).toBe(false);
  }
});

test('bodies reject unsafe values', () => {
  const limits = inventoryCommands.setLimits.body;
  for (const bad of ['-1', '1e3', '1.1234567', '01', '', ' 1', 'NaN'])
    expect(
      limits.safeParse({ warehouseId: id, itemId: other, min: bad }).success,
      bad,
    ).toBe(false);
  expect(
    inventoryCommands.createWarehouse.body.safeParse({
      code: 'bad code!',
      name: 'x',
      kind: 'storage',
    }).success,
  ).toBe(false);
  expect(
    inventoryCommands.createWarehouse.body.safeParse({
      code: 'A1',
      name: 'x',
      kind: 'spaceship',
    }).success,
  ).toBe(false);
  expect(
    inventoryCommands.setLotStatus.body.safeParse({
      itemId: id,
      expectedVersion: 1,
      status: 'sold',
      reason: 'Motivo',
    }).success,
  ).toBe(false);
  expect(
    inventoryCommands.setLotStatus.body.safeParse({
      itemId: id,
      expectedVersion: 1,
      status: 'recalled',
      reason: 'ab',
    }).success,
  ).toBe(false);
  expect(
    inventoryCommands.createItem.body.safeParse({
      ...(valid.createItem as object),
      unit: 'parsec',
    }).success,
  ).toBe(false);
});

test('commands translate to the matching database function', () => {
  expect(
    inventoryCommands.setLotStatus.build(
      id,
      {
        itemId: other,
        expectedVersion: 2,
        status: 'recalled',
        reason: 'Retiro',
      },
      key,
    ),
  ).toEqual({
    rpc: 'set_lot_status',
    args: {
      p_item_id: other,
      p_lot_id: id,
      p_expected_version: 2,
      p_status: 'recalled',
      p_reason: 'Retiro',
      p_operation_id: key,
    },
  });
  expect(
    inventoryCommands.createItem.build(null, valid.createItem as never, key)
      .rpc,
  ).toBe('create_stock_item');
});

test('permissions separate branch warehouses from tenant stock master data', () => {
  expect(inventoryCommands.createWarehouse.permission).toBe(
    'warehouses.manage',
  );
  expect(inventoryCommands.openBalance.permission).toBe('warehouses.manage');
  expect(inventoryCommands.setLimits.permission).toBe('warehouses.manage');
  expect(inventoryCommands.createItem.permission).toBe('stock.manage');
  expect(inventoryCommands.createLot.permission).toBe('stock.manage');
  expect(inventoryCommands.setLotStatus.permission).toBe('stock.manage');
});

test('read projections are validated and quantities stay decimal strings', () => {
  const balance = {
    id,
    warehouseId: other,
    itemId: other,
    sku: 'HAR-001',
    name: 'Harina',
    unit: 'kg',
    lotId: null,
    lotCode: null,
    lotStatus: null,
    expiryDate: null,
    expired: false,
    qty: '20',
    reserved: '5',
    quarantined: '0',
    available: '15',
    min: '5',
    max: null,
  };
  expect(
    inventoryBalances.safeParse({ balances: [balance], next: null }).success,
  ).toBe(true);
  expect(
    inventoryBalances.safeParse({
      balances: [{ ...balance, qty: 20 }],
      next: null,
    }).success,
  ).toBe(false);
  expect(
    inventoryItems.safeParse({
      items: [
        {
          id,
          sku: 'A',
          name: 'A',
          kind: 'resale',
          unit: 'EA',
          trackLots: false,
          status: 'active',
          version: 1,
        },
      ],
      next: { sku: 'A', id },
    }).success,
  ).toBe(true);
});

test('movements are positive decimals and need a reason to leave stock', () => {
  const receive = inventoryCommands.receiveStock.body;
  const issue = inventoryCommands.issueStock.body;
  for (const bad of ['0', '0.0', '-1', '1e3', '1.1234567', '', 'abc'])
    expect(receive.safeParse({ balanceId: id, qty: bad }).success, bad).toBe(
      false,
    );
  expect(receive.safeParse({ balanceId: id, qty: '1' }).success).toBe(true);
  expect(
    issue.safeParse({ balanceId: id, qty: '1', reason: 'ab' }).success,
  ).toBe(false);
  expect(issue.safeParse({ balanceId: id, qty: '1' }).success).toBe(false);
  expect(inventoryCommands.receiveStock.permission).toBe('stock.move');
  expect(inventoryCommands.issueStock.permission).toBe('stock.move');
  expect(
    inventoryCommands.issueStock.build(
      null,
      { balanceId: id, qty: '2', reason: 'Uso interno' },
      key,
    ),
  ).toEqual({
    rpc: 'issue_stock',
    args: {
      p_balance_id: id,
      p_qty: '2',
      p_reason: 'Uso interno',
      p_operation_id: key,
    },
  });
});

test('ledger projections never show an unknown cost as a number', () => {
  const movement = {
    seq: 7,
    id,
    balanceId: other,
    warehouseId: other,
    itemId: other,
    sku: 'HAR-001',
    lotCode: null,
    kind: 'consumption',
    qtyDelta: '-2',
    balanceAfter: '8',
    costKnown: false,
    unitCost: null,
    costTotal: null,
    sourceType: 'order_line',
    sourceId: id,
    reason: null,
    createdAt: '2026-12-10T10:00:00+00:00',
  };
  expect(
    inventoryMovements.safeParse({ movements: [movement], next: null }).success,
  ).toBe(true);
  expect(
    inventoryMovements.safeParse({
      movements: [{ ...movement, qtyDelta: -2 }],
      next: null,
    }).success,
  ).toBe(false);
  expect(
    inventoryMovements.safeParse({
      movements: [{ ...movement, kind: 'transfer' }],
      next: null,
    }).success,
  ).toBe(false);
  expect(
    inventoryLedgerCheck.safeParse({
      checkedBalances: 2,
      consistent: false,
      mismatches: [{ balanceId: id, qty: '5', ledgerQty: '4' }],
    }).success,
  ).toBe(true);
});

test('FEFO issues name the item, never a lot, and need a reason', () => {
  const fefo = inventoryCommands.issueStockFefo;
  expect(fefo.permission).toBe('stock.move');
  expect(
    fefo.body.safeParse({ warehouseId: id, itemId: other, qty: '1' }).success,
  ).toBe(false);
  expect(
    fefo.body.safeParse({
      warehouseId: id,
      itemId: other,
      qty: '0',
      reason: 'Uso interno',
    }).success,
  ).toBe(false);
  expect(
    fefo.build(
      null,
      { warehouseId: id, itemId: other, qty: '2', reason: 'Uso interno' },
      key,
    ),
  ).toEqual({
    rpc: 'issue_stock_fefo',
    args: {
      p_warehouse_id: id,
      p_item_id: other,
      p_qty: '2',
      p_reason: 'Uso interno',
      p_operation_id: key,
    },
  });
});

test('valuation keeps unknown cost out of the average and shows exact decimals', () => {
  const row = {
    warehouseId: id,
    itemId: other,
    sku: 'HAR-001',
    qty: '20',
    costedQty: '16',
    unknownCostQty: '4',
    value: '96',
    averageCost: '6',
  };
  expect(
    inventoryValuation.safeParse({ valuations: [row], next: null }).success,
  ).toBe(true);
  expect(
    inventoryValuation.safeParse({
      valuations: [{ ...row, costedQty: '0', value: '0', averageCost: null }],
      next: { warehouseId: id, itemId: other },
    }).success,
  ).toBe(true);
  expect(
    inventoryValuation.safeParse({
      valuations: [{ ...row, value: 96 }],
      next: null,
    }).success,
  ).toBe(false);
  expect(
    inventoryValuationCheck.safeParse({
      checkedItems: 1,
      consistent: false,
      mismatches: [
        { warehouseId: id, itemId: other, valuationQty: '3', balanceQty: '4' },
      ],
    }).success,
  ).toBe(true);
});

test('adjustments need the right permission and a clear reason code', () => {
  const request = inventoryCommands.requestAdjustment;
  const decide = inventoryCommands.decideAdjustment;
  expect(request.permission).toBe('stock.adjust');
  expect(decide.permission).toBe('stock.approve');
  expect(inventoryCommands.setStockPolicy.permission).toBe('stock.manage');
  for (const bad of [
    { kind: 'waste', qty: '1', wasteReason: 'theft', reason: 'Derrame' },
    { kind: 'burn', qty: '1', wasteReason: null, reason: 'Derrame' },
    { kind: 'adjustment', qty: '1.1234567', reason: 'Hallazgo' },
    { kind: 'adjustment', qty: '1', reason: 'ab' },
  ])
    expect(
      request.body.safeParse({ balanceId: id, ...bad }).success,
      JSON.stringify(bad),
    ).toBe(false);
  expect(
    request.body.safeParse({
      balanceId: id,
      kind: 'adjustment',
      qty: '-1.5',
      reason: 'Diferencia de conteo',
    }).success,
  ).toBe(true);
  expect(
    decide.body.safeParse({ decision: 'maybe', expectedVersion: 1 }).success,
  ).toBe(false);
  expect(
    decide.body.safeParse({ decision: 'reject', expectedVersion: 0 }).success,
  ).toBe(false);
  expect(
    decide.build(
      other,
      { decision: 'reject', expectedVersion: 2, reason: 'Sin evidencia' },
      key,
    ),
  ).toEqual({
    rpc: 'decide_adjustment',
    args: {
      p_adjustment_id: other,
      p_decision: 'reject',
      p_expected_version: 2,
      p_reason: 'Sin evidencia',
      p_operation_id: key,
    },
  });
  const policy = inventoryCommands.setStockPolicy.body;
  for (const bad of ['-1', '1.234', '1e3', ''])
    expect(
      policy.safeParse({
        autoApproveValue: bad,
        expiryAlertDays: 7,
        expectedVersion: 0,
      }).success,
      bad,
    ).toBe(false);
  expect(
    policy.safeParse({
      autoApproveValue: '5',
      expiryAlertDays: 91,
      expectedVersion: 0,
    }).success,
  ).toBe(false);
});

test('counts, alerts and reconciliation keep exact decimals and report differences', () => {
  expect(
    inventoryPolicy.safeParse({
      autoApproveValue: '0',
      expiryAlertDays: 7,
      version: 0,
    }).success,
  ).toBe(true);
  const line = {
    balanceId: id,
    sku: 'HAR-001',
    lotCode: null,
    expectedQty: '7',
    countedQty: null,
  };
  expect(
    inventoryCount.safeParse({
      countId: id,
      warehouseId: other,
      status: 'open',
      version: 1,
      openedAt: '2026-12-10T10:00:00+00:00',
      closedAt: null,
      lines: [line],
    }).success,
  ).toBe(true);
  expect(
    inventoryCount.safeParse({
      countId: id,
      warehouseId: other,
      status: 'open',
      version: 1,
      openedAt: '2026-12-10T10:00:00+00:00',
      closedAt: null,
      lines: [{ ...line, expectedQty: 7 }],
    }).success,
  ).toBe(false);
  expect(
    inventoryExpiryAlerts.safeParse({
      alertDays: 7,
      alerts: [
        {
          balanceId: id,
          warehouseId: other,
          itemId: other,
          sku: 'LEC-001',
          lotCode: 'OLD',
          lotStatus: 'active',
          expiryDate: '2026-12-09',
          daysLeft: -1,
          qty: '3',
          available: '0',
          level: 'expired',
        },
      ],
    }).success,
  ).toBe(true);
  expect(
    inventoryAdjustments.safeParse({ adjustments: [], next: null }).success,
  ).toBe(true);
  expect(
    inventoryReconciliation.safeParse({
      ledger: { checkedBalances: 1, consistent: true, mismatches: [] },
      valuation: { checkedItems: 1, consistent: true, mismatches: [] },
      pendingAdjustments: 2,
      consistent: true,
    }).success,
  ).toBe(true);
});

test('recipes separate drafting from publishing and keep exact decimals', () => {
  expect(inventoryCommands.createRecipe.permission).toBe('recipes.manage');
  expect(inventoryCommands.setRecipeDraft.permission).toBe('recipes.manage');
  expect(inventoryCommands.discardRecipeDraft.permission).toBe(
    'recipes.manage',
  );
  expect(inventoryCommands.publishRecipe.permission).toBe('recipes.publish');
  const create = inventoryCommands.createRecipe.body;
  // A recipe needs a destination: a sellable variant or a stored finished item.
  expect(
    create.safeParse({ name: 'Sin destino', yieldQty: '1', yieldUnit: 'kg' })
      .success,
  ).toBe(false);
  expect(
    create.safeParse({
      name: 'Con variante',
      variantId: id,
      yieldQty: '1',
      yieldUnit: 'EA',
    }).success,
  ).toBe(true);
  for (const bad of ['0', '-1', '1e2', '1.1234567', '', 'abc'])
    expect(
      create.safeParse({
        name: 'Masa',
        outputItemId: id,
        yieldQty: bad,
        yieldUnit: 'kg',
      }).success,
      bad,
    ).toBe(false);
  const draft = inventoryCommands.setRecipeDraft.body;
  const base = valid.setRecipeDraft as Record<string, unknown>;
  expect(draft.safeParse({ ...base, subrecipes: undefined }).success).toBe(
    true,
  );
  expect(
    draft.safeParse({
      ...base,
      lines: [{ itemId: id, qty: '0', unit: 'kg' }],
    }).success,
  ).toBe(false);
  expect(
    draft.safeParse({
      ...base,
      lines: [{ itemId: id, qty: '1', unit: 'parsec' }],
    }).success,
  ).toBe(false);
  expect(
    draft.safeParse({
      ...base,
      subrecipes: [{ versionId: id, qty: '1', unit: 'kg', mode: 'both' }],
    }).success,
  ).toBe(false);
  expect(
    draft.safeParse({
      ...base,
      lines: Array.from({ length: 61 }, () => ({
        itemId: id,
        qty: '1',
        unit: 'kg',
      })),
    }).success,
  ).toBe(false);
});

test('recipe commands translate to the matching database function', () => {
  const draft = inventoryCommands.setRecipeDraft.build(
    id,
    valid.setRecipeDraft as never,
    key,
  );
  expect(draft.rpc).toBe('set_recipe_draft');
  expect(draft.args).toMatchObject({
    p_version_id: id,
    p_expected_version: 1,
    p_yield_qty: '10',
    p_yield_unit: 'kg',
    p_operation_id: key,
  });
  expect(inventoryCommands.newRecipeRevision.build(id, {}, key)).toEqual({
    rpc: 'new_recipe_revision',
    args: { p_recipe_id: id, p_operation_id: key },
  });
  expect(
    inventoryCommands.publishRecipe.build(id, { expectedVersion: 3 }, key).rpc,
  ).toBe('publish_recipe');
});

test('recipe reads keep exact decimals', () => {
  expect(
    inventoryRecipes.safeParse({
      recipes: [
        {
          id,
          name: 'Pan',
          variantId: null,
          outputItemId: other,
          draft: null,
          published: {
            versionId: id,
            revision: 1,
            publishedAt: '2026-12-11T00:00:00Z',
          },
        },
      ],
      next: null,
    }).success,
  ).toBe(true);
  const version = {
    versionId: id,
    recipeId: other,
    name: 'Pan',
    variantId: null,
    outputItemId: other,
    revision: 1,
    status: 'published',
    rowVersion: 3,
    yieldQty: '12',
    yieldUnit: 'EA',
    instructions: null,
    publishedAt: '2026-12-11T00:00:00Z',
    versions: [{ versionId: id, revision: 1, status: 'published' }],
    lines: [
      {
        itemId: id,
        sku: 'LEC-001',
        name: 'Leche',
        qty: '0.5',
        yield: '1',
        unit: 'l',
      },
    ],
    subrecipes: [
      {
        versionId: other,
        recipeId: id,
        name: 'Masa base',
        revision: 1,
        qty: '2',
        unit: 'kg',
        mode: 'stored',
      },
    ],
  };
  expect(inventoryRecipeVersion.safeParse(version).success).toBe(true);
  expect(
    inventoryRecipeVersion.safeParse({
      ...version,
      lines: [{ ...version.lines[0], qty: 0.5 }],
    }).success,
  ).toBe(false);
});

test('ingredient yield is a decimal in (0, 1] and optional on a line', () => {
  const draft = inventoryCommands.setRecipeDraft.body;
  const base = valid.setRecipeDraft as { lines: Record<string, unknown>[] };
  const withYield = (value: unknown) => ({
    ...base,
    lines: [{ ...base.lines[0], yield: value }],
  });
  for (const ok of ['1', '0.8', '0.000001'])
    expect(draft.safeParse(withYield(ok)).success, ok).toBe(true);
  for (const bad of ['0', '1.1', '2', '-0.5', '0.8e0', 0.8, ''])
    expect(draft.safeParse(withYield(bad)).success, String(bad)).toBe(false);
  expect(draft.safeParse(base).success).toBe(true);
});

test('recipe cost keeps unknown costs null, never zero', () => {
  const cost = {
    versionId: id,
    recipeId: other,
    name: 'Masa base',
    status: 'draft',
    yieldQty: '10',
    yieldUnit: 'kg',
    total: '18.125',
    complete: true,
    costPerYield: '1.8125',
    lines: [
      {
        kind: 'item',
        itemId: id,
        sku: 'HAR-001',
        name: 'Harina',
        qty: '100',
        yield: '0.8',
        grossQty: '125',
        unit: 'g',
        unitCost: '25',
        cost: '3.125',
        source: 'inventory',
      },
      {
        kind: 'subrecipe',
        versionId: other,
        name: 'Base',
        revision: 1,
        mode: 'virtual',
        qty: '500',
        unit: 'g',
        cost: null,
        source: 'unknown',
      },
    ],
  };
  expect(inventoryRecipeCost.safeParse(cost).success).toBe(true);
  expect(
    inventoryRecipeCost.safeParse({
      ...cost,
      complete: false,
      costPerYield: null,
    }).success,
  ).toBe(true);
  expect(
    inventoryRecipeCost.safeParse({ ...cost, total: 18.125 }).success,
  ).toBe(false);
  expect(
    inventoryRecipeCost.safeParse({
      ...cost,
      lines: [{ ...cost.lines[0], source: 'guess' }],
    }).success,
  ).toBe(false);
});

test('production is a stock.move command with exact quantities', () => {
  const produce = inventoryCommands.produce;
  expect(produce.permission).toBe('stock.move');
  const base = {
    versionId: id,
    sourceWarehouseId: other,
    outputBalanceId: id,
    batches: '2',
  };
  expect(produce.body.safeParse(base).success).toBe(true);
  expect(produce.body.safeParse({ ...base, actualQty: '19' }).success).toBe(
    true,
  );
  for (const bad of ['0', '-1', '1e2', '1.1234567', '', 2])
    expect(produce.body.safeParse({ ...base, batches: bad }).success).toBe(
      false,
    );
  expect(produce.body.safeParse({ ...base, actualQty: '0' }).success).toBe(
    false,
  );
  expect(produce.body.safeParse({ ...base, extra: 1 }).success).toBe(false);
  expect(produce.build(null, { ...base, actualQty: '19' }, key)).toEqual({
    rpc: 'produce',
    args: {
      p_version_id: id,
      p_source_warehouse_id: other,
      p_output_balance_id: id,
      p_batches: '2',
      p_actual_qty: '19',
      p_operation_id: key,
    },
  });
  expect(produce.build(null, base, key).args.p_actual_qty).toBeNull();
});

test('costs keep 8 decimals and unknown costs stay null', () => {
  const order = {
    orderId: id,
    versionId: other,
    recipeName: 'Masa base',
    revision: 1,
    outputItemId: id,
    outputSku: 'MAS-001',
    outputName: 'Masa',
    sourceWarehouseId: other,
    outputBalanceId: id,
    batches: '2',
    plannedQty: '20',
    actualQty: '19',
    costComplete: true,
    totalCost: '36.25',
    unitCost: '1.90789474',
    status: 'completed',
    createdAt: '2026-12-11T00:00:00Z',
    lines: [
      {
        itemId: id,
        sku: 'HAR-001',
        name: 'Harina',
        qty: '0.25',
        costKnown: true,
        costTotal: '6.25',
      },
      {
        itemId: other,
        sku: 'LEC-001',
        name: 'Leche',
        qty: '1',
        costKnown: false,
        costTotal: null,
      },
    ],
  };
  expect(inventoryProductionOrder.safeParse(order).success).toBe(true);
  expect(
    inventoryProductionOrder.safeParse({
      ...order,
      costComplete: false,
      totalCost: null,
      unitCost: null,
    }).success,
  ).toBe(true);
  expect(
    inventoryProductionOrder.safeParse({ ...order, unitCost: 1.9 }).success,
  ).toBe(false);
  expect(
    inventoryProductionOrder.safeParse({ ...order, unitCost: '1.123456789' })
      .success,
  ).toBe(false);
  expect(
    inventoryProductionOrders.safeParse({
      orders: [
        {
          orderId: id,
          versionId: other,
          outputItemId: id,
          outputSku: 'MAS-001',
          outputName: 'Masa',
          batches: '2',
          actualQty: '19',
          costComplete: true,
          totalCost: '36.25',
          unitCost: '1.90789474',
          createdAt: '2026-12-11T00:00:00Z',
        },
      ],
      next: { createdAt: '2026-12-11T00:00:00Z', id },
    }).success,
  ).toBe(true);
  // The valuation and the recipe cost accept the same precision (a 6-decimal limit would break real averages).
  expect(
    inventoryValuation.safeParse({
      valuations: [
        {
          warehouseId: id,
          itemId: other,
          sku: 'HAR-001',
          qty: '3',
          costedQty: '3',
          unknownCostQty: '0',
          value: '20.00000001',
          averageCost: '6.66666667',
        },
      ],
      next: null,
    }).success,
  ).toBe(true);
});
