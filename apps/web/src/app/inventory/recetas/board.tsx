'use client';

import { useRouter } from 'next/navigation';
import { useCallback, useRef, useState } from 'react';
import type { z } from 'zod';
import type {
  inventoryRecipeCost,
  inventoryRecipes,
  inventoryRecipeVersion,
} from '../../../lib/inventory-api';
import { useOnline } from '../../pos/use-online';
import {
  isPositiveDecimal,
  recipeUnits,
  type RecipeUnit,
} from '../../../lib/recipe-draft';
import { getData, postCommand } from '../command';
import {
  DraftEditor,
  type EditorItem,
  type EditorSubrecipe,
} from './draft-editor';

type Recipe = z.infer<typeof inventoryRecipes>['recipes'][number];
type Version = z.infer<typeof inventoryRecipeVersion>;
type Cost = z.infer<typeof inventoryRecipeCost>;

export function RecipeBoard({
  tenant,
  branch,
  recipes,
  hasMore,
  canManage,
  canPublish,
  items,
}: {
  tenant: string;
  branch: string;
  recipes: Recipe[];
  hasMore: boolean;
  canManage: boolean;
  canPublish: boolean;
  items: EditorItem[];
}) {
  const router = useRouter();
  const online = useOnline();
  const busy = useRef(false);
  const [selected, setSelected] = useState<{
    recipe: Recipe;
    version: Version;
    cost: Cost | null;
  } | null>(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const open = useCallback(
    async (recipe: Recipe, versionId: string) => {
      setError('');
      try {
        const version = await getData<Version>(
          `/api/v1/inventory/recipes/versions/${versionId}`,
          tenant,
          branch,
        );
        let cost: Cost | null = null;
        try {
          cost = await getData<Cost>(
            `/api/v1/inventory/recipes/versions/${versionId}/cost`,
            tenant,
            branch,
          );
        } catch {
          cost = null;
        }
        setSelected({ recipe, version, cost });
      } catch {
        setSelected(null);
        setError('No se pudo cargar la receta. Inténtalo de nuevo.');
      }
    },
    [tenant, branch],
  );

  async function run(
    action: () => Promise<{ ok: boolean; message?: string }>,
    done: string,
  ) {
    if (busy.current || !navigator.onLine) return;
    busy.current = true;
    setError('');
    setNotice('');
    try {
      const result = await action();
      if (result.ok) setNotice(done);
      else setError(result.message ?? 'No se pudo completar la operación.');
    } finally {
      busy.current = false;
    }
  }

  const draftId = selected?.version.status === 'draft';
  const subrecipeOptions: EditorSubrecipe[] = recipes.flatMap((r) =>
    r.published && r.published.versionId !== selected?.version.versionId
      ? [{ versionId: r.published.versionId, name: r.name }]
      : [],
  );
  const [newName, setNewName] = useState('');
  const [newOutput, setNewOutput] = useState('');
  const [newYield, setNewYield] = useState('1');
  const [newUnit, setNewUnit] = useState<RecipeUnit>('kg');
  const createReady =
    newName.trim().length >= 2 &&
    newOutput !== '' &&
    isPositiveDecimal(newYield);

  const create = () =>
    run(async () => {
      const r = await postCommand('/api/v1/inventory/recipes', tenant, branch, {
        name: newName.trim(),
        outputItemId: newOutput,
        yieldQty: newYield.trim(),
        yieldUnit: newUnit,
      });
      if (r.ok) {
        setNewName('');
        setNewOutput('');
        router.refresh();
      }
      return r.ok ? { ok: true } : { ok: false, message: r.message };
    }, 'Receta creada con su primer borrador.');

  const newRevision = (recipeId: string) =>
    run(async () => {
      const r = await postCommand(
        `/api/v1/inventory/recipes/${recipeId}/revisions`,
        tenant,
        branch,
        {},
      );
      if (r.ok) router.refresh();
      return r.ok ? { ok: true } : { ok: false, message: r.message };
    }, 'Nuevo borrador creado a partir de la versión publicada.');
  const act = (path: string, done: string) =>
    selected
      ? run(async () => {
          const r = await postCommand(path, tenant, branch, {
            expectedVersion: selected.version.rowVersion,
          });
          return r.ok ? { ok: true } : { ok: false, message: r.message };
        }, done)
      : Promise.resolve();

  return (
    <div className="space-y-6">
      {!online && (
        <p role="status">
          Sin conexión: puedes consultar lo cargado, pero no publicar ni
          descartar.
        </p>
      )}
      {error && <p role="alert">{error}</p>}
      {notice && (
        <p role="status">
          {notice} Actualiza la pantalla para ver el estado vigente.
        </p>
      )}
      <section aria-labelledby="recipes-title" className="space-y-3">
        <h2 id="recipes-title">Recetas de la empresa</h2>
        {recipes.length === 0 ? (
          <p>Todavía no hay recetas. Se crean desde la administración.</p>
        ) : (
          <table>
            <caption className="sr-only">Recetas y su estado</caption>
            <thead>
              <tr>
                <th scope="col">Receta</th>
                <th scope="col">Publicada</th>
                <th scope="col">Borrador</th>
              </tr>
            </thead>
            <tbody>
              {recipes.map((r) => (
                <tr key={r.id}>
                  <th scope="row">{r.name}</th>
                  <td>
                    {r.published ? (
                      <button
                        type="button"
                        className="min-h-11"
                        onClick={() =>
                          void open(
                            r,
                            (r.published as { versionId: string }).versionId,
                          )
                        }
                      >
                        Ver revisión {r.published.revision} de {r.name}
                      </button>
                    ) : (
                      'Sin publicar'
                    )}
                    {r.published && !r.draft && canManage && (
                      <button
                        type="button"
                        className="min-h-11"
                        disabled={!online}
                        onClick={() => void newRevision(r.id)}
                      >
                        Crear nuevo borrador de {r.name}
                      </button>
                    )}
                  </td>
                  <td>
                    {r.draft ? (
                      <button
                        type="button"
                        className="min-h-11"
                        onClick={() =>
                          void open(
                            r,
                            (r.draft as { versionId: string }).versionId,
                          )
                        }
                      >
                        Ver borrador {r.draft.revision} de {r.name}
                      </button>
                    ) : (
                      '—'
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {hasMore && (
          <p>Hay más recetas de las mostradas (primeras 100 por nombre).</p>
        )}
      </section>
      {canManage && (
        <section aria-labelledby="create-title" className="space-y-3">
          <h2 id="create-title">Nueva receta</h2>
          <form
            className="flex flex-wrap items-end gap-3"
            onSubmit={(e) => {
              e.preventDefault();
              if (createReady) void create();
            }}
          >
            <label>
              Nombre de la receta
              <input
                className="ml-2"
                value={newName}
                maxLength={120}
                onChange={(e) => setNewName(e.target.value)}
              />
            </label>
            <label>
              Artículo que produce
              <select
                className="ml-2"
                value={newOutput}
                onChange={(e) => setNewOutput(e.target.value)}
              >
                <option value="">Selecciona un artículo</option>
                {items.map((item) => (
                  <option key={item.id} value={item.id}>
                    {item.sku} — {item.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Rendimiento inicial
              <input
                className="ml-2"
                inputMode="decimal"
                value={newYield}
                onChange={(e) => setNewYield(e.target.value)}
              />
            </label>
            <label>
              Unidad
              <select
                className="ml-2"
                value={newUnit}
                onChange={(e) => setNewUnit(e.target.value as RecipeUnit)}
              >
                {recipeUnits.map((u) => (
                  <option key={u} value={u}>
                    {u}
                  </option>
                ))}
              </select>
            </label>
            <button
              type="submit"
              className="min-h-11"
              disabled={!online || !createReady}
            >
              Crear receta
            </button>
          </form>
        </section>
      )}
      {selected && (
        <section aria-labelledby="detail-title" className="space-y-3">
          <h2 id="detail-title">
            {selected.version.name} · revisión {selected.version.revision} (
            {selected.version.status === 'draft' ? 'borrador' : 'publicada'})
          </h2>
          <p>
            Rinde {selected.version.yieldQty} {selected.version.yieldUnit ?? ''}
          </p>
          {selected.version.instructions && (
            <p>{selected.version.instructions}</p>
          )}
          <table>
            <caption className="sr-only">Ingredientes y costo teórico</caption>
            <thead>
              <tr>
                <th scope="col">Ingrediente</th>
                <th scope="col">Neto</th>
                <th scope="col">Rendimiento</th>
                <th scope="col">Costo</th>
              </tr>
            </thead>
            <tbody>
              {selected.version.lines.map((l) => {
                const c = selected.cost?.lines.find(
                  (x) => x.kind === 'item' && x.itemId === l.itemId,
                );
                return (
                  <tr key={l.itemId}>
                    <th scope="row">
                      {l.name} ({l.sku})
                    </th>
                    <td>
                      {l.qty} {l.unit}
                    </td>
                    <td>{l.yield}</td>
                    <td>{c?.cost ?? 'desconocido'}</td>
                  </tr>
                );
              })}
              {selected.version.subrecipes.map((s) => {
                const c = selected.cost?.lines.find(
                  (x) => x.kind === 'subrecipe' && x.versionId === s.versionId,
                );
                return (
                  <tr key={s.versionId}>
                    <th scope="row">
                      Subreceta {s.name} (
                      {s.mode === 'stored' ? 'almacenada' : 'virtual'})
                    </th>
                    <td>
                      {s.qty} {s.unit}
                    </td>
                    <td>—</td>
                    <td>{c?.cost ?? 'desconocido'}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
          {selected.cost ? (
            selected.cost.complete ? (
              <p>
                Costo teórico total {selected.cost.total}; por unidad de
                rendimiento {selected.cost.costPerYield}.
              </p>
            ) : (
              <p role="status">
                Costo incompleto: hay ingredientes sin costo conocido. No se
                muestra un costo por unidad.
              </p>
            )
          ) : (
            <p role="status">No se pudo calcular el costo de esta versión.</p>
          )}
          {draftId && canManage && (
            <DraftEditor
              key={`${selected.version.versionId}-${selected.version.rowVersion}`}
              tenant={tenant}
              branch={branch}
              versionId={selected.version.versionId}
              rowVersion={selected.version.rowVersion}
              source={selected.version}
              items={items}
              subrecipeOptions={subrecipeOptions}
              onSaved={() => {
                setNotice('Borrador guardado.');
                void open(selected.recipe, selected.version.versionId);
              }}
            />
          )}
          {draftId && (
            <div className="flex flex-wrap gap-3">
              <button
                type="button"
                className="min-h-11"
                disabled={!online || !canPublish}
                onClick={() =>
                  void act(
                    `/api/v1/inventory/recipes/versions/${selected.version.versionId}/publish`,
                    'Receta publicada.',
                  )
                }
              >
                Publicar borrador
              </button>
              <button
                type="button"
                className="min-h-11"
                disabled={!online || !canManage}
                onClick={() =>
                  void act(
                    `/api/v1/inventory/recipes/versions/${selected.version.versionId}/discard`,
                    'Borrador descartado.',
                  )
                }
              >
                Descartar borrador
              </button>
              {!canPublish && (
                <p>Publicar requiere el permiso de publicación.</p>
              )}
            </div>
          )}
        </section>
      )}
    </div>
  );
}
