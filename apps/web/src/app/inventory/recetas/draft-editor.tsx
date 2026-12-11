'use client';

import { useRef, useState } from 'react';
import {
  draftBody,
  draftErrors,
  formFromVersion,
  recipeUnits,
  type DraftForm,
  type RecipeUnit,
} from '../../../lib/recipe-draft';
import { useOnline } from '../../pos/use-online';
import { postCommand } from '../command';

export type EditorItem = { id: string; sku: string; name: string };
export type EditorSubrecipe = { versionId: string; name: string };
type Source = Parameters<typeof formFromVersion>[0];

export function DraftEditor({
  tenant,
  branch,
  versionId,
  rowVersion,
  source,
  items,
  subrecipeOptions,
  onSaved,
}: {
  tenant: string;
  branch: string;
  versionId: string;
  rowVersion: number;
  source: Source;
  items: EditorItem[];
  subrecipeOptions: EditorSubrecipe[];
  onSaved: () => void;
}) {
  const online = useOnline();
  const busy = useRef(false);
  const [form, setForm] = useState<DraftForm>(() => formFromVersion(source));
  const [error, setError] = useState('');
  const [showErrors, setShowErrors] = useState(false);
  const problems = draftErrors(form);

  const setLine = (index: number, patch: Partial<DraftForm['lines'][number]>) =>
    setForm({
      ...form,
      lines: form.lines.map((l, i) => (i === index ? { ...l, ...patch } : l)),
    });
  const setSub = (
    index: number,
    patch: Partial<DraftForm['subrecipes'][number]>,
  ) =>
    setForm({
      ...form,
      subrecipes: form.subrecipes.map((s, i) =>
        i === index ? { ...s, ...patch } : s,
      ),
    });

  async function save() {
    if (busy.current || !navigator.onLine) return;
    if (problems.length > 0) {
      setShowErrors(true);
      return;
    }
    busy.current = true;
    setError('');
    try {
      const result = await postCommand(
        `/api/v1/inventory/recipes/versions/${versionId}`,
        tenant,
        branch,
        draftBody(form, rowVersion),
      );
      if (!result.ok) {
        setError(result.message);
        return;
      }
      onSaved();
    } finally {
      busy.current = false;
    }
  }

  const unitSelect = (
    label: string,
    value: RecipeUnit,
    onChange: (unit: RecipeUnit) => void,
  ) => (
    <label>
      {label}
      <select
        className="ml-2"
        value={value}
        onChange={(e) => onChange(e.target.value as RecipeUnit)}
      >
        {recipeUnits.map((u) => (
          <option key={u} value={u}>
            {u}
          </option>
        ))}
      </select>
    </label>
  );

  return (
    <form
      aria-labelledby="editor-title"
      className="space-y-4"
      noValidate
      onSubmit={(e) => {
        e.preventDefault();
        void save();
      }}
    >
      <h3 id="editor-title">Editar borrador</h3>
      {error && <p role="alert">{error}</p>}
      {showErrors && problems.length > 0 && (
        <ul role="alert">
          {problems.map((p) => (
            <li key={p}>{p}</li>
          ))}
        </ul>
      )}
      <div className="flex flex-wrap gap-4">
        <label>
          Rendimiento de la receta
          <input
            className="ml-2"
            inputMode="decimal"
            value={form.yieldQty}
            onChange={(e) => setForm({ ...form, yieldQty: e.target.value })}
          />
        </label>
        {unitSelect('Unidad del rendimiento', form.yieldUnit, (yieldUnit) =>
          setForm({ ...form, yieldUnit }),
        )}
      </div>
      <label className="block">
        Instrucciones
        <textarea
          className="ml-2 block w-full"
          rows={3}
          maxLength={2000}
          value={form.instructions}
          onChange={(e) => setForm({ ...form, instructions: e.target.value })}
        />
      </label>

      <fieldset className="space-y-2">
        <legend>Ingredientes</legend>
        {form.lines.length === 0 && <p>Sin ingredientes todavía.</p>}
        {form.lines.map((line, index) => (
          <div key={index} className="flex flex-wrap items-end gap-3">
            <label>
              Artículo del ingrediente {index + 1}
              <select
                className="ml-2"
                value={line.itemId}
                onChange={(e) => setLine(index, { itemId: e.target.value })}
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
              Cantidad neta {index + 1}
              <input
                className="ml-2"
                inputMode="decimal"
                value={line.qty}
                onChange={(e) => setLine(index, { qty: e.target.value })}
              />
            </label>
            {unitSelect(`Unidad ${index + 1}`, line.unit, (unit) =>
              setLine(index, { unit }),
            )}
            <label>
              Rendimiento {index + 1}
              <input
                className="ml-2"
                inputMode="decimal"
                value={line.yield}
                onChange={(e) => setLine(index, { yield: e.target.value })}
              />
            </label>
            <button
              type="button"
              className="min-h-11"
              onClick={() =>
                setForm({
                  ...form,
                  lines: form.lines.filter((_, i) => i !== index),
                })
              }
            >
              Quitar ingrediente {index + 1}
            </button>
          </div>
        ))}
        <button
          type="button"
          className="min-h-11"
          disabled={form.lines.length >= 60 || items.length === 0}
          onClick={() =>
            setForm({
              ...form,
              lines: [
                ...form.lines,
                { itemId: '', qty: '', unit: 'kg', yield: '1' },
              ],
            })
          }
        >
          Agregar ingrediente
        </button>
        {items.length === 0 && <p>No hay artículos activos para elegir.</p>}
      </fieldset>

      <fieldset className="space-y-2">
        <legend>Subrecetas</legend>
        {form.subrecipes.length === 0 && <p>Sin subrecetas.</p>}
        {form.subrecipes.map((sub, index) => (
          <div key={index} className="flex flex-wrap items-end gap-3">
            <label>
              Receta de la subreceta {index + 1}
              <select
                className="ml-2"
                value={sub.versionId}
                onChange={(e) => setSub(index, { versionId: e.target.value })}
              >
                <option value="">Selecciona una receta publicada</option>
                {subrecipeOptions.map((o) => (
                  <option key={o.versionId} value={o.versionId}>
                    {o.name}
                  </option>
                ))}
              </select>
            </label>
            <label>
              Cantidad de la subreceta {index + 1}
              <input
                className="ml-2"
                inputMode="decimal"
                value={sub.qty}
                onChange={(e) => setSub(index, { qty: e.target.value })}
              />
            </label>
            {unitSelect(
              `Unidad de la subreceta ${index + 1}`,
              sub.unit,
              (unit) => setSub(index, { unit }),
            )}
            <label>
              Modo de la subreceta {index + 1}
              <select
                className="ml-2"
                value={sub.mode}
                onChange={(e) =>
                  setSub(index, {
                    mode: e.target.value === 'stored' ? 'stored' : 'virtual',
                  })
                }
              >
                <option value="stored">Almacenada (sale de existencias)</option>
                <option value="virtual">Virtual (se expande)</option>
              </select>
            </label>
            <button
              type="button"
              className="min-h-11"
              onClick={() =>
                setForm({
                  ...form,
                  subrecipes: form.subrecipes.filter((_, i) => i !== index),
                })
              }
            >
              Quitar subreceta {index + 1}
            </button>
          </div>
        ))}
        <button
          type="button"
          className="min-h-11"
          disabled={
            form.subrecipes.length >= 30 || subrecipeOptions.length === 0
          }
          onClick={() =>
            setForm({
              ...form,
              subrecipes: [
                ...form.subrecipes,
                { versionId: '', qty: '', unit: 'kg', mode: 'stored' },
              ],
            })
          }
        >
          Agregar subreceta
        </button>
        {subrecipeOptions.length === 0 && (
          <p>No hay otras recetas publicadas para usar como subreceta.</p>
        )}
      </fieldset>

      <button type="submit" className="min-h-11" disabled={!online}>
        Guardar borrador
      </button>
      {!online && <p role="status">Sin conexión: no se puede guardar.</p>}
    </form>
  );
}
