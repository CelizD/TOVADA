'use client';

import { useActionState } from 'react';
import {
  startMfaEnrollment,
  verifyMfa,
  type EnrollmentState,
} from './mfa-actions';

export function MfaCodeForm({
  factorId,
  next,
}: {
  factorId: string;
  next?: string | null;
}) {
  const [error, submit, pending] = useActionState(
    (_previous: string | null, form: FormData) => verifyMfa(form),
    null,
  );
  return (
    <form action={submit} className="grid max-w-sm gap-3">
      <input type="hidden" name="factor" value={factorId} />
      {next && <input type="hidden" name="next" value={next} />}
      <label htmlFor="mfa-code">Código del autenticador</label>
      <input
        className="rounded border p-2"
        id="mfa-code"
        name="code"
        inputMode="numeric"
        autoComplete="one-time-code"
        pattern="[0-9]{6}"
        maxLength={6}
        required
      />
      {error && <p role="alert">{error}</p>}
      <button className="justify-self-start underline" disabled={pending}>
        Verificar código
      </button>
    </form>
  );
}

export function MfaEnrollment() {
  const [state, start, pending] = useActionState<EnrollmentState>(
    startMfaEnrollment,
    null,
  );
  return (
    <section className="space-y-3" aria-labelledby="mfa-enroll">
      <h2 id="mfa-enroll">Autenticación de dos factores</h2>
      {state && 'factorId' in state ? (
        <>
          <p>
            Agrega esta clave en tu aplicación de autenticación y confirma con
            un código.
          </p>
          <code aria-label="Clave de configuración">{state.secret}</code>
          <MfaCodeForm factorId={state.factorId} />
        </>
      ) : (
        <form action={start}>
          {state?.error && <p role="alert">{state.error}</p>}
          <button className="underline" disabled={pending}>
            Configurar autenticador
          </button>
        </form>
      )}
    </section>
  );
}
