'use client';

import { useRouter } from 'next/navigation';
import { useRef, useState, type FormEvent } from 'react';
import type {
  CashReconciliation,
  CloseReasonPolicies,
} from '../../lib/cash-reconciliation';
import { useOnline } from './use-online';

const messages: Record<string, string> = {
  FORBIDDEN: 'No tienes permiso para cambiar el umbral de motivo.',
  VALIDATION_FAILED:
    'Indica un monto válido (cero o mayor, hasta 2 decimales).',
  INVALID_STATE:
    'Otro cambio se registró al mismo tiempo. Actualiza e inténtalo de nuevo.',
};

export function CashControlPanel({
  tenant,
  branch,
  policies,
  reconciliation,
  canSetPolicy,
}: {
  tenant: string;
  branch: string;
  policies: CloseReasonPolicies | null;
  reconciliation: CashReconciliation | null;
  canSetPolicy: boolean;
}) {
  const router = useRouter();
  const online = useOnline();
  const busy = useRef(false);
  const [currency, setCurrency] = useState<'MXN' | 'USD'>('MXN');
  const [amount, setAmount] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [pending, setPending] = useState(false);
  const mismatches = reconciliation?.filter((row) => !row.reconciled) ?? [];

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy.current || !navigator.onLine) return;
    const typed = amount.trim();
    if (!/^[0-9]{1,14}(?:\.[0-9]{1,2})?$/.test(typed)) {
      setError(messages.VALIDATION_FAILED ?? '');
      return;
    }
    busy.current = true;
    setPending(true);
    setError('');
    setNotice('');
    try {
      // Setting the same value again records nothing, so a retry is safe without a key.
      const response = await fetch('/api/v1/cash-close-policies', {
        method: 'PUT',
        headers: {
          'Content-Type': 'application/json',
          'X-Tenant-Id': tenant,
          'X-Branch-Id': branch,
        },
        body: JSON.stringify({ currency, reasonRequiredAbove: typed }),
      });
      if (response.ok) {
        setNotice('Listo: umbral actualizado.');
        setAmount('');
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
        setError(
          messages[String(code)] ??
            'No se pudo completar la operación. Inténtalo de nuevo.',
        );
      } else {
        setError('No se pudo verificar la operación. Reintenta.');
      }
    } catch {
      setError('Respuesta no confirmada. Reintenta con el mismo valor.');
    } finally {
      busy.current = false;
      setPending(false);
    }
  }

  return (
    <section
      className="space-y-3 rounded border p-4"
      aria-labelledby="cash-control-title"
    >
      <h3 id="cash-control-title">Control de caja</h3>
      <div aria-live="polite">
        {notice && <p role="status">{notice}</p>}
        {error && <p role="alert">{error}</p>}
      </div>
      {policies && (
        <div>
          <h4>Umbral de motivo del cierre</h4>
          {policies.length === 0 ? (
            <p>
              Sin umbral: toda diferencia distinta de cero exige un motivo al
              cerrar.
            </p>
          ) : (
            <ul>
              {policies.map((item) => (
                <li key={item.currency}>
                  {item.currency}: motivo obligatorio si la diferencia supera{' '}
                  {item.reasonRequiredAbove}
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
      {canSetPolicy && (
        <form className="grid gap-2" onSubmit={(event) => void submit(event)}>
          <label className="grid gap-1">
            Moneda
            <select
              className="min-h-11 rounded border p-2"
              value={currency}
              onChange={(event) =>
                setCurrency(event.target.value === 'USD' ? 'USD' : 'MXN')
              }
            >
              <option value="MXN">MXN</option>
              <option value="USD">USD</option>
            </select>
          </label>
          <label className="grid gap-1">
            Motivo obligatorio si la diferencia supera
            <input
              className="min-h-11 rounded border p-2"
              inputMode="decimal"
              autoComplete="off"
              value={amount}
              onChange={(event) => setAmount(event.target.value)}
            />
          </label>
          <button
            type="submit"
            className="min-h-11 rounded bg-primary p-2 text-primary-foreground disabled:opacity-50"
            disabled={!online || pending}
          >
            Guardar umbral
          </button>
        </form>
      )}
      {reconciliation && (
        <div>
          <h4>Conciliación con el libro (cuenta 1100)</h4>
          {reconciliation.length === 0 ? (
            <p>Aún no hay turnos con asientos para conciliar.</p>
          ) : (
            <>
              <p role={mismatches.length > 0 ? 'alert' : 'status'}>
                {mismatches.length > 0
                  ? mismatches.length + ' discrepancia(s) por investigar.'
                  : 'Todos los turnos concilian con el libro.'}
              </p>
              <table className="w-full text-left">
                <caption className="sr-only">
                  Subcuenta de caja contra libro por turno y moneda
                </caption>
                <thead>
                  <tr>
                    <th scope="col">Fecha</th>
                    <th scope="col">Moneda</th>
                    <th scope="col">Estado</th>
                    <th scope="col">Subcuenta</th>
                    <th scope="col">Libro</th>
                    <th scope="col">Diferencia</th>
                  </tr>
                </thead>
                <tbody>
                  {reconciliation.map((row) => (
                    <tr key={row.sessionId + row.currency}>
                      <td>{row.businessDate}</td>
                      <td>{row.currency}</td>
                      <td>{row.status === 'open' ? 'Abierto' : 'Cerrado'}</td>
                      <td>{row.subledger}</td>
                      <td>{row.ledger}</td>
                      <td>
                        {row.difference}
                        {row.reconciled ? '' : ' · revisar'}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </>
          )}
        </div>
      )}
    </section>
  );
}
