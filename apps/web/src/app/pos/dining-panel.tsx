'use client';

import { useRouter } from 'next/navigation';
import { useRef, useState, type FormEvent } from 'react';
import type { DiningFloor, DiningReservation } from '../../lib/dining-api';
import { useOnline } from './use-online';

const messages: Record<string, string> = {
  FORBIDDEN: 'No tienes permiso para esta acción.',
  NOT_FOUND: 'El registro ya no existe. Actualiza la pantalla.',
  VALIDATION_FAILED: 'Revisa los datos: alguno no es válido.',
  VERSION_CONFLICT:
    'Otra persona cambió este registro. Actualiza e inténtalo de nuevo.',
  IDEMPOTENCY_CONFLICT: 'Esta solicitud ya se usó con otros datos.',
  INVALID_STATE:
    'La mesa o la reservación cambió de estado (ocupada, reservada, traslape o fuera de tiempo). Actualiza e inténtalo de nuevo.',
};
const stateLabel = {
  free: 'Libre',
  occupied: 'Ocupada',
  reserved: 'Reservada',
  cleaning: 'En limpieza',
} as const;
const statusLabel: Record<DiningReservation['status'], string> = {
  requested: 'Solicitada',
  confirmed: 'Confirmada',
  seated: 'Sentada',
  completed: 'Completada',
  cancelled: 'Cancelada',
  no_show: 'No se presentó',
};

type Action = {
  key: string;
  method: 'POST' | 'PATCH' | 'PUT';
  url: string;
  body: unknown;
  done: string;
};

function hour(value: string) {
  return new Date(value).toLocaleString('es-MX', {
    dateStyle: 'short',
    timeStyle: 'short',
  });
}

