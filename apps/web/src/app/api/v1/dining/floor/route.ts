import { floorRoute } from '../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return floorRoute(request);
}
