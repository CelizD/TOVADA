'use server';

import { redirect } from 'next/navigation';
import { z } from 'zod';
import { activeAuth } from '../../lib/auth';
import { safeReturnPath } from '../../lib/refund-overview';

export type EnrollmentState =
  | { factorId: string; secret: string }
  | { error: string }
  | null;

export async function startMfaEnrollment(): Promise<EnrollmentState> {
  const auth = await activeAuth();
  if (!auth) redirect('/auth?status=expired');
  const mfa = auth.client.auth.mfa;
  const { data: factors, error } = await mfa.listFactors();
  if (error || !factors)
    return { error: 'No se pudo consultar el autenticador.' };
  if (factors.totp.length > 0) redirect('/auth');

  for (const factor of factors.all) {
    if (factor.factor_type !== 'totp' || factor.status !== 'unverified')
      continue;
    const { error: removalError } = await mfa.unenroll({ factorId: factor.id });
    if (removalError)
      return { error: 'No se pudo reiniciar la configuración.' };
  }
  const enrollment = await mfa.enroll({ factorType: 'totp', issuer: 'TAVORA' });
  if (enrollment.error)
    return { error: 'No se pudo configurar el autenticador.' };
  return { factorId: enrollment.data.id, secret: enrollment.data.totp.secret };
}

export async function verifyMfa(form: FormData) {
  const factor = z.uuid().safeParse(form.get('factor'));
  const code = z
    .string()
    .regex(/^\d{6}$/)
    .safeParse(form.get('code'));
  if (!factor.success || !code.success)
    return 'Ingresa un código válido de seis dígitos.';

  const auth = await activeAuth();
  if (!auth) redirect('/auth?status=expired');
  const { error } = await auth.client.auth.mfa.challengeAndVerify({
    factorId: factor.data,
    code: code.data,
  });
  if (error)
    return 'El código no se pudo verificar. Intenta con un código nuevo.';
  redirect(safeReturnPath(form.get('next')) ?? '/auth?status=mfa-verified');
}
