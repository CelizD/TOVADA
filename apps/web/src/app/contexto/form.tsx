'use client';

import { useActionState, useState } from 'react';
import { selectBranchContext } from './actions';

export type ContextCompany = {
  id: string;
  label: string;
  branches: { id: string; label: string }[];
};

export function BranchContextForm({
  companies,
  active,
}: {
  companies: ContextCompany[];
  active: { tenantId: string; branchId: string } | null;
}) {
  const [message, submit, pending] = useActionState(selectBranchContext, null);
  const [tenantId, setTenantId] = useState(active?.tenantId ?? '');
  const [branchId, setBranchId] = useState(active?.branchId ?? '');
  const branches =
    companies.find((company) => company.id === tenantId)?.branches ?? [];

  return (
    <form action={submit} className="grid max-w-md gap-3">
      <label htmlFor="context-tenant">Empresa</label>
      <select
        className="rounded border p-2"
        id="context-tenant"
        name="tenantId"
        required
        value={tenantId}
        onChange={(event) => {
          setTenantId(event.currentTarget.value);
          setBranchId('');
        }}
      >
        <option value="" disabled>
          Selecciona una empresa
        </option>
        {companies.map((company) => (
          <option key={company.id} value={company.id}>
            {company.label}
          </option>
        ))}
      </select>
      <label htmlFor="context-branch">Sucursal</label>
      <select
        className="rounded border p-2"
        id="context-branch"
        name="branchId"
        required
        disabled={branches.length === 0}
        value={branchId}
        onChange={(event) => setBranchId(event.currentTarget.value)}
      >
        <option value="" disabled>
          Selecciona una sucursal
        </option>
        {branches.map((branch) => (
          <option key={branch.id} value={branch.id}>
            {branch.label}
          </option>
        ))}
      </select>
      <button
        className="justify-self-start underline"
        disabled={pending || !branchId}
      >
        {pending ? 'Cambiando…' : 'Usar esta sucursal'}
      </button>
      {message && <p role="alert">{message}</p>}
    </form>
  );
}
