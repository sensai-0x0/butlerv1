import type { BridgeOfflineReason, BridgeStatus } from '@/contracts/messages';
import { syncNoteText } from '@/core/labels';
import { COPY } from '@/ui/copy.generated';

type Props = Readonly<{
  bridge: BridgeStatus;
  offline: BridgeOfflineReason | null;
  paused: boolean;
  unsyncedDrafts: number;
  actionsOpen: boolean;
  onToggleActions: () => void;
}>;

const SHORT_OFFLINE: Readonly<Record<BridgeOfflineReason, string>> = {
  mac_not_running: 'Mac offline',
  not_installed: 'Open Butler for Mac to connect',
  not_allowed: 'Repair needed on Mac',
  update_required: 'Update Butler to reconnect',
  unknown: 'Mac offline',
};

/** Short line for the bar; the full explanation (shared copy with macOS) goes in the tooltip. */
function syncCopy(
  bridge: BridgeStatus,
  offline: BridgeOfflineReason | null,
  paused: boolean,
  unsynced: number,
): Readonly<{ short: string; long: string }> {
  const privacy = paused ? COPY.privacyPaused : COPY.privacyLocalOnly;
  const waiting = unsynced > 0 ? ` ${unsynced} workflow${unsynced === 1 ? '' : 's'} waiting to sync.` : '';
  const short =
    bridge === 'connected'
      ? 'Synced with Mac'
      : bridge === 'connecting'
        ? 'Connecting to Mac'
        : `${SHORT_OFFLINE[offline ?? 'unknown']}${unsynced > 0 ? `, ${unsynced} waiting` : ''}`;
  return { short, long: `${privacy}. ${syncNoteText(bridge, offline)}${bridge === 'connected' ? '' : waiting}` };
}

export function Kbd({ children }: { children: string }) {
  return (
    <kbd className="inline-grid h-[18px] min-w-[18px] place-items-center rounded-[5px] bg-surface px-1 font-sans text-[10.5px] text-muted ring-1 ring-line">
      {children}
    </kbd>
  );
}

/** Raycast-style action bar: connection on the left, the one shortcut on the right. */
export function Footer({ bridge, offline, paused, unsyncedDrafts, actionsOpen, onToggleActions }: Props) {
  const copy = syncCopy(bridge, offline, paused, unsyncedDrafts);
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
