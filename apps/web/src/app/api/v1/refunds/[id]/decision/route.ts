import { decideRefundRoute } from '../../../../../../lib/refunds-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return decideRefundRoute(request, (await params).id);
}
