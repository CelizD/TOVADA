'use server';

import { redirect } from 'next/navigation';
import { activeAuth } from '../../lib/auth';
import { contextPair, setBranchContext } from '../../lib/branch-context';

export async function selectBranchContext(
  _previous: string | null,
  form: FormData,
) {
  const auth = await activeAuth();
  if (!auth) redirect('/auth?status=expired');

  const { data, error } =
    await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (error) return 'No se pudo verificar tu sesión. Intenta de nuevo.';
  if (data.nextLevel === 'aal2' && data.currentLevel !== 'aal2')
    redirect('/auth');

  const pair = contextPair.safeParse({
    tenantId: form.get('tenantId'),
    branchId: form.get('branchId'),
  });
  if (!pair.success) return 'Selecciona una empresa y una sucursal.';

  const result = await setBranchContext(auth, pair.data);
  if (result === 'denied')
    return 'Esa sucursal no está disponible para tu cuenta.';
  if (result === 'unavailable')
    return 'No se pudo cambiar el contexto. Intenta de nuevo.';
  redirect('/contexto');
}
