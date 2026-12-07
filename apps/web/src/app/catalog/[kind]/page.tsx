import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import {
  catalogItem,
  catalogKind,
  catalogLabels,
  catalogSections,
  type CatalogItem,
} from '../../../lib/catalog';
import { CatalogDraftForm } from './form';
import { CatalogLifecycleForm } from './lifecycle';

export const dynamic = 'force-dynamic';

const revisionItem = catalogItem.extend({ version: z.string() });

export default async function CatalogPage({
  params,
  searchParams,
}: {
  params: Promise<{ kind: string }>;
  searchParams: Promise<{ after?: string }>;
}) {
  const kind = catalogKind.safeParse((await params).kind);
  if (!kind.success) notFound();
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const { data, error } =
    await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (error || (data.nextLevel === 'aal2' && data.currentLevel !== 'aal2'))
    redirect('/auth');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected') redirect('/contexto');
  const tenantId = context.branch.tenant_id;
  const section = catalogSections[kind.data];
  const api = auth.client.schema('api');
  const permission = (action: 'read' | 'write') =>
    api.rpc('has_permission', {
      p_tenant_id: tenantId,
      p_permission: `${kind.data}.${action}`,
    });
  const [read, write] = await Promise.all([
    permission('read'),
    permission('write'),
  ]);

  async function getItems(
    view: typeof section.view | 'my_catalog_categories' | 'my_catalog_products',
    limit: number,
    after?: string,
    selectable = false,
  ) {
    let query = api
      .from(view)
      .select(
        view === 'my_catalog_categories'
          ? 'id,name,status,version'
          : 'id,name,status,sku,version',
      )
      .eq('tenant_id', tenantId)
      .order('id')
      .limit(limit);
    if (after) query = query.gt('id', after);
    if (selectable) query = query.neq('status', 'archived');
    const result = await query;
    const parsed = revisionItem.array().safeParse(result.data);
    return result.error || !parsed.success ? null : parsed.data;
  }

  async function getParents() {
    const options: CatalogItem[] = [];
    const batchSize = 200;
    let after: string | undefined;
    for (;;) {
      const batch = await getItems(
        catalogSections[section.parent].view,
        batchSize,
        after,
        true,
      );
      if (!batch) return null;
      options.push(...batch);
      if (batch.length < batchSize)
        return options.sort((a, b) => a.name.localeCompare(b.name, 'es-MX'));
      after = batch.at(-1)?.id;
    }
  }

  const resource = `/catalog/${kind.data}`;
  const cursor = z.uuid().safeParse((await searchParams).after);
  const [items, parents] = await Promise.all([
    read.data === true ? getItems(section.view, 26, cursor.data) : null,
    write.data === true ? getParents() : null,
  ]);

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/contexto">Cambiar empresa o sucursal</Link>
      <h1>{section.title}</h1>
      <p>{context.branch.tenant_name}</p>
      <nav className="flex flex-wrap gap-4" aria-label="Catálogo">
        {catalogKind.options.map((tab) => (
          <Link
            key={tab}
            href={`/catalog/${tab}`}
            className="underline"
            aria-current={tab === kind.data ? 'page' : undefined}
          >
            {catalogSections[tab].title}
          </Link>
        ))}
        <Link className="underline" href="/catalog/modifiers">
          Modificadores
        </Link>
        <Link className="underline" href="/catalog/prices">
          Precios y disponibilidad
        </Link>
        <Link className="underline" href="/catalog/publication">
          Publicación
        </Link>
      </nav>
      {read.error || write.error ? (
        <p role="alert">No se pudieron consultar los permisos del catálogo.</p>
      ) : read.data !== true ? (
        <p>No tienes permiso para consultar esta sección.</p>
      ) : !items ? (
        <p role="alert">No se pudo cargar el catálogo.</p>
      ) : (
        <>
          {items.length ? (
            <ul className="grid gap-2">
              {items.slice(0, 25).map((item) => (
                <li key={item.id}>
                  {item.name}
                  {item.sku ? ` · ${item.sku}` : ''} ·{' '}
                  {catalogLabels[item.status]}
                  {write.data === true && item.status !== 'archived' && (
                    <details className="mt-1">
                      <summary className="cursor-pointer">
                        Cambiar estado de {item.name}
                      </summary>
                      {kind.data === 'categories' &&
                        item.status === 'draft' && (
                          <CatalogLifecycleForm
                            kind={kind.data}
                            tenant={tenantId}
                            item={item}
                            operation="activate"
                          />
                        )}
                      <CatalogLifecycleForm
                        kind={kind.data}
                        tenant={tenantId}
                        item={item}
                        operation="archive"
                      />
                    </details>
                  )}
                </li>
              ))}
            </ul>
          ) : (
            <p>Todavía no hay registros en esta página.</p>
          )}
          <div className="flex gap-4">
            {cursor.success && (
              <Link className="underline" href={resource}>
                Primera página
              </Link>
            )}
            {items.length > 25 && (
              <Link
                className="underline"
                href={`${resource}?after=${items[24]?.id}`}
              >
                Siguiente página
              </Link>
            )}
          </div>
          {write.data === true &&
            (parents === null ? (
              <p role="alert">
                No se pudieron cargar las opciones del formulario.
              </p>
            ) : parents.length === 0 && kind.data !== 'categories' ? (
              <p>
                Primero crea un registro en{' '}
                <Link className="underline" href={`/catalog/${section.parent}`}>
                  {catalogSections[section.parent].title}
                </Link>
                .
              </p>
            ) : (
              <CatalogDraftForm
                key={`${tenantId}:${kind.data}`}
                kind={kind.data}
                tenantId={tenantId}
                parents={parents}
              />
            ))}
        </>
      )}
    </main>
  );
}
