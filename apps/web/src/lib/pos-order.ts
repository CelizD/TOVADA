import { z } from 'zod';

export const quoteInputs = z.object({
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

export const storedOrder = quoteInputs.extend({
  id: z.uuid(),
  version: z.string(),
  status: z.literal('draft'),
  businessDate: z.iso.date(),
  lines: quoteInputs.shape.lines.element
    .extend({
      name: z.string(),
      modifiers: z.array(z.object({ name: z.string(), amount: z.string() })),
    })
    .array(),
});
