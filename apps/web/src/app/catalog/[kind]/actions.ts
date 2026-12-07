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

export async function updateCatalogLifecycle(
  kind: CatalogKind,
  tenantId: string,
  itemId: string,
  version: string,
  operation: 'archive' | 'activate',
  _previous: CatalogResult,
  form: FormData,
): Promise<CatalogResult> {
  if (
    !catalogKind.safeParse(kind).success ||
    !z.uuid().safeParse(itemId).success ||
    form.get('item') !== itemId ||
    !/^[1-9][0-9]{0,18}$/.test(version) ||
    !z.enum(['archive', 'activate']).safeParse(operation).success
  )
    return { error: 'Revisa el elemento y vuelve a intentarlo.' };

  const auth = await activeAuth();
  if (!auth) return { error: 'Vuelve a iniciar sesión para guardar.' };
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected' || context.branch.tenant_id !== tenantId)
    return { error: 'La empresa activa cambió. Recarga la página.' };

  const { data, error } = await auth.client
    .schema('api')
    .rpc('change_catalog_lifecycle', {
      p_tenant_id: tenantId,
      p_kind: kind,
      p_item_id: itemId,
      p_expected_version: version,
      p_operation: operation,
    });
  if (error?.code === '42501')
    return { error: 'Tu sesión o permisos cambiaron. Vuelve a Mi cuenta.' };
  if (error?.message === 'catalog_category_in_use')
    return { error: 'La categoría tiene productos o subcategorías activas.' };
  if (error?.message === 'catalog_category_parent_inactive')
    return { error: 'Activa primero la categoría superior.' };
  if (error?.code === 'PT409')
    return {
      error: 'El registro cambió. Recarga la página y revisa su estado.',
    };
  if (error || typeof data !== 'string')
    return {
      error:
        'No se pudo confirmar el estado. Consulta la lista antes de reintentar.',
    };
  revalidatePath(`/catalog/${kind}`);
  return { savedId: itemId };
}
