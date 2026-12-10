'use client';

import { useCallback, useRef, useState } from 'react';
import type { z } from 'zod';
import type {
  inventoryBalances,
  inventoryItems,
  inventoryLots,
  inventoryPolicy,
  inventoryWarehouses,
} from '../../../lib/inventory-api';
import { useOnline } from '../../pos/use-online';
import { getData, postCommand } from '../command';

type Warehouses = z.infer<typeof inventoryWarehouses>['warehouses'];
type Items = z.infer<typeof inventoryItems>['items'];
type Balances = z.infer<typeof inventoryBalances>['balances'];
type Policy = z.infer<typeof inventoryPolicy>;
type Lots = z.infer<typeof inventoryLots>['lots'];

const warehouseKinds = {
  storage: 'Almacén',
  kitchen: 'Cocina',
  bar: 'Barra',
  retail: 'Venta directa',
} as const;
const itemKinds = {
  ingredient: 'Ingrediente',
  supply: 'Insumo',
  packaging: 'Empaque',
  resale: 'Reventa',
  finished: 'Terminado',
} as const;
const units = ['g', 'kg', 'ml', 'l', 'EA'] as const;
const qtyPattern = /^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/;
const moneyPattern = /^(0|[1-9][0-9]{0,17})(\.[0-9]{1,2})?$/;

