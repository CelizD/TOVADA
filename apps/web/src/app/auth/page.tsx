import Link from 'next/link';
import { authClient } from '../../lib/auth';
import { login, logout, requestRecovery } from './actions';

const messages: Record<string, string> = {
  invalid: 'No se pudo iniciar sesión con esos datos.',
  unavailable: 'La autenticación no está disponible en este momento.',
  requested:
    'Si existe una cuenta con ese correo, recibirás un enlace de recuperación.',
  expired:
    'El enlace venció o no se abrió en el navegador que solicitó la recuperación.',
  changed: 'Contraseña actualizada. Inicia sesión con tu nueva contraseña.',
  'changed-revocation-error':
    'Contraseña actualizada. La revocación de sesiones no pudo confirmarse.',
  'logout-error': 'No se pudo cerrar la sesión. Intenta de nuevo.',
};

export default async function AuthPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string }>;
}) {
  const { status } = await searchParams;
  const message =
    status && Object.hasOwn(messages, status) ? messages[status] : null;
  const client = await authClient('session', false);
  const user = (await client?.auth.getUser())?.data.user;

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/">TAVORA</Link>
      {message && <p role="status">{message}</p>}
      {user?.email_confirmed_at ? (
        <>
          <h1>Sesión activa</h1>
          <p>{user.email}</p>
          <form action={logout}>
            <button className="underline">Cerrar sesión</button>
          </form>
        </>
      ) : (
        <>
          <h1>Iniciar sesión</h1>
          <form action={login} className="grid max-w-sm gap-3">
            <label htmlFor="email">Correo</label>
            <input
              className="rounded border p-2"
              id="email"
              name="email"
              type="email"
              autoComplete="username"
              required
            />
            <label htmlFor="password">Contraseña</label>
            <input
              className="rounded border p-2"
              id="password"
              name="password"
              type="password"
              autoComplete="current-password"
              required
            />
            <button className="justify-self-start underline">Entrar</button>
          </form>
          <h2>Recuperar contraseña</h2>
          <form action={requestRecovery} className="grid max-w-sm gap-3">
            <label htmlFor="recovery-email">Correo de recuperación</label>
            <input
              className="rounded border p-2"
              id="recovery-email"
              name="email"
              type="email"
              autoComplete="email"
              required
            />
            <button className="justify-self-start underline">
              Enviar enlace
            </button>
          </form>
        </>
      )}
    </main>
  );
}
