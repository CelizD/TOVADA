import type { ErrorCode } from '@tavora/contracts';
import { z } from 'zod';
import { apiError } from './api-error';
import { authorize, readJson, requestIdFor, success } from './orders-api';

const uuid = z.uuid().transform((id) => id.toLowerCase());
const time = z.iso.datetime({ offset: true });
const version = z.number().int().positive();
const expected = z.number().int().positive();

type Permission = 'stations.manage' | 'kds.operate';

export function kdsError(error: { code: string; message: string }): ErrorCode {
  switch (error.code) {
    case '42501':
      return 'FORBIDDEN';
    case 'PT404':
      return 'NOT_FOUND';
    case 'PT422':
      return 'VALIDATION_FAILED';
    case 'PT409':
      if (error.message === 'kds_version_conflict') return 'VERSION_CONFLICT';
      if (error.message === 'kds_idempotency_conflict')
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

const stationResult = z.looseObject({ stationId: uuid, version });
const ticketResult = z.looseObject({
  ticketId: uuid,
  status: z.enum(['new', 'accepted', 'in_progress', 'ready', 'delivered']),
  version,
});

export const kdsCommands = {
  createStation: define({
    permission: 'stations.manage',
    body: z.strictObject({
      name: z.string().trim().min(1).max(60),
      isDefault: z.boolean(),
    }),
    result: stationResult,
    status: 201,
    build: (_id, b: { name: string; isDefault: boolean }, key) => ({
      rpc: 'create_kitchen_station',
      args: { p_name: b.name, p_is_default: b.isDefault, p_operation_id: key },
    }),
  }),
  archiveStation: define({
    permission: 'stations.manage',
    body: z.strictObject({ expectedVersion: expected }),
    result: stationResult,
    status: 200,
    build: (id, b: { expectedVersion: number }, key) => ({
      rpc: 'archive_kitchen_station',
      args: {
        p_station_id: id,
        p_expected_version: b.expectedVersion,
        p_operation_id: key,
      },
    }),
  }),
  setRoute: define({
    permission: 'stations.manage',
    body: z.strictObject({ categoryId: uuid, stationId: uuid.nullable() }),
    result: z.looseObject({ categoryId: uuid, stationId: uuid.nullable() }),
    status: 200,
    build: (_id, b: { categoryId: string; stationId: string | null }, key) => ({
      rpc: 'set_station_route',
      args: {
        p_category_id: b.categoryId,
        p_station_id: b.stationId,
        p_operation_id: key,
      },
    }),
  }),
  assignMember: define({
    permission: 'stations.manage',
    body: z.strictObject({ membershipId: uuid, assigned: z.boolean() }),
    result: z.looseObject({ stationId: uuid, assigned: z.boolean() }),
    status: 200,
    build: (id, b: { membershipId: string; assigned: boolean }, key) => ({
      rpc: 'assign_station_member',
      args: {
        p_station_id: id,
        p_membership_id: b.membershipId,
        p_assigned: b.assigned,
        p_operation_id: key,
      },
    }),
  }),
  transition: define({
    permission: 'kds.operate',
    body: z.strictObject({
      expectedVersion: expected,
      target: z.enum(['accepted', 'in_progress', 'ready', 'delivered']),
      reason: z.string().trim().min(3).max(300).nullable(),
    }),
    result: ticketResult.extend({
      consumedReservations: z.number().int().min(0),
      orderKitchenStatus: z.enum([
        'none',
        'new',
        'in_progress',
        'ready',
        'delivered',
      ]),
    }),
    status: 200,
    build: (
      id,
      b: { expectedVersion: number; target: string; reason: string | null },
      key,
    ) => ({
      rpc: 'transition_kitchen_ticket',
      args: {
        p_ticket_id: id,
        p_target: b.target,
        p_expected_version: b.expectedVersion,
        p_reason: b.reason,
        p_operation_id: key,
      },
    }),
  }),
  priority: define({
    permission: 'kds.operate',
    body: z.strictObject({
      expectedVersion: expected,
      priority: z.number().int().min(0).max(2),
    }),
    result: ticketResult.extend({ priority: z.number().int().min(0).max(2) }),
    status: 200,
    build: (id, b: { expectedVersion: number; priority: number }, key) => ({
      rpc: 'set_kitchen_ticket_priority',
      args: {
        p_ticket_id: id,
        p_expected_version: b.expectedVersion,
        p_priority: b.priority,
        p_operation_id: key,
      },
    }),
  }),
} as const;
export type KdsCommand = keyof typeof kdsCommands;

export async function kdsCommandRoute(
  request: Request,
  command: KdsCommand,
  rawId: string | null,
) {
  const requestId = requestIdFor(request);
  const definition = kdsCommands[command];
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
  if (error) return apiError(kdsError(error), requestId);
  const parsed = definition.result.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId, definition.status);
}

const orderState = z.enum(['none', 'new', 'in_progress', 'ready', 'delivered']);
export const kdsTicket = z.object({
  id: uuid,
  orderId: uuid,
  folio: z.string(),
  stationId: uuid,
  stationName: z.string(),
  status: z.enum(['new', 'accepted', 'in_progress', 'ready', 'delivered']),
  priority: z.number().int().min(0).max(2),
  version,
  createdAt: time,
  elapsedSeconds: z.number().int().min(0),
  orderKitchenStatus: orderState,
  lines: z.array(
    z.object({
      id: uuid,
      name: z.string(),
      quantity: z.string().regex(/^[0-9]+(?:\.[0-9]+)?$/),
      modifiers: z.array(z.string()),
    }),
  ),
});
export const kdsListing = z.object({
  serverTime: time,
  lateAfterSeconds: z.number().int().positive(),
  items: z.array(kdsTicket),
});
const kdsConfig = z.object({
  stations: z.array(
    z.object({
      id: uuid,
      name: z.string(),
      isDefault: z.boolean(),
      version,
      members: z.array(uuid),
    }),
  ),
  routes: z.array(z.object({ categoryId: uuid, stationId: uuid })),
});
const kdsFeed = z.object({
  serverTime: time,
  items: z.array(
    z.object({
      seq: z.number().int().positive(),
      event: z.enum([
        'created',
        'accepted',
        'started',
        'ready',
        'delivered',
        'recovered',
        'prioritized',
      ]),
      ticketId: uuid,
      stationId: uuid,
      fromStatus: z.string().nullable(),
      toStatus: z.string().nullable(),
      occurredAt: time,
    }),
  ),
  hasMore: z.boolean(),
  latestSeq: z.number().int().min(0),
});
const kdsMetrics = z.object({
  serverTime: time,
  windowHours: z.number().int().positive(),
  tickets: z.number().int().min(0),
  waitP50Seconds: z.number().nullable(),
  waitP95Seconds: z.number().nullable(),
  prepP50Seconds: z.number().nullable(),
  prepP95Seconds: z.number().nullable(),
});
const orderStatus = z.object({
  orderId: uuid,
  status: orderState,
  stations: z.array(z.object({ stationId: uuid, status: z.string() })),
});
export type KdsTicket = z.infer<typeof kdsTicket>;
export type KdsListing = z.infer<typeof kdsListing>;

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
  if (error) return apiError(kdsError(error), requestId);
  const parsed = schema.safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  return success(parsed.data, requestId);
}

