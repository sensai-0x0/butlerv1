import { z } from 'zod';

/** Zod mirror of shared/schemas/W3CAnchor.schema.json. */
export const W3CAnchorSchema = z.strictObject({
  domVersion: z.int().min(0),
  exact: z.string().min(1),
  prefix: z.string(),
  suffix: z.string(),
});

export type W3CAnchor = z.infer<typeof W3CAnchorSchema>;
