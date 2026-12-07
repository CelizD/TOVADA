import Link from 'next/link';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { catalogItem, catalogLabels } from '../../../lib/catalog';
import { PublicationForm } from './form';

export const dynamic = 'force-dynamic';

const variantRow = catalogItem.extend({ version: z.string() });
const ruleRow = z.object({
  id: z.uuid(),
  code: z.string(),
  name: z.string(),
  jurisdiction: z.string(),
});

export default async function PublicationPage({
  searchParams,
}: {
  searchParams: Promise<{ variant?: string; after?: string }>;
}) {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const mfa = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (
    mfa.error ||
    (mfa.data.nextLevel === 'aal2' && mfa.data.currentLevel !== 'aal2')
  )
    redirect('/auth');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected') redirect('/contexto');
  const tenant = context.branch.tenant_id;
  const branch = context.branch.branch_id;
  const api = auth.client.schema('api');
  const permission = (code: string, branchId?: string) =>
    api.rpc('has_permission', {
      p_tenant_id: tenant,
      p_branch_id: branchId ?? null,
      p_permission: code,
    });
  const [read, publish, fiscalRead, fiscalWrite] = await Promise.all([
    permission('variants.read'),
    permission('products.publish', branch),
    permission('tax-rules.read'),
    permission('tax-rules.write'),
  ]);
  const query = await searchParams;
  const chosen = z.uuid().safeParse(query.variant);
  const after = z.uuid().safeParse(query.after);
  let listQuery = api
    .from('my_catalog_variants')
    .select('id,name,sku,status,version')
    .eq('tenant_id', tenant)
    .neq('status', 'archived')
    .order('id')
    .limit(26);
  if (after.success) listQuery = listQuery.gt('id', after.data);

  async function loadRules() {
    const rules: z.infer<typeof ruleRow>[] = [];
    for (let offset = 0; ; offset += 200) {
      const result = await api
        .from('my_catalog_tax_rules')
        .select('id,code,name,jurisdiction')
        .eq('tenant_id', tenant)
        .order('id')
        .range(offset, offset + 199);
      const rows = ruleRow.array().safeParse(result.data);
      if (result.error || !rows.success) return null;
      rules.push(...rows.data);
      if (rows.data.length < 200) return rules;
    }
  }
  const [list, selected, rules] = await Promise.all([
    read.data === true ? listQuery : null,
    read.data === true && chosen.success
      ? api
          .from('my_catalog_variants')
          .select('id,name,sku,status,version')
          .eq('tenant_id', tenant)
          .eq('id', chosen.data)
          .neq('status', 'archived')
          .maybeSingle()
      : null,
    fiscalRead.data === true ? loadRules() : null,
  ]);
  const variants = variantRow.array().safeParse(list?.data);
  const variant = variantRow.safeParse(selected?.data).data;

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/catalog/variants">Volver a Variantes</Link>
      <h1>Publicación de catálogo</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {read.error || publish.error || fiscalRead.error || fiscalWrite.error ? (
        <p role="alert">No se pudieron consultar los permisos.</p>
      ) : (
        <>
          {fiscalWrite.data === true && (
            <PublicationForm
              target={{ tenant, branch, variant: null }}
              operation="rule"
              label="Nueva regla fiscal"
              button="Guardar regla"
            >
              <label className="grid gap-1">
                Código fiscal interno
                <input
                  className="rounded border p-2"
                  name="code"
                  maxLength={32}
                  required
                />
              </label>
              <label className="grid gap-1">
                Nombre de la regla
                <input
                  className="rounded border p-2"
                  name="name"
                  minLength={2}
                  maxLength={100}
                  required
                />
              </label>
              <label className="grid gap-1">
                Jurisdicción
                <input
                  className="rounded border p-2"
                  name="jurisdiction"
                  minLength={2}
                  maxLength={80}
                  required
                />
              </label>
              <label className="grid gap-1">
                Tratamiento
                <select className="rounded border p-2" name="kind" required>
                  <option value="">Selecciona una opción</option>
                  <option value="transfer">Traslado</option>
                  <option value="exempt">Exento</option>
                </select>
              </label>
              <label className="grid gap-1">
                Tasa en decimal (0 a 1)
                <input
                  className="rounded border p-2"
                  name="rate"
                  inputMode="decimal"
                  required
                />
              </label>
              <label className="grid gap-1">
                Incluida en el precio
                <select
                  className="rounded border p-2"
                  name="inclusive"
                  required
                >
                  <option value="">Selecciona una opción</option>
                  <option value="true">Sí</option>
                  <option value="false">No</option>
                </select>
              </label>
            </PublicationForm>
          )}
          {read.data !== true ? (
            <p>No tienes permiso para consultar variantes.</p>
          ) : !variants.success || list?.error ? (
            <p role="alert">No se pudo cargar la lista de variantes.</p>
          ) : (
            <>
              <h2>Variantes</h2>
              {variants.data.length > 0 ? (
                <ul>
                  {variants.data.slice(0, 25).map((item) => (
                    <li key={item.id}>
                      <Link
                        className="underline"
                        href={`/catalog/publication?variant=${item.id}`}
                      >
                        {item.name} · {item.sku}
                      </Link>{' '}
                      · {catalogLabels[item.status]}
                    </li>
                  ))}
                </ul>
              ) : (
                <p>No hay variantes en esta página.</p>
              )}
              {after.success && (
                <Link href="/catalog/publication" className="underline">
                  Primera página
                </Link>
              )}
              {variants.data.length > 25 && (
                <Link
                  href={`/catalog/publication?after=${variants.data[24]?.id}`}
                  className="underline"
                >
                  Siguiente página
                </Link>
              )}
            </>
          )}
          {chosen.success && !variant && (
            <p role="alert">Esa variante no está disponible.</p>
          )}
          {variant && publish.data === true && variant.status === 'draft' && (
            <section className="space-y-3" key={variant.id}>
              <h2>
                {variant.name} · {variant.sku}
              </h2>
              {rules === null ? (
                <p role="alert">
                  No se pudieron consultar las reglas fiscales.
                </p>
              ) : rules.length === 0 ? (
                <p>Configura primero una regla fiscal aplicable.</p>
              ) : (
                <PublicationForm
                  target={{ tenant, branch, variant }}
                  operation="publish"
                  label="Publicar variante"
                  button="Validar y publicar"
                >
                  <input type="hidden" name="variant" value={variant.id} />
                  <label className="grid gap-1">
                    Regla fiscal
                    <select className="rounded border p-2" name="rule" required>
                      <option value="">Selecciona una regla</option>
                      {rules.map((item) => (
                        <option key={item.id} value={item.id}>
                          {item.name} · {item.code} · {item.jurisdiction}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label className="grid gap-1">
                    Canal
                    <select className="rounded border p-2" name="channel">
                      <option value="pos">Punto de venta</option>
                      <option value="qr">Menú QR</option>
                      <option value="web">Tienda web</option>
                      <option value="delivery">Delivery</option>
                    </select>
                  </label>
                </PublicationForm>
              )}
            </section>
          )}
        </>
      )}
    </main>
  );
}
