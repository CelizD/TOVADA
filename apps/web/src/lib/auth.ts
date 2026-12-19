import { createServerClient } from '@supabase/ssr';
import { cookies } from 'next/headers';
import { applicationOrigin, authConfig } from './auth-config';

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
  const origin = applicationOrigin();
  return origin ? new URL('/auth/callback', origin).href : null;
}

export function signupRedirect() {
  const origin = applicationOrigin();
  if (!origin) return null;
  const url = new URL('/auth/callback', origin);
  url.searchParams.set('flow', 'signup');
  return url.href;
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
