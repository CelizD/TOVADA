import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import {
  inventoryBalances,
  inventoryProductionOrders,
  inventoryRecipes,
  inventoryWarehouses,
} from '../../../lib/inventory-api';
import { ProductionBoard } from './board';

export const dynamic = 'force-dynamic';

export default async function ProductionPage() {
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
  const [orders, recipes, warehouses, balances, move] = await Promise.all([
    api.rpc('list_production_orders', {
      ...scope,
      p_after_created: null,
      p_after_id: null,
      p_limit: 20,
    }),
    api.rpc('list_recipes', {
      ...scope,
      p_after_name: null,
      p_after_id: null,
      p_limit: 100,
    }),
    api.rpc('list_warehouses', scope),
    api.rpc('list_stock_balances', {
      ...scope,
      p_warehouse_id: null,
      p_after_id: null,
      p_limit: 100,
    }),
    api.rpc('has_permission', { ...scope, p_permission: 'stock.move' }),
  ]);
  const o = inventoryProductionOrders.safeParse(orders.data);
  const r = inventoryRecipes.safeParse(recipes.data);
  const w = inventoryWarehouses.safeParse(warehouses.data);
  const b = inventoryBalances.safeParse(balances.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/inventory">Volver al inventario</Link>
      <h1>Producción</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {orders.error?.code === '42501' ? (
        <p>No tienes permiso para ver la producción de esta sucursal.</p>
      ) : orders.error ||
        !o.success ||
        !r.success ||
        !w.success ||
        !b.success ? (
        <p role="alert">No se pudo cargar la producción.</p>
      ) : (
        <ProductionBoard
          tenant={tenant}
          branch={branch}
          canProduce={move.data === true}
          orders={o.data.orders}
          recipes={r.data.recipes.filter(
            (x) => x.published !== null && x.outputItemId !== null,
          )}
          warehouses={w.data.warehouses.filter((x) => x.status === 'active')}
          balances={b.data.balances.filter((x) => x.lotId === null)}
        />
      )}
    </main>
  );
}
