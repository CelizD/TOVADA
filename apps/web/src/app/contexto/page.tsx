import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../lib/auth';
import {
  currentBranchContext,
  listBranchContexts,
} from '../../lib/branch-context';
import { BranchContextForm, type ContextCompany } from './form';

export const dynamic = 'force-dynamic';

export default async function BranchContextPage() {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const { data, error } =
    await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (error || (data.nextLevel === 'aal2' && data.currentLevel !== 'aal2'))
    redirect('/auth');

  const [rows, current] = await Promise.all([
    listBranchContexts(auth),
    currentBranchContext(auth),
  ]);

  const companies = new Map<string, ContextCompany>();
  for (const row of rows ?? []) {
    const company = companies.get(row.tenant_id) ?? {
      id: row.tenant_id,
      label: `${row.tenant_name} (${row.tenant_slug})`,
      branches: [],
    };
    company.branches.push({
      id: row.branch_id,
      label: `${row.branch_name} (${row.branch_code})`,
    });
    companies.set(row.tenant_id, company);
  }

  const options = [...companies.values()].sort((left, right) =>
    left.label.localeCompare(right.label, 'es-MX'),
  );
  for (const company of options) {
    company.branches.sort((left, right) =>
      left.label.localeCompare(right.label, 'es-MX'),
    );
  }
  const active = current.status === 'selected' ? current.branch : null;

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/auth">Volver a Mi cuenta</Link>
      <h1>Empresa y sucursal</h1>
      {active && (
        <>
          <p role="status">
            Contexto activo: {active.tenant_name} · {active.branch_name}
          </p>
          <Link className="underline" href="/settings/branches">
            Abrir configuración de sucursal
          </Link>
          <Link className="underline" href="/catalog/products">
            Abrir catálogo
          </Link>
        </>
      )}
      {current.status === 'denied' && (
        <p role="alert">
          La sucursal anterior ya no está disponible. Elige otra.
        </p>
      )}
      {rows === null || current.status === 'unavailable' ? (
        <p role="alert">
          No se pudo consultar el acceso a las sucursales. Vuelve a cargar la
          página.
        </p>
      ) : options.length === 0 ? (
        <p>
          Todavía no tienes empresas y sucursales disponibles.{' '}
          <Link className="underline" href="/onboarding">
            Da de alta una empresa
          </Link>
          .
        </p>
      ) : (
        <BranchContextForm
          key={active?.branch_id ?? 'unselected'}
          companies={options}
          active={
            active
              ? { tenantId: active.tenant_id, branchId: active.branch_id }
              : null
          }
        />
      )}
    </main>
  );
}
