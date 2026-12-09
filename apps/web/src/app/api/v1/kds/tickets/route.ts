import { kdsTicketsRoute } from '../../../../../lib/kds-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return kdsTicketsRoute(request);
}