const limit = z.coerce.number().int().min(1).max(200).default(100);

export function kdsConfigRoute(request: Request) {
  return read(request, 'kitchen_config', kdsConfig, () => ({}));
}
export function kdsTicketsRoute(request: Request) {
  return read(request, 'list_kitchen_tickets', kdsListing, (q) => {
    const parsed = z
      .strictObject({
        station: uuid.optional(),
        status: z
          .enum(['new', 'accepted', 'in_progress', 'ready', 'delivered'])
          .optional(),
        limit,
      })
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? {
          p_station_id: parsed.data.station ?? null,
          p_status: parsed.data.status ?? null,
          p_limit: parsed.data.limit,
        }
      : null;
  });
}
export function kdsFeedRoute(request: Request) {
  return read(request, 'kitchen_feed', kdsFeed, (q) => {
    const parsed = z
      .strictObject({ after: z.coerce.number().int().min(0).default(0), limit })
      .safeParse(Object.fromEntries(q));
    return parsed.success
      ? { p_after: parsed.data.after, p_limit: parsed.data.limit }
      : null;
  });
}
export function kdsMetricsRoute(request: Request) {
  return read(request, 'kitchen_metrics', kdsMetrics, () => ({}));
}
export function kdsOrderRoute(request: Request, rawId: string) {
  return read(
    request,
    'order_kitchen_status',
    orderStatus,
    () => ({}),
    rawId,
    'p_order_id',
  );
}
