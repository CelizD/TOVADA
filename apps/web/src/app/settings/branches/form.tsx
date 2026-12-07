'use client';

import { useActionState, useState } from 'react';
import { saveBranchSettings } from './actions';

type BranchSettings = {
  tenantId: string;
  branchId: string;
  currency: string;
  timezone: string;
  cutoff: string;
  version: string;
};

export function BranchSettingsForm(settings: BranchSettings) {
  const [state, submit, pending] = useActionState(
    saveBranchSettings.bind(null, settings.tenantId, settings.branchId),
    null,
  );
  const [initialVersion] = useState(settings.version);
  const values = state?.draft ?? settings;

  return (
    <form action={submit} className="grid max-w-md gap-3">
      <input
        type="hidden"
        name="version"
        value={state?.version || initialVersion}
      />
      <label className="grid gap-1">
        Moneda de operación
        <select
          name="currency"
          className="rounded border p-2"
          defaultValue={values.currency}
          required
        >
          <option value="MXN">MXN · Peso mexicano</option>
          <option value="USD">USD · Dólar estadounidense</option>
        </select>
      </label>
      <label className="grid gap-1">
        Zona horaria IANA
        <input
          name="timezone"
          className="rounded border p-2"
          defaultValue={values.timezone}
          maxLength={100}
          required
        />
      </label>
      <label className="grid gap-1">
        Hora local de corte operativo
        <input
          name="cutoff"
          className="rounded border p-2"
          type="time"
          defaultValue={values.cutoff}
          required
        />
      </label>
      <button className="justify-self-start underline" disabled={pending}>
        {pending ? 'Guardando…' : 'Guardar configuración'}
      </button>
      {state && 'error' in state && <p role="alert">{state.error}</p>}
      {state && 'saved' in state && (
        <p role="status">Configuración guardada.</p>
      )}
    </form>
  );
}
