import { describe, expect, it } from 'vitest';
import {
  ChromeRuntimeMessageSchema,
  CitationAnchorItemSchema,
  ConnectorBadgeStateSchema,
  FieldDiffSchema,
  PopupStateResponseSchema,
  SidePanelStateSchema,
} from '@/contracts';

describe('ChromeRuntimeMessageSchema 15-member discriminated union', () => {
  const validMessages = [
    { type: 'get_popup_state', tabId: 1 },
    { type: 'popup_decision', decision: 'open', candidateId: 'cand_1', generation: 2 },
    { type: 'start_workflow', tabId: 1, source: 'toolbar_action', selectionText: 'Meeting notes' },
    { type: 'inspect_selection', tabId: 1 },
    { type: 'get_sidepanel_state', tabId: 1, taskId: 'task_1' },
    { type: 'sidepanel_decision', taskId: 'task_1', decision: 'approve', stepId: 'step_1' },
    { type: 'edit_plan', taskId: 'task_1', operation: 'edit_field', field: 'Status', proposedValue: 'Blocked' },
    {
      type: 'sidepanel_state_updated',
      state: {
        connected: true,
        macHostStatus: 'online',
        enabled: true,
        learningEnabled: false,
        consentGeneration: 1,
        generation: 2,
        activeTask: null,
        activeRun: null,
        connectorBadge: null,
        fieldDiffs: [],
        citations: [],
        lastError: null,
      },
    },
    { type: 'capture_page_context', generation: 2, includeSelection: true, includeVisibleText: false },
    {
      type: 'render_anchors',
      generation: 2,
      anchors: [
        {
          id: 'cit_1',
          label: 'Source quote',
          anchor: { domVersion: 1, exact: 'Q3 onboarding', prefix: '', suffix: '' },
        },
      ],
    },
    { type: 'clear_anchors', generation: 2, anchorIds: ['cit_1'] },
    {
      type: 'stage_draft',
      generation: 2,
      candidateId: 'cand_1',
      content: 'Draft text',
      butlerInitiated: true,
    },
    { type: 'anchor_invalidated', generation: 2, anchorIds: ['cit_1'], domVersion: 4, reason: 'dom_changed' },
    { type: 'get_connector_status', tabId: 1, url: 'https://www.notion.so/page' },
    { type: 'request_connector_permission', connectorId: 'notion' },
  ] as const;

  it('accepts all 15 valid runtime message types', () => {
    expect(validMessages).toHaveLength(15);
    for (const msg of validMessages) {
      expect(ChromeRuntimeMessageSchema.parse(msg)).toEqual(msg);
    }
  });

  it('rejects unknown types, extra keys, stage_draft without butlerInitiated: true, and empty anchorIds', () => {
    expect(ChromeRuntimeMessageSchema.safeParse({ type: 'CREATE_TASK' }).success).toBe(false);
    expect(ChromeRuntimeMessageSchema.safeParse({ type: 'get_popup_state', extra: 1 }).success).toBe(false);
    expect(
      ChromeRuntimeMessageSchema.safeParse({
        type: 'stage_draft',
        generation: 2,
        candidateId: 'cand_1',
        content: 'Draft',
        butlerInitiated: false,
      }).success,
    ).toBe(false);
    expect(
      ChromeRuntimeMessageSchema.safeParse({
        type: 'anchor_invalidated',
        anchorIds: [],
        domVersion: 1,
        reason: 'missing',
      }).success,
    ).toBe(false);
  });
});

describe('UI State Schemas', () => {
  it('validates PopupStateResponse, SidePanelState, FieldDiff, ConnectorBadgeState, and CitationAnchorItem', () => {
    const popupState = {
      status: 'available' as const,
      generation: 3,
      candidate: {
        candidateId: 'cand_1',
        targetSummary: 'Update Projects',
        targetKind: 'workflow' as const,
        targetRef: 'https://www.notion.so/projects',
        reason: 'Explicit selection ready',
        expiresAtMs: 1_764_633_720_000,
        allowedAction: 'open-workflow-console' as const,
      },
      message: null,
    };
    expect(PopupStateResponseSchema.parse(popupState)).toEqual(popupState);

    const diff = {
      field: 'Status',
      fieldType: 'select',
      currentValue: 'In progress',
      proposedValue: 'Blocked',
    };
    expect(FieldDiffSchema.parse(diff)).toEqual(diff);

    const badge = {
      matched: true,
      connectorId: 'notion',
      name: 'Notion',
      hasPermission: true,
      scopeSummary: 'https://www.notion.so/*',
    };
    expect(ConnectorBadgeStateSchema.parse(badge)).toEqual(badge);

    const citation = {
      id: 'cit_1',
      label: 'Client call note',
      quotedText: 'Waiting on legal sign-off',
      anchor: null,
    };
    expect(CitationAnchorItemSchema.parse(citation)).toEqual(citation);

    const sidePanel = {
      connected: false,
      macHostStatus: 'offline' as const,
      enabled: true,
      learningEnabled: false,
      consentGeneration: 0,
      generation: 1,
      activeTask: null,
      activeRun: null,
      connectorBadge: badge,
      fieldDiffs: [diff],
      citations: [citation],
      lastError: null,
    };
    expect(SidePanelStateSchema.parse(sidePanel)).toEqual(sidePanel);
  });
});
