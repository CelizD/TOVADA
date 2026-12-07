'use client';

import { useActionState } from 'react';
import {
  catalogSections,
  type CatalogItem,
  type CatalogKind,
} from '../../../lib/catalog';
import { createCatalogItem } from './actions';

export function CatalogDraftForm({
  kind,
  tenantId,
  parents,
}: {
  kind: CatalogKind;
  tenantId: string;
  parents: CatalogItem[];
}) {
  const [result, submit, pending] = useActionState(
    createCatalogItem.bind(null, kind, tenantId),
    null,
  );
  const section = catalogSections[kind];
  const values = result && 'error' in result ? result.values : undefined;

  return (
    <form action={submit} className="grid max-w-md gap-3">
      <fieldset disabled={pending} className="grid gap-3">
        <legend className="font-semibold">{section.label}</legend>
        <label className="grid gap-1">
          Nombre
          <input
            className="rounded border p-2"
            name="name"
            defaultValue={values?.name}
            minLength={2}
            maxLength={100}
            required
          />
        </label>
        <label className="grid gap-1">
          {section.parentLabel}
          <select
            className="rounded border p-2"
            name="parentId"
            defaultValue={values?.parentId}
            required={kind !== 'categories'}
          >
            <option value="">
              {kind === 'categories' ? 'Ninguna' : 'Selecciona una opción'}
            </option>
            {parents.map((item) => (
              <option key={item.id} value={item.id}>
                {item.name}
                {item.sku ? ` · ${item.sku}` : ''}
              </option>
            ))}
          </select>
        </label>
        {kind !== 'categories' && (
          <label className="grid gap-1">
            SKU
            <input
              className="rounded border p-2"
              name="sku"
              defaultValue={values?.sku}
              maxLength={64}
              required
            />
          </label>
        )}
        {kind === 'products' && (
          <>
            <label className="grid gap-1">
              Tipo
              <select
                className="rounded border p-2"
                name="type"
                defaultValue={values?.type ?? 'prepared'}
                required
              >
                <option value="prepared">Preparado</option>
                <option value="stocked">Inventariable</option>
                <option value="service">Servicio</option>
              </select>
            </label>
            <label className="grid gap-1">
              Descripción
              <textarea
                className="rounded border p-2"
                name="description"
                defaultValue={values?.description}
                maxLength={500}
              />
            </label>
          </>
        )}
        <button className="justify-self-start underline">
          {pending ? 'Guardando…' : 'Guardar borrador'}
        </button>
      </fieldset>
      {result && 'error' in result && <p role="alert">{result.error}</p>}
      {result && 'saved' in result && <p role="status">Borrador guardado.</p>}
    </form>
  );
}
