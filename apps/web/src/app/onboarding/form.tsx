'use client';

import { useActionState } from 'react';
import { onboardCompany } from './actions';

export function OnboardingForm({ requestId }: { requestId: string }) {
  const [state, submit, pending] = useActionState(onboardCompany, null);
  if (state && 'created' in state) {
    return <p role="status">Empresa y sucursal creadas correctamente.</p>;
  }
  const values = state?.values;
  return (
    <form action={submit} className="grid max-w-md gap-3">
      <input type="hidden" name="requestId" value={requestId} />
      <label htmlFor="name">Nombre de la empresa</label>
      <input
        className="rounded border p-2"
        id="name"
        name="name"
        minLength={2}
        maxLength={100}
        defaultValue={values?.name}
        required
      />
      <label htmlFor="slug">Identificador de la empresa</label>
      <input
        className="rounded border p-2"
        id="slug"
        name="slug"
        minLength={3}
        maxLength={48}
        pattern="[a-z0-9][a-z0-9\-]{1,46}[a-z0-9]"
        defaultValue={values?.slug}
        aria-describedby="slug-hint"
        required
      />
      <p id="slug-hint">
        Usa letras minúsculas, números o guiones, sin espacios.
      </p>
      <label htmlFor="branchName">Nombre de la primera sucursal</label>
      <input
        className="rounded border p-2"
        id="branchName"
        name="branchName"
        minLength={2}
        maxLength={100}
        defaultValue={values?.branchName}
        required
      />
      <label htmlFor="currency">Moneda base</label>
      <select
        className="rounded border p-2"
        id="currency"
        name="currency"
        defaultValue={values?.currency ?? ''}
        required
      >
        <option value="" disabled>
          Selecciona una moneda
        </option>
        <option value="MXN">MXN · Peso mexicano</option>
        <option value="USD">USD · Dólar estadounidense</option>
      </select>
      <label htmlFor="timezone">Zona horaria IANA de la sucursal</label>
      <input
        className="rounded border p-2"
        id="timezone"
        name="timezone"
        placeholder="America/Tijuana"
        maxLength={100}
        defaultValue={values?.timezone}
        required
      />
      <label htmlFor="cutoff">Hora local de corte operativo</label>
      <input
        className="rounded border p-2"
        id="cutoff"
        name="cutoff"
        type="time"
        defaultValue={values?.cutoff}
        required
      />
      {state?.error && <p role="alert">{state.error}</p>}
      <button className="justify-self-start underline" disabled={pending}>
        {pending ? 'Creando empresa…' : 'Crear empresa'}
      </button>
    </form>
  );
}
