import { expect, test } from 'vitest';
import {
  diningCommands,
  diningError,
  type DiningCommand,
} from '../../apps/web/src/lib/dining-api';

const id = '11111111-1111-4111-8111-111111111111';
const other = '22222222-2222-4222-8222-222222222222';
const key = '33333333-3333-4333-8333-333333333333';

test('database errors map to canonical codes', () => {
  expect(diningError({ code: '42501', message: 'dining_forbidden' })).toBe(
    'FORBIDDEN',
  );
  expect(diningError({ code: 'PT404', message: 'dining_not_found' })).toBe(
    'NOT_FOUND',
  );
  expect(diningError({ code: 'PT422', message: 'table_capacity' })).toBe(
    'VALIDATION_FAILED',
  );
  expect(
    diningError({ code: 'PT409', message: 'dining_version_conflict' }),
  ).toBe('VERSION_CONFLICT');
  expect(
    diningError({ code: 'PT409', message: 'dining_idempotency_conflict' }),
  ).toBe('IDEMPOTENCY_CONFLICT');
  for (const message of [
    'reservation_overlap',
    'table_occupied',
    'table_reserved',
    'table_not_ready',
    'reservation_state',
    'reservation_too_early',
    'table_in_use',
  ])
    expect(diningError({ code: 'PT409', message })).toBe('INVALID_STATE');
  expect(diningError({ code: 'XX000', message: 'boom' })).toBe(
    'DEPENDENCY_UNAVAILABLE',
  );
});

const valid: Record<DiningCommand, unknown> = {
  createArea: { name: 'Terraza' },
  archiveArea: { expectedVersion: 1 },
  createTable: { areaId: id, code: 'M1', capacity: 4 },
  updateTable: { expectedVersion: 1, areaId: null, capacity: 6 },
  archiveTable: { expectedVersion: 2 },
  readyTable: { expectedVersion: 2 },
  openSession: { tableId: id, partySize: 2, serverId: null },
  assignServer: { expectedVersion: 1, serverId: other },
  transferSession: { expectedVersion: 1, toTableId: other },
  closeSession: { expectedVersion: 1 },
  attachOrder: { orderId: other },
  createReservation: {
    tableId: id,
    startAt: '2026-12-10T18:00:00.000Z',
    endAt: '2026-12-10T20:00:00.000Z',
    partySize: 2,
    contactName: 'Ana',
    contactPhone: '+52 664 555 0100',
    overrideReason: null,
  },
  updateReservation: {
    expectedVersion: 1,
    startAt: '2026-12-10T18:00:00.000Z',
    endAt: '2026-12-10T20:00:00.000Z',
  },
  confirmReservation: { expectedVersion: 1 },
  cancelReservation: { expectedVersion: 1, reason: 'Cliente canceló' },
  noShowReservation: { expectedVersion: 2 },
  seatReservation: { expectedVersion: 2, tableId: id },
  setPolicy: { toleranceMinutes: 20 },
};

test('every command accepts its contract and rejects extra or missing fields', () => {
  for (const name of Object.keys(diningCommands) as DiningCommand[]) {
    const command = diningCommands[name];
    expect(command.body.safeParse(valid[name]).success, name).toBe(true);
    expect(
      command.body.safeParse({ ...(valid[name] as object), extra: true })
        .success,
      name,
    ).toBe(false);
    expect(command.body.safeParse({}).success, name).toBe(false);
  }
});

test('bodies reject unsafe values', () => {
  const create = diningCommands.createReservation.body;
  const base = valid.createReservation as object;
  for (const bad of [
    { ...base, partySize: 0 },
    { ...base, partySize: 51 },
    { ...base, contactName: '   ' },
    { ...base, contactPhone: 'abc' },
    { ...base, startAt: 'mañana' },
    { ...base, overrideReason: 'x' },
    { ...base, tableId: 'no-uuid' },
  ])
    expect(create.safeParse(bad).success).toBe(false);
  expect(
    diningCommands.setPolicy.body.safeParse({ toleranceMinutes: 241 }).success,
  ).toBe(false);
  expect(
    diningCommands.setPolicy.body.safeParse({ toleranceMinutes: -1 }).success,
  ).toBe(false);
  expect(
    diningCommands.openSession.body.safeParse({
      tableId: id,
      partySize: 1.5,
      serverId: null,
    }).success,
  ).toBe(false);
  expect(
    diningCommands.cancelReservation.body.safeParse({
      expectedVersion: 1,
      reason: 'a',
    }).success,
  ).toBe(false);
  expect(
    diningCommands.closeSession.body.safeParse({ expectedVersion: 0 }).success,
  ).toBe(false);
});

test('commands translate to the matching database function and arguments', () => {
  const seat = diningCommands.seatReservation;
  expect(seat.build(other, { expectedVersion: 2, tableId: id }, key)).toEqual({
    rpc: 'seat_reservation',
    args: {
      p_reservation_id: other,
      p_table_id: id,
      p_expected_version: 2,
      p_operation_id: key,
    },
  });
  expect(
    diningCommands.createReservation.build(
      null,
      valid.createReservation as never,
      key,
    ).args,
  ).toMatchObject({
    p_table_id: id,
    p_contact_phone: '+52 664 555 0100',
    p_override_reason: null,
    p_operation_id: key,
  });
  expect(
    diningCommands.createArea.build(null, { name: 'Terraza' }, key),
  ).toEqual({
    rpc: 'create_dining_area',
    args: { p_name: 'Terraza', p_operation_id: key },
  });
});

test('permissions follow the least privilege required by each command', () => {
  expect(diningCommands.createTable.permission).toBe('tables.manage');
  expect(diningCommands.setPolicy.permission).toBe('tables.manage');
  expect(diningCommands.openSession.permission).toBe('tables.assign');
  expect(diningCommands.seatReservation.permission).toBe('tables.assign');
  expect(diningCommands.createReservation.permission).toBe(
    'reservations.write',
  );
  expect(diningCommands.cancelReservation.permission).toBe(
    'reservations.write',
  );
});

test('results must carry the identifier and a positive version', () => {
  const result = diningCommands.createArea.result;
  expect(result.safeParse({ areaId: id, version: 1 }).success).toBe(true);
  expect(result.safeParse({ areaId: id, version: 0 }).success).toBe(false);
  expect(result.safeParse({ areaId: 'x', version: 1 }).success).toBe(false);
  expect(
    diningCommands.seatReservation.result.safeParse({ reservationId: id })
      .success,
  ).toBe(false);
});
