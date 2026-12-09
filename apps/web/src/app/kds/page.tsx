import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../lib/auth';
import { currentBranchContext } from '../../lib/branch-context';
import { kdsListing } from '../../lib/kds-api';
import { KdsBoard } from './board';

export const dynamic = 'force-dynamic';

export default async function KdsPage() {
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
  const [listing, operate, recover] = await Promise.all([
    api.rpc('list_kitchen_tickets', {
      ...scope,
      p_station_id: null,
      p_status: null,
      p_limit: 100,
    }),
    api.rpc('has_permission', { ...scope, p_permission: 'kds.operate' }),
    api.rpc('has_permission', { ...scope, p_permission: 'kds.recover' }),
  ]);
  const parsed = kdsListing.safeParse(listing.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/pos">Volver al punto de venta</Link>
      <h1>Cocina</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {listing.error?.code === '42501' ? (
        <p>No tienes permiso para ver las estaciones de cocina.</p>
      ) : listing.error || !parsed.success ? (
        <p role="alert">No se pudo cargar la cola de cocina.</p>
      ) : (
        <KdsBoard
          tenant={tenant}
          branch={branch}
          initial={parsed.data}
          canOperate={operate.data === true}
          canRecover={recover.data === true}
        />
      )}
    </main>
  );
}
