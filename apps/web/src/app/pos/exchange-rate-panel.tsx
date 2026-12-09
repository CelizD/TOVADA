'use client';

import { useRouter } from 'next/navigation';
import { useRef, useState, type FormEvent } from 'react';
import type { CurrentRates } from '../../lib/exchange-rate';
import { useOnline } from './use-online';

const messages: Record<string, string> = {
  FORBIDDEN: 'No tienes permiso para registrar tasas de cambio.',
  VALIDATION_FAILED:
    'Revisa la tasa (positiva, hasta 10 decimales), la vigencia (hasta 7 días) y la fuente.',
  INVALID_STATE:
    'Ya existe una tasa registrada para ese instante. Espera un momento e inténtalo de nuevo.',
  IDEMPOTENCY_CONFLICT:
    'Esta operación ya se registró con datos distintos. Actualiza el estado.',
};

export function ExchangeRatePanel({
  tenant,
  branch,
  rates,
  canPost,
}: {
  tenant: string;
  branch: string;
  rates: CurrentRates;
  canPost: boolean;
}) {
  const router = useRouter();
  const online = useOnline();
  const busy = useRef(false);
  const key = useRef<string | null>(null);
  const [rate, setRate] = useState('');
  const [days, setDays] = useState('1');
  const [source, setSource] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [pending, setPending] = useState(false);
  const usd = rates.find((item) => item.currency === 'USD');

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy.current || !navigator.onLine) return;
    const typed = rate.trim();
    if (!/^[0-9]{1,10}(?:\.[0-9]{1,10})?$/.test(typed) || Number(typed) <= 0) {
      setError(messages.VALIDATION_FAILED ?? '');
      return;
    }
    if (source.trim().length < 3) {
      setError(messages.VALIDATION_FAILED ?? '');
      return;
    }
    key.current ??= crypto.randomUUID();
    busy.current = true;
    setPending(true);
    setError('');
    setNotice('');
    const from = new Date();
    const until = new Date(from.getTime() + Number(days) * 24 * 3600 * 1000);
    try {
      const response = await fetch('/api/v1/exchange-rates', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Tenant-Id': tenant,
          'X-Branch-Id': branch,
          'Idempotency-Key': key.current,
        },
        body: JSON.stringify({
          currency: 'USD',
          rate: typed,
          effectiveFrom: from.toISOString(),
          validUntil: until.toISOString(),
          source: source.trim(),
        }),
      });
      if (response.ok) {
        key.current = null;
        setNotice('Listo: tasa USD registrada.');
        setRate('');
        router.refresh();
      } else if (
        [400, 401, 403, 404, 409, 413, 415, 422].includes(response.status)
      ) {
        let code: unknown;
        try {
          code = ((await response.json()) as { code?: unknown }).code;
        } catch {
          code = undefined;
        }
        key.current = null;
        setError(
          messages[String(code)] ??
            'No se pudo completar la operación. Inténtalo de nuevo.',
        );
      } else {
        setError('No se pudo verificar la operación. Reintenta la misma.');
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

  return (
    <section
      className="space-y-3 rounded border p-4"
      aria-labelledby="fx-title"
    >
      <h3 id="fx-title">Tasa de cambio USD</h3>
      <div aria-live="polite">
        {notice && <p role="status">{notice}</p>}
        {error && <p role="alert">{error}</p>}
      </div>
      {usd ? (
        <p>
          Tasa vigente: {usd.rate} MXN por USD · fuente {usd.source} · vence{' '}
          {new Date(usd.validUntil).toLocaleString('es-MX')}
        </p>
      ) : (
        <p>
          Sin tasa vigente. No se pueden abrir turnos con dólares ni registrar
          movimientos en USD hasta que se registre una.
        </p>
      )}
      {canPost && (
        <form className="grid gap-2" onSubmit={(event) => void submit(event)}>
          <label className="grid gap-1">
            Tasa (MXN por 1 USD)
            <input
              className="min-h-11 rounded border p-2"
              inputMode="decimal"
              autoComplete="off"
              value={rate}
              onChange={(event) => setRate(event.target.value)}
            />
          </label>
          <label className="grid gap-1">
            Vigencia
            <select
              className="min-h-11 rounded border p-2"
              value={days}
              onChange={(event) => setDays(event.target.value)}
            >
              {[1, 2, 3, 5, 7].map((value) => (
                <option key={value} value={String(value)}>
                  {value === 1 ? '1 día' : value + ' días'}
                </option>
              ))}
            </select>
          </label>
          <label className="grid gap-1">
            Fuente de la tasa
            <input
              className="min-h-11 rounded border p-2"
              maxLength={80}
              value={source}
              onChange={(event) => setSource(event.target.value)}
            />
          </label>
          <button
            type="submit"
            className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
            disabled={!online || pending}
          >
            Registrar tasa
          </button>
        </form>
      )}
    </section>
  );
}
