import { z } from 'zod';

/** Zod mirror of shared/schemas/ContextObject.schema.json. */
export const ContextObjectSchema = z
  .object({
    app: z.string().min(1),
    bundle_id: z.string().optional(),
    surface: z.enum(['editable_text', 'static_text', 'web_content', 'compose_window', 'document', 'unknown']),
    text_block: z
      .object({
        id: z.string().min(1),
        role: z.enum(['editable_text', 'static_text', 'secure_text']),
        content_scope: z.enum(['selection', 'field']),
        text: z.string().max(20_000).optional(),
        caret: z.number().int().min(0).optional(),
        /** [location, length] in UTF-16 code units. */
        selection: z.tuple([z.number().int().min(0), z.number().int().min(0)]).optional(),
      })
      .strict()
      .optional(),
    ui_context: z
      .object({
        window_title: z.string().optional(),
        visible_elements: z.array(z.string()).max(32),
        likely_task: z
          .enum(['email_reply', 'summarize', 'rewrite', 'extract', 'compare', 'fill', 'organize', 'automate', 'unknown'])
          .optional(),
      })
      .strict(),
    confidence: z.number().min(0).max(1),
    rationale: z.string().optional(),
    privacy: z
      .object({
        redacted_fields: z.array(z.string()),
        retention: z.enum(['session_only', 'task_only']),
        sensitive: z.boolean().optional(),
      })
      .strict(),
  })
  .strict();

export type ContextObject = z.infer<typeof ContextObjectSchema>;

/** Stable identity of a context version, mirroring Swift's `versionKey` for suppression. */
export function versionKey(ctx: ContextObject): string {
  const range = ctx.text_block?.selection?.join(',') ?? '-';
  return `${ctx.bundle_id ?? ctx.app}|${ctx.text_block?.id ?? '-'}|${range}|${ctx.text_block?.text?.length ?? 0}`;
}
