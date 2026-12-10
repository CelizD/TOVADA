import { inventoryCommandRoute } from '../../../../../../../../lib/inventory-api';

export const dynamic = 'force-dynamic';

export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  return inventoryCommandRoute(
    request,
    'discardRecipeDraft',
    (await params).id,
  );
}
