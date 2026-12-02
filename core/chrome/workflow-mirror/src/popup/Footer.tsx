import type { BridgeStatus } from '@/contracts/messages';

type Props = Readonly<{
  bridge: BridgeStatus;
  unsyncedDrafts: number;
  actionsOpen: boolean;
  onToggleActions: () => void;
}>;

/** Short line for the bar; the longer explanation goes in the tooltip. */
function syncCopy(bridge: BridgeStatus, unsynced: number): Readonly<{ short: string; long: string }> {
  if (bridge === 'connected') return { short: 'Synced with Mac', long: 'Settings and workflows are synced with Butler for Mac.' };
  if (bridge === 'connecting') return { short: 'Connecting to Mac', long: 'Connecting to Butler for Mac.' };
  if (unsynced > 0) {
    const n = `${unsynced} workflow${unsynced === 1 ? '' : 's'}`;
    return { short: `Mac offline, ${n} waiting`, long: `Butler for Mac isn’t running. ${n} will sync when it opens.` };
  }
  return { short: 'Mac offline', long: 'Butler for Mac isn’t running. Showing your last synced settings.' };
}

export function Kbd({ children }: { children: string }) {
  return (
    <kbd className="inline-grid h-[18px] min-w-[18px] place-items-center rounded-[5px] bg-surface px-1 font-sans text-[10.5px] text-muted ring-1 ring-line">
      {children}
    </kbd>
  );
}

/** Raycast-style action bar: connection on the left, the one shortcut on the right. */
export function Footer({ bridge, unsyncedDrafts, actionsOpen, onToggleActions }: Props) {
  const copy = syncCopy(bridge, unsyncedDrafts);
  return (
    <footer className="flex items-center gap-2 border-t border-line bg-raised px-3 py-1.5">
      <p role="status" title={copy.long} className="flex min-w-0 flex-1 items-center gap-2 text-[11.5px] text-muted">
        <span
          aria-hidden="true"
          className="block size-1.5 shrink-0 rounded-full"
          style={{ background: bridge === 'connected' ? 'var(--listen)' : 'var(--line)' }}
        />
        <span className="truncate">{copy.short}</span>
        <span className="sr-only">. {copy.long}</span>
      </p>
      <button
        type="button"
        onClick={onToggleActions}
        aria-expanded={actionsOpen}
        className="flex h-6 shrink-0 items-center gap-1.5 rounded-[var(--radius-sm)] px-1.5 text-[11.5px] text-ink hover:bg-surface"
      >
        {actionsOpen ? 'Done' : 'Actions'}
        <span className="flex gap-0.5">
          <Kbd>⌘</Kbd>
          <Kbd>K</Kbd>
        </span>
      </button>
    </footer>
  );
}
