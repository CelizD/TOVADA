'use client';

import { parseMoney } from '@tavora/domain';
import { useRouter } from 'next/navigation';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { z } from 'zod';
import {
  canCancelRefund,
  refundMessage,
  statusLabels,
  type RefundOverview,
} from '../../lib/refund-overview';
import { useOnline } from './use-online';

const attemptSchema = z.object({
  key: z.uuid(),
  url: z
    .string()
    .regex(
      /^\/api\/v1\/(?:payments|refunds)\/[0-9a-f-]{36}\/(?:refunds|decision|execute|cancel)$/,
    ),
  body: z.record(z.string(), z.unknown()),
  summary: z.string().max(120),
});
type Attempt = z.infer<typeof attemptSchema>;
const rejected = [400, 401, 403, 404, 409, 413, 415, 422];

export function RefundPanel({
  tenant,
  branch,
  overview,
  can,
  storageKey,
}: {
  tenant: string;
  branch: string;
  overview: RefundOverview;
  can: { request: boolean; approve: boolean; execute: boolean };
  storageKey: string;
}) {
  const router = useRouter();
  const online = useOnline();
  const busy = useRef(false);
  const [ready, setReady] = useState(false);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [pending, setPending] = useState(false);
  const refundable = overview.payments.filter(
    (payment) => payment.refundableRemaining !== '0.00',
  );
  const [paymentId, setPaymentId] = useState(refundable[0]?.paymentId ?? '');
  const payment =
    refundable.find((item) => item.paymentId === paymentId) ?? refundable[0];
  const [amount, setAmount] = useState(payment?.refundableRemaining ?? '');
  const [reason, setReason] = useState('');
  const [shifts, setShifts] = useState<Record<string, string>>({});

  const remainingNow = payment?.refundableRemaining ?? '';
  useEffect(() => {
    setAmount(remainingNow);
  }, [payment?.paymentId, remainingNow]);

  useEffect(() => {
    try {
      const value = sessionStorage.getItem(storageKey);
      if (value !== null) {
        const parsed = attemptSchema.safeParse(JSON.parse(value));
        if (!parsed.success) throw new Error('Invalid attempt');
        setAttempt(parsed.data);
      }
      setReady(true);
    } catch {
      setError('No se pudo recuperar la operación pendiente de esta pestaña.');
    }
  }, [storageKey]);

  async function send(next: Attempt | null) {
    const current = next ?? attempt;
    if (!current || !ready || !navigator.onLine || busy.current) return;
    const retry = attempt !== null;
    try {
      sessionStorage.setItem(storageKey, JSON.stringify(current));
    } catch {
      setError(
        'No se pudo guardar la clave de recuperación. Operación bloqueada.',
      );
      return;
    }
    busy.current = true;
    setPending(true);
    setAttempt(current);
    setError('');
    setNotice('');
    try {
      const response = await fetch(current.url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Tenant-Id': tenant,
          'X-Branch-Id': branch,
          'Idempotency-Key': current.key,
        },
        body: JSON.stringify(current.body),
      });
      if (response.ok) {
        sessionStorage.removeItem(storageKey);
        setAttempt(null);
        setNotice('Listo: ' + current.summary + '.');
        setReason('');
        router.refresh();
      } else if (rejected.includes(response.status)) {
        let code: unknown;
        try {
          code = ((await response.json()) as { code?: unknown }).code;
        } catch {
          code = undefined;
        }
        sessionStorage.removeItem(storageKey);
        setAttempt(null);
        setError(refundMessage(code));
        if (code === 'VERSION_CONFLICT' || code === 'INVALID_STATE')
          router.refresh();
      } else {
        setError(
          retry
            ? 'No se pudo verificar la operación. Reintenta la misma.'
            : 'No se pudo verificar la operación. Reintenta sin generar otra.',
        );
      }
    } catch {
      setError(
        'Respuesta no confirmada. Reintenta sin generar otra operación.',
      );
    } finally {
      busy.current = false;
      setPending(false);
    }
  }

  function begin(url: string, body: Record<string, unknown>, summary: string) {
    void send({ key: crypto.randomUUID(), url, body, summary });
  }

  let valid = false;
  try {
    if (payment) {
      const minor = parseMoney(payment.currency, amount).minor;
      valid =
        minor > 0n &&
        minor <=
          parseMoney(payment.currency, payment.refundableRemaining).minor &&
        reason.trim().length >= 3;
    }
  } catch {
    valid = false;
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!payment || !valid) return;
    begin(
      '/api/v1/payments/' + payment.paymentId + '/refunds',
      { amount, currency: payment.currency, reason: reason.trim() },
      'devolución solicitada por ' + amount + ' ' + payment.currency,
    );
  }

  const blocked = !ready || !online || pending;
  const visible = overview.refunds.filter(
    (refund) => !['rejected', 'cancelled'].includes(refund.status),
  );
  return (
    <section
      className="space-y-3 rounded border p-4"
      aria-labelledby="refund-title"
    >
      <h3 id="refund-title">Devoluciones en efectivo</h3>
      {!online && (
        <p role="status">Sin conexión. No se pueden gestionar devoluciones.</p>
      )}
      <div aria-live="polite">
        {notice && <p role="status">{notice}</p>}
        {error && <p role="alert">{error}</p>}
      </div>
      {attempt && (
        <div className="grid gap-2">
          <p>Operación pendiente de confirmar: {attempt.summary}.</p>
          <button
            type="button"
            className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
            disabled={blocked}
            onClick={() => void send(null)}
          >
            {pending ? 'Verificando…' : 'Reintentar operación'}
          </button>
        </div>
      )}
      {visible.length === 0 ? (
        <p>No hay devoluciones activas en este pedido.</p>
      ) : (
        <ul className="space-y-3">
          {visible.map((refund) => {
            const sessions = overview.sessions.filter(
              (shift) => shift.currency === refund.currency,
            );
            const shift = shifts[refund.refundId] ?? sessions[0]?.id ?? '';
            const own = refund.requestedByMe;
            return (
              <li
                key={refund.refundId}
                className="grid gap-2 rounded border p-3"
              >
                <p>
                  {refund.amount} {refund.currency} ·{' '}
                  {statusLabels[refund.status]}
                </p>
                {refund.status === 'requested' && can.approve && !own && (
                  <div className="flex flex-wrap gap-2">
                    {(['approve', 'reject'] as const).map((decision) => (
                      <button
                        key={decision}
                        type="button"
                        className="min-h-11 rounded border p-2 disabled:opacity-50"
                        disabled={blocked || attempt !== null}
                        onClick={() =>
                          begin(
                            '/api/v1/refunds/' + refund.refundId + '/decision',
                            { expectedVersion: refund.version, decision },
                            decision === 'approve'
                              ? 'devolución aprobada'
                              : 'devolución rechazada',
                          )
                        }
                      >
                        {decision === 'approve' ? 'Aprobar' : 'Rechazar'}
                      </button>
                    ))}
                  </div>
                )}
                {refund.status === 'requested' && own && can.approve && (
                  <p>Otra persona debe aprobar esta solicitud.</p>
                )}
                {refund.status === 'approved' &&
                  can.execute &&
                  (sessions.length > 0 ? (
                    <div className="grid gap-2">
                      <label className="grid gap-1">
                        Caja que entrega el efectivo
                        <select
                          className="min-h-11 rounded border p-2"
                          value={shift}
                          onChange={(event) =>
                            setShifts({
                              ...shifts,
                              [refund.refundId]: event.target.value,
                            })
                          }
                        >
                          {sessions.map((item) => (
                            <option key={item.id} value={item.id}>
                              {item.code}
                            </option>
                          ))}
                        </select>
                      </label>
                      <button
                        type="button"
                        className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
                        disabled={blocked || attempt !== null || shift === ''}
                        onClick={() =>
                          begin(
                            '/api/v1/refunds/' + refund.refundId + '/execute',
                            {
                              expectedVersion: refund.version,
                              cashSessionId: shift,
                            },
                            'efectivo entregado: ' +
                              refund.amount +
                              ' ' +
                              refund.currency,
                          )
                        }
                      >
                        Entregar efectivo
                      </button>
                    </div>
                  ) : (
                    <p>No hay una caja abierta en {refund.currency}.</p>
                  ))}
                {['requested', 'approved'].includes(refund.status) &&
                  canCancelRefund(own, can) && (
                    <button
                      type="button"
                      className="min-h-11 justify-self-start rounded border p-2 disabled:opacity-50"
                      disabled={blocked || attempt !== null}
                      onClick={() =>
                        begin(
                          '/api/v1/refunds/' + refund.refundId + '/cancel',
                          { expectedVersion: refund.version },
                          'solicitud cancelada',
                        )
                      }
                    >
                      Cancelar solicitud
                    </button>
                  )}
              </li>
            );
          })}
        </ul>
      )}
      {can.request && !attempt && payment ? (
        <form onSubmit={submit} className="grid gap-3">
          <h4>Solicitar devolución</h4>
          {refundable.length > 1 && (
            <label className="grid gap-1">
              Pago
              <select
                className="min-h-11 rounded border p-2"
                value={payment.paymentId}
                onChange={(event) => {
                  const next = refundable.find(
                    (item) => item.paymentId === event.target.value,
                  );
                  setPaymentId(event.target.value);
                  setAmount(next?.refundableRemaining ?? '');
                }}
              >
                {refundable.map((item) => (
                  <option key={item.paymentId} value={item.paymentId}>
                    Pago de {item.captured} {item.currency}
                  </option>
                ))}
              </select>
            </label>
          )}
          <p aria-live="polite">
            Máximo reembolsable: {payment.refundableRemaining}{' '}
            {payment.currency}
          </p>
          <label className="grid gap-1">
            Importe a devolver
            <input
              className="min-h-11 rounded border p-2"
              inputMode="decimal"
              value={amount}
              onChange={(event) => setAmount(event.target.value)}
            />
          </label>
          <label className="grid gap-1">
            Motivo
            <textarea
              className="min-h-20 rounded border p-2"
              maxLength={240}
              value={reason}
              onChange={(event) => setReason(event.target.value)}
            />
          </label>
          <button
            type="submit"
            className="min-h-11 justify-self-start rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
            disabled={blocked || !valid}
          >
            Solicitar devolución
          </button>
        </form>
      ) : (
        can.request &&
        !attempt && <p>No hay saldo reembolsable en este pedido.</p>
      )}
    </section>
  );
}
