import { z } from 'zod';

export const operatingSettings = z.object({
  currency: z.enum(['MXN', 'USD']),
  timezone: z.string().trim().min(1).max(100),
  cutoff: z.string().regex(/^([01][0-9]|2[0-3]):[0-5][0-9]$/),
});

export const branchSettingsVersion = z.string().regex(/^[1-9][0-9]{0,18}$/);
