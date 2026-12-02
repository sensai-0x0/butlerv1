import { beforeEach, describe, expect, it, vi } from 'vitest';
import { PopupStateResponseSchema } from '@/contracts/runtime-messages';

const storageLocal: Record<string, unknown> = {
  'butler:settings': {
    onboarded: true,
    enabled: true,
    learningEnabled: false,
    showCursor: false,
    siteIds: [],
    consentGeneration: 0,
    consentUpdatedAt: 0,
  },
};
const storageSession: Record<string, unknown> = {};

const mockBrowser = vi.hoisted(() => ({
  runtime: {
    id: 'copcmgjiilhjekhdfafomgmflmjddaoj',
    lastError: undefined as { message: string } | undefined,
    connectNative: vi.fn(() => {
      throw new Error('Native messaging host not found');
    }),
  },
  storage: {
    local: {
      get: vi.fn(async (keys: string | string[]) => {
        const list = Array.isArray(keys) ? keys : [keys];
        return Object.fromEntries(list.map((k) => [k, storageLocal[k]]));
      }),
      set: vi.fn(async (values: Record<string, unknown>) => {
        Object.assign(storageLocal, values);
      }),
    },
    session: {
      get: vi.fn(async (key: string) => ({ [key]: storageSession[key] })),
      set: vi.fn(async (values: Record<string, unknown>) => {
        Object.assign(storageSession, values);
      }),
    },
  },
  tabs: {
    get: vi.fn(),
    query: vi.fn(async () => [] as chrome.tabs.Tab[]),
    onActivated: { addListener: vi.fn() },
    onUpdated: { addListener: vi.fn() },
    onCreated: { addListener: vi.fn() },
    onRemoved: { addListener: vi.fn() },
  },
  windows: {
    WINDOW_ID_NONE: -1,
    getAll: vi.fn(async () => []),
    getLastFocused: vi.fn(async () => ({ id: 1 })),
    onFocusChanged: { addListener: vi.fn() },
    onCreated: { addListener: vi.fn() },
    onRemoved: { addListener: vi.fn() },
  },
  permissions: {
    getAll: vi.fn(async () => ({ origins: [] })),
  },
  scripting: {
    executeScript: vi.fn(),
    registerContentScripts: vi.fn(async () => undefined),
    unregisterContentScripts: vi.fn(async () => undefined),
    getRegisteredContentScripts: vi.fn(async () => []),
  },
  contextMenus: {
    removeAll: vi.fn(async () => undefined),
    create: vi.fn(),
  },
  action: {
    setBadgeText: vi.fn(async () => undefined),
    setBadgeBackgroundColor: vi.fn(async () => undefined),
    setTitle: vi.fn(async () => undefined),
  },
}));

vi.mock('wxt/browser', () => ({ browser: mockBrowser }));
vi.mock('@/lib/log', () => ({ log: { warn: vi.fn(), error: vi.fn() } }));

const { BADGE_SUGGESTION_TITLE, CONTEXT_MENU_ID, Controller } = await import('@/background/controller');

