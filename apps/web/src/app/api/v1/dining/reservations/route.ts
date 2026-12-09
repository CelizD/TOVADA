import {
  diningCommandRoute,
  listReservationsRoute,
} from '../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return listReservationsRoute(request);
}

export async function POST(request: Request) {
  return diningCommandRoute(request, 'createReservation', null);
}
