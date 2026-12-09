import {
  currentRatesRoute,
  recordRateRoute,
} from '../../../../lib/exchange-rate-api';

export const dynamic = 'force-dynamic';

export async function GET(request: Request) {
  return currentRatesRoute(request);
}

export async function POST(request: Request) {
  return recordRateRoute(request);
}
