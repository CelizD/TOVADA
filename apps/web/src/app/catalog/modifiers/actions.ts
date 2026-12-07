'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';

const name = z.string().trim().min(2).max(100);
const limit = z
  .string()
  .regex(/^([0-9]|[1-9][0-9]|100)$/)
  .transform(Number);
const actionInput = z.discriminatedUnion('operation', [
  z.object({ operation: z.literal('group'), name, min: limit, max: limit }),
  z.object({
    operation: z.literal('option'),
    name,
    delta: z.string().regex(/^(0|[1-9][0-9]{0,13})(\.[0-9]{1,2})?$/),
    currency: z.enum(['MXN', 'USD']),
  }),
  z.object({ operation: z.literal('assign'), first: z.uuid() }),
  z.object({
    operation: z.literal('exclude'),
    first: z.uuid(),
    second: z.uuid(),
  }),
]);

export type ModifierResult = { message: string; saved?: true } | null;

export async function saveModifier(
  tenantId: string,
  group: { id: string; version: string } | null,
  _previous: ModifierResult,
  form: FormData,
): Promise<ModifierResult> {
  const parsed = actionInput.safeParse(Object.fromEntries(form));
  if (!parsed.success) return { message: 'Revisa los campos del formulario.' };
  const data = parsed.data;
  if ((data.operation === 'group') === (group !== null)) {
    return { message: 'Vuelve a abrir el formulario y revisa el grupo.' };
  }
  const auth = await activeAuth();
  if (!auth) return { message: 'Vuelve a iniciar sesión para guardar.' };
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected' || context.branch.tenant_id !== tenantId)
    return { message: 'La empresa activa cambió. Recarga la página.' };

  const result = await auth.client.schema('api').rpc('configure_modifier', {
    p_tenant_id: tenantId,
    p_action: data.operation,
    p_group_id: group?.id ?? null,
    p_expected_version: group?.version ?? null,
    p_name: 'name' in data ? data.name : null,
    p_min: data.operation === 'group' ? data.min : null,
    p_max: data.operation === 'group' ? data.max : null,
    p_delta: data.operation === 'option' ? data.delta : null,
    p_currency: data.operation === 'option' ? data.currency : null,
    p_first: 'first' in data ? data.first : null,
    p_second: 'second' in data ? data.second : null,
  });
  if (result.error?.code === '42501')
    return { message: 'Tu sesión o permisos cambiaron. Vuelve a Mi cuenta.' };
  if (result.error?.code === 'PT409')
    return {
      message:
        'El registro ya existe o el grupo cambió. Recarga y revisa los datos.',
    };
  if (result.error?.code === 'PT422')
    return {
      message: 'Revisa los límites, el recargo y las referencias que elegiste.',
    };
  if (result.error || !z.uuid().safeParse(result.data).success)
    return {
      message:
        'No se pudo confirmar el guardado. Consulta la lista antes de reintentar.',
    };
  revalidatePath('/catalog/modifiers');
  return { message: 'Cambio guardado.', saved: true };
}
