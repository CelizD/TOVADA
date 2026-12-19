import Link from 'next/link';
import { signupEnabled } from '../../../lib/auth-config';
import { register } from '../actions';

const messages: Record<string, string> = {
  invalid:
    'Revisa el correo y usa una contraseña de 12 a 72 caracteres que coincida en ambos campos.',
  unavailable: 'El registro no está disponible en este momento.',
  closed: 'El registro de cuentas nuevas está cerrado.',
  requested:
    'Si el correo es válido, recibirás un enlace para confirmar tu cuenta. Si ya tienes una cuenta, inicia sesión.',
};

export default async function RegisterPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string }>;
}) {
  const { status } = await searchParams;
  const message =
    status && Object.hasOwn(messages, status) ? messages[status] : null;
  const enabled = signupEnabled();

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/">TAVORA</Link>
      <h1>Crear cuenta</h1>
      {message && <p role="status">{message}</p>}
      {enabled ? (
        <form action={register} className="grid max-w-sm gap-3">
          <label htmlFor="register-email">Correo</label>
          <input
            className="rounded border p-2"
            id="register-email"
            name="email"
            type="email"
            autoComplete="email"
            required
          />
          <label htmlFor="register-password">
            Contraseña (mínimo 12 caracteres)
          </label>
          <input
            className="rounded border p-2"
            id="register-password"
            name="password"
            type="password"
            autoComplete="new-password"
            minLength={12}
            maxLength={72}
            required
          />
          <label htmlFor="register-confirmation">Confirmar contraseña</label>
          <input
            className="rounded border p-2"
            id="register-confirmation"
            name="confirmation"
            type="password"
            autoComplete="new-password"
            minLength={12}
            maxLength={72}
            required
          />
          <button className="justify-self-start underline">Crear cuenta</button>
        </form>
      ) : (
        <p>Pide a quien administra tu servicio que te cree una cuenta.</p>
      )}
      <p>
        <Link className="underline" href="/auth">
          Ya tengo cuenta
        </Link>
      </p>
    </main>
  );
}
