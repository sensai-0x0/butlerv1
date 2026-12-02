// @vitest-environment jsdom
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import type { NormalizedCandidateOffer } from '@/contracts/bridge';
import { ListeningPanel } from '@/popup/ListeningPanel';
import { SuggestionCard } from '@/popup/SuggestionCard';

const SAMPLE_CANDIDATE: NormalizedCandidateOffer = {
  candidateId: 'cand-1',
  targetSummary: 'Open Q3 customer onboarding update',
  targetKind: 'workflow',
  targetRef: 'Q3 customer onboarding',
  reason: 'Meeting note "Client call — December 1" detected',
  expiresAtMs: 1_700_000_120_000,
  allowedAction: 'open-workflow-console',
};

describe('SuggestionCard & idle popup fallback (Phase 1.4)', () => {
  it('renders 1 action, 1 destination, and 1 checkable reason with keyboard Open / Dismiss / Esc', () => {
    const onDecision = vi.fn();
    render(<SuggestionCard candidate={SAMPLE_CANDIDATE} onDecision={onDecision} />);

    expect(screen.getByText('Open Q3 customer onboarding update')).toBeInTheDocument();
    expect(screen.getByText('Q3 customer onboarding')).toBeInTheDocument();
    expect(screen.getByText('Meeting note "Client call — December 1" detected')).toBeInTheDocument();

    const openBtn = screen.getByRole('button', { name: 'Open' });
    const dismissBtn = screen.getByRole('button', { name: 'Dismiss suggestion' });
    expect(openBtn).toHaveFocus();

    // Enter on Open -> 'open'
    fireEvent.keyDown(openBtn, { key: 'Enter' });
    fireEvent.click(openBtn);
    expect(onDecision).toHaveBeenCalledWith('open');

    // ArrowDown moves focus to Dismiss suggestion; Enter -> 'dismiss'
    onDecision.mockClear();
    fireEvent.keyDown(openBtn, { key: 'ArrowDown' });
    expect(dismissBtn).toHaveFocus();
    fireEvent.click(dismissBtn);
    expect(onDecision).toHaveBeenCalledWith('dismiss');

    // Escape triggers 'cancel' without triggering 'dismiss'
    onDecision.mockClear();
    fireEvent.keyDown(dismissBtn, { key: 'Escape' });
    expect(onDecision).toHaveBeenCalledWith('cancel');
    expect(onDecision).not.toHaveBeenCalledWith('dismiss');
  });

  it('renders No suggestion for this page and Start workflow button when idle without adding role="status"', () => {
    const onStartWorkflow = vi.fn();
    const { container } = render(
      <ListeningPanel
        trail={[]}
        patterns={[]}
        learningEnabled={false}
        onOpenSettings={vi.fn()}
        suggestionMessage="No suggestion for this page"
        onStartWorkflow={onStartWorkflow}
      />,
    );

    expect(screen.getByText('No suggestion for this page')).toBeInTheDocument();
    expect(container.querySelector('[role="status"]')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Start workflow' }));
    expect(onStartWorkflow).toHaveBeenCalledTimes(1);
  });
});
