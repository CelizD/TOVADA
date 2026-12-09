import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import { apiError } from './api-error';
import { authorize, readJson, requestIdFor, success } from './orders-api';

const uuid = z.uuid().transform((id) => id.toLowerCase());
const time = z.iso.datetime({ offset: true });
const version = z.number().int().positive();
const expected = z.number().int().positive();
const name = z.string().trim().min(1).max(80);
const phone = z
  .string()
  .trim()
  .regex(/^[0-9 +()-]{7,20}$/);

type Permission =
  | 'tables.manage'
  | 'tables.assign'
  | 'reservations.write'
  | 'reservations.override';

export function diningError(error: {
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
      if (error.message === 'dining_version_conflict')
        return 'VERSION_CONFLICT';
      if (error.message === 'dining_idempotency_conflict')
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

const versioned = (id: string) => z.looseObject({ [id]: uuid, version });
const withVersion = z.strictObject({ expectedVersion: expected });

const sessionResult = z.looseObject({
  sessionId: uuid,
  status: z.enum(['open', 'closed']),
  version,
});

export const diningCommands = {
  createArea: define({
    permission: 'tables.manage',
    body: z.strictObject({ name }),
    result: versioned('areaId'),
    status: 201,
    build: (_id, b: { name: string }, key) => ({
      rpc: 'create_dining_area',
      args: { p_name: b.name, p_operation_id: key },
    }),
  }),
  archiveArea: define({
    permission: 'tables.manage',
    body: withVersion,
    result: versioned('areaId'),
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'archive_dining_area',
      args: {
        p_area_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  createTable: define({
    permission: 'tables.manage',
    body: z.strictObject({
      areaId: uuid,
      code: z.string().trim().min(1).max(20),
      capacity: z.number().int().min(1).max(50),
    }),
    result: versioned('tableId'),
    status: 201,
    build: (
      _id,
      b: { areaId: string; code: string; capacity: number },
      key,
    ) => ({
      rpc: 'create_dining_table',
      args: {
        p_area_id: b.areaId,
        p_code: b.code,
        p_capacity: b.capacity,
        p_operation_id: key,
      },
    }),
  }),
  updateTable: define({
    permission: 'tables.manage',
    body: z.strictObject({
      expectedVersion: expected,
      areaId: uuid.nullable(),
      capacity: z.number().int().min(1).max(50).nullable(),
    }),
    result: versioned('tableId'),
    status: 200,
    build: (
      id,
      b: {
        expectedVersion: number;
        areaId: string | null;
        capacity: number | null;
      },
      key,
    ) => ({
      rpc: 'update_dining_table',
      args: {
        p_table_id: id,
        p_expected_version: b.expectedVersion,
        p_area_id: b.areaId,
        p_capacity: b.capacity,
        p_operation_id: key,
      },
    }),
  }),
  archiveTable: define({
    permission: 'tables.manage',
    body: withVersion,
    result: versioned('tableId'),
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'archive_dining_table',
      args: {
        p_table_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  readyTable: define({
    permission: 'tables.assign',
    body: withVersion,
    result: versioned('tableId'),
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'mark_table_ready',
      args: {
        p_table_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  openSession: define({
    permission: 'tables.assign',
    body: z.strictObject({
      tableId: uuid,
      partySize: z.number().int().min(1).max(50),
      serverId: uuid.nullable(),
    }),
    result: sessionResult,
    status: 201,
    build: (
      _id,
      b: { tableId: string; partySize: number; serverId: string | null },
      key,
    ) => ({
      rpc: 'open_table_session',
      args: {
        p_table_id: b.tableId,
        p_party_size: b.partySize,
        p_server_id: b.serverId,
        p_operation_id: key,
      },
    }),
  }),
  assignServer: define({
    permission: 'tables.assign',
    body: z.strictObject({
      expectedVersion: expected,
      serverId: uuid.nullable(),
    }),
    result: sessionResult,
    status: 200,
    build: (
      id,
      b: { expectedVersion: number; serverId: string | null },
      key,
    ) => ({
      rpc: 'assign_table_server',
      args: {
        p_session_id: id,
        p_expected_version: b.expectedVersion,
        p_server_id: b.serverId,
        p_operation_id: key,
      },
    }),
  }),
  transferSession: define({
    permission: 'tables.assign',
    body: z.strictObject({ expectedVersion: expected, toTableId: uuid }),
    result: sessionResult,
    status: 200,
    build: (id, b: { expectedVersion: number; toTableId: string }, key) => ({
      rpc: 'transfer_table_session',
      args: {
        p_session_id: id,
        p_expected_version: b.expectedVersion,
        p_to_table_id: b.toTableId,
        p_operation_id: key,
      },
    }),
  }),
  closeSession: define({
    permission: 'tables.assign',
    body: withVersion,
    result: sessionResult,
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'close_table_session',
      args: {
        p_session_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  attachOrder: define({
    permission: 'tables.assign',
    body: z.strictObject({ orderId: uuid }),
    result: z.looseObject({ sessionId: uuid, orderId: uuid }),
    status: 200,
    build: (id, b: { orderId: string }, key) => ({
      rpc: 'attach_order_to_session',
      args: { p_session_id: id, p_order_id: b.orderId, p_operation_id: key },
    }),
  }),
  createReservation: define({
    permission: 'reservations.write',
    body: z.strictObject({
      tableId: uuid,
      startAt: time,
      endAt: time,
      partySize: z.number().int().min(1).max(50),
      contactName: name,
      contactPhone: phone.nullable(),
      overrideReason: z.string().trim().min(3).max(300).nullable(),
    }),
    result: versioned('reservationId'),
    status: 201,
    build: (
      _id,
      b: {
        tableId: string;
        startAt: string;
        endAt: string;
        partySize: number;
        contactName: string;
        contactPhone: string | null;
        overrideReason: string | null;
      },
      key,
    ) => ({
      rpc: 'create_reservation',
      args: {
        p_table_id: b.tableId,
        p_start_at: b.startAt,
        p_end_at: b.endAt,
        p_party_size: b.partySize,
        p_contact_name: b.contactName,
        p_contact_phone: b.contactPhone,
        p_override_reason: b.overrideReason,
        p_operation_id: key,
      },
    }),
  }),
  updateReservation: define({
    permission: 'reservations.write',
    body: z.strictObject({
      expectedVersion: expected,
      startAt: time,
      endAt: time,
    }),
    result: versioned('reservationId'),
    status: 200,
    build: (
      id,
      b: { expectedVersion: number; startAt: string; endAt: string },
      key,
    ) => ({
      rpc: 'update_reservation',
      args: {
        p_reservation_id: id,
        p_expected_version: b.expectedVersion,
        p_start_at: b.startAt,
        p_end_at: b.endAt,
        p_operation_id: key,
      },
    }),
  }),
  confirmReservation: define({
    permission: 'reservations.write',
    body: withVersion,
    result: versioned('reservationId'),
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'confirm_reservation',
      args: {
        p_reservation_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  cancelReservation: define({
    permission: 'reservations.write',
    body: z.strictObject({
      expectedVersion: expected,
      reason: z.string().trim().min(3).max(300),
    }),
    result: versioned('reservationId'),
    status: 200,
    build: (id, b: { expectedVersion: number; reason: string }, key) => ({
      rpc: 'cancel_reservation',
      args: {
        p_reservation_id: id,
        p_expected_version: b.expectedVersion,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  noShowReservation: define({
    permission: 'reservations.write',
    body: withVersion,
    result: versioned('reservationId'),
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'mark_reservation_no_show',
      args: {
        p_reservation_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  seatReservation: define({
    permission: 'tables.assign',
    body: z.strictObject({ expectedVersion: expected, tableId: uuid }),
    result: z.looseObject({ reservationId: uuid, sessionId: uuid, version }),
    status: 200,
    build: (id, b: { expectedVersion: number; tableId: string }, key) => ({
      rpc: 'seat_reservation',
      args: {
        p_reservation_id: id,
        p_table_id: b.tableId,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  setPolicy: define({
    permission: 'tables.manage',
    body: z.strictObject({
      toleranceMinutes: z.number().int().min(0).max(240),
    }),
    result: z.looseObject({ policyId: uuid, toleranceMinutes: z.number() }),
    status: 200,
    build: (_id, b: { toleranceMinutes: number }, key) => ({
      rpc: 'set_reservation_policy',
      args: { p_tolerance_minutes: b.toleranceMinutes, p_operation_id: key },
    }),
  }),
} as const;
export type DiningCommand = keyof typeof diningCommands;

export async function diningCommandRoute(
  request: Request,
  command: DiningCommand,
  rawId: string | null,
) {
  const requestId = requestIdFor(request);
  const definition = diningCommands[command];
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
  if (error) return apiError(diningError(error), requestId);
  const parsed = definition.result.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId, definition.status);
}

export const diningFloor = z.object({
  areas: z.array(z.object({ id: uuid, name: z.string(), version })),
  tables: z.array(
    z.object({
      id: uuid,
      areaId: uuid,
      code: z.string(),
      capacity: z.number().int().positive(),
      version,
      housekeeping: z.enum(['ready', 'cleaning']),
      state: z.enum(['free', 'occupied', 'reserved', 'cleaning']),
      session: z
        .object({
          id: uuid,
          partySize: z.number().int().positive(),
          serverId: uuid.nullable(),
          openedAt: time,
          version,
        })
        .nullable(),
      nextReservation: z
        .object({
          id: uuid,
          startAt: time,
          endAt: time,
          partySize: z.number().int().positive(),
          status: z.enum(['requested', 'confirmed']),
        })
        .nullable(),
    }),
  ),
});

export const diningReservation = z.object({
  id: uuid,
  tableId: uuid,
  startAt: time,
  endAt: time,
  partySize: z.number().int().positive(),
  status: z.enum([
    'requested',
    'confirmed',
    'seated',
    'completed',
    'cancelled',
    'no_show',
  ]),
  contactName: z.string(),
  contactPhone: z.string().nullable(),
  overlapAuthorized: z.boolean(),
  sessionId: uuid.nullable(),
  version,
});
export const diningReservationPage = z.object({
  items: z.array(diningReservation),
  next: z.object({ startAt: time, id: uuid }).nullable(),
});
const policy = z.object({
  toleranceMinutes: z.number().int().min(0).max(240),
  effectiveFrom: time.nullable(),
  isDefault: z.boolean(),
});

export async function floorRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const { data, error } = await authorized.api.rpc(
    'dining_floor',
    authorized.scope,
  );
  if (error) return apiError(diningError(error), requestId);
  const parsed = diningFloor.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId);
}

const listQuery = z.strictObject({
  from: time.optional(),
  to: time.optional(),
  after: z.string().max(200).optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
});

/** The cursor only carries the position (start, id); it is not a permission. */
function encodeCursor(next: { startAt: string; id: string }) {
  return Buffer.from(JSON.stringify([next.startAt, next.id])).toString(
    'base64url',
  );
}
function decodeCursor(raw: string) {
  try {
    const value: unknown = JSON.parse(
      Buffer.from(raw, 'base64url').toString('utf8'),
    );
    const parsed = z.tuple([time, uuid]).safeParse(value);
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

export async function listReservationsRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const query = listQuery.safeParse(
    Object.fromEntries(new URL(request.url).searchParams),
  );
  if (!query.success) return apiError('VALIDATION_FAILED', requestId);
  const cursor =
    query.data.after === undefined ? null : decodeCursor(query.data.after);
  if (query.data.after !== undefined && cursor === null)
    return apiError('VALIDATION_FAILED', requestId);
  const { data, error } = await authorized.api.rpc('list_reservations', {
    ...authorized.scope,
    p_from: query.data.from ?? null,
    p_to: query.data.to ?? null,
    p_after_start: cursor?.[0] ?? null,
    p_after_id: cursor?.[1] ?? null,
    p_limit: query.data.limit,
  });
  if (error) return apiError(diningError(error), requestId);
  const parsed = diningReservationPage.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data.items, requestId, 200, {
    nextCursor: parsed.data.next ? encodeCursor(parsed.data.next) : null,
  });
}

export async function reservationDetailRoute(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const { data, error } = await authorized.api.rpc('reservation_detail', {
    ...authorized.scope,
    p_reservation_id: id.data,
  });
  if (error) return apiError(diningError(error), requestId);
  const parsed = diningReservation.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId);
}

export async function currentPolicyRoute(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, null, true);
  if (authorized instanceof Response) return authorized;
  const { data, error } = await authorized.api.rpc(
    'current_reservation_policy',
    authorized.scope,
  );
  if (error) return apiError(diningError(error), requestId);
  const parsed = policy.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId);
}

export type DiningFloor = z.infer<typeof diningFloor>;
export type DiningReservation = z.infer<typeof diningReservation>;
