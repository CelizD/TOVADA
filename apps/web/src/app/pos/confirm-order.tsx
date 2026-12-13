'use client';

import { startTransition, useActionState, useRef } from 'react';
import type { PosDraftEdit } from '../../lib/pos-order';
import { confirmPosOrder } from './actions';
import { useHydrated, useOnline } from './use-online';

export function ConfirmOrder({
  tenant,
  branch,
  order,
}: {
  tenant: string;
  branch: string;
  order: PosDraftEdit;
}) {
  const [state, submit, pending] = useActionState(
    confirmPosOrder.bind(null, tenant, branch, order),
    null,
  );
  const attempt = useRef<string | null>(null);
  const online = useOnline();
  const hydrated = useHydrated();

  function submitConfirmation() {
    if (!navigator.onLine) return;
    const storageKey = [
      'pos-confirm',
      tenant,
      branch,
      order.id,
      order.version,
    ].join(':');
    attempt.current ??= crypto.randomUUID();
    try {
      const previous = sessionStorage.getItem(storageKey);
      if (previous) attempt.current = previous;
      sessionStorage.setItem(storageKey, attempt.current);
    } catch {
      // The current form can still reuse the key if session storage is unavailable.
    }
    const form = new FormData();
    form.set('key', attempt.current);
    startTransition(() => submit(form));
  }

  return (
    <details className="space-y-3">
      <summary className="min-h-11 cursor-pointer underline">
        Confirmar pedido
      </summary>
      <p>
        Al confirmar se asigna un folio y se reservan las existencias de la
        sucursal.
      </p>
      <button
        type="button"
        className="min-h-11 underline disabled:opacity-50"
        disabled={!hydrated || !online || pending}
        onClick={submitConfirmation}
      >
        {pending ? 'Confirmando…' : 'Confirmar y reservar'}
      </button>
      {!online && (
        <p role="status">
          Sin conexión. Vuelve a intentar al recuperar la conexión.
        </p>
      )}
      {state?.error && <p role="alert">{state.error}</p>}
    </details>
  );
}
