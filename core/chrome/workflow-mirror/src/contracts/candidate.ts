import { z } from 'zod';
import {
  CandidateActionSchema,
  CandidateTargetKindSchema,
  OpenResultStatusSchema,
} from './primitives';
import { SourceSnapshotSchema } from './snapshots';

export const CANDIDATE_LAYOUTS = ['mirrored', 'adjacent'] as const;
export const CandidateLayoutSchema = z.enum(CANDIDATE_LAYOUTS);
export type CandidateLayout = z.infer<typeof CandidateLayoutSchema>;

export const CandidateEvidenceSchema = z.looseObject({
  kind: z.string(),
  reason: z.string().min(1),
  layout: CandidateLayoutSchema.nullable().optional(),
  support: z.int().min(0).nullable().optional(),
  sampleSize: z.int().min(0).nullable().optional(),
});

export type CandidateEvidence = z.infer<typeof CandidateEvidenceSchema>;

/** Zod mirror of shared/schemas/Candidate.schema.json. */
export const CandidateSchema = z.strictObject({
  id: z.string().min(1),
  source: SourceSnapshotSchema,
  targetRef: z.string().min(1),
  targetSummary: z.string().min(1),
  targetKind: CandidateTargetKindSchema,
  evidence: CandidateEvidenceSchema,
  expiresAtMs: z.int().min(0),
  action: CandidateActionSchema,
});

export type Candidate = z.infer<typeof CandidateSchema>;

/** Zod mirror of shared/schemas/OpenResult.schema.json. */
export const OpenResultSchema = z.strictObject({
  candidateId: z.string().min(1),
  generation: z.int().min(0),
  status: OpenResultStatusSchema,
  butlerInitiated: z.boolean().optional(),
  reason: z.string().nullable().optional(),
});

export type OpenResult = z.infer<typeof OpenResultSchema>;
