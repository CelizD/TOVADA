import { cookies } from 'next/headers';
import { z } from 'zod';
import type { activeAuth } from './auth';
import { authConfig } from './auth-config';

type ActiveAuth = NonNullable<Awaited<ReturnType<typeof activeAuth>>>;

export const contextPair = z.object({ tenantId: z.uuid(), branchId: z.uuid() });
const storedContext = contextPair.extend({ sessionId: z.uuid() });
const contextRow = z.object({
  tenant_id: z.uuid(),
  tenant_name: z.string(),
  tenant_slug: z.string(),
  branch_id: z.uuid(),
  branch_name: z.string(),
  branch_code: z.string(),
});

export type BranchContext = z.infer<typeof contextRow>;
type Pair = z.infer<typeof contextPair>;
const cookieName = 'tavora-branch-context';

function contexts(auth: ActiveAuth) {
  return auth.client.schema('api').from('my_branch_contexts').select();
}

export async function listBranchContexts(auth: ActiveAuth) {
  const result: BranchContext[] = [];
  const limit = 200;
  for (let offset = 0; ; offset += limit) {
    const { data, error } = await contexts(auth)
      .order('tenant_id')
      .order('branch_id')
      .range(offset, offset + limit - 1);
    const rows = contextRow.array().safeParse(data);
    if (error || !rows.success) return null;
    result.push(...rows.data);
    if (rows.data.length < limit) return result;
  }
}

async function getSessionId(auth: ActiveAuth) {
  const { data, error } = await auth.client.auth.getClaims();
  const claims = data?.claims;
  if (error || claims?.sub !== auth.user.id) return null;
  const parsed = z.uuid().safeParse(claims.session_id);
  return parsed.success ? parsed.data : null;
}

async function findBranchContext(auth: ActiveAuth, pair: Pair) {
  const { data, error } = await contexts(auth)
    .eq('tenant_id', pair.tenantId)
    .eq('branch_id', pair.branchId)
    .maybeSingle();
  if (error) return { status: 'unavailable' } as const;
  if (data === null) return { status: 'denied' } as const;
  const parsed = contextRow.safeParse(data);
  return parsed.success
    ? ({ status: 'selected', branch: parsed.data } as const)
    : ({ status: 'unavailable' } as const);
}

export async function currentBranchContext(auth: ActiveAuth) {
  const raw = (await cookies()).get(cookieName)?.value;
  if (!raw) return { status: 'unselected' } as const;

  let value: unknown;
  try {
    value = JSON.parse(raw);
  } catch {
    return { status: 'unselected' } as const;
  }
  const stored = storedContext.safeParse(value);
  if (!stored.success) return { status: 'unselected' } as const;
  const sessionId = await getSessionId(auth);
  if (!sessionId) return { status: 'unavailable' } as const;
  if (sessionId !== stored.data.sessionId)
    return { status: 'unselected' } as const;

  return findBranchContext(auth, stored.data);
}

export async function setBranchContext(auth: ActiveAuth, pair: Pair) {
  const result = await findBranchContext(auth, pair);
  if (result.status !== 'selected') return result.status;

  const sessionId = await getSessionId(auth);
  const config = authConfig('session');
  if (!sessionId || !config) return 'unavailable';

  const { httpOnly, sameSite, secure, path } = config.cookieOptions;
  (await cookies()).set(cookieName, JSON.stringify({ ...pair, sessionId }), {
    httpOnly,
    sameSite,
    secure,
    path,
  });
  return 'selected';
}

export async function clearBranchContext() {
  (await cookies()).delete(cookieName);
}
