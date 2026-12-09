'use client';

import { useRouter } from 'next/navigation';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { z } from 'zod';
import {
  normalizeAmount,
  previewDifference,
  shiftMessage,
} from '../../lib/cash-shift-ui';
import type { ShiftOverview } from '../../lib/cash-session';
import { useOnline } from './use-online';

const attemptSchema = z.object({
  key: z.uuid(),
  url: z
    .string()
    .regex(/^\/api\/v1\/cash-sessions(?:\/[0-9a-f-]{36}\/close)?$/),
  body: z.record(z.string(), z.unknown()),
  summary: z.string().max(120),
});
type Attempt = z.infer<typeof attemptSchema>;
const closureResult = z.object({
  data: z.object({
    closures: z
      .object({
        currency: z.enum(['MXN', 'USD']),
        expected: z.string(),
        counted: z.string(),
        difference: z.string(),
      })
      .array(),
  }),
});
const rejected = [400, 401, 403, 404, 409, 413, 415, 422];
const currencies = ['MXN', 'USD'] as const;

export function CashShiftPanel({
  tenant,
  branch,
  overview,
  storageKey,
}: {
  tenant: string;
  branch: string;
  overview: ShiftOverview;
  storageKey: string;
}) {
  const router = useRouter();
  const online = useOnline();
  const busy = useRef(false);
  const [ready, setReady] = useState(false);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [result, setResult] = useState<string[]>([]);
  const [pending, setPending] = useState(false);
  const [fund, setFund] = useState<Record<string, string>>({});
  const [counted, setCounted] = useState<Record<string, string>>({});
  const [reasons, setReasons] = useState<Record<string, string>>({});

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
    setResult([]);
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
        const parsed = closureResult.safeParse(
          await response.json().catch(() => null),
        );
        if (parsed.success)
          setResult(
            parsed.data.data.closures.map(
              (item) =>
                `${item.currency}: esperado ${item.expected}, contado ${item.counted}, diferencia ${item.difference}`,
            ),
          );
        setFund({});
        setCounted({});
        setReasons({});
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
        setError(shiftMessage(code));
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

  function open(event: FormEvent<HTMLFormElement>, registerId: string) {
    event.preventDefault();
    setError('');
    const amounts: Record<string, string> = {};
    for (const currency of currencies) {
      const typed = (fund[registerId + ':' + currency] ?? '').trim();
      if (typed === '') continue;
      const value = normalizeAmount(typed);
      if (value === null) {
        setError(
          'Revisa el fondo inicial: usa un importe con hasta dos decimales.',
        );
        return;
      }
      amounts[currency] = value;
    }
    if (Object.keys(amounts).length === 0) {
      setError('Indica el fondo inicial de al menos una moneda.');
      return;
    }
    begin(
      '/api/v1/cash-sessions',
      { registerId, openingAmounts: amounts },
      'turno abierto',
    );
  }

  function close(
    event: FormEvent<HTMLFormElement>,
    session: NonNullable<ShiftOverview['registers'][number]['session']>,
  ) {
    event.preventDefault();
    setError('');
    const counts: Record<string, unknown>[] = [];
    for (const balance of session.balances) {
      const field = session.sessionId + ':' + balance.currency;
      const value = normalizeAmount(counted[field] ?? '');
      const diff = previewDifference(
        balance.currency,
        counted[field] ?? '',
        balance.available,
      );
      if (value === null || diff === null) {
        setError(
          'Indica el efectivo contado de cada moneda con hasta dos decimales.',
        );
        return;
      }
      const reason = (reasons[field] ?? '').trim();
      if (diff.minor !== 0n && reason.length < 3) {
        setError('Explica el motivo de cada diferencia (mínimo 3 caracteres).');
        return;
      }
      counts.push({
        currency: balance.currency,
        counted: value,
        ...(diff.minor !== 0n ? { reason } : {}),
      });
    }
    begin(
      '/api/v1/cash-sessions/' + session.sessionId + '/close',
      { expectedVersion: session.version, counts },
      'turno cerrado',
    );
  }

  const blocked = !ready || !online || pending;
  return (
    <section
      className="space-y-3 rounded border p-4"
      aria-labelledby="shift-title"
    >
      <h2 id="shift-title">Turno de caja</h2>
      {!online && (
        <p role="status">
          Sin conexión. No se pueden abrir ni cerrar turnos (el cierre
          definitivo requiere el servidor).
        </p>
      )}
      <div aria-live="polite">
        {notice && <p role="status">{notice}</p>}
        {result.length > 0 && (
          <ul>
            {result.map((line) => (
              <li key={line}>{line}</li>
            ))}
          </ul>
        )}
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
      {overview.registers.length === 0 ? (
        <p>Esta sucursal no tiene cajas activas.</p>
      ) : (
        <ul className="space-y-3">
          {overview.registers.map((register) => {
            const session = register.session;
            return (
              <li
                key={register.registerId}
                className="grid gap-2 rounded border p-3"
              >
                <h3>
                  Caja {register.code} · {session ? 'abierta' : 'cerrada'}
                </h3>
                {session === null &&
                  (overview.canOpen ? (
                    <form
                      className="grid gap-2"
                      onSubmit={(event) => open(event, register.registerId)}
                    >
                      {currencies.map((currency) => (
                        <label key={currency} className="grid gap-1">
                          Fondo inicial {currency}
                          <input
                            className="min-h-11 rounded border p-2"
                            inputMode="decimal"
                            autoComplete="off"
                            value={
                              fund[register.registerId + ':' + currency] ?? ''
                            }
                            onChange={(event) =>
                              setFund({
                                ...fund,
                                [register.registerId + ':' + currency]:
                                  event.target.value,
                              })
                            }
                            aria-invalid={
                              (fund[register.registerId + ':' + currency] ??
                                '') !== '' &&
                              normalizeAmount(
                                fund[register.registerId + ':' + currency] ??
                                  '',
                              ) === null
                            }
                          />
                        </label>
                      ))}
                      <p>
                        Indica al menos una moneda; un campo vacío no se abre.
                      </p>
                      <button
                        type="submit"
                        className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
                        disabled={blocked || attempt !== null}
                      >
                        Abrir turno
                      </button>
                    </form>
                  ) : (
                    <p>No tienes permiso para abrir turnos en esta sucursal.</p>
                  ))}
                {session !== null &&
                  (overview.canClose ? (
                    <form
                      className="grid gap-3"
                      onSubmit={(event) => close(event, session)}
                    >
                      {session.balances.map((balance) => {
                        const field =
                          session.sessionId + ':' + balance.currency;
                        const diff = previewDifference(
                          balance.currency,
                          counted[field] ?? '',
                          balance.available,
                        );
                        return (
                          <div key={balance.currency} className="grid gap-2">
                            <p>
                              {balance.currency}: fondo {balance.opening} ·
                              efectivo disponible según el sistema{' '}
                              {balance.available}
                            </p>
                            <label className="grid gap-1">
                              Efectivo contado {balance.currency}
                              <input
                                className="min-h-11 rounded border p-2"
                                inputMode="decimal"
                                autoComplete="off"
                                value={counted[field] ?? ''}
                                onChange={(event) =>
                                  setCounted({
                                    ...counted,
                                    [field]: event.target.value,
                                  })
                                }
                              />
                            </label>
                            {diff !== null && (
                              <p role="status">
                                Diferencia {balance.currency}: {diff.text}
                              </p>
                            )}
                            {diff !== null && diff.minor !== 0n && (
                              <label className="grid gap-1">
                                Motivo de la diferencia {balance.currency}
                                <input
                                  className="min-h-11 rounded border p-2"
                                  maxLength={240}
                                  value={reasons[field] ?? ''}
                                  onChange={(event) =>
                                    setReasons({
                                      ...reasons,
                                      [field]: event.target.value,
                                    })
                                  }
                                />
                              </label>
                            )}
                          </div>
                        );
                      })}
                      <button
                        type="submit"
                        className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
                        disabled={blocked || attempt !== null}
                      >
                        Cerrar turno
                      </button>
                    </form>
                  ) : (
                    <p>
                      Efectivo disponible:{' '}
                      {session.balances
                        .map((item) => item.available + ' ' + item.currency)
                        .join(' · ')}
                      . No tienes permiso para cerrar el turno.
                    </p>
                  ))}
              </li>
            );
          })}
        </ul>
      )}
    </section>
  );
}
