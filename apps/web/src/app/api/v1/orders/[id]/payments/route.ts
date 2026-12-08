import { payOrder } from '../../../../../../lib/orders-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return payOrder(request, (await params).id);
}
