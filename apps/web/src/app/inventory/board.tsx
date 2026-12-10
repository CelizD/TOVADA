'use client';

import { useCallback, useRef, useState } from 'react';
import type { z } from 'zod';
import type {
  inventoryAdjustments,
  inventoryBalances,
  inventoryExpiryAlerts,
} from '../../lib/inventory-api';
import { useOnline } from '../pos/use-online';

type Balances = z.infer<typeof inventoryBalances>;
type Alerts = z.infer<typeof inventoryExpiryAlerts>;
type Adjustments = z.infer<typeof inventoryAdjustments>;

const messages: Record<string, string> = {
  FORBIDDEN:
    'No tienes permiso para esta acción, o no puedes aprobar tu propia solicitud.',
  NOT_FOUND: 'El registro ya no está disponible. Se actualizó la lista.',
  VALIDATION_FAILED:
    'Revisa los datos: cantidad válida y motivo de al menos 3 caracteres.',
  VERSION_CONFLICT:
    'Otra persona cambió esta solicitud. Se actualizó la lista.',
  INVALID_STATE:
    'La solicitud ya fue resuelta o el saldo no alcanza. Se actualizó la lista.',
};
const wasteLabels = {
  expired: 'Caducado',
  damaged: 'Dañado',
  spoiled: 'Echado a perder',
  preparation_error: 'Error de preparación',
  lost: 'Extraviado',
  other: 'Otro',
} as const;
type Waste = keyof typeof wasteLabels;

