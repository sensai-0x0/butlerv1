import { describe, expect, it } from 'vitest';
import { ContextEventPayloadSchema } from '@/contracts/bridge';
import { MAX_SELECTION_CHARS, isSensitivePath, selectionContextEvent } from './selection';

describe('selectionContextEvent', () => {
  it('builds a valid context_event from an explicit selection, with place but never the URL', () => {
    const payload = selectionContextEvent(
      'https://www.notion.so/team/Client-Call-1a2b3c4d5e6f?pvs=4#notes',
      '  Client call — December 1: ship the onboarding update  ',
    );

    expect(payload).not.toBeNull();
    expect(ContextEventPayloadSchema.safeParse(payload).success).toBe(true);
    expect(payload).toMatchObject({
      rootKey: 'chrome',
      contextKey: 'selection',
      origin: 'https://www.notion.so',
      isFocused: true,
      selectionText: 'Client call — December 1: ship the onboarding update',
    });
    expect(payload?.url).toBeUndefined();
    expect(JSON.stringify(payload)).not.toContain('pvs=4');
    expect(JSON.stringify(payload)).not.toContain('#notes');
  });

  it('normalises the path so IDs and case do not identify the page', () => {
    const payload = selectionContextEvent('https://linear.app/Acme/issue/ABC-123', 'fix the login bug');
    expect(payload?.normalizedPath).not.toContain('Acme');
    expect(payload?.normalizedPath?.startsWith('/')).toBe(true);
  });

  it.each([
    ['an empty selection', 'https://docs.google.com/document/d/x', ''],
    ['a whitespace selection', 'https://docs.google.com/document/d/x', '  \n\t '],
    ['a missing selection', 'https://docs.google.com/document/d/x', undefined],
    ['no tab URL', undefined, 'text'],
    ['a malformed URL', 'not a url', 'text'],
    ['a chrome:// page', 'chrome://settings', 'text'],
    ['an extension page', 'chrome-extension://abc/popup.html', 'text'],
    ['a file:// page', 'file:///Users/me/notes.txt', 'text'],
    ['a sensitive path', 'https://github.com/acme/app/blob/main/.env.production', 'text'],
  ])('refuses %s', (_label, url, selection) => {
    expect(selectionContextEvent(url, selection)).toBeNull();
  });

  it('caps very long selections', () => {
    const payload = selectionContextEvent('https://example.com/doc', 'x'.repeat(MAX_SELECTION_CHARS + 500));
    expect(payload?.selectionText).toHaveLength(MAX_SELECTION_CHARS);
  });
});

describe('isSensitivePath', () => {
  it.each(['/.env', '/app/.env.local', '/.git/config', '/home/.aws/credentials', '/.ssh/id_ed25519', '/team/secrets/', '/credentials.json'])(
    'flags %s',
    (path) => expect(isSensitivePath(path)).toBe(true),
  );

  it.each(['/', '/docs/environment-setup', '/blog/github-tips', '/team/secretary'])('allows %s', (path) =>
    expect(isSensitivePath(path)).toBe(false),
  );
});
