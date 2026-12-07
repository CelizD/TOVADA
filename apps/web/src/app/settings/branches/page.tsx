import Link from 'next/link';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { branchSettingsVersion } from '../../../lib/operating-settings';
import { BranchSettingsForm } from './form';

export const dynamic = 'force-dynamic';

const branchSettings = z.object({
  id: z.uuid(),
  tenant_id: z.uuid(),
  tenant_name: z.string(),
  name: z.string(),
  currency: z.string(),
  timezone: z.string(),
  cutoff: z.string(),
  version: branchSettingsVersion,
  operating_date: z.iso.date(),
  can_write: z.boolean(),
});

export default async function BranchSettingsPage() {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const { data, error } =
    await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (error || (data.nextLevel === 'aal2' && data.currentLevel !== 'aal2')) {
    redirect('/auth');
  }

  const context = await currentBranchContext(auth);
  const query = auth.client
    .schema('api')
    .from('my_branch_operating_settings')
    .select()
    .order('tenant_name')
    .order('name')
    .order('id');
  const result =
    context.status === 'selected'
      ? await query
          .eq('tenant_id', context.branch.tenant_id)
          .eq('id', context.branch.branch_id)
      : context.status === 'unselected'
        ? await query
        : null;
  const branches = branchSettings.array().safeParse(result?.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/auth">Volver a Mi cuenta</Link>
      <h1>Configuración de sucursales</h1>
      <Link className="underline" href="/contexto">
        Elegir empresa y sucursal
      </Link>
      {context.status === 'denied' ? (
        <p role="alert">
          La sucursal anterior ya no está disponible. Elige otra.
        </p>
      ) : !result || result.error || !branches.success ? (
        <p role="alert">No se pudo cargar la configuración de sucursales.</p>
      ) : branches.data.length === 0 ? (
        <p>No tienes sucursales con permiso de lectura.</p>
      ) : (
        branches.data.map((branch) => (
          <section key={branch.id} className="space-y-3">
            <h2>
              {branch.tenant_name} · {branch.name}
            </h2>
            <p>
              Día operativo actual{' '}
              <time dateTime={branch.operating_date}>
                {branch.operating_date}
              </time>
            </p>
            {branch.can_write ? (
              <BranchSettingsForm
                tenantId={branch.tenant_id}
                branchId={branch.id}
                currency={branch.currency}
                timezone={branch.timezone}
                cutoff={branch.cutoff}
                version={branch.version}
              />
            ) : (
              <dl>
                <dt>Moneda de operación</dt>
                <dd>{branch.currency}</dd>
                <dt>Zona horaria IANA</dt>
                <dd>{branch.timezone}</dd>
                <dt>Hora local de corte operativo</dt>
                <dd>{branch.cutoff}</dd>
              </dl>
            )}
          </section>
        ))
      )}
    </main>
  );
}
