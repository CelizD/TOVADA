'use server';

import { quoteCart, type QuoteResult } from '@tavora/domain';
import { z } from 'zod';
import { activeAuth } from '../../lib/auth';
import { currentBranchContext } from '../../lib/branch-context';
import { draftCart } from '../../lib/pos-cart';

const inputs = z.object({
  currency: z.enum(['MXN', 'USD']),
  lines: z.array(
    z.object({
      id: z.uuid(),
      currency: z.enum(['MXN', 'USD']),
      quantity: z.string(),
      unitPrice: z.string(),
      unitModifierAmounts: z.string().array(),
      lineDiscount: z.string(),
      tax: z.object({ rate: z.string(), inclusive: z.boolean() }),
    }),
  ),
});

export type PosQuoteResult = { quote: QuoteResult } | { error: string } | null;

export async function calculatePosQuote(
  tenant: string,
  branch: string,
  _previous: PosQuoteResult,
  form: FormData,
): Promise<PosQuoteResult> {
  const payload = form.get('cart');
  if (typeof payload !== 'string' || payload.length > 900_000)
    return { error: 'Revisa el tamaño del carrito.' };
  let decoded: unknown;
  try {
    decoded = JSON.parse(payload);
  } catch {
    return { error: 'El formato del carrito no es válido.' };
  }
  const cart = draftCart.safeParse(decoded);
  if (!cart.success)
    return { error: 'Corrige cantidades y opciones del carrito.' };
  const auth = await activeAuth();
  if (!auth) return { error: 'Vuelve a iniciar sesión para cotizar.' };
  const context = await currentBranchContext(auth);
  if (
    context.status !== 'selected' ||
    context.branch.tenant_id !== tenant ||
    context.branch.branch_id !== branch
  )
    return { error: 'La sucursal activa cambió. Vuelve al punto de venta.' };

  const { data, error } = await auth.client
    .schema('api')
    .rpc('pos_quote_inputs', {
      p_tenant_id: tenant,
      p_branch_id: branch,
      p_lines: cart.data.map(({ id, variantId, quantity, modifierIds }) => ({
        id,
        variantId,
        quantity,
        modifierIds,
      })),
    });
  if (error?.message === 'pos_quote_unavailable')
    return {
      error:
        'Una variante perdió su disponibilidad o su precio vigente. Revisa el carrito.',
    };
  if (error?.message === 'pos_quote_modifiers_invalid')
    return {
      error:
        'Las opciones de una variante no cumplen sus límites o exclusiones.',
    };
  if (error?.code === '42501')
    return { error: 'No tienes permiso para cotizar desde esta sucursal.' };
  const checked = inputs.safeParse(data);
  if (error || !checked.success)
    return { error: 'No se pudo resolver el carrito.' };

  try {
    return { quote: quoteCart(checked.data.currency, checked.data.lines) };
  } catch {
    return { error: 'Revisa las cantidades y los límites de los importes.' };
  }
}
