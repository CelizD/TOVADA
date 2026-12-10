import { createHmac, timingSafeEqual } from 'node:crypto';
import { quoteCart } from '@tavora/domain';
import { z } from 'zod';
import { apiError } from './api-error';
import { activeAuth } from './auth';
import { applicationOrigin } from './auth-config';
import { draftLine } from './pos-cart';
import {
  confirmationCommand,
  confirmSavedOrder,
  orderVersion as version,
} from './order-confirmation';
import { orderDetails } from './pos-order';
import { cashPaymentCommand, captureCashPayment } from './order-payment';

const currency = z.enum(['MXN', 'USD']);
const uuid = z.uuid().transform((id) => id.toLowerCase());
const line = draftLine
  .omit({ label: true })
  .extend({ id: uuid, variantId: uuid, modifierIds: uuid.array().max(100) })
  .strict();
const lines = line.array().min(1).max(100);
const creation = z.strictObject({
  branchId: uuid,
  channel: z.literal('pos'),
  currency,
  lines,
});
const edit = z.strictObject({
  expectedVersion: z.number().int().positive(),
  lines,
});
const scopeSchema = z.object({ p_tenant_id: uuid, p_branch_id: uuid });
type Scope = z.infer<typeof scopeSchema>;
type Permission =
  | 'orders.read'
  | 'orders.create'
  | 'orders.confirm'
  | 'payments.capture'
  | 'cash.open'
  | 'cash.close'
  | 'finance.post'
  | 'refunds.request'
  | 'refunds.approve'
  | 'refunds.execute'
  | 'tables.read'
  | 'tables.manage'
  | 'tables.assign'
  | 'reservations.read'
  | 'reservations.write'
  | 'reservations.override'
  | 'stations.manage'
  | 'kds.read'
  | 'kds.operate'
  | 'kds.recover'
  | 'warehouses.manage'
  | 'stock.manage'
  | 'stock.move'
  | 'stock.adjust'
  | 'stock.approve'
  | 'recipes.manage'
  | 'recipes.publish';
type DatabaseError = { code: string; message: string };

const time = z.iso.datetime({ offset: true });
const cursored = z.object({ id: uuid, at: time });
const listRow = z.object({
  id: uuid,
  business_date: z.iso.date(),
  created_at: time,
  status: z.literal('draft'),
  version,
  currency,
});
const maxBody = 256 * 1024;
const kind = { read: 'orders.read', write: 'orders.create' } as const;

export function requestIdFor(request: Request) {
  return (
    uuid.safeParse(request.headers.get('X-Request-Id')).data ??
    crypto.randomUUID()
  );
}

function databaseFailure(error: DatabaseError, requestId: string) {
  switch (error.code) {
    case '42501':
      return apiError('FORBIDDEN', requestId);
    case 'PT404':
      return apiError('NOT_FOUND', requestId);
    case 'PT409':
      return apiError(
        error.message === 'order_draft_version_conflict'
          ? 'VERSION_CONFLICT'
          : 'IDEMPOTENCY_CONFLICT',
        requestId,
      );
    case 'PT422':
      return apiError('VALIDATION_FAILED', requestId);
    default:
      return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  }
}

export function success(
  data: unknown,
  requestId: string,
  status = 200,
  page?: { nextCursor: string | null },
) {
  return Response.json(
    { data, meta: { requestId, ...page } },
    {
      status,
      headers: {
        'Cache-Control': 'private, no-store',
        'X-Request-Id': requestId,
      },
    },
  );
}

export async function authorize(
  request: Request,
  requestId: string,
  permission: Permission | null,
  hideScope: boolean,
) {
  const scope = scopeSchema.safeParse({
    p_tenant_id: request.headers.get('X-Tenant-Id'),
    p_branch_id: request.headers.get('X-Branch-Id'),
  });
  if (!scope.success) return apiError('VALIDATION_FAILED', requestId);
  if (permission !== null && permission !== kind.read) {
    const origin = applicationOrigin();
    if (!origin) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
    if (request.headers.get('Origin') !== origin)
      return apiError('FORBIDDEN', requestId);
  }
  const auth = await activeAuth();
  if (!auth) return apiError('AUTH_REQUIRED', requestId);
  const api = auth.client.schema('api');
  const branch = await api
    .from('my_branch_contexts')
    .select('branch_id')
    .eq('tenant_id', scope.data.p_tenant_id)
    .eq('branch_id', scope.data.p_branch_id)
    .maybeSingle();
  if (branch.error) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  if (!branch.data)
    return apiError(hideScope ? 'NOT_FOUND' : 'FORBIDDEN', requestId);
  if (permission !== null) {
    const access = await api.rpc('has_permission', {
      ...scope.data,
      p_permission: permission,
    });
    if (access.error) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
    if (access.data !== true) return apiError('FORBIDDEN', requestId);
  }

  return { api, scope: scope.data };
}

