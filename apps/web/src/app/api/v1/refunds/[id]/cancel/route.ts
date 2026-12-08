import { cancelRefundRoute } from '../../../../../../lib/refunds-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return cancelRefundRoute(request, (await params).id);
}
