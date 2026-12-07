'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { catalogKind, type CatalogKind } from '../../../lib/catalog';

const catalogInput = z.object({
  name: z.string().trim().min(2).max(100),
  parentId: z.union([z.uuid(), z.literal('')]),
  sku: z.string().trim().max(64),
  type: z.union([z.enum(['stocked', 'prepared', 'service']), z.literal('')]),
  description: z.string().trim().max(500),
});

export type CatalogResult = {
  error?: string;
  savedId?: string;
} | null;

export async function createCatalogItem(
  kind: CatalogKind,
  tenantId: string,
  previous: CatalogResult,
  form: FormData,
): Promise<CatalogResult> {
  const fail = (error: string): CatalogResult => ({ ...previous, error });
  const input = catalogInput.safeParse({
    name: form.get('name'),
    parentId: form.get('parentId') ?? '',
    sku: form.get('sku') ?? '',
    type: form.get('type') ?? '',
    description: form.get('description') ?? '',
  });
  if (!catalogKind.safeParse(kind).success || !input.success) {
    return fail('Revisa los campos del formulario.');
  }
  const auth = await activeAuth();
  if (!auth) return fail('Vuelve a iniciar sesión para guardar.');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected' || context.branch.tenant_id !== tenantId) {
    return fail('La empresa activa cambió. Recarga la página.');
  }

  const { name, parentId, sku, type, description } = input.data;
  const { data, error } = await auth.client
    .schema('api')
    .rpc('create_catalog_item', {
      p_tenant_id: tenantId,
      p_kind: kind,
      p_name: name,
      p_parent_id: parentId || null,
      p_sku: sku || null,
      p_type: type || null,
      p_description: description || null,
    });
  if (error?.code === 'PT409')
    return fail('Ese SKU ya está reservado en esta empresa.');
  if (error?.code === 'PT422')
    return fail('Revisa el SKU o el registro del que depende este borrador.');
  if (error?.code === '42501')
    return fail('Tu sesión o permisos cambiaron. Vuelve a Mi cuenta.');
  const item = z.uuid().safeParse(data);
  if (error || !item.success)
    return fail(
      'No se pudo confirmar el guardado. Consulta la lista antes de reintentar.',
    );

  revalidatePath(`/catalog/${kind}`);
  return { savedId: item.data };
}
