'use client';

import { useActionState } from 'react';
import { updateCatalogLifecycle } from './actions';
import type { CatalogKind } from '../../../lib/catalog';

export function CatalogLifecycleForm({
  kind,
  tenant,
  item,
  operation,
}: {
  kind: CatalogKind;
  tenant: string;
  item: { id: string; name: string; version: string };
  operation: 'archive' | 'activate';
}) {
  const [result, action, pending] = useActionState(
    updateCatalogLifecycle.bind(
      null,
      kind,
      tenant,
      item.id,
      item.version,
      operation,
    ),
    null,
  );
  return (
    <form action={action} className="grid gap-2">
      <input type="hidden" name="item" value={item.id} />
      <button className="justify-self-start underline" disabled={pending}>
        {operation === 'archive'
          ? `Confirmar archivo de ${item.name}`
          : `Activar ${item.name}`}
      </button>
      {result?.error && <p role="alert">{result.error}</p>}
      {result?.savedId && <p role="status">Estado actualizado.</p>}
    </form>
  );
}
