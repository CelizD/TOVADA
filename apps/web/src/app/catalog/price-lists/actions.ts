'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';

const utc = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/)
  .transform((value) => `${value}:00Z`)
  .pipe(z.iso.datetime());
const input = z.discriminatedUnion('operation', [
  z.object({
    operation: z.literal('list'),
    name: z.string().trim().min(2).max(100),
    currency: z.enum(['MXN', 'USD']),
    priority: z
      .string()
      .regex(/^([1-9]|[1-9][0-9]|100)$/)
      .transform(Number),
    from: utc,
    to: z.union([utc, z.literal('')]),
  }),
  z.object({
    operation: z.literal('assign'),
    listId: z.uuid(),
    amount: z.string().regex(/^(0|[1-9][0-9]{0,13})(\.[0-9]{1,2})?$/),
  }),
]);

export type ListResult = { message: string; saved?: true } | null;

export async function configurePriceList(
  target: {
    tenant: string;
    branch: string;
    variant: { id: string; version: string } | null;
  },
  _previous: ListResult,
  form: FormData,
): Promise<ListResult> {
  const parsed = input.safeParse(Object.fromEntries(form));
  if (!parsed.success)
    return { message: 'Revisa la moneda, la vigencia y los importes.' };
  const data = parsed.data;
  const auth = await activeAuth();
  if (!auth) return { message: 'Vuelve a iniciar sesión para guardar.' };
  const context = await currentBranchContext(auth);
  if (
    context.status !== 'selected' ||
    context.branch.tenant_id !== target.tenant ||
    context.branch.branch_id !== target.branch
  )
    return { message: 'La sucursal activa cambió. Recarga la página.' };

  const creating = data.operation === 'list';
  if (!creating && !target.variant)
    return { message: 'Selecciona una variante.' };
  const { data: id, error } = await auth.client
    .schema('api')
    .rpc('configure_price_list', {
      p_tenant_id: target.tenant,
      p_action: data.operation,
      p_name: creating ? data.name : null,
      p_currency: creating ? data.currency : null,
      p_priority: creating ? data.priority : null,
      p_from: creating ? data.from : null,
      p_to: creating && data.to ? data.to : null,
      p_list_id: creating ? null : data.listId,
      p_branch_id: creating ? null : target.branch,
      p_variant_id: creating ? null : target.variant?.id,
      p_expected_version: creating ? null : target.variant?.version,
      p_amount: creating ? null : data.amount,
    });
  if (error?.message === 'price_list_priority_conflict')
    return {
      message:
        'Ya hay una lista con la misma prioridad y vigencia para esta variante, moneda y sucursal.',
    };
  if (error?.code === 'PT409')
    return {
      message:
        'La variante cambió o ya tiene un precio en esa lista. Recarga la página.',
    };
  if (error?.code === 'PT422')
    return {
      message: 'Verifica el importe y que la lista comience en el futuro.',
    };
  if (error?.code === '42501')
    return {
      message: 'No tienes permiso para actualizar las listas de precios.',
    };
  if (error || !z.uuid().safeParse(id).success)
    return { message: 'No se pudo confirmar el guardado. Recarga la página.' };

  revalidatePath('/catalog/price-lists');
  return {
    message: creating ? 'Lista guardada.' : 'Precio de lista asignado.',
    saved: true,
  };
}
