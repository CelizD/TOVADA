import {
  closePoliciesRoute,
  setClosePolicyRoute,
} from '../../../../lib/cash-reconciliation-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return closePoliciesRoute(request);
}

export async function PUT(request: Request) {
  return setClosePolicyRoute(request);
}