export async function readJson(request: Request, requestId: string) {
  const media = request.headers
    .get('Content-Type')
    ?.split(';')[0]
    ?.trim()
    .toLowerCase();
  if (media !== 'application/json')
    return { error: apiError('UNSUPPORTED_MEDIA_TYPE', requestId) };
  const declared = request.headers.get('Content-Length');
  if (declared !== null && Number(declared) > maxBody)
    return { error: apiError('PAYLOAD_TOO_LARGE', requestId) };
  const reader = request.body?.getReader();
  if (!reader) return { error: apiError('MALFORMED_REQUEST', requestId) };
  try {
    const decoder = new TextDecoder('utf-8', { fatal: true });
    let size = 0;
    let raw = '';
    for (;;) {
      const chunk = await reader.read();
      if (chunk.done) break;
      size += chunk.value.byteLength;
      if (size > maxBody) {
        void reader.cancel().catch(() => undefined);
        return { error: apiError('PAYLOAD_TOO_LARGE', requestId) };
      }
      raw += decoder.decode(chunk.value, { stream: true });
    }
    const data: unknown = JSON.parse(raw + decoder.decode());
    return { data };
  } catch {
    return { error: apiError('MALFORMED_REQUEST', requestId) };
  } finally {
    reader.releaseLock();
  }
}

function signature(key: string, scope: Scope, query: string) {
  return createHmac('sha256', key)
    .update(
      'orders:v1:draft:created-desc:' +
        scope.p_tenant_id +
        ':' +
        scope.p_branch_id +
        ':' +
        query,
    )
    .digest();
}

function parseCursor(key: string, scope: Scope, cursor: string) {
  const match = /^([\w-]{1,400})\.([\w-]{43})$/.exec(cursor);
  if (!match?.[1] || !match[2]) return null;
  const proof = Buffer.from(match[2], 'base64url');
  const expected = signature(key, scope, match[1]);
  if (proof.length !== expected.length || !timingSafeEqual(proof, expected))
    return null;
  try {
    return (
      cursored.safeParse(
        JSON.parse(Buffer.from(match[1], 'base64url').toString('utf8')),
      ).data ?? null
    );
  } catch {
    return null;
  }
}

export async function listOrders(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, kind.read, false);
  if (authorized instanceof Response) return authorized;
  const { api, scope } = authorized;
  const key = process.env.TAVORA_ORDER_CURSOR_SECRET;
  if (!key || Buffer.byteLength(key) < 32)
    return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  const query = new URL(request.url).searchParams;
  const rawLimit = query.get('limit') ?? '50';
  const rawCursor = query.get('cursor');
  if (
    ![...query.keys()].every((name) => name === 'limit' || name === 'cursor') ||
    query.getAll('limit').length > 1 ||
    query.getAll('cursor').length > 1 ||
    !/^(?:[1-9][0-9]?|100)$/.test(rawLimit)
  )
    return apiError('VALIDATION_FAILED', requestId);
  const limit = Number(rawLimit);
  const cursor = rawCursor === null ? null : parseCursor(key, scope, rawCursor);
  if (rawCursor !== null && !cursor)
    return apiError('VALIDATION_FAILED', requestId);
  const { data, error } = await api.rpc('list_pos_orders', {
    ...scope,
    p_limit: limit + 1,
    p_before_at: cursor?.at ?? null,
    p_before_id: cursor?.id ?? null,
  });
  if (error) return databaseFailure(error, requestId);
  const parsed = listRow.array().safeParse(data);
  if (!parsed.success) return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  const result = parsed.data.slice(0, limit);
  const last = result.at(-1);
  let nextCursor: string | null = null;
  if (last && parsed.data.length > limit) {
    const encoded = Buffer.from(
      JSON.stringify({ at: last.created_at, id: last.id }),
    ).toString('base64url');
    nextCursor =
      encoded + '.' + signature(key, scope, encoded).toString('base64url');
  }
  return success(
    result.map(({ business_date, created_at, ...row }) => ({
      ...row,
      businessDate: business_date,
      createdAt: created_at,
    })),
    requestId,
    200,
    { nextCursor },
  );
}

