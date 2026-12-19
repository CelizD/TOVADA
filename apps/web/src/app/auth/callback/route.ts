import { redirect } from 'next/navigation';
import { authClient } from '../../../lib/auth';

export async function GET(request: Request) {
  const params = new URL(request.url).searchParams;
  const code = params.get('code');
  const signup = params.get('flow') === 'signup';
  const client = await authClient('recovery');
  if (code && client) {
    const { error } = await client.auth.exchangeCodeForSession(code);
    if (!error) {
      if (signup) {
        // Confirmar el correo no inicia sesión: se descarta la sesión
        // temporal y la persona entra con su contraseña.
        await client.auth.signOut({ scope: 'local' });
        redirect('/auth?status=confirmed');
      }
      redirect('/auth/reset');
    }
  }
  redirect('/auth?status=expired');
}
