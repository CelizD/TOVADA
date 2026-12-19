'use server';

import { redirect } from 'next/navigation';
import { z } from 'zod';
import {
  activeAuth,
  authClient,
  recoveryRedirect,
  signupRedirect,
} from '../../lib/auth';
import { signupEnabled } from '../../lib/auth-config';
import { clearBranchContext } from '../../lib/branch-context';

const emailSchema = z.string().trim().max(254).email();
const existingPassword = z.string().min(1).max(256);
const newPassword = z
  .string()
  .min(12)
  .max(72)
  .refine((value) => new TextEncoder().encode(value).length <= 72);

export async function login(form: FormData) {
  const email = emailSchema.safeParse(form.get('email'));
  const password = existingPassword.safeParse(form.get('password'));
  if (!email.success || !password.success) redirect('/auth?status=invalid');
  const client = await authClient();
  if (!client) redirect('/auth?status=unavailable');

  const { data, error } = await client.auth.signInWithPassword({
    email: email.data,
    password: password.data,
  });
  if (error || !data.user?.email_confirmed_at) {
    redirect('/auth?status=invalid');
  }
  await clearBranchContext();
  redirect('/auth');
}

export async function register(form: FormData) {
  if (!signupEnabled()) redirect('/auth/registro?status=closed');
  const email = emailSchema.safeParse(form.get('email'));
  const password = newPassword.safeParse(form.get('password'));
  if (
    !email.success ||
    !password.success ||
    password.data !== form.get('confirmation')
  ) {
    redirect('/auth/registro?status=invalid');
  }
  const redirectTo = signupRedirect();
  const client = await authClient('recovery');
  if (!client || !redirectTo) redirect('/auth/registro?status=unavailable');
  const { data } = await client.auth.signUp({
    email: email.data,
    password: password.data,
    options: { emailRedirectTo: redirectTo },
  });
  // Nunca se conserva una sesión creada por el registro: el acceso solo se
  // obtiene iniciando sesión con un correo ya confirmado.
  if (data?.session) await client.auth.signOut({ scope: 'local' });
  // Misma respuesta exista o no la cuenta, para no revelar correos.
  redirect('/auth/registro?status=requested');
}

export async function logout() {
  const client = await authClient();
  const result = await client?.auth.signOut({ scope: 'local' });
  if (!result || result.error) redirect('/auth?status=logout-error');
  await clearBranchContext();
  redirect('/auth');
}

export async function revokeAllSessions() {
  const auth = await activeAuth();
  if (!auth) redirect('/auth?status=expired');
  const assurance = await auth.client.auth.mfa.getAuthenticatorAssuranceLevel();
  if (assurance.error) redirect('/auth?status=unavailable');
  if (
    assurance.data.nextLevel === 'aal2' &&
    assurance.data.currentLevel !== 'aal2'
  ) {
    redirect('/auth');
  }
  const { error } = await auth.client.auth.signOut({ scope: 'global' });
  if (error) redirect('/auth?status=logout-error');
  await clearBranchContext();
  redirect('/auth?status=revoked');
}

export async function requestRecovery(form: FormData) {
  const email = emailSchema.safeParse(form.get('email'));
  const redirectTo = recoveryRedirect();
  const client = await authClient('recovery');
  if (!client || !redirectTo) redirect('/auth?status=unavailable');
  if (email.success) {
    await client.auth.resetPasswordForEmail(email.data, { redirectTo });
  }
  redirect('/auth?status=requested');
}

export async function resetPassword(form: FormData) {
  const password = newPassword.safeParse(form.get('password'));
  if (!password.success || password.data !== form.get('confirmation')) {
    redirect('/auth/reset?status=invalid');
  }
  const auth = await activeAuth('recovery');
  if (!auth) redirect('/auth?status=expired');
  const { client } = auth;
  const result = await client.auth.updateUser({ password: password.data });
  if (result.error) redirect('/auth/reset?status=rejected');
  const revoked = await client.auth.signOut({ scope: 'global' });
  if (revoked.error) redirect('/auth?status=changed-revocation-error');
  redirect('/auth?status=changed');
}
