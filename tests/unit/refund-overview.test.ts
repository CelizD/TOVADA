import { expect, test } from 'vitest';
import {
  canCancelRefund,
  refundMessage,
  refundOverview,
  safeReturnPath,
} from '../../apps/web/src/lib/refund-overview';

const id = '11111111-1111-4111-8111-111111111111';

test('step-up may only return to the POS order page', () => {
  expect(safeReturnPath('/pos?pedido=' + id)).toBe('/pos?pedido=' + id);
  for (const bad of [
    'https://evil.test/pos?pedido=' + id,
    '//evil.test',
    '/pos',
    '/pos?pedido=' + id + '&x=1',
    '/auth?pedido=' + id,
    '/pos?pedido=../x',
    null,
    undefined,
    42,
  ])
    expect(safeReturnPath(bad)).toBeNull();
});

test('overview parser keeps money exact and converts versions to numbers', () => {
  const parsed = refundOverview.parse({
    orderId: id,
    payments: [
      {
        paymentId: id,
        currency: 'MXN',
        captured: '10.00',
        refunded: '0.00',
        reserved: '3.00',
        refundableRemaining: '7.00',
      },
    ],
    refunds: [
      {
        refundId: id,
        paymentId: id,
        status: 'requested',
        version: '1',
        currency: 'MXN',
        amount: '3.00',
        autoApproved: false,
        requestedByMe: true,
      },
    ],
    sessions: [],
  });
  expect(parsed.refunds[0]?.version).toBe(1);
  expect(
    refundOverview.safeParse({
      orderId: id,
      payments: [{ paymentId: id, currency: 'MXN', captured: '10' }],
      refunds: [],
      sessions: [],
    }).success,
  ).toBe(false);
});

test('error messages are canonical and never echo server text', () => {
  expect(refundMessage('REFUND_LIMIT')).toContain('saldo reembolsable');
  expect(refundMessage('VERSION_CONFLICT')).toContain('Actualiza');
  expect(refundMessage('raw database text')).toBe(
    'No se pudo completar la operación. Inténtalo de nuevo.',
  );
});

test('cancellation is offered to the requester or to an approver, never to others', () => {
  expect(canCancelRefund(true, { request: true, approve: false })).toBe(true);
  expect(canCancelRefund(false, { request: true, approve: true })).toBe(true);
  expect(canCancelRefund(false, { request: true, approve: false })).toBe(false);
  expect(canCancelRefund(true, { request: false, approve: false })).toBe(false);
});
