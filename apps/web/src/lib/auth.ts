import { createServerClient } from '@supabase/ssr';
import { cookies } from 'next/headers';
import { authConfig, isLoopbackApp } from './auth-config';

export async function authClient(
  flow: 'session' | 'recovery' = 'session',
  writable = true,
) {
  const config = authConfig(flow);
  if (!config) return null;
  const jar = await cookies();
  return createServerClient(config.url, config.key, {
    cookieOptions: config.cookieOptions,
    cookies: {
      getAll: () => jar.getAll(),
      setAll: (values) => {
        if (!writable) return;
        for (const { name, value, options } of values) {
          jar.set(name, value, options);
        }
      },
    },
  });
}

export function recoveryRedirect() {
  const origin = process.env.TAVORA_AUTH_ORIGIN;
  if (!origin) return null;
  const url = URL.parse(origin);
  if (!url || (url.protocol !== 'https:' && !isLoopbackApp())) return null;
  return new URL('/auth/callback', url).href;
}

export async function activeAuth(
  flow: 'session' | 'recovery' = 'session',
  writable = true,
) {
  const client = await authClient(flow, writable);
  if (!client) return null;
  const {
    data: { user },
  } = await client.auth.getUser();
  if (!user?.email_confirmed_at) return null;
  const { data, error } = await client
    .schema('api')
    .rpc('current_session_active');
  return !error && data === true ? { client, user } : null;
}
