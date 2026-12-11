'use client';

import { useRef, useState } from 'react';
import type { z } from 'zod';
import type {
  inventoryBalances,
  inventoryProductionOrders,
  inventoryRecipes,
  inventoryWarehouses,
} from '../../../lib/inventory-api';
import { useOnline } from '../../pos/use-online';
import { postCommand } from '../command';

type Order = z.infer<typeof inventoryProductionOrders>['orders'][number];
type Recipe = z.infer<typeof inventoryRecipes>['recipes'][number];
type Warehouse = z.infer<typeof inventoryWarehouses>['warehouses'][number];
type Balance = z.infer<typeof inventoryBalances>['balances'][number];

const decimalPattern = /^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/;
const positive = (value: string) =>
  decimalPattern.test(value.trim()) && Number(value) > 0;

export function ProductionBoard({
  tenant,
  branch,
  canProduce,
  orders,
  recipes,
  warehouses,
  balances,
}: {
  tenant: string;
  branch: string;
  canProduce: boolean;
  orders: Order[];
  recipes: Recipe[];
  warehouses: Warehouse[];
  balances: Balance[];
}) {
  const online = useOnline();
  const busy = useRef(false);
  const [recipeId, setRecipeId] = useState('');
  const [sourceId, setSourceId] = useState('');
  const [outputId, setOutputId] = useState('');
  const [batches, setBatches] = useState('1');
  const [actual, setActual] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const recipe = recipes.find((r) => r.id === recipeId);
  const outputs = balances.filter((b) => b.itemId === recipe?.outputItemId);
  const valid =
    recipe?.published != null &&
    sourceId !== '' &&
    outputId !== '' &&
    positive(batches) &&
    (actual.trim() === '' || positive(actual));

  async function submit() {
    if (busy.current || !navigator.onLine || !valid || !recipe?.published)
      return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      const result = await postCommand<{
        costComplete: boolean;
        orderId: string;
      }>('/api/v1/inventory/production', tenant, branch, {
        versionId: recipe.published.versionId,
        sourceWarehouseId: sourceId,
        outputBalanceId: outputId,
        batches: batches.trim(),
        ...(actual.trim() === '' ? {} : { actualQty: actual.trim() }),
      });
      if (!result.ok) {
        setError(result.message);
        return;
      }
      setNotice(
        result.data.costComplete
          ? 'Producción registrada con costo completo.'
          : 'Producción registrada, pero algún insumo no tenía costo conocido: el costo queda incompleto.',
      );
      setActual('');
    } finally {
      busy.current = false;
    }
  }

  return (
    <div className="space-y-6">
      {!online && (
        <p role="status">Sin conexión: no se puede registrar producción.</p>
      )}
      {error && <p role="alert">{error}</p>}
      {notice && (
        <p role="status">
          {notice} Actualiza la pantalla para ver el historial.
        </p>
      )}
      <section aria-labelledby="produce-title" className="space-y-3">
        <h2 id="produce-title">Registrar una producción</h2>
        {!canProduce ? (
          <p>No tienes permiso para registrar producción.</p>
        ) : recipes.length === 0 ? (
          <p>
            No hay recetas publicadas con artículo de salida. Publica una en
            Recetas.
          </p>
        ) : (
          <form
            className="space-y-3"
            onSubmit={(e) => {
              e.preventDefault();
              void submit();
            }}
          >
            <label className="block">
              Receta publicada
              <select
                className="ml-2"
                value={recipeId}
                onChange={(e) => {
                  setRecipeId(e.target.value);
                  setOutputId('');
                }}
              >
                <option value="">Selecciona una receta</option>
                {recipes.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="block">
              Almacén de insumos
              <select
                className="ml-2"
                value={sourceId}
                onChange={(e) => setSourceId(e.target.value)}
              >
                <option value="">Selecciona un almacén</option>
                {warehouses.map((w) => (
                  <option key={w.id} value={w.id}>
                    {w.name} ({w.code})
                  </option>
                ))}
              </select>
            </label>
            <label className="block">
              Existencia que recibe lo producido
              <select
                className="ml-2"
                value={outputId}
                disabled={!recipe}
                onChange={(e) => setOutputId(e.target.value)}
              >
                <option value="">Selecciona un saldo</option>
                {outputs.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.sku} en{' '}
                    {warehouses.find((w) => w.id === b.warehouseId)?.name ??
                      'otro almacén'}{' '}
                    (hay {b.qty})
                  </option>
                ))}
              </select>
            </label>
            {recipe && outputs.length === 0 && (
              <p role="status">
                Esta receta no tiene saldo de salida sin lote. Abre uno en
                Administración.
              </p>
            )}
            <label className="block">
              Tandas
              <input
                className="ml-2"
                inputMode="decimal"
                value={batches}
                aria-invalid={!positive(batches)}
                onChange={(e) => setBatches(e.target.value)}
              />
            </label>
            <label className="block">
              Cantidad real obtenida (opcional)
              <input
                className="ml-2"
                inputMode="decimal"
                value={actual}
                aria-invalid={actual.trim() !== '' && !positive(actual)}
                onChange={(e) => setActual(e.target.value)}
              />
            </label>
            <p>
              Si no indicas la cantidad real, se toma el rendimiento de la
              receta. El costo unitario sale del costo real de los insumos.
            </p>
            <button
              type="submit"
              className="min-h-11"
              disabled={!online || !valid}
            >
              Registrar producción
            </button>
          </form>
        )}
      </section>
      <section aria-labelledby="history-title" className="space-y-3">
        <h2 id="history-title">Últimas producciones</h2>
        {orders.length === 0 ? (
          <p>Todavía no hay producciones registradas.</p>
        ) : (
          <table>
            <caption className="sr-only">Historial de producción</caption>
            <thead>
              <tr>
                <th scope="col">Fecha</th>
                <th scope="col">Producto</th>
                <th scope="col">Tandas</th>
                <th scope="col">Cantidad</th>
                <th scope="col">Costo unitario</th>
              </tr>
            </thead>
            <tbody>
              {orders.map((o) => (
                <tr key={o.orderId}>
                  <th scope="row">
                    {new Date(o.createdAt).toLocaleString('es-MX')}
                  </th>
                  <td>
                    {o.outputName} ({o.outputSku})
                  </td>
                  <td>{o.batches}</td>
                  <td>{o.actualQty}</td>
                  <td>
                    {o.costComplete && o.unitCost !== null
                      ? o.unitCost
                      : 'incompleto'}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
