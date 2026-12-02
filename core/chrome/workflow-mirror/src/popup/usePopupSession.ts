import { useCallback, useEffect, useMemo, useState } from 'react';
import { browser } from 'wxt/browser';
import type { OpenResult } from '@/contracts/candidate';
import type {
  PopupDecisionResponse,
  PopupStateResponse,
  StartWorkflowResponse,
} from '@/contracts/runtime-messages';

function parseTabIdFromSearch(): number | undefined {
  if (typeof window === 'undefined') return undefined;
  const raw = new URLSearchParams(window.location.search).get('tabId');
  if (!raw) return undefined;
  const parsed = Number(raw);
  return Number.isInteger(parsed) && parsed >= 0 ? parsed : undefined;
}

export type PopupSessionHandle = Readonly<{
  state: PopupStateResponse | null;
  lastOpenResult: OpenResult | null;
  refresh: () => Promise<void>;
  startWorkflow: () => Promise<StartWorkflowResponse | null>;
  decide: (decision: 'open' | 'dismiss' | 'cancel') => Promise<PopupDecisionResponse | null>;
}>;

export function usePopupSession(): PopupSessionHandle {
  const targetTabId = useMemo(() => parseTabIdFromSearch(), []);
  const [state, setState] = useState<PopupStateResponse | null>(null);
  const [lastOpenResult, setLastOpenResult] = useState<OpenResult | null>(null);

  const refresh = useCallback(async () => {
    try {
      const response = (await browser.runtime.sendMessage({
        type: 'get_popup_state',
        ...(targetTabId === undefined ? {} : { tabId: targetTabId }),
      })) as PopupStateResponse | undefined;
      if (response && typeof response.status === 'string') {
        setState(response);
      }
    } catch {
      // Ignore transient popup teardown errors.
    }
  }, [targetTabId]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const startWorkflow = useCallback(async (): Promise<StartWorkflowResponse | null> => {
    try {
      const res = (await browser.runtime.sendMessage({
        type: 'start_workflow',
        ...(targetTabId === undefined ? {} : { tabId: targetTabId }),
        source: 'popup',
      })) as StartWorkflowResponse | undefined;
      await refresh();
      return res ?? null;
    } catch {
      return null;
    }
  }, [refresh, targetTabId]);

  const decide = useCallback(
    async (decision: 'open' | 'dismiss' | 'cancel'): Promise<PopupDecisionResponse | null> => {
      const candidateId = state?.candidate?.candidateId;
      const generation = state?.generation ?? 0;
      try {
        const res = (await browser.runtime.sendMessage({
          type: 'popup_decision',
          decision,
          ...(candidateId === undefined ? {} : { candidateId }),
          generation,
        })) as PopupDecisionResponse | undefined;
        if (decision === 'open' && res?.result) {
          setLastOpenResult(res.result);
        }
        if (decision !== 'cancel') {
          await refresh();
        }
        return res ?? null;
      } catch {
        return null;
      }
    },
    [refresh, state],
  );

  return { state, lastOpenResult, refresh, startWorkflow, decide };
}
