'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import {
  branchSettingsVersion,
  operatingSettings,
} from '../../../lib/operating-settings';

const branchUpdate = operatingSettings.extend({
  tenantId: z.uuid(),
  branchId: z.uuid(),
  version: branchSettingsVersion,
});

type Draft = { currency: string; timezone: string; cutoff: string };

export type BranchSettingsState = {
  draft: Draft;
  version: string;
} & ({ error: string } | { saved: true });

export async function saveBranchSettings(
  tenantId: string,
  branchId: string,
  _previous: BranchSettingsState | null,
  form: FormData,
): Promise<BranchSettingsState> {
  const draft = {
    currency: String(form.get('currency') ?? '').slice(0, 4),
    timezone: String(form.get('timezone') ?? '').slice(0, 101),
    cutoff: String(form.get('cutoff') ?? '').slice(0, 6),
  };
  const submittedVersion = branchSettingsVersion.safeParse(form.get('version'));
  const failed = { draft, version: submittedVersion.data ?? '' };
  const input = branchUpdate.safeParse({
    ...draft,
    tenantId,
    branchId,
    version: submittedVersion.data,
  });
  if (!input.success)
    return {
      ...failed,
      error: 'Revisa la moneda, la zona horaria y el corte.',
    };

  const auth = await activeAuth();
  if (!auth)
    return {
      ...failed,
      error: 'Vuelve a iniciar sesión para guardar los cambios.',
    };

  const { data, error } = await auth.client
    .schema('api')
    .rpc('update_branch_operating_settings', {
      p_tenant_id: input.data.tenantId,
      p_branch_id: input.data.branchId,
      p_expected_version: input.data.version,
      p_currency: input.data.currency,
      p_timezone: input.data.timezone,
      p_cutoff: input.data.cutoff,
    });
  if (error?.code === 'PT409')
    return {
      ...failed,
      error:
        'La sucursal cambió desde que abriste el formulario. Recarga la página y revisa la configuración.',
    };
  if (error?.code === '42501')
    return {
      ...failed,
      error:
        'Tu sesión o tus permisos cambiaron. Vuelve a Mi cuenta para verificar el acceso.',
    };
  if (error?.code === 'PT422')
    return {
      ...failed,
      error: 'Introduce una zona horaria válida, por ejemplo America/Tijuana.',
    };

  const version = branchSettingsVersion.safeParse(data);
  if (error || !version.success)
    return {
      ...failed,
      error:
        'No se pudo confirmar el guardado. Recarga la página para comprobar los cambios.',
    };

  revalidatePath('/settings/branches');
  const { currency, timezone, cutoff } = input.data;
  return {
    draft: { currency, timezone, cutoff },
    version: version.data,
    saved: true,
  };
}
