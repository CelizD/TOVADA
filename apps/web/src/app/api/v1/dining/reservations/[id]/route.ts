import {
  diningCommandRoute,
  reservationDetailRoute,
} from '../../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return reservationDetailRoute(request, (await params).id);
}

export async function PATCH(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return diningCommandRoute(request, 'updateReservation', (await params).id);
}
