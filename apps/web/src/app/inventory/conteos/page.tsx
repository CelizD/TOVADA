import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { inventoryWarehouses } from '../../../lib/inventory-api';
import { CountBoard } from './board';

export const dynamic = 'force-dynamic';

export default async function CountsPage() {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const assurance = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (
    assurance.error ||
    (assurance.data.nextLevel === 'aal2' &&
      assurance.data.currentLevel !== 'aal2')
  )
    redirect('/auth');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected') redirect('/contexto');
  const tenant = context.branch.tenant_id;
  const branch = context.branch.branch_id;
  const api = auth.client.schema('api');
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const [warehouses, adjust] = await Promise.all([
    api.rpc('list_warehouses', scope),
    api.rpc('has_permission', { ...scope, p_permission: 'stock.adjust' }),
  ]);
  const parsed = inventoryWarehouses.safeParse(warehouses.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/inventory">Volver al inventario</Link>
      <h1>Conteo físico</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {warehouses.error?.code === '42501' ? (
        <p>No tienes permiso para ver los almacenes de esta sucursal.</p>
      ) : warehouses.error || !parsed.success ? (
        <p role="alert">No se pudieron cargar los almacenes.</p>
      ) : adjust.data !== true ? (
        <p>No tienes permiso para contar o ajustar inventario.</p>
      ) : (
        <CountBoard
          tenant={tenant}
          branch={branch}
          warehouses={parsed.data.warehouses.filter(
            (w) => w.status === 'active',
          )}
        />
      )}
    </main>
  );
}
