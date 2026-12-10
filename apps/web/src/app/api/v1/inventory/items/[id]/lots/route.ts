import { lotsRoute } from '../../../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return lotsRoute(request, (await params).id);
}
