import { diningCommandRoute } from '../../../../../../lib/dining-api';

export const dynamic = 'force-dynamic';

export async function PATCH(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return diningCommandRoute(request, 'updateTable', (await params).id);
}
