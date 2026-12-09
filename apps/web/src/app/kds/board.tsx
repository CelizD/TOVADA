'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import type { KdsListing, KdsTicket } from '../../lib/kds-api';
import { useOnline } from '../pos/use-online';

const messages: Record<string, string> = {
  FORBIDDEN: 'No tienes permiso para esta acción en esta estación.',
  NOT_FOUND: 'El ticket ya no está disponible. Se actualizó la cola.',
  VALIDATION_FAILED: 'Revisa el motivo: indica al menos 3 caracteres.',
  VERSION_CONFLICT:
    'Otra persona cambió este ticket. Se actualizó la cola; inténtalo de nuevo.',
  INVALID_STATE: 'El ticket ya cambió de estado. Se actualizó la cola.',
};
const columns = [
  { status: 'new', title: 'Nuevos' },
  { status: 'accepted', title: 'Aceptados' },
  { status: 'in_progress', title: 'En preparación' },
  { status: 'ready', title: 'Listos' },
] as const;
const next: Record<string, { target: string; label: string } | undefined> = {
  new: { target: 'accepted', label: 'Aceptar' },
  accepted: { target: 'in_progress', label: 'Iniciar' },
  in_progress: { target: 'ready', label: 'Terminar' },
  ready: { target: 'delivered', label: 'Entregar' },
};
const orderLabel = {
  none: 'sin cocina',
  new: 'pendiente',
  in_progress: 'en preparación',
  ready: 'completo y listo',
  delivered: 'entregado',
} as const;
const pollMs = 4000;

function minutes(seconds: number) {
  return `${Math.floor(seconds / 60)} min`;
}

export function KdsBoard({
  tenant,
  branch,
  initial,
  canOperate,
  canRecover,
}: {
  tenant: string;
  branch: string;
  initial: KdsListing;
  canOperate: boolean;
  canRecover: boolean;
}) {
  const online = useOnline();
  const busy = useRef(false);
  const [listing, setListing] = useState(initial);
  const [fetchedAt, setFetchedAt] = useState(() => Date.now());
  const [now, setNow] = useState(() => Date.now());
  const [connected, setConnected] = useState(true);
  const [station, setStation] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [reason, setReason] = useState<Record<string, string>>({});
  const headers = {
    'X-Tenant-Id': tenant,
    'X-Branch-Id': branch,
  };

  const refresh = useCallback(async () => {
    try {
      const response = await fetch('/api/v1/kds/tickets?limit=100', {
        headers: { 'X-Tenant-Id': tenant, 'X-Branch-Id': branch },
        cache: 'no-store',
      });
      if (!response.ok) throw new Error('unavailable');
      const body = (await response.json()) as { data: KdsListing };
      setListing(body.data);
      setFetchedAt(Date.now());
      setConnected(true);
    } catch {
      // Keep the last queue on screen: an outage must never look like an empty kitchen.
      setConnected(false);
    }
  }, [tenant, branch]);

  useEffect(() => {
    const poll = setInterval(() => void refresh(), pollMs);
    const clock = setInterval(() => setNow(Date.now()), 1000);
    return () => {
      clearInterval(poll);
      clearInterval(clock);
    };
  }, [refresh]);

  async function act(
    ticket: KdsTicket,
    target: string,
    why: string | null,
    done: string,
  ) {
    if (busy.current || !navigator.onLine) return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      const response = await fetch(
        `/api/v1/kds/tickets/${ticket.id}/transition`,
        {
          method: 'POST',
          headers: {
            ...headers,
            'Content-Type': 'application/json',
            'Idempotency-Key': crypto.randomUUID(),
          },
          body: JSON.stringify({
            expectedVersion: ticket.version,
            target,
            reason: why,
          }),
        },
      );
      if (response.ok) setNotice(done);
      else {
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

  const stations = [
    ...new Map(listing.items.map((t) => [t.stationId, t.stationName])),
  ];
  const visible = listing.items.filter(
    (t) => station === '' || t.stationId === station,
  );
  const drift = Math.max(0, Math.floor((now - fetchedAt) / 1000));
  const updated = new Date(fetchedAt).toLocaleTimeString('es-MX');

  return (
    <section aria-labelledby="kds-title" className="space-y-4">
      <h2 id="kds-title">Cola de preparación</h2>
      <p role="status">
        {connected && online
          ? `Última actualización: ${updated}`
          : `Sin conexión con la cocina. Última actualización: ${updated}. Los tiempos pueden estar atrasados.`}
      </p>
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      {stations.length > 1 && (
        <label>
          Estación
          <select
            className="ml-2"
            value={station}
            onChange={(e) => setStation(e.target.value)}
          >
            <option value="">Todas</option>
            {stations.map(([id, name]) => (
              <option key={id} value={id}>
                {name}
              </option>
            ))}
          </select>
        </label>
      )}
      {visible.length === 0 && connected && online ? (
        <p>No hay tickets pendientes.</p>
      ) : visible.length === 0 ? (
        <p>No se puede confirmar si hay tickets: la conexión está caída.</p>
      ) : null}
      <div className="grid gap-4 lg:grid-cols-4">
        {columns.map((column) => (
          <div key={column.status} className="space-y-3">
            <h3>{column.title}</h3>
            <ul className="space-y-3">
              {visible
                .filter((t) => t.status === column.status)
                .map((t) => {
                  const elapsed = t.elapsedSeconds + drift;
                  const late = elapsed > listing.lateAfterSeconds;
                  const step = next[t.status];
                  return (
                    <li key={t.id} className="space-y-2 rounded border p-3">
                      <p>
                        <strong>{t.folio}</strong> · {t.stationName}
                        {t.priority > 0 && ' · Prioridad alta'}
                      </p>
                      <p>
                        {late ? '⚠ Retraso: ' : 'Tiempo: '}
                        {minutes(elapsed)}
                      </p>
                      <ul>
                        {t.lines.map((l) => (
                          <li key={l.id}>
                            {l.quantity} × {l.name}
                            {l.modifiers.length > 0 &&
                              ` (${l.modifiers.join(', ')})`}
                          </li>
                        ))}
                      </ul>
                      <p>Pedido: {orderLabel[t.orderKitchenStatus]}</p>
                      {canOperate && step && (
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={!online}
                          onClick={() =>
                            void act(
                              t,
                              step.target,
                              null,
                              `Listo: ${step.label.toLowerCase()} ${t.folio}.`,
                            )
                          }
                        >
                          {step.label} {t.folio}
                        </button>
                      )}
                      {canRecover && t.status === 'ready' && (
                        <div className="flex flex-wrap items-end gap-2">
                          <label>
                            Motivo
                            <input
                              className="ml-2"
                              value={reason[t.id] ?? ''}
                              onChange={(e) =>
                                setReason({
                                  ...reason,
                                  [t.id]: e.target.value,
                                })
                              }
                            />
                          </label>
                          <button
                            type="button"
                            className="min-h-11"
                            disabled={
                              !online || (reason[t.id] ?? '').trim().length < 3
                            }
                            onClick={() =>
                              void act(
                                t,
                                'in_progress',
                                (reason[t.id] ?? '').trim(),
                                `Listo: ${t.folio} regresó a preparación.`,
                              )
                            }
                          >
                            Regresar {t.folio} a preparación
                          </button>
                        </div>
                      )}
                    </li>
                  );
                })}
            </ul>
          </div>
        ))}
      </div>
    </section>
  );
}
