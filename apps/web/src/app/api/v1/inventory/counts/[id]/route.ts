import { countRoute } from '../../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return countRoute(request, (await params).id);
}
