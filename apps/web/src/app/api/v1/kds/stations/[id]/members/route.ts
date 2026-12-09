import { kdsCommandRoute } from '../../../../../../../lib/kds-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return kdsCommandRoute(request, 'assignMember', (await params).id);
}
