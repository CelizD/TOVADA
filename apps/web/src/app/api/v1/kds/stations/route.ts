import { kdsCommandRoute } from '../../../../../lib/kds-api';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  return kdsCommandRoute(request, 'createStation', null);
}
