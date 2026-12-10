import { expect, test } from 'vitest';
import {
  inventoryBalances,
  inventoryCommands,
  inventoryError,
  inventoryItems,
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
};

test('every command accepts its contract and rejects extra or missing fields', () => {
  for (const name of Object.keys(inventoryCommands) as InventoryCommand[]) {
    const command = inventoryCommands[name];
    expect(command.body.safeParse(valid[name]).success, name).toBe(true);
    expect(
      command.body.safeParse({ ...(valid[name] as object), extra: 1 }).success,
      name,
    ).toBe(false);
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
