import { z } from 'zod';
import type { PreviewDecisionPayload } from '@/contracts/bridge';

/**
 * `candidate_offer` payload sent by Butler for Mac (BridgeServerActor). The popup renders it
 * as a context card with the same three outcomes as macOS: Open, Dismiss suggestion, and
 * Escape (closes the popup and preserves the candidate). task-uiux 10.2.
 */
export const CandidateOfferSchema = z
  .object({
    candidateId: z.string().min(1),
    targetSummary: z.string().min(1).max(200),
    targetKind: z.enum(['workflow', 'existing_file', 'browser_tab', 'database_record', 'note']),
    targetRef: z.string().min(1),
    reason: z.string().min(1).max(300),
    expiresAtMs: z.number().int().min(0),
    allowedAction: z.enum([
      'open-existing-file',
      'open-workflow-console',
      'focus-tab',
      'open-allowlisted-url',
      'stage-draft',
    ]),
  })
  .strict();

export type CandidateOffer = z.infer<typeof CandidateOfferSchema>;
export type CandidateChoice = 'open' | 'dismiss';

/** Parses an offer and rejects anything already expired. */
export function parseOffer(payload: unknown, nowMs: number): CandidateOffer | null {
  const parsed = CandidateOfferSchema.safeParse(payload);
  if (!parsed.success || parsed.data.expiresAtMs <= nowMs) return null;
  return parsed.data;
}

export function isActive(candidate: CandidateOffer | null, nowMs: number): candidate is CandidateOffer {
  return candidate !== null && candidate.expiresAtMs > nowMs;
}

/** The `preview_decision` payload the Mac expects (choice is a PreviewChoice raw value). */
export function decisionPayload(candidate: CandidateOffer, choice: CandidateChoice): PreviewDecisionPayload {
  return { choice, candidateId: candidate.candidateId };
}
