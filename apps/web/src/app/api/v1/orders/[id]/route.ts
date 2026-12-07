import { editOrder, orderDetail } from '../../../../../lib/orders-api';

export const dynamic = 'force-dynamic';
type Context = { params: Promise<{ id: string }> };

export async function GET(request: Request, { params }: Context) {
  return orderDetail(request, (await params).id);
}

export async function PATCH(request: Request, { params }: Context) {
  return editOrder(request, (await params).id);
}
