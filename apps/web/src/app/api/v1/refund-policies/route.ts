import {
  currentPoliciesRoute,
  setPolicyRoute,
} from '../../../../lib/refund-policy-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return currentPoliciesRoute(request);
}

export async function PUT(request: Request) {
  return setPolicyRoute(request);
}
