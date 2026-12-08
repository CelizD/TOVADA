import { refundDetail } from '../../../../../lib/refunds-api';

export const dynamic = 'force-dynamic';

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return refundDetail(request, (await params).id);
}
