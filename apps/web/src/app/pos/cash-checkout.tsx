'use client';

import { formatMoney, parseMoney, type Currency } from '@tavora/domain';
import { useRouter } from 'next/navigation';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { z } from 'zod';
import { cashPaymentCommand } from '../../lib/order-payment';
import { useOnline } from './use-online';

const attemptSchema = z.object({
  key: z.uuid(),
  command: cashPaymentCommand,
});
type Attempt = z.infer<typeof attemptSchema>;
const receiptSchema = z.object({
  data: z.object({
    paymentId: z.uuid(),
    orderId: z.uuid(),
    sessionId: z.uuid(),
    currency: z.enum(['MXN', 'USD']),
    applied: z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/),
    change: z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/),
    remaining: z.string().regex(/^[0-9]{1,14}\.[0-9]{2}$/),
    status: z.literal('captured'),
  }),
});
type Receipt = z.infer<typeof receiptSchema>['data'];

export function CashCheckout({
  tenant,
  branch,
  orderId,
  version,
  currency,
  outstanding,
  sessions,
  storageKey,
}: {
  tenant: string;
  branch: string;
  orderId: string;
  version: number;
  currency: Currency;
  outstanding: string;
  sessions: { id: string; code: string }[];
  storageKey: string;
}) {
  const router = useRouter();
  const online = useOnline();
  const [ready, setReady] = useState(false);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [receipt, setReceipt] = useState<Receipt | null>(null);
  const [error, setError] = useState('');
  const [pending, setPending] = useState(false);
  const busy = useRef(false);
  const [cashSession, setCashSession] = useState(sessions[0]?.id ?? '');
  const selected = sessions.find((session) => session.id === cashSession);
  const selectedSession = selected?.id ?? sessions[0]?.id ?? '';
  const [amount, setAmount] = useState(outstanding);
  const [received, setReceived] = useState(outstanding);
  let remaining = outstanding;
  if (
    receipt &&
    parseMoney(currency, receipt.remaining).minor <
      parseMoney(currency, outstanding).minor
  )
    remaining = receipt.remaining;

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
      setError('No se pudo recuperar el cobro pendiente de esta pestaña.');
    }
  }, [storageKey]);

  let change: string | null = null;
  try {
    const applied = parseMoney(currency, amount).minor;
    const tender = parseMoney(currency, received).minor;
    if (
      applied > 0n &&
      applied <= parseMoney(currency, remaining).minor &&
      tender >= applied
    )
      change = formatMoney({ currency, minor: tender - applied });
  } catch {
    // Invalid amounts are not submitted.
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!ready || !navigator.onLine || busy.current) return;
    const retry = attempt !== null;
    const command = cashPaymentCommand.safeParse({
      method: 'cash',
      currency,
      cashSessionId: selectedSession,
      amount,
      received,
      expectedVersion: version,
    });
    if (!attempt && (!command.success || change === null)) return;
    const current =
      attempt ??
      (command.success
        ? { key: crypto.randomUUID(), command: command.data }
        : null);
    if (!current) return;
    try {
      sessionStorage.setItem(storageKey, JSON.stringify(current));
    } catch {
      setError('No se pudo guardar la clave de recuperación. Cobro bloqueado.');
      return;
    }
    busy.current = true;
    setPending(true);
    setAttempt(current);
    setError('');
    try {
      const response = await fetch('/api/v1/orders/' + orderId + '/payments', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Tenant-Id': tenant,
          'X-Branch-Id': branch,
          'Idempotency-Key': current.key,
        },
        body: JSON.stringify(current.command),
      });
      if (response.status === 201) {
        const parsed = receiptSchema.safeParse(await response.json());
        if (
          !parsed.success ||
          parsed.data.data.orderId !== orderId ||
          parsed.data.data.currency !== current.command.currency ||
          parsed.data.data.sessionId !== current.command.cashSessionId
        )
          throw new Error('Invalid receipt');
        sessionStorage.removeItem(storageKey);
        setAttempt(null);
        setReceipt(parsed.data.data);
        setAmount(parsed.data.data.remaining);
        setReceived(parsed.data.data.remaining);
        router.refresh();
      } else if (
        !retry &&
        [400, 401, 403, 404, 409, 413, 415, 422].includes(response.status)
      ) {
        sessionStorage.removeItem(storageKey);
        setAttempt(null);
        setError('Cobro rechazado. Consulta el saldo y la caja vigentes.');
        router.refresh();
      } else {
        setError(
          'No se pudo verificar el cobro. Reintenta la misma operación.',
        );
      }
    } catch {
      setError('Respuesta no confirmada. Reintenta sin generar otro cobro.');
    } finally {
      busy.current = false;
      setPending(false);
    }
  }

  const disabled =
    !ready || !online || pending || (!attempt && change === null);
  return (
    <section className="space-y-3 rounded border p-4">
      <h3>Cobro en efectivo</h3>
      <p aria-live="polite">
        Saldo pendiente: {remaining} {currency}
      </p>
      {receipt && (
        <div role="status">
          <p>
            Cobro registrado: {receipt.applied} {currency}
          </p>
          <p>
            Cambio: {receipt.change} {currency}
          </p>
        </div>
      )}
      {!online && (
        <p role="status">Sin conexión. No se pueden registrar cobros.</p>
      )}
      {error && <p role="alert">{error}</p>}
      {attempt || (remaining !== '0.00' && sessions.length > 0) ? (
        <form onSubmit={submit} className="grid gap-3">
          {attempt ? (
            <p>
              Operación pendiente de confirmar: {attempt.command.amount}{' '}
              {attempt.command.currency}.
            </p>
          ) : (
            <>
              <label className="grid gap-1">
                Caja abierta
                <select
                  className="min-h-11 rounded border p-2"
                  value={selectedSession}
                  onChange={(event) => setCashSession(event.target.value)}
                >
                  {sessions.map((session) => (
                    <option key={session.id} value={session.id}>
                      {session.code}
                    </option>
                  ))}
                </select>
              </label>
              <label className="grid gap-1">
                Importe a cobrar
                <input
                  className="min-h-11 rounded border p-2"
                  inputMode="decimal"
                  value={amount}
                  onChange={(event) => setAmount(event.target.value)}
                />
              </label>
              <label className="grid gap-1">
                Efectivo recibido
                <input
                  className="min-h-11 rounded border p-2"
                  inputMode="decimal"
                  value={received}
                  onChange={(event) => setReceived(event.target.value)}
                />
              </label>
              {change !== null && (
                <p>
                  Cambio previsto: {change} {currency}
                </p>
              )}
            </>
          )}
          <button
            type="submit"
            className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
            disabled={disabled}
          >
            {pending
              ? 'Verificando…'
              : attempt
                ? 'Reintentar cobro'
                : 'Registrar cobro'}
          </button>
        </form>
      ) : remaining === '0.00' ? (
        <p>Pedido pagado.</p>
      ) : (
        <p>No hay una caja abierta para esta moneda.</p>
      )}
    </section>
  );
}
