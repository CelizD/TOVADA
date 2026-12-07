import { redirect } from 'next/navigation';
import { authClient } from '../../../lib/auth';

export async function GET(request: Request) {
  const code = new URL(request.url).searchParams.get('code');
  const client = await authClient('recovery');
  if (code && client) {
    const { error } = await client.auth.exchangeCodeForSession(code);
    if (!error) redirect('/auth/reset');
  }
  redirect('/auth?status=expired');
}
