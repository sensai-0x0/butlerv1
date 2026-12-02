import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  CandidateOfferInputSchema,
  CandidateOfferPayloadSchema,
  CandidateSchema,
  FlattenedCandidateOfferPayloadSchema,
  OpenResultSchema,
  makeEnvelope,
  normalizeCandidateOffer,
  toOpenResult,
} from '@/contracts';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../../..');

function readSchema(name: string): { required: string[]; properties: Record<string, unknown> } {
  return JSON.parse(
    readFileSync(path.join(REPO_ROOT, 'shared/schemas', `${name}.schema.json`), 'utf8'),
  ) as { required: string[]; properties: Record<string, unknown> };
}

describe('CandidateSchema', () => {
  const validCandidate = {
    id: 'cand_123',
    source: {
      rootKey: 'chrome',
      contextKey: 'tab:1',
      origin: 'https://www.notion.so',
      normalizedPath: '/client-call-dec-1',
      version: 1,
      generation: 3,
      capturedAtMs: 1_764_633_600_000,
    },
    targetRef: 'https://www.notion.so/projects/q3-onboarding',
    targetSummary: 'Update Q3 customer onboarding in Projects',
    targetKind: 'workflow' as const,
    evidence: {
      kind: 'pattern',
      reason: 'Matched Meeting note to project update workflow',
      layout: 'mirrored' as const,
      support: 4,
      sampleSize: 5,
    },
    expiresAtMs: 1_764_633_720_000,
    action: 'open-workflow-console' as const,
  };

  it('matches Candidate.schema.json properties and required keys', () => {
    const schema = readSchema('Candidate');
    expect(Object.keys(CandidateSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(CandidateSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('allows additionalProperties on evidence while rejecting unknown root properties', () => {
    const withExtraEvidence = {
      ...validCandidate,
      evidence: { kind: 'k', reason: 'r', layout: null, extraMeta: 42 },
    };
    expect(CandidateSchema.parse(withExtraEvidence)).toEqual(withExtraEvidence);
    expect(CandidateSchema.safeParse({ ...validCandidate, extraRoot: 1 }).success).toBe(false);
    expect(
      CandidateSchema.safeParse({
        ...validCandidate,
        evidence: { ...validCandidate.evidence, layout: 'floating' },
      }).success,
    ).toBe(false);
    expect(
      CandidateSchema.safeParse({
        ...validCandidate,
        evidence: { kind: 'k', reason: '' },
      }).success,
    ).toBe(false);
  });
});

describe('CandidateOfferPayloadSchema and normalizeCandidateOffer', () => {
  it('accepts and normalizes both canonical Candidate and flattened BridgeServerActor payloads', () => {
    const flattened = {
      candidateId: 'cand_1a2b3c4d',
      targetSummary: 'Open in Workflow Mirror · Meeting note -> Project update',
      targetKind: 'workflow' as const,
      targetRef: 'https://linear.app/team/issue',
      reason: 'Supported connector page detected',
      expiresAtMs: 1_764_633_720_000,
      allowedAction: 'open-workflow-console' as const,
    };
    expect(FlattenedCandidateOfferPayloadSchema.parse(flattened)).toEqual(flattened);
    expect(CandidateOfferPayloadSchema.parse(flattened)).toEqual(flattened);

    const canonical = {
      id: 'cand_1a2b3c4d',
      source: {
        rootKey: 'chrome',
        contextKey: 'tab:9',
        version: 1,
        generation: 3,
        capturedAtMs: 1_764_633_600_000,
      },
      targetRef: 'https://linear.app/team/issue',
      targetSummary: 'Open in Workflow Mirror · Meeting note -> Project update',
      targetKind: 'workflow' as const,
      evidence: {
        kind: 'connector',
        reason: 'Supported connector page detected',
      },
      expiresAtMs: 1_764_633_720_000,
      action: 'open-workflow-console' as const,
    };
    expect(CandidateOfferInputSchema.parse(canonical)).toEqual(canonical);

    const normFromFlat = normalizeCandidateOffer(flattened);
    const normFromCanonical = normalizeCandidateOffer(canonical);
    expect(normFromFlat).toEqual({
      candidateId: 'cand_1a2b3c4d',
      targetSummary: 'Open in Workflow Mirror · Meeting note -> Project update',
      targetKind: 'workflow',
      targetRef: 'https://linear.app/team/issue',
      reason: 'Supported connector page detected',
      expiresAtMs: 1_764_633_720_000,
      allowedAction: 'open-workflow-console',
    });
    expect(normFromCanonical).toMatchObject(normFromFlat);
    expect(normFromCanonical.source).toEqual(canonical.source);
    expect(normFromCanonical.evidence).toEqual(canonical.evidence);
  });

  it('rejects malformed candidate_offer payloads', () => {
    expect(CandidateOfferPayloadSchema.safeParse({ candidateId: 'c1' }).success).toBe(false);
    expect(
      CandidateOfferPayloadSchema.safeParse({
        candidateId: 'c1',
        targetSummary: 's',
        targetKind: 'invalid_kind',
        targetRef: 'r',
        reason: 'why',
        expiresAtMs: 100,
        allowedAction: 'open-workflow-console',
      }).success,
    ).toBe(false);
  });
});

describe('OpenResultSchema and toOpenResult', () => {
  it('matches OpenResult.schema.json properties and required keys', () => {
    const schema = readSchema('OpenResult');
    expect(Object.keys(OpenResultSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(OpenResultSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('rejects empty candidateId and hydrates missing payload.generation from outer BridgeEnvelope', () => {
    expect(
      OpenResultSchema.safeParse({ candidateId: '', generation: 1, status: 'stale-context' }).success,
    ).toBe(false);

    const envelope = {
      ...makeEnvelope(
        'action_result',
        { candidateId: 'cand_1a2b3c4d', status: 'opened', butlerInitiated: true },
        4,
        1_764_633_600_000,
        true,
      ),
      sourceClient: 'macos' as const,
    };

    expect(toOpenResult(envelope)).toEqual({
      candidateId: 'cand_1a2b3c4d',
      generation: 4,
      status: 'opened',
      butlerInitiated: true,
    });
  });

  it('rejects toOpenResult when payload has empty candidateId or wrong envelope type', () => {
    const badCandidate = makeEnvelope(
      'action_result',
      { candidateId: '', status: 'stale-context', butlerInitiated: true },
      2,
      1_000,
    );
    expect(() => toOpenResult(badCandidate)).toThrow();

    const wrongType = makeEnvelope('hello', { client: 'chrome-extension' }, 0, 1_000);
    expect(() => toOpenResult(wrongType)).toThrow();
  });
});
