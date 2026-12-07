'use server';

import { z } from 'zod';
import { activeAuth } from '../../lib/auth';

const company = z.object({
  requestId: z.uuid(),
  name: z.string().trim().min(2).max(100),
  slug: z.string().regex(/^[a-z0-9][a-z0-9-]{1,46}[a-z0-9]$/),
  branchName: z.string().trim().min(2).max(100),
  currency: z.enum(['MXN', 'USD']),
  timezone: z.string().trim().min(1).max(100),
  cutoff: z.string().regex(/^([01][0-9]|2[0-3]):[0-5][0-9]$/),
});

const receipt = z.object({ tenantId: z.uuid(), branchId: z.uuid() });

export type OnboardingState =
  | { error: string; values: Record<string, string> }
  | { created: z.infer<typeof receipt> }
  | null;

export async function onboardCompany(
  _previous: OnboardingState,
  form: FormData,
): Promise<OnboardingState> {
  const values: Record<string, string> = {};
  for (const key of Object.keys(company.shape)) {
    const value = form.get(key);
    values[key] = typeof value === 'string' ? value.slice(0, 101) : '';
  }
  const auth = await activeAuth();
  if (!auth)
    return { error: 'Vuelve a iniciar sesión para crear la empresa.', values };
  const input = company.safeParse(values);
  if (!input.success)
    return { error: 'Revisa los campos del formulario.', values };
  const { requestId, name, slug, branchName, currency, timezone, cutoff } =
    input.data;
  const { data, error } = await auth.client
    .schema('api')
    .rpc('onboard_company', {
      p_request_id: requestId,
      p_name: name,
      p_slug: slug,
      p_branch_name: branchName,
      p_currency: currency,
      p_timezone: timezone,
      p_cutoff: cutoff,
    });
  if (error) {
    const messages: Record<string, string> = {
      onboarding_slug_taken:
        'Ese identificador no está disponible. Elige otro.',
      onboarding_invalid:
        'Revisa la zona horaria y los demás campos del formulario.',
      onboarding_session_required:
        'Verifica tu sesión y el segundo factor si lo tienes configurado.',
      onboarding_idempotency_conflict:
        'Ya se registró un alta con esta solicitud. Abre un formulario nuevo para crear otra empresa.',
    };
    return {
      error:
        (Object.hasOwn(messages, error.message)
          ? messages[error.message]
          : undefined) ??
        'No se pudo confirmar el alta. Reintenta con los mismos datos.',
      values,
    };
  }
  const result = receipt.safeParse(data);
  return result.success
    ? { created: result.data }
    : {
        error: 'No se pudo confirmar el alta. Reintenta con los mismos datos.',
        values,
      };
}