export async function orderDetail(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, kind.read, true);
  if (authorized instanceof Response) return authorized;
  const { api, scope } = authorized;
  const { data, error } = await api.rpc('pos_order_detail', {
    ...scope,
    p_order_id: id.data,
  });
  if (error) return databaseFailure(error, requestId);
  if (data === null) return apiError('NOT_FOUND', requestId);
  const draft = orderDetails.safeParse(data);
  const revision = version.safeParse(draft.data?.version);
  if (!draft.success || !revision.success)
    return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  const { lines: quoted, currency: unit, ...order } = draft.data;
  try {
    const totals = quoteCart(unit, quoted);
    return success(
      {
        ...order,
        version: revision.data,
        currency: unit,
        subtotal: totals.subtotal,
        tax: totals.tax,
        total: totals.total,
        lines: quoted.map(
          ({ id, variantId, name, quantity, unitPrice, modifiers }) => ({
            id,
            variantId,
            name,
            quantity,
            unitPrice,
            modifiers,
          }),
        ),
      },
      requestId,
    );
  } catch {
    return apiError('DEPENDENCY_UNAVAILABLE', requestId);
  }
}

export async function createOrder(request: Request) {
  const requestId = requestIdFor(request);
  const authorized = await authorize(request, requestId, kind.write, false);
  if (authorized instanceof Response) return authorized;
  const { api, scope } = authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const body = await readJson(request, requestId);
  if (body.error) return body.error;
  const command = creation.safeParse(body.data);
  if (!command.success || command.data.branchId !== scope.p_branch_id)
    return apiError('VALIDATION_FAILED', requestId);
  const { data, error } = await api.rpc('create_pos_order', {
    ...scope,
    p_key: key.data,
    p_lines: command.data.lines,
    p_currency: command.data.currency,
  });
  if (error) return databaseFailure(error, requestId);
  const id = uuid.safeParse(data);
  return id.success
    ? success({ id: id.data, status: 'draft', version: 1 }, requestId, 201)
    : apiError('DEPENDENCY_UNAVAILABLE', requestId);
}

export async function editOrder(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(request, requestId, kind.write, true);
  if (authorized instanceof Response) return authorized;
  const { api, scope } = authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const body = await readJson(request, requestId);
  if (body.error) return body.error;
  const command = edit.safeParse(body.data);
  if (!command.success) return apiError('VALIDATION_FAILED', requestId);
  const { data, error } = await api.rpc('edit_order_draft', {
    ...scope,
    p_key: key.data,
    p_order_id: id.data,
    p_expected_version: command.data.expectedVersion,
    p_lines: command.data.lines,
  });
  if (error) return databaseFailure(error, requestId);
  const updated = version.safeParse(data);
  return updated.success
    ? success(
        { id: id.data, status: 'draft', version: updated.data },
        requestId,
      )
    : apiError('DEPENDENCY_UNAVAILABLE', requestId);
}

export async function confirmOrder(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(
    request,
    requestId,
    'orders.confirm',
    true,
  );
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const body = await readJson(request, requestId);
  if (body.error) return body.error;
  const command = confirmationCommand.safeParse(body.data);
  if (!command.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await confirmSavedOrder(
    authorized.api,
    authorized.scope,
    id.data,
    command.data.expectedVersion,
    key.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return Response.json(
    { ...result.data, requestId },
    {
      headers: {
        'Cache-Control': 'private, no-store',
        'X-Request-Id': requestId,
      },
    },
  );
}

export async function payOrder(request: Request, rawId: string) {
  const requestId = requestIdFor(request);
  const id = uuid.safeParse(rawId);
  if (!id.success) return apiError('NOT_FOUND', requestId);
  const authorized = await authorize(
    request,
    requestId,
    'payments.capture',
    true,
  );
  if (authorized instanceof Response) return authorized;
  const key = uuid.safeParse(request.headers.get('Idempotency-Key'));
  if (!key.success) return apiError('VALIDATION_FAILED', requestId);
  const body = await readJson(request, requestId);
  if (body.error) return body.error;
  const command = cashPaymentCommand.safeParse(body.data);
  if (!command.success) return apiError('VALIDATION_FAILED', requestId);
  const result = await captureCashPayment(
    authorized.api,
    authorized.scope,
    id.data,
    key.data,
    command.data,
  );
  if (result.error) return apiError(result.error, requestId);
  return success(result.data, requestId, 201);
}
