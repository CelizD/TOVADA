import { kdsOrderRoute } from '../../../../../../lib/kds-api';

export const dynamic = 'force-dynamic';

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return kdsOrderRoute(request, (await params).id);
}
