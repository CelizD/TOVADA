'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';

const input = z.discriminatedUnion('operation', [
  z.object({
    operation: z.literal('rule'),
    code: z
      .string()
      .trim()
      .regex(/^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$/),
    name: z.string().trim().min(2).max(100),
    jurisdiction: z.string().trim().min(2).max(80),
    kind: z.enum(['transfer', 'exempt']),
    rate: z.string().regex(/^(0|1)(\.[0-9]{1,8})?$/),
    inclusive: z.enum(['true', 'false']),
  }),
  z.object({
    operation: z.literal('publish'),
    variant: z.uuid(),
    rule: z.uuid(),
    channel: z.enum(['pos', 'qr', 'web', 'delivery']),
  }),
]);

export type PublishResult = { message: string; saved?: true } | null;

export async function savePublication(
  target: {
    tenant: string;
    branch: string;
    variant: { id: string; version: string } | null;
  },
  _previous: PublishResult,
  form: FormData,
): Promise<PublishResult> {
  const result = input.safeParse(Object.fromEntries(form));
  if (!result.success)
    return { message: 'Revisa los campos antes de continuar.' };
  const data = result.data;
  const auth = await activeAuth();
  if (!auth) return { message: 'Vuelve a iniciar sesión para guardar.' };
  const context = await currentBranchContext(auth);
  if (
    context.status !== 'selected' ||
    context.branch.tenant_id !== target.tenant ||
    context.branch.branch_id !== target.branch
  )
    return { message: 'La sucursal activa cambió. Recarga la página.' };
  if (data.operation === 'publish' && target.variant?.id !== data.variant)
    return {
      message: 'Vuelve a seleccionar la variante que quieres publicar.',
    };

  const api = auth.client.schema('api');
  const response =
    data.operation === 'rule'
      ? await api.rpc('create_publication_tax_rule', {
          p_tenant_id: target.tenant,
          p_code: data.code,
          p_name: data.name,
          p_jurisdiction: data.jurisdiction,
          p_kind: data.kind,
          p_rate: data.rate,
          p_inclusive: data.inclusive === 'true',
        })
      : await api.rpc('publish_variant', {
          p_tenant_id: target.tenant,
          p_branch_id: target.branch,
          p_variant_id: data.variant,
          p_expected_version: target.variant?.version,
          p_tax_rule: data.rule,
          p_channel: data.channel,
        });
  if (response.error?.code === '42501')
    return { message: 'No tienes permiso para completar esta operación.' };
  const reasons: Record<string, string> = {
    tax_rule_invalid:
      'Revisa el tratamiento, la tasa y la inclusión en el precio.',
    tax_rule_code_conflict: 'Ya existe una regla con ese código.',
    catalog_publish_category_inactive:
      'Activa primero la categoría del producto.',
    catalog_publish_tax_rule_conflict:
      'El producto ya tiene otra regla fiscal asignada.',
    catalog_publish_offer_missing:
      'La variante necesita un precio vigente y disponibilidad para ese canal en esta sucursal.',
    catalog_publish_modifiers_incomplete:
      'Revisa los grupos de modificadores del producto.',
    catalog_publish_configuration_missing:
      'La regla fiscal o la sucursal ya no está disponible.',
    catalog_publish_stale:
      'La variante cambió. Recarga la página y vuelve a revisar.',
  };
  const reason = response.error?.message;
  if (reason && Object.hasOwn(reasons, reason))
    return { message: reasons[reason]! };
  if (response.error || !z.uuid().safeParse(response.data).success)
    return {
      message:
        'No se pudo confirmar el cambio. Recarga para revisar el estado.',
    };

  revalidatePath('/catalog/publication');
  return {
    saved: true,
    message:
      data.operation === 'rule'
        ? 'Regla fiscal guardada.'
        : 'Variante publicada.',
  };
}
