import { z } from 'zod';

/** Zod mirror of shared/schemas/BrowserSnapshot.schema.json. */
export const BrowserSnapshotSchema = z.strictObject({
  tabId: z.int().min(0),
  windowId: z.int().min(0),
  origin: z.string().min(1),
  normalizedPath: z.string(),
  domVersion: z.int().min(0),
  generation: z.int().min(0),
  capturedAtMs: z.int().min(0),
});

export type BrowserSnapshot = z.infer<typeof BrowserSnapshotSchema>;

/** Zod mirror of shared/schemas/SourceSnapshot.schema.json. */
export const SourceSnapshotSchema = z.strictObject({
  rootKey: z.string().min(1),
  contextKey: z.string().min(1),
  documentKey: z.string().nullable().optional(),
  sourcePath: z.string().nullable().optional(),
  origin: z.string().nullable().optional(),
  normalizedPath: z.string().nullable().optional(),
  tabId: z.int().nullable().optional(),
  windowId: z.int().nullable().optional(),
  domVersion: z.int().min(0).nullable().optional(),
  isFocused: z.boolean().optional(),
  version: z.int().min(0),
  generation: z.int().min(0),
  capturedAtMs: z.int().min(0),
});

export type SourceSnapshot = z.infer<typeof SourceSnapshotSchema>;
