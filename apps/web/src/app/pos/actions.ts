'use server';

import { quoteCart, type QuoteResult } from '@tavora/domain';
import { z } from 'zod';
import { activeAuth } from '../../lib/auth';
import { currentBranchContext } from '../../lib/branch-context';
import { draftCart } from '../../lib/pos-cart';

import { quoteInputs } from '../../lib/pos-order';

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
  const checked = quoteInputs.safeParse(data);
  if (error || !checked.success)
    return { error: 'No se pudo resolver el carrito.' };

  try {
    return { quote: quoteCart(checked.data.currency, checked.data.lines) };
  } catch {
    return { error: 'Revisa las cantidades y los límites de los importes.' };
  }
}

export type PosDraftResult = { id: string } | { error: string } | null;

export async function savePosOrderDraft(
  tenant: string,
  branch: string,
  _previous: PosDraftResult,
  form: FormData,
): Promise<PosDraftResult> {
  const key = z.uuid().safeParse(form.get('key'));
  const raw = form.get('cart');
  if (!key.success || typeof raw !== 'string' || raw.length > 900_000)
    return { error: 'Revisa el carrito antes de guardar.' };
  let decoded: unknown;
  try {
    decoded = JSON.parse(raw);
  } catch {
    return { error: 'El formato del carrito no es válido.' };
  }
  const cart = draftCart.safeParse(decoded);
  if (!cart.success || !cart.data.length)
    return { error: 'Agrega al menos una variante válida.' };

  const auth = await activeAuth();
  if (!auth) return { error: 'Vuelve a iniciar sesión para guardar.' };
  const context = await currentBranchContext(auth);
  if (
    context.status !== 'selected' ||
    context.branch.tenant_id !== tenant ||
    context.branch.branch_id !== branch
  )
    return { error: 'La sucursal activa cambió. Vuelve al punto de venta.' };

  const { data, error } = await auth.client
    .schema('api')
    .rpc('save_order_draft', {
      p_tenant_id: tenant,
      p_branch_id: branch,
      p_key: key.data,
      p_lines: cart.data.map(({ id, variantId, quantity, modifierIds }) => ({
        id,
        variantId,
        quantity,
        modifierIds,
      })),
    });
  const id = z.uuid().safeParse(data);
  if (!error && id.success) return { id: id.data };
  if (error?.code === '42501')
    return { error: 'No tienes permiso para guardar en esta sucursal.' };
  if (error?.code === 'PT409')
    return { error: 'La clave del borrador coincide con otro carrito.' };
  if (error?.code === 'PT422')
    return { error: 'Revisa cantidades, precios vigentes y modificadores.' };
  return {
    error:
      'No se pudo verificar el guardado. Puedes reintentar con este carrito.',
  };
}
