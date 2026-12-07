import { confirmOrder } from '../../../../../../lib/orders-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return confirmOrder(request, (await params).id);
}
