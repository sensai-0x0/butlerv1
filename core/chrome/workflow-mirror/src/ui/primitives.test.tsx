// @vitest-environment jsdom

import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { Button, IconButton } from './primitives';

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe('UI primitives', () => {
  it('keeps a loading action disabled and exposes its busy state', () => {
    render(<Button loading>Save workflow</Button>);
    const button = screen.getByRole('button', { name: 'Save workflow' });
    expect(button).toBeDisabled();
    expect(button).toHaveAttribute('aria-busy', 'true');
  });

  it('delays pointer tooltips and dismisses them with Escape', () => {
    vi.useFakeTimers();
    render(<IconButton label="Settings">⚙</IconButton>);
    const button = screen.getByRole('button', { name: 'Settings' });
    const tooltip = screen.getByRole('tooltip', { hidden: true });

    expect(tooltip).toHaveAttribute('data-visible', 'false');
    fireEvent.mouseEnter(button.parentElement!);
    act(() => vi.advanceTimersByTime(349));
    expect(tooltip).toHaveAttribute('data-visible', 'false');
    act(() => vi.advanceTimersByTime(1));
    expect(tooltip).toHaveAttribute('data-visible', 'true');

    fireEvent.keyDown(button, { key: 'Escape' });
    expect(tooltip).toHaveAttribute('data-visible', 'false');
  });

  it('shows tooltips immediately for keyboard focus', () => {
    vi.useFakeTimers();
    render(<IconButton label="Back">←</IconButton>);
    const button = screen.getByRole('button', { name: 'Back' });
    const tooltip = screen.getByRole('tooltip', { hidden: true });

    fireEvent.focus(button);
    act(() => vi.runOnlyPendingTimers());
    expect(tooltip).toHaveAttribute('data-visible', 'true');
    expect(button).toHaveAttribute('aria-describedby', tooltip.id);
  });
});
