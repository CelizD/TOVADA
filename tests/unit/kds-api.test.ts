import { expect, test } from 'vitest';
import {
  kdsCommands,
  kdsError,
  kdsListing,
  type KdsCommand,
} from '../../apps/web/src/lib/kds-api';

const id = '11111111-1111-4111-8111-111111111111';
const other = '22222222-2222-4222-8222-222222222222';
const key = '33333333-3333-4333-8333-333333333333';

test('database errors map to canonical codes', () => {
  expect(kdsError({ code: '42501', message: 'kds_forbidden' })).toBe(
    'FORBIDDEN',
  );
  expect(kdsError({ code: 'PT404', message: 'kds_not_found' })).toBe(
    'NOT_FOUND',
  );
  expect(kdsError({ code: 'PT422', message: 'kds_invalid' })).toBe(
    'VALIDATION_FAILED',
  );
  expect(kdsError({ code: 'PT409', message: 'kds_version_conflict' })).toBe(
    'VERSION_CONFLICT',
  );
  expect(kdsError({ code: 'PT409', message: 'kds_idempotency_conflict' })).toBe(
    'IDEMPOTENCY_CONFLICT',
  );
  for (const message of [
    'kds_state',
    'kds_station_default',
    'kds_station_in_use',
    'kds_name_taken',
  ])
    expect(kdsError({ code: 'PT409', message })).toBe('INVALID_STATE');
  expect(kdsError({ code: 'XX000', message: 'boom' })).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
});

const valid: Record<KdsCommand, unknown> = {
  createStation: { name: 'Barra', isDefault: false },
  archiveStation: { expectedVersion: 1 },
  setRoute: { categoryId: id, stationId: other },
  assignMember: { membershipId: other, assigned: true },
  transition: { expectedVersion: 1, target: 'in_progress', reason: null },
  priority: { expectedVersion: 1, priority: 2 },
};

test('every command accepts its contract and rejects extra or missing fields', () => {
  for (const name of Object.keys(kdsCommands) as KdsCommand[]) {
    const command = kdsCommands[name];
    expect(command.body.safeParse(valid[name]).success, name).toBe(true);
    expect(
      command.body.safeParse({ ...(valid[name] as object), extra: 1 }).success,
      name,
    ).toBe(false);
    expect(command.body.safeParse({}).success, name).toBe(false);
  }
});

test('bodies reject unsafe values', () => {
  const t = kdsCommands.transition.body;
  for (const bad of [
    { expectedVersion: 1, target: 'new', reason: null },
    { expectedVersion: 0, target: 'ready', reason: null },
    { expectedVersion: 1, target: 'ready', reason: 'ab' },
    { expectedVersion: 1, target: 'ready' },
  ])
    expect(t.safeParse(bad).success).toBe(false);
  expect(
    kdsCommands.priority.body.safeParse({ expectedVersion: 1, priority: 3 })
      .success,
  ).toBe(false);
  expect(
    kdsCommands.createStation.body.safeParse({ name: '  ', isDefault: false })
      .success,
  ).toBe(false);
  expect(
    kdsCommands.setRoute.body.safeParse({ categoryId: 'x', stationId: null })
      .success,
  ).toBe(false);
});

test('commands translate to the matching database function', () => {
  expect(
    kdsCommands.transition.build(
      id,
      { expectedVersion: 3, target: 'ready', reason: null },
      key,
    ),
  ).toEqual({
    rpc: 'transition_kitchen_ticket',
    args: {
      p_ticket_id: id,
      p_target: 'ready',
      p_expected_version: 3,
      p_reason: null,
      p_operation_id: key,
    },
  });
  expect(
    kdsCommands.setRoute.build(null, { categoryId: id, stationId: null }, key)
      .rpc,
  ).toBe('set_station_route');
});

test('permissions follow the least privilege required by each command', () => {
  expect(kdsCommands.createStation.permission).toBe('stations.manage');
  expect(kdsCommands.setRoute.permission).toBe('stations.manage');
  expect(kdsCommands.transition.permission).toBe('kds.operate');
  expect(kdsCommands.priority.permission).toBe('kds.operate');
});

test('the queue projection is validated and carries no personal fields', () => {
  const ticket = {
    id,
    orderId: other,
    folio: 'POS-1',
    stationId: id,
    stationName: 'Cocina',
    status: 'new',
    priority: 0,
    version: 1,
    createdAt: '2026-12-09T10:00:00.000Z',
    elapsedSeconds: 12,
    orderKitchenStatus: 'new',
    lines: [
      { id, name: 'Agua · Botella', quantity: '2', modifiers: ['Sin hielo'] },
    ],
  };
  const listing = {
    serverTime: '2026-12-09T10:00:12.000Z',
    lateAfterSeconds: 900,
    items: [ticket],
  };
  expect(kdsListing.safeParse(listing).success).toBe(true);
  expect(
    kdsListing.safeParse({
      ...listing,
      items: [{ ...ticket, quantity: 1, status: 'cancelled' }],
    }).success,
  ).toBe(false);
  const parsed = kdsListing.parse({
    ...listing,
    items: [{ ...ticket, customerName: 'Ana', total: '120.00' }],
  });
  expect(Object.keys(parsed.items[0] ?? {})).not.toContain('customerName');
  expect(Object.keys(parsed.items[0] ?? {})).not.toContain('total');
});
