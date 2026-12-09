import { shiftDetail } from '../../../../../lib/cash-session-api';

export const dynamic = 'force-dynamic';

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return shiftDetail(request, (await params).id);
}
