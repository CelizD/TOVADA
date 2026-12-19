import Link from 'next/link';
import { activeAuth } from '../../lib/auth';
import { signupEnabled } from '../../lib/auth-config';
import { safeReturnPath } from '../../lib/refund-overview';
import { login, logout, requestRecovery, revokeAllSessions } from './actions';
import { MfaCodeForm, MfaEnrollment } from './mfa-form';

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
  confirmed: 'Correo confirmado. Inicia sesión con tu contraseña.',
  revoked: 'Se cerraron todas tus sesiones.',
  'mfa-verified': 'Segundo factor verificado.',
};

export default async function AuthPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string; next?: string }>;
}) {
  const { status, next } = await searchParams;
  const returnPath = safeReturnPath(next);
  const message =
    status && Object.hasOwn(messages, status) ? messages[status] : null;
  const auth = await activeAuth('session', false);
  const assurance =
    await auth?.client.auth.mfa.getAuthenticatorAssuranceLevel();
  const factor = auth?.user.factors?.find(
    ({ factor_type, status }) =>
      factor_type === 'totp' && status === 'verified',
  );
  const verified = assurance?.data?.currentLevel === 'aal2';

  return (
    <main className="foundation-page space-y-6" id="main-content">
      <Link href="/">TAVORA</Link>
      {message && <p role="status">{message}</p>}
      {auth ? (
        <>
          {factor && !verified ? (
            <>
              <h1>Verificar segundo factor</h1>
              <MfaCodeForm factorId={factor.id} next={returnPath} />
            </>
          ) : (
            <>
              <h1>Sesión activa</h1>
              <p>{auth.user.email}</p>
              <nav className="flex flex-wrap gap-4" aria-label="Empresa">
                <Link className="underline" href="/onboarding">
                  Dar de alta una empresa
                </Link>
                <Link className="underline" href="/contexto">
                  Elegir empresa y sucursal
                </Link>
                <Link className="underline" href="/pos">
                  Punto de venta
                </Link>
                <Link className="underline" href="/catalog/products">
                  Catálogo
                </Link>
                <Link className="underline" href="/settings/branches">
                  Configuración de sucursales
                </Link>
              </nav>
              {verified ? (
                <p>Autenticación de dos factores activa.</p>
              ) : (
                <MfaEnrollment />
              )}
              <form action={revokeAllSessions}>
                <button className="underline">Cerrar todas mis sesiones</button>
              </form>
            </>
          )}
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
          {signupEnabled() && (
            <p>
              ¿No tienes cuenta?{' '}
              <Link className="underline" href="/auth/registro">
                Crear cuenta
              </Link>
            </p>
          )}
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
