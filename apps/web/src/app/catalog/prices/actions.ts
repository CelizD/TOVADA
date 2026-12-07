'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';

const base = z.object({
  effective: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/),
});
const input = z.discriminatedUnion('operation', [
  base.extend({
    operation: z.literal('price'),
    scope: z.enum(['base', 'branch', 'inherit']),
    amount: z.string().regex(/^(0|[1-9][0-9]{0,13})(\.[0-9]{1,2})?$|^$/),
    currency: z.enum(['MXN', 'USD']),
  }),
  base.extend({
    operation: z.literal('availability'),
    channel: z.enum(['pos', 'qr', 'web', 'delivery']),
    enabled: z.enum(['true', 'false']),
  }),
]);

export type RevisionResult = { message: string; saved?: true } | null;

export async function scheduleCatalogRevision(
  target: { tenant: string; branch: string; variant: string; version: string },
  _previous: RevisionResult,
  form: FormData,
): Promise<RevisionResult> {
  const parsed = input.safeParse(Object.fromEntries(form));
  if (!parsed.success)
    return { message: 'Revisa la configuración y la fecha de vigencia.' };
  const data = parsed.data;
  const effective = `${data.effective}:00Z`;
  if (
    !z.iso.datetime().safeParse(effective).success ||
    Number.isNaN(Date.parse(effective))
  )
    return { message: 'Introduce una fecha UTC válida.' };
  if (data.operation === 'price' && data.scope !== 'inherit' && !data.amount)
    return { message: 'Indica un importe para el precio.' };

  const auth = await activeAuth();
  if (!auth) return { message: 'Vuelve a iniciar sesión para guardar.' };
  const context = await currentBranchContext(auth);
  if (
    context.status !== 'selected' ||
    context.branch.tenant_id !== target.tenant ||
    context.branch.branch_id !== target.branch
  )
    return { message: 'La sucursal activa cambió. Recarga la página.' };

  const price = data.operation === 'price';
  const result = await auth.client
    .schema('api')
    .rpc('schedule_variant_revision', {
      p_tenant_id: target.tenant,
      p_variant_id: target.variant,
      p_branch_id: price && data.scope === 'base' ? null : target.branch,
      p_expected_version: target.version,
      p_effective_at: effective,
      p_currency: price ? data.currency : null,
      p_amount: price && data.scope !== 'inherit' ? data.amount : null,
      p_channel: price ? null : data.channel,
      p_enabled: price ? null : data.enabled === 'true',
    });
  if (result.error?.code === '42501')
    return { message: 'Tu sesión o permisos cambiaron. Vuelve a Mi cuenta.' };
  if (result.error?.code === 'PT409')
    return {
      message:
        'La variante cambió o ya existe una revisión para esa vigencia. Recarga y revisa el historial.',
    };
  if (result.error?.code === 'PT422')
    return { message: 'Verifica el importe y que la vigencia sea futura.' };
  if (result.error || !z.uuid().safeParse(result.data).success)
    return {
      message:
        'No se pudo confirmar la revisión. Consulta el historial antes de reintentar.',
    };

  revalidatePath('/catalog/prices');
  return { message: 'Revisión guardada.', saved: true };
}
