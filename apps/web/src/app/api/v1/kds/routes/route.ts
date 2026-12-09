import { kdsCommandRoute } from '../../../../../lib/kds-api';

export const dynamic = 'force-dynamic';

export async function PUT(request: Request) {
  return kdsCommandRoute(request, 'setRoute', null);
}
