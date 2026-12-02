// @vitest-environment jsdom

import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { ActiveReflectionAction } from './ActiveReflectionAction';

afterEach(cleanup);

describe('ActiveReflectionAction', () => {
  it('invokes the explicit open action', () => {
    const onOpen = vi.fn();
    render(<ActiveReflectionAction activeReflection={{ status: 'idle' }} workflowSaved={null} onOpen={onOpen} />);

    fireEvent.click(screen.getByRole('button', { name: 'Active Reflection' }));
    expect(onOpen).toHaveBeenCalledOnce();
  });

  it('shows pending state and prevents duplicate requests', () => {
    const onOpen = vi.fn();
    render(<ActiveReflectionAction activeReflection={{ status: 'opening' }} workflowSaved={null} onOpen={onOpen} />);

    expect(screen.getByRole('button', { name: 'Active Reflection' })).toBeDisabled();
    expect(screen.getByRole('status')).toHaveTextContent('Opening Active Reflection…');
  });

  it.each([
    ['opened' as const, 'Active Reflection opened in Butler for Mac.'],
    ['unavailable' as const, 'Active Reflection is unavailable in Butler for Mac.'],
  ])('shows the %s acknowledgement', (status, message) => {
    render(
      <ActiveReflectionAction
        activeReflection={{ status, draftId: 'draft_1' }}
        workflowSaved={null}
        onOpen={vi.fn()}
      />,
    );

    expect(screen.getByRole('status')).toHaveTextContent(message);
  });

  it('shows a concise saved workflow confirmation', () => {
    render(
      <ActiveReflectionAction
        activeReflection={{ status: 'opened' }}
        workflowSaved={{ workflowId: 'workflow_1', name: 'Weekly review', version: 2 }}
        onOpen={vi.fn()}
      />,
    );

    expect(screen.getByRole('status')).toHaveTextContent('Saved “Weekly review” · version 2.');
  });
});
