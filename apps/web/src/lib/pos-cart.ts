import { z } from 'zod';

export const draftLine = z.object({
  id: z.uuid(),
  variantId: z.uuid(),
  quantity: z.string().regex(/^(0|[1-9][0-9]{0,13})(\.[0-9]{1,6})?$/),
  modifierIds: z.uuid().array().max(100),
  label: z.string().trim().min(1).max(220),
});
export const draftCart = draftLine.array().max(200);
export type DraftLine = z.infer<typeof draftLine>;

export type PosProduct = {
  id: string;
  name: string;
  sku: string;
  currency: 'MXN' | 'USD';
  amount: string;
  groups: {
    id: string;
    name: string;
    minimum: number;
    maximum: number;
    options: { id: string; name: string; amount: string }[];
  }[];
};
