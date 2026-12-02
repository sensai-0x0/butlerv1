// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { BrowserSnapshotSchema } from '@/contracts/snapshots';

const mockTabs = vi.hoisted(() => ({
  get: vi.fn(),
  query: vi.fn(),
}));

const mockScripting = vi.hoisted(() => ({
  executeScript: vi.fn(),
}));

const mockWindows = vi.hoisted(() => ({
  getLastFocused: vi.fn(),
}));

vi.mock('wxt/browser', () => ({
  browser: {
    tabs: mockTabs,
    scripting: mockScripting,
    windows: mockWindows,
  },
}));

vi.mock('@/lib/log', () => ({
  log: {
    warn: vi.fn(),
    error: vi.fn(),
  },
}));

const { TabContextAdapter, extractPageContextScript, isSensitivePath } = await import(
  '@/background/tab-context-adapter'
);
const { log } = await import('@/lib/log');

describe('TabContextAdapter (Phase 1.2–1.3)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    document.body.replaceChildren();
    document.title = '';
  });

  it('captures a strict BrowserSnapshot-valid context only on explicit invocation', async () => {
    mockTabs.get.mockResolvedValue({
      id: 42,
      windowId: 7,
      url: 'https://www.notion.so/workspace/1234567890abcdef1234567890abcdef?v=1',
      title: 'Client call — December 1',
      incognito: false,
      active: true,
    });
    mockScripting.executeScript.mockResolvedValue([
      {
        result: {
          title: 'Client call — December 1',
          selectionText: 'Ana owns the rollout plan.',
          visibleText: 'Client call — December 1\nAna owns the rollout plan.',
          domVersion: 3,
          excludedPasswordCount: 1,
        },
      },
    ]);

    const adapter = new TabContextAdapter({ now: () => 1_700_000_000_000 });
    const result = await adapter.captureExplicitContext({
      tabId: 42,
      source: 'toolbar_action',
      generation: 2,
    });

    expect(result.ok).toBe(true);
    if (!result.ok) return;

    expect(BrowserSnapshotSchema.safeParse(result.context.snapshot).success).toBe(true);
    expect(result.context.snapshot).toEqual({
      tabId: 42,
      windowId: 7,
      origin: 'https://www.notion.so',
      normalizedPath: '/workspace/:id',
      domVersion: 3,
      generation: 2,
      capturedAtMs: 1_700_000_000_000,
    });
    expect(result.context.selectionText).toBe('Ana owns the rollout plan.');
    expect(result.context.excludedPasswordCount).toBe(1);
    expect(mockScripting.executeScript).toHaveBeenCalledTimes(1);
    expect(mockScripting.executeScript).toHaveBeenCalledWith(
      expect.objectContaining({
        target: { tabId: 42 },
        world: 'ISOLATED',
      }),
    );
  });

  it('never executes scripting on passive tab tracking updates', () => {
    const adapter = new TabContextAdapter();
    adapter.noteActiveTab(11);
    adapter.noteTabUpdated(11);
    adapter.noteTabRemoved(11);
    expect(mockScripting.executeScript).not.toHaveBeenCalled();
  });

  it('excludes incognito tabs unless explicitly opted in', async () => {
    mockTabs.get.mockResolvedValue({
      id: 9,
      windowId: 1,
      url: 'https://www.notion.so/private-note',
      title: 'Private Note',
      incognito: true,
      active: true,
    });

    const adapter = new TabContextAdapter();
    const denied = await adapter.captureExplicitContext({ tabId: 9, source: 'toolbar_action', generation: 1 });
    expect(denied).toEqual({ ok: false, reason: 'incognito_excluded' });
    expect(mockScripting.executeScript).not.toHaveBeenCalled();

    mockScripting.executeScript.mockResolvedValue([
      {
        result: {
          title: 'Private Note',
          selectionText: '',
          visibleText: 'Allowed incognito capture',
          domVersion: 1,
          excludedPasswordCount: 0,
        },
      },
    ]);
    const allowedAdapter = new TabContextAdapter({ allowIncognito: true });
    const allowed = await allowedAdapter.captureExplicitContext({
      tabId: 9,
      source: 'toolbar_action',
      generation: 1,
    });
    expect(allowed.ok).toBe(true);
  });

  it('rejects non-http(s) URLs and .env or secret views without calling executeScript', async () => {
    const adapter = new TabContextAdapter();

    mockTabs.get.mockResolvedValueOnce({
      id: 5,
      windowId: 1,
      url: 'chrome://settings/passwords',
      incognito: false,
    });
    expect(await adapter.captureExplicitContext({ tabId: 5, source: 'toolbar_action', generation: 0 })).toEqual({
      ok: false,
      reason: 'unsupported_url',
    });

    mockTabs.get.mockResolvedValueOnce({
      id: 6,
      windowId: 1,
      url: 'https://example.com/project/.env.production',
      incognito: false,
    });
    expect(await adapter.captureExplicitContext({ tabId: 6, source: 'toolbar_action', generation: 0 })).toEqual({
      ok: false,
      reason: 'sensitive_path',
    });

    expect(isSensitivePath('/app/.env')).toBe(true);
    expect(isSensitivePath('/repo/.git/config')).toBe(true);
    expect(isSensitivePath('/home/.aws/credentials')).toBe(true);
    expect(isSensitivePath('/app/secrets/token.json')).toBe(true);
    expect(isSensitivePath('/notes/client-call')).toBe(false);
    expect(mockScripting.executeScript).not.toHaveBeenCalled();
  });

  it('suppresses selectionText in extractPageContextScript when activeElement is a password input', () => {
    const pw = document.createElement('input');
    pw.type = 'password';
    pw.value = 'my-secret-pass';
    document.body.append(pw);
    pw.focus();

    const getSelectionSpy = vi.spyOn(window, 'getSelection').mockReturnValue({
      toString: () => 'should-not-leak',
    } as Selection);

    const extracted = extractPageContextScript();
    expect(extracted.selectionText).toBe('');
    expect(extracted.excludedPasswordCount).toBe(1);
    getSelectionSpy.mockRestore();
  });

  it('excludes password and hidden inputs in extractPageContextScript', () => {
    document.title = 'Client call — December 1';
    const note = document.createElement('p');
    note.textContent = 'Ana owns the rollout plan.';
    const pw = document.createElement('input');
    pw.type = 'password';
    pw.value = 'super-secret-password-value';
    const hidden = document.createElement('input');
    hidden.type = 'hidden';
    hidden.value = 'hidden-csrf-token';
    const hiddenDiv = document.createElement('div');
    hiddenDiv.hidden = true;
    hiddenDiv.textContent = 'invisible-secret-text';
    document.body.append(note, pw, hidden, hiddenDiv);

    const extracted = extractPageContextScript();
    expect(extracted.visibleText).toContain('Ana owns the rollout plan.');
    expect(extracted.visibleText).not.toContain('super-secret-password-value');
    expect(extracted.visibleText).not.toContain('hidden-csrf-token');
    expect(extracted.visibleText).not.toContain('invisible-secret-text');
    expect(extracted.excludedPasswordCount).toBe(2);
  });

  it('handles scripting failures gracefully and never logs URLs or page content', async () => {
    const sensitiveUrl = 'https://www.notion.so/secret-workspace-slug/private-page';
    mockTabs.get.mockResolvedValue({
      id: 77,
      windowId: 2,
      url: sensitiveUrl,
      title: 'Secret Note',
      incognito: false,
    });
    mockScripting.executeScript.mockRejectedValue(new Error('Cannot access contents of url'));

    const adapter = new TabContextAdapter();
    const res = await adapter.captureExplicitContext({
      tabId: 77,
      source: 'toolbar_action',
      generation: 1,
    });

    expect(res).toEqual({ ok: false, reason: 'script_failed' });
    const loggedArgs = [...vi.mocked(log.warn).mock.calls.flat(), ...vi.mocked(log.error).mock.calls.flat()];
    for (const arg of loggedArgs) {
      expect(String(arg)).not.toContain(sensitiveUrl);
      expect(String(arg)).not.toContain('secret-workspace-slug');
    }
  });
});
