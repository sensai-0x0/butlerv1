import { z } from 'zod';

/** Zod mirror of shared/schemas/BridgeEnvelope.schema.json. */
export const BRIDGE_MESSAGE_TYPES = [
  'hello',
  'hello_ack',
  'context_event',
  'candidate_offer',
  'candidate_clear',
  'preview_decision',
  'execute_action',
  'action_result',
  'consent_update',
  /** Sent by butler-bridge-host itself when it can't reach Butler for Mac. */
  'host_status',
] as const;

export const BridgeEnvelopeSchema = z
  .object({
    protocolVersion: z.literal(1),
    msgId: z.string().min(1),
    sourceClient: z.enum(['chrome', 'vscode', 'macos']),
    generation: z.number().int().min(0),
    sentAtMs: z.number().int().min(0),
    type: z.enum(BRIDGE_MESSAGE_TYPES),
    butlerInitiated: z.boolean().optional(),
    payload: z.record(z.string(), z.unknown()),
  })
  .strict();

export type BridgeEnvelope = z.infer<typeof BridgeEnvelopeSchema>;
export type BridgeMessageType = BridgeEnvelope['type'];

export const NATIVE_HOST_NAME = 'com.metacogna.butler.bridge';

export function makeEnvelope(
  type: BridgeMessageType,
  payload: Record<string, unknown>,
  generation: number,
  nowMs: number,
  butlerInitiated?: boolean,
): BridgeEnvelope {
  return {
    protocolVersion: 1,
    msgId: crypto.randomUUID(),
    sourceClient: 'chrome',
    generation,
    sentAtMs: nowMs,
    type,
    ...(butlerInitiated === undefined ? {} : { butlerInitiated }),
    payload,
  };
}
