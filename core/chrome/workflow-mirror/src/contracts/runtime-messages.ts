import { z } from 'zod';
import { W3CAnchorSchema } from './anchor';
import { NormalizedCandidateOfferSchema } from './bridge';
import { OpenResultSchema } from './candidate';
import { PlanStepSchema, TaskEnvelopeSchema, WorkflowRunSchema } from './workflow';

export const FieldDiffSchema = z.strictObject({
  field: z.string().min(1),
  fieldType: z.string().min(1),
  currentValue: z.string().nullable().optional(),
  proposedValue: z.string(),
});
export type FieldDiff = z.infer<typeof FieldDiffSchema>;

export const ConnectorBadgeStateSchema = z.strictObject({
  matched: z.boolean(),
  connectorId: z.string().nullable(),
  name: z.string().nullable(),
  hasPermission: z.boolean(),
  scopeSummary: z.string().nullable(),
});
export type ConnectorBadgeState = z.infer<typeof ConnectorBadgeStateSchema>;

export const CitationAnchorItemSchema = z.strictObject({
  id: z.string().min(1),
  label: z.string().min(1),
  quotedText: z.string().min(1),
  anchor: W3CAnchorSchema.nullable().optional(),
});
export type CitationAnchorItem = z.infer<typeof CitationAnchorItemSchema>;

export const POPUP_STATUSES = ['idle', 'evaluating', 'available', 'offline', 'disabled'] as const;
export const PopupStatusSchema = z.enum(POPUP_STATUSES);
export type PopupStatus = z.infer<typeof PopupStatusSchema>;

export const PopupStateResponseSchema = z.strictObject({
  status: PopupStatusSchema,
  generation: z.int().min(0),
  candidate: NormalizedCandidateOfferSchema.nullable(),
  message: z.string().nullable(),
});
export type PopupStateResponse = z.infer<typeof PopupStateResponseSchema>;

export const MAC_HOST_STATUSES = ['online', 'offline'] as const;
export const MacHostStatusSchema = z.enum(MAC_HOST_STATUSES);
export type MacHostStatus = z.infer<typeof MacHostStatusSchema>;

export const SidePanelStateSchema = z.strictObject({
  connected: z.boolean(),
  macHostStatus: MacHostStatusSchema,
  enabled: z.boolean(),
  learningEnabled: z.boolean(),
  consentGeneration: z.int().min(0),
  generation: z.int().min(0),
  activeTask: TaskEnvelopeSchema.nullable(),
  activeRun: WorkflowRunSchema.nullable(),
  connectorBadge: ConnectorBadgeStateSchema.nullable(),
  fieldDiffs: z.array(FieldDiffSchema),
  citations: z.array(CitationAnchorItemSchema),
  lastError: z.string().nullable(),
});
export type SidePanelState = z.infer<typeof SidePanelStateSchema>;

export const RenderAnchorInputSchema = z.strictObject({
  id: z.string().min(1),
  label: z.string().min(1),
  anchor: W3CAnchorSchema,
});
export type RenderAnchorInput = z.infer<typeof RenderAnchorInputSchema>;

export const GetPopupStateMessageSchema = z.strictObject({
  type: z.literal('get_popup_state'),
  tabId: z.int().min(0).optional(),
});

export const PopupDecisionMessageSchema = z.strictObject({
  type: z.literal('popup_decision'),
  decision: z.enum(['open', 'dismiss', 'cancel']),
  candidateId: z.string().min(1).optional(),
  generation: z.int().min(0),
});

export const StartWorkflowMessageSchema = z.strictObject({
  type: z.literal('start_workflow'),
  tabId: z.int().min(0).optional(),
  source: z.enum(['toolbar_action', 'context_menu', 'keyboard_shortcut', 'popup', 'sidepanel']),
  selectionText: z.string().optional(),
});

export const InspectSelectionMessageSchema = z.strictObject({
  type: z.literal('inspect_selection'),
  tabId: z.int().min(0).optional(),
});

export const GetSidePanelStateMessageSchema = z.strictObject({
  type: z.literal('get_sidepanel_state'),
  tabId: z.int().min(0).optional(),
  taskId: z.string().optional(),
});

export const SidePanelDecisionMessageSchema = z.strictObject({
  type: z.literal('sidepanel_decision'),
  taskId: z.string().min(1),
  decision: z.enum(['approve', 'reject', 'cancel', 'change_target']),
  stepId: z.string().min(1).optional(),
  targetRef: z.string().min(1).optional(),
  reason: z.string().optional(),
});

export const EditPlanMessageSchema = z.strictObject({
  type: z.literal('edit_plan'),
  taskId: z.string().min(1),
  operation: z.enum(['reorder', 'remove_step', 'edit_step', 'edit_field']),
  stepId: z.string().min(1).optional(),
  plan: z.array(PlanStepSchema).optional(),
  field: z.string().min(1).optional(),
  proposedValue: z.string().optional(),
});

export const SidePanelStateUpdatedMessageSchema = z.strictObject({
  type: z.literal('sidepanel_state_updated'),
  state: SidePanelStateSchema,
});

export const CapturePageContextMessageSchema = z.strictObject({
  type: z.literal('capture_page_context'),
  generation: z.int().min(0),
  includeSelection: z.boolean(),
  includeVisibleText: z.boolean(),
});

