import { closeShiftRoute } from '../../../../../../lib/cash-session-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return closeShiftRoute(request, (await params).id);
}
