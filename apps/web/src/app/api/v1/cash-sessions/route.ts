import { openShiftRoute } from '../../../../lib/cash-session-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return openShiftRoute(request);
}