export function AdminBoard({
  tenant,
  branch,
  initial,
  canWarehouses,
  canManage,
  canMove,
}: {
  tenant: string;
  branch: string;
  initial: {
    warehouses: Warehouses;
    items: Items;
    balances: Balances;
    policy: Policy | null;
  };
  canWarehouses: boolean;
  canManage: boolean;
  canMove: boolean;
}) {
  const online = useOnline();
  const busy = useRef(false);
  const [warehouses, setWarehouses] = useState(initial.warehouses);
  const [items, setItems] = useState(initial.items);
  const [balances, setBalances] = useState(initial.balances);
  const [policy, setPolicy] = useState(initial.policy);
  const [lots, setLots] = useState<Lots>([]);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [wh, setWh] = useState({ code: '', name: '', kind: 'storage' });
  const [it, setIt] = useState({
    sku: '',
    name: '',
    unit: 'kg',
    kind: 'ingredient',
    trackLots: false,
  });
  const [lot, setLot] = useState({ itemId: '', lotCode: '', expiryDate: '' });
  const [bal, setBal] = useState({ warehouseId: '', itemId: '', lotId: '' });
  const [rec, setRec] = useState({
    balanceId: '',
    qty: '',
    unitCost: '',
    reason: '',
  });
  const [pol, setPol] = useState({
    autoApproveValue: initial.policy?.autoApproveValue ?? '0',
    expiryAlertDays: String(initial.policy?.expiryAlertDays ?? 7),
  });

  const refresh = useCallback(async () => {
    try {
      const [w, i, b, p] = await Promise.all([
        getData<{ warehouses: Warehouses }>(
          '/api/v1/inventory/warehouses',
          tenant,
          branch,
        ),
        getData<{ items: Items }>(
          '/api/v1/inventory/items?limit=100',
          tenant,
          branch,
        ),
        getData<{ balances: Balances }>(
          '/api/v1/inventory/balances?limit=100',
          tenant,
          branch,
        ),
        getData<Policy>('/api/v1/inventory/policy', tenant, branch),
      ]);
      setWarehouses(w.warehouses);
      setItems(i.items);
      setBalances(b.balances);
      setPolicy(p);
    } catch {
      setError(
        'No se pudo actualizar la lista. Los datos en pantalla pueden estar desactualizados.',
      );
    }
  }, [tenant, branch]);

  async function loadLots(itemId: string) {
    setBal((s) => ({ ...s, itemId, lotId: '' }));
    setLots([]);
    if (!itemId) return;
    try {
      const data = await getData<{ lots: Lots }>(
        `/api/v1/inventory/items/${itemId}/lots`,
        tenant,
        branch,
      );
      setLots(data.lots.filter((l) => l.status === 'active'));
    } catch {
      setError('No se pudieron cargar los lotes del artículo.');
    }
  }

  async function submit(
    path: string,
    body: unknown,
    done: string,
    after?: () => void,
  ) {
    if (busy.current || !navigator.onLine) return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      const result = await postCommand(path, tenant, branch, body);
      if (result.ok) {
        setNotice(done);
        after?.();
        await refresh();
      } else setError(result.message);
    } finally {
      busy.current = false;
    }
  }

  const activeWarehouses = warehouses.filter((w) => w.status === 'active');
  const activeItems = items.filter((i) => i.status === 'active');
  const lotted =
    activeItems.find((i) => i.id === bal.itemId)?.trackLots ?? false;

  return (
    <section aria-labelledby="adm-title" className="space-y-8">
      <h2 id="adm-title">Catálogo y existencias</h2>
      {!online && (
        <p role="status">Sin conexión: los cambios están deshabilitados.</p>
      )}
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
      {!canWarehouses && !canManage && !canMove && (
        <p>Tu rol puede consultar, pero no modificar el inventario.</p>
      )}

      {canWarehouses && (
        <section aria-labelledby="adm-wh" className="space-y-2">
          <h3 id="adm-wh">Almacenes ({activeWarehouses.length} activos)</h3>
          <ul>
            {warehouses.map((w) => (
              <li key={w.id}>
                {w.name} ({w.code}) ·{' '}
                {warehouseKinds[w.kind as keyof typeof warehouseKinds] ??
                  w.kind}
                {w.status === 'archived' && ' · archivado'}
              </li>
            ))}
          </ul>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(
                '/api/v1/inventory/warehouses',
                {
                  code: wh.code.trim(),
                  name: wh.name.trim(),
                  kind: wh.kind,
                  managerId: null,
                },
                'Almacén creado.',
                () => setWh({ code: '', name: '', kind: 'storage' }),
              );
            }}
          >
            <label>
              Código
              <input
                className="ml-2"
                value={wh.code}
                onChange={(e) => setWh({ ...wh, code: e.target.value })}
              />
            </label>
            <label>
              Nombre
              <input
                className="ml-2"
                value={wh.name}
                onChange={(e) => setWh({ ...wh, name: e.target.value })}
              />
            </label>
            <label>
              Tipo
              <select
                className="ml-2"
                value={wh.kind}
                onChange={(e) => setWh({ ...wh, kind: e.target.value })}
              >
                {Object.entries(warehouseKinds).map(([k, v]) => (
                  <option key={k} value={k}>
                    {v}
                  </option>
                ))}
              </select>
            </label>
            <button
              type="submit"
              className="min-h-11"
              disabled={
                !online ||
                !/^[A-Za-z0-9_-]{1,20}$/.test(wh.code.trim()) ||
                wh.name.trim() === ''
              }
            >
              Crear almacén
            </button>
          </form>
        </section>
      )}

      {canManage && (
        <section aria-labelledby="adm-it" className="space-y-2">
          <h3 id="adm-it">Artículos ({activeItems.length} activos)</h3>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(
                '/api/v1/inventory/items',
                {
                  sku: it.sku.trim(),
                  name: it.name.trim(),
                  unit: it.unit,
                  kind: it.kind,
                  trackLots: it.trackLots,
                },
                'Artículo creado.',
                () => setIt({ ...it, sku: '', name: '' }),
              );
            }}
          >
            <label>
              SKU
              <input
                className="ml-2"
                value={it.sku}
                onChange={(e) => setIt({ ...it, sku: e.target.value })}
              />
            </label>
            <label>
              Nombre
              <input
                className="ml-2"
                value={it.name}
                onChange={(e) => setIt({ ...it, name: e.target.value })}
              />
            </label>
            <label>
              Unidad
              <select
                className="ml-2"
                value={it.unit}
                onChange={(e) => setIt({ ...it, unit: e.target.value })}
              >
                {units.map((u) => (
                  <option key={u} value={u}>
                    {u}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Clase
              <select
                className="ml-2"
                value={it.kind}
                onChange={(e) => setIt({ ...it, kind: e.target.value })}
              >
                {Object.entries(itemKinds).map(([k, v]) => (
                  <option key={k} value={k}>
                    {v}
                  </option>
                ))}
              </select>
            </label>
            <label>
              <input
                type="checkbox"
                checked={it.trackLots}
                onChange={(e) => setIt({ ...it, trackLots: e.target.checked })}
              />{' '}
              Controlar por lote y caducidad
            </label>
            <button
              type="submit"
              className="min-h-11"
              disabled={
                !online ||
                !/^[A-Za-z0-9._-]{1,40}$/.test(it.sku.trim()) ||
                it.name.trim() === ''
              }
            >
              Crear artículo
            </button>
          </form>

          <h4>Nuevo lote</h4>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(
                '/api/v1/inventory/lots',
                {
                  itemId: lot.itemId,
                  lotCode: lot.lotCode.trim(),
                  expiryDate: lot.expiryDate || null,
                  manufacturedAt: null,
                },
                'Lote creado.',
                () => setLot({ ...lot, lotCode: '', expiryDate: '' }),
              );
            }}
          >
            <label>
              Artículo
              <select
                className="ml-2"
                value={lot.itemId}
                onChange={(e) => setLot({ ...lot, itemId: e.target.value })}
              >
                <option value="">Selecciona un artículo</option>
                {activeItems
                  .filter((i) => i.trackLots)
                  .map((i) => (
                    <option key={i.id} value={i.id}>
                      {i.name} ({i.sku})
                    </option>
                  ))}
              </select>
            </label>
            <label>
              Código de lote
              <input
                className="ml-2"
                value={lot.lotCode}
                onChange={(e) => setLot({ ...lot, lotCode: e.target.value })}
              />
            </label>
            <label>
              Caducidad
              <input
                className="ml-2"
                type="date"
                value={lot.expiryDate}
                onChange={(e) => setLot({ ...lot, expiryDate: e.target.value })}
              />
            </label>
            <button
              type="submit"
              className="min-h-11"
              disabled={
                !online || lot.itemId === '' || lot.lotCode.trim() === ''
              }
            >
              Crear lote
            </button>
          </form>

          <h4>Política de aprobación</h4>
          <p>
            Versión {policy?.version ?? 0}. Con valor 0 todo ajuste espera
            aprobación.
          </p>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(
                '/api/v1/inventory/policy',
                {
                  autoApproveValue: pol.autoApproveValue.trim(),
                  expiryAlertDays: Number(pol.expiryAlertDays),
                  expectedVersion: policy?.version ?? 0,
                },
                'Política guardada.',
              );
            }}
          >
            <label>
              Valor máximo de aplicación automática
              <input
                className="ml-2"
                inputMode="decimal"
                value={pol.autoApproveValue}
                onChange={(e) =>
                  setPol({ ...pol, autoApproveValue: e.target.value })
                }
              />
            </label>
            <label>
              Días de alerta de caducidad (1 a 90)
              <input
                className="ml-2"
                inputMode="numeric"
                value={pol.expiryAlertDays}
                onChange={(e) =>
                  setPol({ ...pol, expiryAlertDays: e.target.value })
                }
              />
            </label>
            <button
              type="submit"
              className="min-h-11"
              disabled={
                !online ||
                !moneyPattern.test(pol.autoApproveValue.trim()) ||
                !/^[0-9]{1,2}$/.test(pol.expiryAlertDays) ||
                Number(pol.expiryAlertDays) < 1 ||
                Number(pol.expiryAlertDays) > 90
              }
            >
              Guardar política
            </button>
          </form>
        </section>
      )}

      {canWarehouses && (
        <section aria-labelledby="adm-bal" className="space-y-2">
          <h3 id="adm-bal">Abrir saldo de un artículo en un almacén</h3>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(
                '/api/v1/inventory/balances',
                {
                  warehouseId: bal.warehouseId,
                  itemId: bal.itemId,
                  lotId: bal.lotId || null,
                },
                'Saldo abierto en cero. Ya puedes registrar una entrada.',
                () => setBal({ warehouseId: '', itemId: '', lotId: '' }),
              );
            }}
          >
            <label>
              Almacén
              <select
                className="ml-2"
                value={bal.warehouseId}
                onChange={(e) =>
                  setBal({ ...bal, warehouseId: e.target.value })
                }
              >
                <option value="">Selecciona un almacén</option>
                {activeWarehouses.map((w) => (
                  <option key={w.id} value={w.id}>
                    {w.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Artículo
              <select
                className="ml-2"
                value={bal.itemId}
                onChange={(e) => void loadLots(e.target.value)}
              >
                <option value="">Selecciona un artículo</option>
                {activeItems.map((i) => (
                  <option key={i.id} value={i.id}>
                    {i.name} ({i.sku})
                  </option>
                ))}
              </select>
            </label>
            {lotted && (
              <label>
                Lote
                <select
                  className="ml-2"
                  value={bal.lotId}
                  onChange={(e) => setBal({ ...bal, lotId: e.target.value })}
                >
                  <option value="">Selecciona un lote</option>
                  {lots.map((l) => (
                    <option key={l.id} value={l.id}>
                      {l.lotCode}
                      {l.expiryDate ? ` · caduca ${l.expiryDate}` : ''}
                    </option>
                  ))}
                </select>
              </label>
            )}
            <button
              type="submit"
              className="min-h-11"
              disabled={
                !online ||
                bal.warehouseId === '' ||
                bal.itemId === '' ||
                (lotted && bal.lotId === '')
              }
            >
              Abrir saldo
            </button>
          </form>
        </section>
      )}

      {canMove && (
        <section aria-labelledby="adm-rec" className="space-y-2">
          <h3 id="adm-rec">Registrar entrada de mercancía</h3>
          <form
            className="space-y-2"
            onSubmit={(e) => {
              e.preventDefault();
              void submit(
                '/api/v1/inventory/movements/receipts',
                {
                  balanceId: rec.balanceId,
                  qty: rec.qty.trim(),
                  unitCost:
                    rec.unitCost.trim() === '' ? null : rec.unitCost.trim(),
                  reason: rec.reason.trim() === '' ? null : rec.reason.trim(),
                },
                'Entrada registrada.',
                () => setRec({ ...rec, qty: '', unitCost: '', reason: '' }),
              );
            }}
          >
            <label>
              Saldo
              <select
                className="ml-2"
                value={rec.balanceId}
                onChange={(e) => setRec({ ...rec, balanceId: e.target.value })}
              >
                <option value="">Selecciona un saldo</option>
                {balances.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name}
                    {b.lotCode ? ` · lote ${b.lotCode}` : ''} ({b.qty} {b.unit})
                  </option>
                ))}
              </select>
            </label>
            <label>
              Cantidad recibida
              <input
                className="ml-2"
                inputMode="decimal"
                value={rec.qty}
                onChange={(e) => setRec({ ...rec, qty: e.target.value })}
              />
            </label>
            <label>
              Costo unitario (opcional)
              <input
                className="ml-2"
                inputMode="decimal"
                value={rec.unitCost}
                onChange={(e) => setRec({ ...rec, unitCost: e.target.value })}
              />
            </label>
            <label>
              Motivo o referencia (opcional)
              <input
                className="ml-2"
                value={rec.reason}
                onChange={(e) => setRec({ ...rec, reason: e.target.value })}
              />
            </label>
            <button
              type="submit"
              className="min-h-11"
              disabled={
                !online ||
                rec.balanceId === '' ||
                !qtyPattern.test(rec.qty.trim()) ||
                Number(rec.qty) <= 0 ||
                (rec.unitCost.trim() !== '' &&
                  !qtyPattern.test(rec.unitCost.trim())) ||
                (rec.reason.trim() !== '' && rec.reason.trim().length < 3)
              }
            >
              Registrar entrada
            </button>
          </form>
        </section>
      )}
    </section>
  );
}