describe('Background entry points & badge integration (Phase 1.2 & 1.4)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockBrowser.tabs.get.mockResolvedValue({
      id: 21,
      windowId: 1,
      url: 'https://notes.example/notes/client-call-dec-1',
      title: 'Client call — December 1',
      incognito: false,
      active: true,
    });
    mockBrowser.tabs.query.mockResolvedValue([
      {
        id: 21,
        windowId: 1,
        url: 'https://notes.example/notes/client-call-dec-1',
        title: 'Client call — December 1',
        incognito: false,
        active: true,
      } as chrome.tabs.Tab,
    ]);
    mockBrowser.scripting.executeScript.mockResolvedValue([
      {
        result: {
          title: 'Client call — December 1',
          selectionText: 'Ana owns the rollout plan.',
          visibleText: 'Client call — December 1\nAna owns the rollout plan.',
          domVersion: 1,
          excludedPasswordCount: 0,
        },
      },
    ]);
  });

  it('registers the Turn selection into workflow context menu idempotently', async () => {
    const controller = new Controller();
    await controller.start();

    expect(mockBrowser.contextMenus.removeAll).toHaveBeenCalled();
    expect(mockBrowser.contextMenus.create).toHaveBeenCalledWith({
      id: CONTEXT_MENU_ID,
      title: 'Turn selection into workflow',
      contexts: ['selection'],
    });
  });

  it('handles contextMenus click and updates badge to 1 with suggestion title', async () => {
    const controller = new Controller();
    await controller.start();
    vi.clearAllMocks();

    await controller.handleContextMenuClick(
      { menuItemId: CONTEXT_MENU_ID, selectionText: 'Client call — December 1' } as chrome.contextMenus.OnClickData,
      { id: 21, windowId: 1, url: 'https://notes.example/notes/client-call-dec-1', active: true } as chrome.tabs.Tab,
    );

    expect(mockBrowser.action.setBadgeText).toHaveBeenLastCalledWith({ text: '1' });
    expect(mockBrowser.action.setTitle).toHaveBeenLastCalledWith({ title: BADGE_SUGGESTION_TITLE });
  });

  it('dispatches ChromeRuntimeMessageSchema messages and preserves building-mode badge', async () => {
    const controller = new Controller();
    await controller.start();

    const startRes = await controller.handleRuntimeMessage(
      { type: 'start_workflow', tabId: 21, source: 'popup' },
      { id: mockBrowser.runtime.id } as chrome.runtime.MessageSender,
    );
    expect(startRes).toEqual(expect.objectContaining({ ok: true }));

    const popupState = await controller.handleRuntimeMessage(
      { type: 'get_popup_state', tabId: 21 },
      { id: mockBrowser.runtime.id } as chrome.runtime.MessageSender,
    );
    const parsedState = PopupStateResponseSchema.parse(popupState);
    expect(parsedState.status).toBe('available');
    expect(parsedState.candidate?.targetRef).toBe('Q3 customer onboarding');

    // Building mode overrides suggestion badge with recording step count
    controller.handlePopupRequest({ type: 'set-mode', mode: 'building' });
    await vi.waitFor(() => {
      expect(mockBrowser.action.setBadgeText).toHaveBeenLastCalledWith({ text: '0' });
    });

    // Returning to listening restores suggestion badge ('1')
    controller.handlePopupRequest({ type: 'set-mode', mode: 'listening' });
    await vi.waitFor(() => {
      expect(mockBrowser.action.setBadgeText).toHaveBeenLastCalledWith({ text: '1' });
      expect(mockBrowser.action.setTitle).toHaveBeenLastCalledWith({ title: BADGE_SUGGESTION_TITLE });
    });

    // Dismissing clears badge to ''
    await controller.handleRuntimeMessage(
      {
        type: 'popup_decision',
        decision: 'dismiss',
        candidateId: parsedState.candidate?.candidateId,
        generation: parsedState.generation,
      },
      { id: mockBrowser.runtime.id, tab: { id: 21 } as chrome.tabs.Tab } as chrome.runtime.MessageSender,
    );
    expect(mockBrowser.action.setBadgeText).toHaveBeenLastCalledWith({ text: '' });
    expect(mockBrowser.action.setTitle).toHaveBeenLastCalledWith({ title: 'Butler is listening' });
  });

  it('handles tabId 0 explicitly and clears suggestion badge on tab navigation', async () => {
    mockBrowser.tabs.get.mockResolvedValue({
      id: 0,
      windowId: 1,
      url: 'https://notes.example/notes/client-call-dec-1',
      title: 'Client call — December 1',
      incognito: false,
      active: true,
    });

    const controller = new Controller();
    await controller.start();

    const startRes = await controller.handleRuntimeMessage(
      { type: 'start_workflow', tabId: 0, source: 'popup' },
      { id: mockBrowser.runtime.id } as chrome.runtime.MessageSender,
    );
    expect(startRes).toEqual(expect.objectContaining({ ok: true }));
    expect(mockBrowser.tabs.get).toHaveBeenCalledWith(0);
    expect(mockBrowser.action.setBadgeText).toHaveBeenLastCalledWith({ text: '1' });

    // Simulate navigation on tab 0 via tabs.onUpdated listener
    const onUpdatedListener = mockBrowser.tabs.onUpdated.addListener.mock.calls[0]?.[0] as
      | ((tabId: number, change: { url?: string; status?: string }, tab: chrome.tabs.Tab) => void)
      | undefined;
    expect(onUpdatedListener).toBeTypeOf('function');
    onUpdatedListener?.(
      0,
      { status: 'loading', url: 'https://notes.example/handbook/coffee' },
      { id: 0, active: true } as chrome.tabs.Tab,
    );

    await vi.waitFor(() => {
      expect(mockBrowser.action.setBadgeText).toHaveBeenLastCalledWith({ text: '' });
      expect(mockBrowser.action.setTitle).toHaveBeenLastCalledWith({ title: 'Butler is listening' });
    });
  });
});
