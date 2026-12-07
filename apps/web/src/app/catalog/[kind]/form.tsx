'use client';

import { startTransition, useActionState, useState } from 'react';
import {
  catalogSections,
  type CatalogItem,
  type CatalogKind,
} from '../../../lib/catalog';
import { createCatalogItem } from './actions';

function CatalogFields({
  kind,
  parents,
}: {
  kind: CatalogKind;
  parents: CatalogItem[];
}) {
  const [name, setName] = useState('');
  const [parent, setParent] = useState('');
  const [sku, setSku] = useState('');
  const [type, setType] = useState('prepared');
  const [description, setDescription] = useState('');
  return (
    <>
      <label className="grid gap-1">
        Nombre
        <input
          className="rounded border p-2"
          name="name"
          value={name}
          onChange={(event) => setName(event.currentTarget.value)}
          minLength={2}
          maxLength={100}
          required
        />
      </label>
      <label className="grid gap-1">
        {catalogSections[kind].parentLabel}
        <select
          className="rounded border p-2"
          name="parentId"
          value={parent}
          onChange={(event) => setParent(event.currentTarget.value)}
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
            value={sku}
            onChange={(event) => setSku(event.currentTarget.value)}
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
              value={type}
              onChange={(event) => setType(event.currentTarget.value)}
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
              value={description}
              onChange={(event) => setDescription(event.currentTarget.value)}
              maxLength={500}
            />
          </label>
        </>
      )}
    </>
  );
}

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
  const saved = result?.savedId;
  return (
    <form
      action={submit}
      className="grid max-w-md gap-3"
      onSubmit={(event) => {
        event.preventDefault();
        const data = new FormData(event.currentTarget);
        startTransition(() => submit(data));
      }}
    >
      <fieldset disabled={pending} className="grid gap-3">
        <legend className="font-semibold">{catalogSections[kind].label}</legend>
        <CatalogFields key={saved} kind={kind} parents={parents} />
        <button className="justify-self-start underline">
          {pending ? 'Guardando…' : 'Guardar borrador'}
        </button>
      </fieldset>
      {result?.error && <p role="alert">{result.error}</p>}
      {result?.savedId && !result.error && (
        <p role="status">Borrador guardado.</p>
      )}
    </form>
  );
}
