import { diningCommandRoute } from '../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return diningCommandRoute(request, 'createArea', null);
}
