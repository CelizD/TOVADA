export function isLoopbackApp() {
  return process.env.TAVORA_AUTH_ORIGIN === 'http://127.0.0.1:3000';
}

export function applicationOrigin() {
  const configured = process.env.TAVORA_AUTH_ORIGIN;
  const parsed = configured ? URL.parse(configured) : null;
  return parsed && (parsed.protocol === 'https:' || isLoopbackApp())
    ? parsed.origin
    : null;
}

export function authConfig(flow: 'session' | 'recovery') {
  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) return null;

  return {
    url,
    key,
    cookieOptions: {
      name: `tavora-${flow}`,
      httpOnly: true,
      sameSite: 'lax' as const,
      secure: process.env.NODE_ENV === 'production' && !isLoopbackApp(),
      path: '/',
    },
  };
}

export function signupEnabled() {
  return process.env.TAVORA_SIGNUP_ENABLED === 'true';
}