export const RenderAnchorsMessageSchema = z.strictObject({
  type: z.literal('render_anchors'),
  generation: z.int().min(0),
  anchors: z.array(RenderAnchorInputSchema),
});

export const ClearAnchorsMessageSchema = z.strictObject({
  type: z.literal('clear_anchors'),
  generation: z.int().min(0).optional(),
  anchorIds: z.array(z.string()).optional(),
});

export const StageDraftMessageSchema = z.strictObject({
  type: z.literal('stage_draft'),
  generation: z.int().min(0),
  candidateId: z.string().min(1),
  content: z.string(),
  targetSelectorHint: z.string().optional(),
  butlerInitiated: z.literal(true),
});

export const AnchorInvalidatedMessageSchema = z.strictObject({
  type: z.literal('anchor_invalidated'),
  generation: z.int().min(0).optional(),
  anchorIds: z.array(z.string().min(1)).min(1),
  domVersion: z.int().min(0),
  reason: z.enum(['ambiguous', 'missing', 'dom_changed']),
});

export const GetConnectorStatusMessageSchema = z.strictObject({
  type: z.literal('get_connector_status'),
  tabId: z.int().min(0).optional(),
  url: z.string().optional(),
});

export const RequestConnectorPermissionMessageSchema = z.strictObject({
  type: z.literal('request_connector_permission'),
  connectorId: z.string().min(1),
});

/** 15-member strict discriminated union for SW <-> Popup / SidePanel / Content runtime IPC. */
export const ChromeRuntimeMessageSchema = z.discriminatedUnion('type', [
  GetPopupStateMessageSchema,
  PopupDecisionMessageSchema,
  StartWorkflowMessageSchema,
  InspectSelectionMessageSchema,
  GetSidePanelStateMessageSchema,
  SidePanelDecisionMessageSchema,
  EditPlanMessageSchema,
  SidePanelStateUpdatedMessageSchema,
  CapturePageContextMessageSchema,
  RenderAnchorsMessageSchema,
  ClearAnchorsMessageSchema,
  StageDraftMessageSchema,
  AnchorInvalidatedMessageSchema,
  GetConnectorStatusMessageSchema,
  RequestConnectorPermissionMessageSchema,
]);
export type ChromeRuntimeMessage = z.infer<typeof ChromeRuntimeMessageSchema>;

export const PopupDecisionResponseSchema = z.strictObject({
  ok: z.boolean(),
  result: OpenResultSchema.optional(),
  error: z.string().optional(),
});
export type PopupDecisionResponse = z.infer<typeof PopupDecisionResponseSchema>;

export const StartWorkflowResponseSchema = z.strictObject({
  ok: z.boolean(),
  taskId: z.string().optional(),
  error: z.string().optional(),
});
export type StartWorkflowResponse = z.infer<typeof StartWorkflowResponseSchema>;

export const InspectSelectionResponseSchema = z.strictObject({
  ok: z.boolean(),
  origin: z.string().optional(),
  normalizedPath: z.string().optional(),
  url: z.string().optional(),
  title: z.string().optional(),
  selectionText: z.string().optional(),
  domVersion: z.int().min(0).optional(),
  anchor: W3CAnchorSchema.optional(),
  error: z.string().optional(),
});
export type InspectSelectionResponse = z.infer<typeof InspectSelectionResponseSchema>;

export const SidePanelDecisionResponseSchema = z.strictObject({
  ok: z.boolean(),
  task: TaskEnvelopeSchema.optional(),
  openResult: OpenResultSchema.optional(),
  error: z.string().optional(),
});
export type SidePanelDecisionResponse = z.infer<typeof SidePanelDecisionResponseSchema>;

export const EditPlanResponseSchema = z.strictObject({
  ok: z.boolean(),
  task: TaskEnvelopeSchema.optional(),
  error: z.string().optional(),
});
export type EditPlanResponse = z.infer<typeof EditPlanResponseSchema>;

export const CapturePageContextResponseSchema = z.strictObject({
  ok: z.boolean(),
  url: z.string().optional(),
  origin: z.string().optional(),
  normalizedPath: z.string().optional(),
  title: z.string().optional(),
  domVersion: z.int().min(0).optional(),
  selectionText: z.string().optional(),
  visibleText: z.string().optional(),
  selectionAnchor: W3CAnchorSchema.optional(),
  error: z.string().optional(),
});
export type CapturePageContextResponse = z.infer<typeof CapturePageContextResponseSchema>;

export const RenderAnchorsResponseSchema = z.strictObject({
  ok: z.boolean(),
  renderedIds: z.array(z.string()),
  failedIds: z.array(z.string()),
});
export type RenderAnchorsResponse = z.infer<typeof RenderAnchorsResponseSchema>;

export const SimpleOkResponseSchema = z.strictObject({
  ok: z.boolean(),
});
export type SimpleOkResponse = z.infer<typeof SimpleOkResponseSchema>;

export const ConnectorStatusResponseSchema = z.strictObject({
  ok: z.boolean(),
  badge: ConnectorBadgeStateSchema,
});
export type ConnectorStatusResponse = z.infer<typeof ConnectorStatusResponseSchema>;

export const ConnectorPermissionResponseSchema = z.strictObject({
  ok: z.boolean(),
  granted: z.boolean(),
  error: z.string().optional(),
});
export type ConnectorPermissionResponse = z.infer<typeof ConnectorPermissionResponseSchema>;
