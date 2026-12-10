import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import {
  inventoryBalances,
  inventoryItems,
  inventoryPolicy,
  inventoryWarehouses,
} from '../../../lib/inventory-api';
import { AdminBoard } from './board';

export const dynamic = 'force-dynamic';

export default async function InventoryAdminPage() {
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
  const [warehouses, items, balances, policy, manageWarehouses, manage, move] =
    await Promise.all([
      api.rpc('list_warehouses', scope),
      api.rpc('list_stock_items', {
        ...scope,
        p_after_sku: null,
        p_after_id: null,
        p_limit: 100,
      }),
      api.rpc('list_stock_balances', {
        ...scope,
        p_warehouse_id: null,
        p_after_id: null,
        p_limit: 100,
      }),
      api.rpc('get_stock_policy', scope),
      api.rpc('has_permission', {
        ...scope,
        p_permission: 'warehouses.manage',
      }),
      api.rpc('has_permission', { ...scope, p_permission: 'stock.manage' }),
      api.rpc('has_permission', { ...scope, p_permission: 'stock.move' }),
    ]);
  const w = inventoryWarehouses.safeParse(warehouses.data);
  const i = inventoryItems.safeParse(items.data);
  const b = inventoryBalances.safeParse(balances.data);
  const p = inventoryPolicy.safeParse(policy.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/inventory">Volver al inventario</Link>
      <h1>Administración de inventario</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {warehouses.error?.code === '42501' ? (
        <p>
          No tienes permiso para administrar el inventario de esta sucursal.
        </p>
      ) : !w.success || !i.success || !b.success ? (
        <p role="alert">No se pudo cargar la administración de inventario.</p>
      ) : (
        <AdminBoard
          tenant={tenant}
          branch={branch}
          initial={{
            warehouses: w.data.warehouses,
            items: i.data.items,
            balances: b.data.balances,
            policy: p.success ? p.data : null,
          }}
          canWarehouses={manageWarehouses.data === true}
          canManage={manage.data === true}
          canMove={move.data === true}
        />
      )}
    </main>
  );
}
