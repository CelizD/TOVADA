import { createOrder, listOrders } from '../../../../lib/orders-api';

export const dynamic = 'force-dynamic';
export const GET = listOrders;
export const POST = createOrder;