export function DiningPanel({
  tenant,
  branch,
  floor,
  reservations,
  canManage,
  canAssign,
  canWrite,
}: {
  tenant: string;
  branch: string;
  floor: DiningFloor;
  reservations: DiningReservation[] | null;
  canManage: boolean;
  canAssign: boolean;
  canWrite: boolean;
}) {
  const router = useRouter();
  const online = useOnline();
  const busy = useRef(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [retry, setRetry] = useState<Action | null>(null);
  const [party, setParty] = useState<Record<string, string>>({});
  const [target, setTarget] = useState<Record<string, string>>({});
  const [reason, setReason] = useState<Record<string, string>>({});
  const readyTables = floor.tables.filter((t) => t.state === 'free');
  const tableCode = (id: string) =>
    floor.tables.find((t) => t.id === id)?.code ?? '—';

  async function send(action: Action) {
    if (busy.current || !navigator.onLine) return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      const response = await fetch(action.url, {
        method: action.method,
        headers: {
          'Content-Type': 'application/json',
          'Idempotency-Key': action.key,
          'X-Tenant-Id': tenant,
          'X-Branch-Id': branch,
        },
        body: JSON.stringify(action.body),
      });
      if (response.ok) {
        setRetry(null);
        setNotice(action.done);
        router.refresh();
      } else {
        let code: unknown;
        try {
          code = ((await response.json()) as { code?: unknown }).code;
        } catch {
          code = undefined;
        }
        // A definitive answer closes the attempt; a server failure keeps the key for a safe retry.
        if (response.status >= 500) setRetry(action);
        else setRetry(null);
        setError(
          messages[String(code)] ??
            'No se pudo completar la operación. Inténtalo de nuevo.',
        );
      }
    } catch {
      setRetry(action);
      setError('Sin respuesta. Verifica el resultado o reintenta.');
    } finally {
      busy.current = false;
    }
  }

  const run = (
    method: Action['method'],
    url: string,
    body: unknown,
    done: string,
  ) => void send({ key: crypto.randomUUID(), method, url, body, done });
  const base = '/api/v1/dining';

  function createReservation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const start = new Date(String(form.get('start')));
    const minutes = Number(form.get('minutes'));
    if (Number.isNaN(start.getTime()) || !(minutes > 0)) {
      setError(messages.VALIDATION_FAILED ?? '');
      return;
    }
    const phone = String(form.get('phone')).trim();
    const override = String(form.get('override')).trim();
    run(
      'POST',
      base + '/reservations',
      {
        tableId: String(form.get('table')),
        startAt: start.toISOString(),
        endAt: new Date(start.getTime() + minutes * 60_000).toISOString(),
        partySize: Number(form.get('party')),
        contactName: String(form.get('name')).trim(),
        contactPhone: phone === '' ? null : phone,
        overrideReason: override === '' ? null : override,
      },
      'Listo: reservación creada.',
    );
  }

  const disabled = !online;
  return (
    <section aria-labelledby="dining-title" className="space-y-4">
      <h2 id="dining-title">Mesas y reservaciones</h2>
      {!online && (
        <p role="status">Sin conexión: las acciones de mesas se pausan.</p>
      )}
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      {retry && (
        <button
          type="button"
          className="min-h-11"
          disabled={disabled}
          onClick={() => void send(retry)}
        >
          Reintentar con la misma solicitud
        </button>
      )}
      {floor.tables.length === 0 ? (
        <p>
          Aún no hay mesas configuradas
          {canManage ? ': crea un área y sus mesas.' : '.'}
        </p>
      ) : (
        floor.areas.map((area) => (
          <div key={area.id}>
            <h3>{area.name}</h3>
            <ul className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
              {floor.tables
                .filter((t) => t.areaId === area.id)
                .map((t) => (
                  <li key={t.id} className="space-y-2 rounded border p-3">
                    <p>
                      <strong>Mesa {t.code}</strong> · {t.capacity} lugares
                    </p>
                    <p>
                      Estado: <strong>{stateLabel[t.state]}</strong>
                      {t.session && ` · ${t.session.partySize} personas`}
                    </p>
                    {t.nextReservation && (
                      <p>
                        Próxima reservación: {hour(t.nextReservation.startAt)} ·{' '}
                        {t.nextReservation.partySize} personas
                      </p>
                    )}
                    {canAssign && t.state === 'free' && (
                      <div className="flex flex-wrap items-end gap-2">
                        <label>
                          Personas
                          <input
                            type="number"
                            min={1}
                            max={50}
                            className="ml-2 w-20"
                            value={party[t.id] ?? '2'}
                            onChange={(e) =>
                              setParty({ ...party, [t.id]: e.target.value })
                            }
                          />
                        </label>
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={disabled}
                          onClick={() =>
                            run(
                              'POST',
                              base + '/sessions',
                              {
                                tableId: t.id,
                                partySize: Number(party[t.id] ?? '2'),
                                serverId: null,
                              },
                              `Listo: mesa ${t.code} abierta.`,
                            )
                          }
                        >
                          Abrir mesa {t.code}
                        </button>
                      </div>
                    )}
                    {canAssign && t.session && (
                      <div className="flex flex-wrap items-end gap-2">
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={disabled}
                          onClick={() =>
                            run(
                              'POST',
                              `${base}/sessions/${t.session?.id}/close`,
                              { expectedVersion: t.session?.version },
                              `Listo: mesa ${t.code} cerrada; pasa a limpieza.`,
                            )
                          }
                        >
                          Cerrar mesa {t.code}
                        </button>
                        {readyTables.length > 0 && (
                          <>
                            <label>
                              Transferir a
                              <select
                                className="ml-2"
                                value={target[t.id] ?? ''}
                                onChange={(e) =>
                                  setTarget({
                                    ...target,
                                    [t.id]: e.target.value,
                                  })
                                }
                              >
                                <option value="">Elige mesa</option>
                                {readyTables
                                  .filter((o) => o.housekeeping === 'ready')
                                  .map((o) => (
                                    <option key={o.id} value={o.id}>
                                      {o.code}
                                    </option>
                                  ))}
                              </select>
                            </label>
                            <button
                              type="button"
                              className="min-h-11"
                              disabled={disabled || !target[t.id]}
                              onClick={() =>
                                run(
                                  'POST',
                                  `${base}/sessions/${t.session?.id}/transfer`,
                                  {
                                    expectedVersion: t.session?.version,
                                    toTableId: target[t.id],
                                  },
                                  `Listo: mesa ${t.code} transferida.`,
                                )
                              }
                            >
                              Transferir mesa {t.code}
                            </button>
                          </>
                        )}
                      </div>
                    )}
                    {canAssign && t.state === 'cleaning' && (
                      <button
                        type="button"
                        className="min-h-11"
                        disabled={disabled}
                        onClick={() =>
                          run(
                            'POST',
                            `${base}/tables/${t.id}/ready`,
                            { expectedVersion: t.version },
                            `Listo: mesa ${t.code} lista.`,
                          )
                        }
                      >
                        Marcar mesa {t.code} lista
                      </button>
                    )}
                  </li>
                ))}
            </ul>
          </div>
        ))
      )}

      {reservations !== null && (
        <div className="space-y-3">
          <h3>Agenda de reservaciones</h3>
          {reservations.length === 0 ? (
            <p>No hay reservaciones próximas.</p>
          ) : (
            <ul className="space-y-2">
              {reservations.map((r) => {
                const live =
                  r.status === 'requested' || r.status === 'confirmed';
                return (
                  <li key={r.id} className="space-y-2 rounded border p-3">
                    <p>
                      <strong>{r.contactName}</strong> · mesa{' '}
                      {tableCode(r.tableId)} · {r.partySize} personas
                    </p>
                    <p>
                      {hour(r.startAt)} – {hour(r.endAt)} ·{' '}
                      <strong>{statusLabel[r.status]}</strong>
                      {r.overlapAuthorized && ' · traslape autorizado'}
                    </p>
                    {canWrite && live && (
                      <div className="flex flex-wrap items-end gap-2">
                        {r.status === 'requested' && (
                          <button
                            type="button"
                            className="min-h-11"
                            disabled={disabled}
                            onClick={() =>
                              run(
                                'POST',
                                `${base}/reservations/${r.id}/confirm`,
                                { expectedVersion: r.version },
                                'Listo: reservación confirmada.',
                              )
                            }
                          >
                            Confirmar a {r.contactName}
                          </button>
                        )}
                        {r.status === 'confirmed' && (
                          <button
                            type="button"
                            className="min-h-11"
                            disabled={disabled}
                            onClick={() =>
                              run(
                                'POST',
                                `${base}/reservations/${r.id}/no-show`,
                                { expectedVersion: r.version },
                                'Listo: marcada como no presentada.',
                              )
                            }
                          >
                            No se presentó: {r.contactName}
                          </button>
                        )}
                        <label>
                          Motivo
                          <input
                            className="ml-2"
                            value={reason[r.id] ?? ''}
                            onChange={(e) =>
                              setReason({ ...reason, [r.id]: e.target.value })
                            }
                          />
                        </label>
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={
                            disabled || (reason[r.id] ?? '').trim().length < 3
                          }
                          onClick={() =>
                            run(
                              'POST',
                              `${base}/reservations/${r.id}/cancel`,
                              {
                                expectedVersion: r.version,
                                reason: (reason[r.id] ?? '').trim(),
                              },
                              'Listo: reservación cancelada.',
                            )
                          }
                        >
                          Cancelar a {r.contactName}
                        </button>
                      </div>
                    )}
                    {canAssign && r.status === 'confirmed' && (
                      <div className="flex flex-wrap items-end gap-2">
                        <label>
                          Sentar en
                          <select
                            className="ml-2"
                            value={target[r.id] ?? r.tableId}
                            onChange={(e) =>
                              setTarget({ ...target, [r.id]: e.target.value })
                            }
                          >
                            {floor.tables.map((o) => (
                              <option key={o.id} value={o.id}>
                                {o.code}
                              </option>
                            ))}
                          </select>
                        </label>
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={disabled}
                          onClick={() =>
                            run(
                              'POST',
                              `${base}/reservations/${r.id}/seat`,
                              {
                                expectedVersion: r.version,
                                tableId: target[r.id] ?? r.tableId,
                              },
                              'Listo: comensales sentados.',
                            )
                          }
                        >
                          Sentar a {r.contactName}
                        </button>
                      </div>
                    )}
                  </li>
                );
              })}
            </ul>
          )}
          {canWrite && floor.tables.length > 0 && (
            <form
              className="grid gap-2 sm:grid-cols-2"
              onSubmit={createReservation}
            >
              <h4 className="sm:col-span-2">Nueva reservación</h4>
              <label>
                Mesa
                <select name="table" required className="ml-2">
                  {floor.tables.map((o) => (
                    <option key={o.id} value={o.id}>
                      {o.code} ({o.capacity})
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Inicio
                <input
                  name="start"
                  type="datetime-local"
                  required
                  className="ml-2"
                />
              </label>
              <label>
                Duración (min)
                <input
                  name="minutes"
                  type="number"
                  min={15}
                  max={480}
                  defaultValue={90}
                  required
                  className="ml-2 w-24"
                />
              </label>
              <label>
                Personas
                <input
                  name="party"
                  type="number"
                  min={1}
                  max={50}
                  defaultValue={2}
                  required
                  className="ml-2 w-20"
                />
              </label>
              <label>
                Nombre
                <input name="name" required maxLength={80} className="ml-2" />
              </label>
              <label>
                Teléfono (opcional)
                <input
                  name="phone"
                  inputMode="tel"
                  maxLength={20}
                  className="ml-2"
                />
              </label>
              <label className="sm:col-span-2">
                Motivo de traslape (solo con permiso de excepción)
                <input name="override" maxLength={300} className="ml-2" />
              </label>
              <button type="submit" className="min-h-11" disabled={disabled}>
                Crear reservación
              </button>
            </form>
          )}
        </div>
      )}
    </section>
  );
}
