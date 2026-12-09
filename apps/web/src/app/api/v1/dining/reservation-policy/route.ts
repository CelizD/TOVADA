import {
  currentPolicyRoute,
  diningCommandRoute,
} from '../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return currentPolicyRoute(request);
}

export async function PUT(request: Request) {
  return diningCommandRoute(request, 'setPolicy', null);
}
