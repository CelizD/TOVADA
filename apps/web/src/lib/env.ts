import { z } from 'zod';
const schema = z.object({
  NODE_ENV: z
    .enum(['development', 'test', 'production'])
    .default('development'),
});
export function parseServerEnv(input: Record<string, unknown>) {
  return schema.parse(input);
}