export function InventoryBoard({
  tenant,
  branch,
  userId,
  initialBalances,
  initialAlerts,
  initialPending,
  canAdjust,
  canApprove,
}: {
  tenant: string;
  branch: string;
  userId: string;
  initialBalances: Balances;
  initialAlerts: Alerts;
  initialPending: Adjustments | null;
  canAdjust: boolean;
  canApprove: boolean;
}) {
  const online = useOnline();
  const busy = useRef(false);
  const [balances, setBalances] = useState(initialBalances);
  const [alerts, setAlerts] = useState(initialAlerts);
  const [pending, setPending] = useState(initialPending);
  const [stale, setStale] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [form, setForm] = useState({
    balanceId: '',
    kind: 'waste' as 'waste' | 'adjustment',
    qty: '',
    wasteReason: 'expired' as Waste,
    reason: '',
  });
  const [decisionReason, setDecisionReason] = useState<Record<string, string>>(
    {},
  );
  const headers = { 'X-Tenant-Id': tenant, 'X-Branch-Id': branch };

  const load = useCallback(
    async <T,>(path: string): Promise<T> => {
      const response = await fetch(path, {
        headers: { 'X-Tenant-Id': tenant, 'X-Branch-Id': branch },
        cache: 'no-store',
      });
      if (!response.ok) throw new Error('unavailable');
      return ((await response.json()) as { data: T }).data;
    },
    [tenant, branch],
  );

  const refresh = useCallback(async () => {
    try {
      const [b, a, p] = await Promise.all([
        load<Balances>('/api/v1/inventory/balances?limit=100'),
        load<Alerts>('/api/v1/inventory/expiry-alerts'),
        canApprove || canAdjust
          ? load<Adjustments>(
              '/api/v1/inventory/adjustments?status=pending&limit=50',
            )
          : Promise.resolve(null),
      ]);
      setBalances(b);
      setAlerts(a);
      setPending(p);
      setStale(false);
    } catch {
      // Keep the last data on screen and say it may be outdated.
      setStale(true);
    }
  }, [load, canApprove, canAdjust]);

  async function send(path: string, body: unknown, done: string) {
    if (busy.current || !navigator.onLine) return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      const response = await fetch(path, {
        method: 'POST',
        headers: {
          ...headers,
          'Content-Type': 'application/json',
          'Idempotency-Key': crypto.randomUUID(),
        },
        body: JSON.stringify(body),
      });
      if (response.ok) {
        const result = (await response.json()) as {
          data?: { status?: string };
        };
        setNotice(
          result.data?.status === 'pending'
            ? 'Solicitud registrada. Queda pendiente de aprobación.'
            : done,
        );
        setForm({ ...form, qty: '', reason: '' });
      } else {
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
      }
      await refresh();
    } catch {
      setError('Sin respuesta. Verifica el estado antes de repetir.');
    } finally {
      busy.current = false;
    }
  }

  const lowStock = (min: string | null, available: string) =>
    min !== null && Number(available) < Number(min);
  const canSubmit =
    online &&
    form.balanceId !== '' &&
    /^\d+(\.\d{1,6})?$/.test(form.qty.trim()) &&
    form.reason.trim().length >= 3;

  return (
    <section aria-labelledby="inv-title" className="space-y-6">
      <h2 id="inv-title">Existencias de la sucursal</h2>
      <p role="status">
        {stale || !online
          ? 'Sin conexión con el servidor. Los datos pueden estar desactualizados.'
          : 'Datos al día.'}{' '}
        <button
          type="button"
          className="min-h-11"
          disabled={!online}
          onClick={() => void refresh()}
        >
          Actualizar
        </button>
      </p>
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}

      <section aria-labelledby="inv-alerts" className="space-y-2">
        <h3 id="inv-alerts">
          Alertas de caducidad (próximos {alerts.alertDays} días)
        </h3>
        {alerts.alerts.length === 0 ? (
          <p>No hay lotes caducados ni por caducar.</p>
        ) : (
          <ul className="space-y-1">
            {alerts.alerts.map((a) => (
              <li key={a.balanceId}>
                {a.level === 'expired' ? '⚠ Caducado' : 'Por caducar'}: {a.sku}{' '}
                lote {a.lotCode} · {a.expiryDate} (
                {a.daysLeft < 0 ? `hace ${-a.daysLeft} d` : `${a.daysLeft} d`})
                · {a.qty} en existencia
              </li>
            ))}
          </ul>
        )}
      </section>

      <section aria-labelledby="inv-balances" className="space-y-2">
        <h3 id="inv-balances">Saldos</h3>
        {balances.balances.length === 0 ? (
          <p>Aún no hay existencias registradas.</p>
        ) : (
          <table>
            <caption className="sr-only">Saldos por artículo y lote</caption>
            <thead>
              <tr>
                <th scope="col">Artículo</th>
                <th scope="col">Lote</th>
                <th scope="col">Caducidad</th>
                <th scope="col">Existencia</th>
                <th scope="col">Reservado</th>
                <th scope="col">Disponible</th>
                <th scope="col">Aviso</th>
              </tr>
            </thead>
            <tbody>
              {balances.balances.map((b) => (
                <tr key={b.id}>
                  <th scope="row">
                    {b.name} ({b.sku})
                  </th>
                  <td>{b.lotCode ?? '—'}</td>
                  <td>{b.expiryDate ?? '—'}</td>
                  <td>
                    {b.qty} {b.unit}
                  </td>
                  <td>{b.reserved}</td>
                  <td>{b.available}</td>
                  <td>
                    {b.expired
                      ? 'Caducado'
                      : b.lotStatus && b.lotStatus !== 'active'
                        ? b.lotStatus === 'recalled'
                          ? 'Retirado'
                          : 'En cuarentena'
                        : lowStock(b.min, b.available)
                          ? 'Bajo mínimo'
                          : ''}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {balances.next && <p>Hay más saldos; se muestran los primeros 100.</p>}
      </section>

      {canAdjust && (
        <section aria-labelledby="inv-request" className="space-y-2">
          <h3 id="inv-request">Registrar merma o ajuste</h3>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              if (!canSubmit) return;
              const qty = form.qty.trim();
              void send(
                '/api/v1/inventory/adjustments',
                {
                  balanceId: form.balanceId,
                  kind: form.kind,
                  qty,
                  wasteReason: form.kind === 'waste' ? form.wasteReason : null,
                  reason: form.reason.trim(),
                },
                'Registrado y aplicado.',
              );
            }}
          >
            <label>
              Saldo
              <select
                className="ml-2"
                value={form.balanceId}
                onChange={(e) =>
                  setForm({ ...form, balanceId: e.target.value })
                }
              >
                <option value="">Selecciona un saldo</option>
                {balances.balances.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name}
                    {b.lotCode ? ` · lote ${b.lotCode}` : ''} ({b.qty} {b.unit})
                  </option>
                ))}
              </select>
            </label>
            <label>
              Tipo
              <select
                className="ml-2"
                value={form.kind}
                onChange={(e) =>
                  setForm({
                    ...form,
                    kind: e.target.value as 'waste' | 'adjustment',
                  })
                }
              >
                <option value="waste">Merma (baja)</option>
                <option value="adjustment">Ajuste (+/−)</option>
              </select>
            </label>
            {form.kind === 'waste' && (
              <label>
                Causa
                <select
                  className="ml-2"
                  value={form.wasteReason}
                  onChange={(e) =>
                    setForm({ ...form, wasteReason: e.target.value as Waste })
                  }
                >
                  {Object.entries(wasteLabels).map(([k, v]) => (
                    <option key={k} value={k}>
                      {v}
                    </option>
                  ))}
                </select>
              </label>
            )}
            <label>
              {form.kind === 'waste'
                ? 'Cantidad perdida'
                : 'Cantidad (negativa para restar)'}
              <input
                className="ml-2"
                inputMode="decimal"
                value={form.qty}
                onChange={(e) => setForm({ ...form, qty: e.target.value })}
              />
            </label>
            <label>
              Motivo
              <input
                className="ml-2"
                value={form.reason}
                onChange={(e) => setForm({ ...form, reason: e.target.value })}
              />
            </label>
            <button type="submit" className="min-h-11" disabled={!canSubmit}>
              Enviar solicitud
            </button>
            {!online && <p>Sin conexión: no se pueden enviar solicitudes.</p>}
          </form>
        </section>
      )}

      {pending && (canApprove || canAdjust) && (
        <section aria-labelledby="inv-pending" className="space-y-2">
          <h3 id="inv-pending">Solicitudes pendientes de aprobación</h3>
          {pending.adjustments.length === 0 ? (
            <p>No hay solicitudes pendientes.</p>
          ) : (
            <ul className="space-y-3">
              {pending.adjustments.map((a) => {
                const own = a.requestedBy === userId;
                const why = (decisionReason[a.id] ?? '').trim();
                return (
                  <li key={a.id} className="space-y-2 rounded border p-3">
                    <p>
                      <strong>#{a.seq}</strong> ·{' '}
                      {a.kind === 'waste' ? 'Merma' : 'Ajuste'} · {a.sku}
                      {a.lotCode ? ` lote ${a.lotCode}` : ''} · {a.qtyDelta}
                      {a.wasteReason ? ` · ${wasteLabels[a.wasteReason]}` : ''}
                    </p>
                    <p>Motivo: {a.reason}</p>
                    <p>
                      Valor estimado:{' '}
                      {a.estimatedValue === null
                        ? 'sin costo conocido'
                        : a.estimatedValue}
                      {own && ' · Solicitud tuya'}
                    </p>
                    {canApprove && (
                      <div className="flex flex-wrap items-end gap-2">
                        <label>
                          Motivo de la decisión
                          <input
                            className="ml-2"
                            value={decisionReason[a.id] ?? ''}
                            onChange={(e) =>
                              setDecisionReason({
                                ...decisionReason,
                                [a.id]: e.target.value,
                              })
                            }
                          />
                        </label>
                        {own && <p>No puedes decidir tu propia solicitud.</p>}
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={!online || own}
                          onClick={() =>
                            void send(
                              `/api/v1/inventory/adjustments/${a.id}/decision`,
                              {
                                decision: 'approve',
                                expectedVersion: a.version,
                                reason: why || null,
                              },
                              `Aprobada la solicitud #${a.seq}.`,
                            )
                          }
                        >
                          Aprobar #{a.seq}
                        </button>
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={!online || own || why.length < 3}
                          onClick={() =>
                            void send(
                              `/api/v1/inventory/adjustments/${a.id}/decision`,
                              {
                                decision: 'reject',
                                expectedVersion: a.version,
                                reason: why,
                              },
                              `Rechazada la solicitud #${a.seq}.`,
                            )
                          }
                        >
                          Rechazar #{a.seq}
                        </button>
                      </div>
                    )}
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      )}
    </section>
  );
}
