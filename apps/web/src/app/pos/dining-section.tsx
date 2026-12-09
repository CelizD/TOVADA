import type { activeAuth } from '../../lib/auth';
import {
  diningFloor,
  diningReservationPage,
  type DiningReservation,
} from '../../lib/dining-api';
import { DiningPanel } from './dining-panel';

type Auth = NonNullable<Awaited<ReturnType<typeof activeAuth>>>;

export async function DiningSection({
  auth,
  tenant,
  branch,
}: {
  auth: Auth;
  tenant: string;
  branch: string;
}) {
  const api = auth.client.schema('api');
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const floor = await api.rpc('dining_floor', scope);
  // Without tables.read there is no floor plan for this person: stay out of the way.
  if (floor.error?.code === '42501') return null;
  const parsed = diningFloor.safeParse(floor.data);
  if (floor.error || !parsed.success)
    return <p role="alert">No se pudo consultar el plano de mesas.</p>;
  const from = new Date(Date.now() - 6 * 3600_000).toISOString();
  const [agenda, manage, assign, write] = await Promise.all([
    api.rpc('list_reservations', {
      ...scope,
      p_from: from,
      p_to: null,
      p_after_start: null,
      p_after_id: null,
      p_limit: 50,
    }),
    api.rpc('has_permission', { ...scope, p_permission: 'tables.manage' }),
    api.rpc('has_permission', { ...scope, p_permission: 'tables.assign' }),
    api.rpc('has_permission', {
      ...scope,
      p_permission: 'reservations.write',
    }),
  ]);
  let reservations: DiningReservation[] | null = [];
  if (agenda.error?.code === '42501') reservations = null;
  else {
    const page = diningReservationPage.safeParse(agenda.data);
    if (agenda.error || !page.success)
      return <p role="alert">No se pudo consultar la agenda.</p>;
    reservations = page.data.items;
  }
  return (
    <DiningPanel
      tenant={tenant}
      branch={branch}
      floor={parsed.data}
      reservations={reservations}
      canManage={manage.data === true}
      canAssign={assign.data === true}
      canWrite={write.data === true}
    />
  );
}
