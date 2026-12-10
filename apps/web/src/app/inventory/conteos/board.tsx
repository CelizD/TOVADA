'use client';

import { useCallback, useRef, useState } from 'react';
import type { z } from 'zod';
import type {
  inventoryCount,
  inventoryWarehouses,
} from '../../../lib/inventory-api';
import { useOnline } from '../../pos/use-online';
import { getData, postCommand } from '../command';

type Count = z.infer<typeof inventoryCount>;
type Warehouse = z.infer<typeof inventoryWarehouses>['warehouses'][number];

const decimalPattern = /^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/;
const storageKey = (branch: string, warehouse: string) =>
  `tavora.count.${branch}.${warehouse}`;

export function CountBoard({
  tenant,
  branch,
  warehouses,
}: {
  tenant: string;
  branch: string;
  warehouses: Warehouse[];
}) {
  const online = useOnline();
  const busy = useRef(false);
  const [warehouse, setWarehouse] = useState('');
  const [countId, setCountId] = useState('');
  const [count, setCount] = useState<Count | null>(null);
  const [entries, setEntries] = useState<Record<string, string>>({});
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const load = useCallback(
    async (id: string) => {
      try {
        setCount(
          await getData<Count>(
            `/api/v1/inventory/counts/${id}`,
            tenant,
            branch,
          ),
        );
        setCountId(id);
        return true;
      } catch {
        return false;
      }
    },
    [tenant, branch],
  );

  async function run<T>(action: () => Promise<T>) {
    if (busy.current || !navigator.onLine) return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      await action();
    } finally {
      busy.current = false;
    }
  }

  function chooseWarehouse(id: string) {
    setWarehouse(id);
    setCount(null);
    setCountId('');
    setEntries({});
    setError('');
    setNotice('');
    const known = id ? localStorage.getItem(storageKey(branch, id)) : null;
    if (known) {
      void load(known).then((ok) => {
        if (!ok) localStorage.removeItem(storageKey(branch, id));
      });
    }
  }

  const open = () =>
    run(async () => {
      const result = await postCommand<{ countId: string }>(
        '/api/v1/inventory/counts',
        tenant,
        branch,
        { warehouseId: warehouse },
      );
      if (!result.ok) {
        setError(
          result.message +
            ' Si ya hay un conteo abierto en este almacén y no aparece aquí, pide a otra persona de tu equipo que te comparta su identificador.',
        );
        return;
      }
      localStorage.setItem(storageKey(branch, warehouse), result.data.countId);
      setNotice('Conteo abierto. Registra lo contado en cada renglón.');
      await load(result.data.countId);
    });

  const record = (balanceId: string) =>
    run(async () => {
      const value = (entries[balanceId] ?? '').trim();
      const result = await postCommand(
        `/api/v1/inventory/counts/${countId}/lines`,
        tenant,
        branch,
        { balanceId, countedQty: value },
      );
      if (!result.ok) {
        setError(result.message);
        return;
      }
      setNotice('Cantidad registrada.');
      await load(countId);
    });

  const close = () =>
    run(async () => {
      const result = await postCommand<{
        adjustments?: number;
        pending?: number;
      }>(`/api/v1/inventory/counts/${countId}/close`, tenant, branch, {});
      if (!result.ok) {
        setError(result.message);
        return;
      }
      localStorage.removeItem(storageKey(branch, warehouse));
      setNotice(
        `Conteo cerrado. Diferencias: ${result.data.adjustments ?? 0}; ${result.data.pending ?? 0} esperan aprobación en Inventario.`,
      );
      await load(countId);
    });

  const pendingLines =
    count?.lines.filter((l) => l.countedQty === null).length ?? 0;

  return (
    <section aria-labelledby="count-title" className="space-y-4">
      <h2 id="count-title">Contar un almacén</h2>
      {!online && (
        <p role="status">
          Sin conexión: no se puede contar ni cerrar hasta recuperarla.
        </p>
      )}
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      <label>
        Almacén
        <select
          className="ml-2"
          value={warehouse}
          onChange={(e) => chooseWarehouse(e.target.value)}
        >
          <option value="">Selecciona un almacén</option>
          {warehouses.map((w) => (
            <option key={w.id} value={w.id}>
              {w.name} ({w.code})
            </option>
          ))}
        </select>
      </label>
      {warehouse && !count && (
        <button
          type="button"
          className="min-h-11"
          disabled={!online}
          onClick={() => void open()}
        >
          Abrir conteo
        </button>
      )}
      {count && (
        <div className="space-y-3">
          <p>
            Conteo {count.status === 'open' ? 'abierto' : 'cerrado'} ·{' '}
            {count.lines.length} renglones
            {count.status === 'open' && ` · ${pendingLines} sin contar`}
          </p>
          <table>
            <caption className="sr-only">Renglones del conteo</caption>
            <thead>
              <tr>
                <th scope="col">Artículo</th>
                <th scope="col">Lote</th>
                <th scope="col">Esperado</th>
                <th scope="col">Contado</th>
                {count.status === 'open' && <th scope="col">Registrar</th>}
              </tr>
            </thead>
            <tbody>
              {count.lines.map((l) => {
                const value = entries[l.balanceId] ?? '';
                return (
                  <tr key={l.balanceId}>
                    <th scope="row">{l.sku}</th>
                    <td>{l.lotCode ?? '—'}</td>
                    <td>{l.expectedQty}</td>
                    <td>{l.countedQty ?? 'sin contar'}</td>
                    {count.status === 'open' && (
                      <td>
                        <label className="sr-only" htmlFor={`c-${l.balanceId}`}>
                          Cantidad contada de {l.sku}
                        </label>
                        <input
                          id={`c-${l.balanceId}`}
                          inputMode="decimal"
                          value={value}
                          onChange={(e) =>
                            setEntries({
                              ...entries,
                              [l.balanceId]: e.target.value,
                            })
                          }
                        />{' '}
                        <button
                          type="button"
                          className="min-h-11"
                          disabled={
                            !online || !decimalPattern.test(value.trim())
                          }
                          onClick={() => void record(l.balanceId)}
                        >
                          Guardar {l.sku}
                        </button>
                      </td>
                    )}
                  </tr>
                );
              })}
            </tbody>
          </table>
          {count.status === 'open' && (
            <>
              {pendingLines > 0 && (
                <p>Los renglones sin contar no generan ajuste al cerrar.</p>
              )}
              <button
                type="button"
                className="min-h-11"
                disabled={!online}
                onClick={() => void close()}
              >
                Cerrar conteo
              </button>
            </>
          )}
        </div>
      )}
    </section>
  );
}
