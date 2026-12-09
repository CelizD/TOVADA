import { expireRoute } from '../../../../../lib/refund-policy-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return expireRoute(request);
}
