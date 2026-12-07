'use client';

import { startTransition, useActionState, type ReactNode } from 'react';
import { configurePriceList } from './actions';

export function PriceListForm({
  target,
  operation,
  label,
  children,
}: {
  target: Parameters<typeof configurePriceList>[0];
  operation: 'list' | 'assign';
  label: string;
  children: ReactNode;
}) {
  const [result, submit, pending] = useActionState(
    configurePriceList.bind(null, target),
    null,
  );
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
      <fieldset className="grid gap-3" disabled={pending}>
        <legend className="font-semibold">{label}</legend>
        <input type="hidden" name="operation" value={operation} />
        {children}
        <button className="justify-self-start underline">
          {pending
            ? 'Guardando…'
            : operation === 'list'
              ? 'Crear lista'
              : 'Asignar precio'}
        </button>
      </fieldset>
      {result && (
        <p role={result.saved ? 'status' : 'alert'}>{result.message}</p>
      )}
    </form>
  );
}
