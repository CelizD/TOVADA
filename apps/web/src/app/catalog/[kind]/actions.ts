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

type Draft = { [Field in keyof z.infer<typeof catalogInput>]: string };
export type CatalogResult =
  | { error: string; values: Draft }
  | { saved: true }
  | null;

export async function createCatalogItem(
  kind: CatalogKind,
  tenantId: string,
  _previous: CatalogResult,
  form: FormData,
): Promise<CatalogResult> {
  const values = {
    name: String(form.get('name') ?? '').slice(0, 101),
    parentId: String(form.get('parentId') ?? '').slice(0, 37),
    sku: String(form.get('sku') ?? '').slice(0, 65),
    type: String(form.get('type') ?? '').slice(0, 9),
    description: String(form.get('description') ?? '').slice(0, 501),
  };
  const input = catalogInput.safeParse(values);
  if (!catalogKind.safeParse(kind).success || !input.success) {
    return { error: 'Revisa los campos del formulario.', values };
  }
  const auth = await activeAuth();
  if (!auth) return { error: 'Vuelve a iniciar sesión para guardar.', values };
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected' || context.branch.tenant_id !== tenantId) {
    return { error: 'La empresa activa cambió. Recarga la página.', values };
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
    return { error: 'Ese SKU ya está reservado en esta empresa.', values };
  if (error?.code === 'PT422')
    return {
      error: 'Revisa el SKU o el registro del que depende este borrador.',
      values,
    };
  if (error?.code === '42501')
    return {
      error: 'Tu sesión o permisos cambiaron. Vuelve a Mi cuenta.',
      values,
    };
  if (error || !z.uuid().safeParse(data).success)
    return {
      error:
        'No se pudo confirmar el guardado. Consulta la lista antes de reintentar.',
      values,
    };

  revalidatePath(`/catalog/${kind}`);
  return { saved: true };
}
