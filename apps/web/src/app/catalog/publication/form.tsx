'use client';

import { startTransition, useActionState, type ReactNode } from 'react';
import { savePublication } from './actions';

export function PublicationForm({
  target,
  operation,
  label,
  button,
  children,
}: {
  target: Parameters<typeof savePublication>[0];
  operation: 'rule' | 'publish';
  label: string;
  button: string;
  children: ReactNode;
}) {
  const [result, submit, pending] = useActionState(
    savePublication.bind(null, target),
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
          {pending ? 'Guardando…' : button}
        </button>
      </fieldset>
      {result && (
        <p role={result.saved ? 'status' : 'alert'}>{result.message}</p>
      )}
    </form>
  );
}
