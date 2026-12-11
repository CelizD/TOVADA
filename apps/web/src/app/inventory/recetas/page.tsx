import Link from 'next/link';
import { redirect } from 'next/navigation';
import { activeAuth } from '../../../lib/auth';
import { currentBranchContext } from '../../../lib/branch-context';
import { inventoryItems, inventoryRecipes } from '../../../lib/inventory-api';
import { RecipeBoard } from './board';

export const dynamic = 'force-dynamic';

export default async function RecipesPage() {
  const auth = await activeAuth('session', false);
  if (!auth) redirect('/auth');
  const assurance = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (
    assurance.error ||
    (assurance.data.nextLevel === 'aal2' &&
      assurance.data.currentLevel !== 'aal2')
  )
    redirect('/auth');
  const context = await currentBranchContext(auth);
  if (context.status !== 'selected') redirect('/contexto');
  const tenant = context.branch.tenant_id;
  const branch = context.branch.branch_id;
  const api = auth.client.schema('api');
  const scope = { p_tenant_id: tenant, p_branch_id: branch };
  const [recipes, manage, publish, items] = await Promise.all([
    api.rpc('list_recipes', {
      ...scope,
      p_after_name: null,
      p_after_id: null,
      p_limit: 100,
    }),
    api.rpc('has_permission', { ...scope, p_permission: 'recipes.manage' }),
    api.rpc('has_permission', { ...scope, p_permission: 'recipes.publish' }),
    api.rpc('list_stock_items', {
      ...scope,
      p_after_sku: null,
      p_after_id: null,
      p_limit: 100,
    }),
  ]);
  const parsedItems = inventoryItems.safeParse(items.data);
  const parsed = inventoryRecipes.safeParse(recipes.data);
  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/inventory">Volver al inventario</Link>
      <h1>Recetas</h1>
      <p>
        {context.branch.tenant_name} · {context.branch.branch_name}
      </p>
      {recipes.error?.code === '42501' ? (
        <p>No tienes permiso para ver las recetas de esta sucursal.</p>
      ) : recipes.error || !parsed.success ? (
        <p role="alert">No se pudieron cargar las recetas.</p>
      ) : (
        <RecipeBoard
          tenant={tenant}
          branch={branch}
          recipes={parsed.data.recipes}
          hasMore={parsed.data.next !== null}
          canManage={manage.data === true}
          canPublish={publish.data === true}
          items={
            parsedItems.success
              ? parsedItems.data.items
                  .filter((i) => i.status === 'active')
                  .map((i) => ({ id: i.id, sku: i.sku, name: i.name }))
              : []
          }
        />
      )}
    </main>
  );
}
