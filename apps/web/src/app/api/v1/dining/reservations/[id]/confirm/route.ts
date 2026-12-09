import { diningCommandRoute } from '../../../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return diningCommandRoute(request, 'confirmReservation', (await params).id);
}
