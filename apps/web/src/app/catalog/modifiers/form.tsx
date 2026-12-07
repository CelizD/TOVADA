'use client';

import {
  startTransition,
  useActionState,
  useEffect,
  useRef,
  type ReactNode,
} from 'react';
import { saveModifier } from './actions';

export function ModifierForm({
  tenantId,
  group,
  operation,
  label,
  children,
}: {
  tenantId: string;
  group: { id: string; version: string } | null;
  operation: 'group' | 'option' | 'assign' | 'exclude';
  label: string;
  children: ReactNode;
}) {
  const [result, action, pending] = useActionState(
    saveModifier.bind(null, tenantId, group),
    null,
  );

  const form = useRef<HTMLFormElement>(null);
  useEffect(() => {
    if (result?.saved) form.current?.reset();
  }, [result]);

  return (
    <form
      action={action}
      className="grid max-w-md gap-3"
      ref={form}
      onSubmit={(event) => {
        event.preventDefault();
        const data = new FormData(event.currentTarget);
        startTransition(() => action(data));
      }}
    >
      <fieldset className="grid gap-3" disabled={pending}>
        <legend className="font-semibold">{label}</legend>
        <input type="hidden" name="operation" value={operation} />
        {children}
        <button className="justify-self-start underline">
          {pending ? 'Guardando…' : 'Guardar'}
        </button>
      </fieldset>
      {result && (
        <p role={result.saved ? 'status' : 'alert'}>{result.message}</p>
      )}
    </form>
  );
}
