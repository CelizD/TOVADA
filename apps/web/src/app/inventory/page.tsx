import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../lib/auth';
import { currentBranchContext } from '../../lib/branch-context';
import {
  inventoryAdjustments,
  inventoryBalances,
  inventoryExpiryAlerts,
} from '../../lib/inventory-api';
import { InventoryBoard } from './board';

export const dynamic = 'force-dynamic';

export default async function InventoryPage() {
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
  const [balances, alerts, pending, adjust, approve] = await Promise.all([
    api.rpc('list_stock_balances', {
      ...scope,
      p_warehouse_id: null,
      p_after_id: null,
      p_limit: 100,
    }),
    api.rpc('list_expiry_alerts', { ...scope, p_warehouse_id: null }),
    api.rpc('list_adjustments', {
      ...scope,
      p_status: 'pending',
      p_count_id: null,
      p_after_seq: null,
      p_limit: 50,
    }),
    api.rpc('has_permission', { ...scope, p_permission: 'stock.adjust' }),
    api.rpc('has_permission', { ...scope, p_permission: 'stock.approve' }),
  ]);
  const parsedBalances = inventoryBalances.safeParse(balances.data);
  const parsedAlerts = inventoryExpiryAlerts.safeParse(alerts.data);
  const parsedPending = inventoryAdjustments.safeParse(pending.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/pos">Volver al punto de venta</Link>
      <h1>Inventario</h1>
      <nav aria-label="Secciones de inventario" className="flex gap-4">
        <Link href="/inventory/conteos">Conteo físico</Link>
        <Link href="/inventory/recetas">Recetas</Link>
        <Link href="/inventory/produccion">Producción</Link>
        <Link href="/inventory/administracion">Administración</Link>
      </nav>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {balances.error?.code === '42501' ? (
        <p>No tienes permiso para ver el inventario de esta sucursal.</p>
      ) : balances.error || !parsedBalances.success || !parsedAlerts.success ? (
        <p role="alert">No se pudo cargar el inventario.</p>
      ) : (
        <InventoryBoard
          tenant={tenant}
          branch={branch}
          userId={auth.user.id}
          initialBalances={parsedBalances.data}
          initialAlerts={parsedAlerts.data}
          initialPending={parsedPending.success ? parsedPending.data : null}
          canAdjust={adjust.data === true}
          canApprove={approve.data === true}
        />
      )}
    </main>
  );
}
