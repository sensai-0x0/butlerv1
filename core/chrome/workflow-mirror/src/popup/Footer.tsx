import type { BridgeOfflineReason, BridgeStatus } from '@/contracts/messages';
import { syncNoteText } from '@/core/labels';
import { COPY } from '@/ui/copy.generated';
import { KeyHint } from '@/ui/primitives';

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

/** Connection on the left, Settings and its one shortcut on the right. */
export function Footer({ bridge, offline, paused, unsyncedDrafts, actionsOpen, onToggleActions }: Props) {
  const copy = syncCopy(bridge, offline, paused, unsyncedDrafts);
  return (
    <footer className="flex items-center gap-2 border-t border-[var(--g-line)] py-1.5 pr-2 pl-3.5">
      <p role="status" title={copy.long} className="flex min-w-0 flex-1 items-center gap-2 text-[11px] text-muted">
        <span
          aria-hidden="true"
          className="block size-1.5 shrink-0 rounded-full"
          style={{ background: bridge === 'connected' ? 'var(--accent)' : 'var(--g-idle)' }}
        />
        <span className="truncate">{copy.short}</span>
        <span className="sr-only">. {copy.long}</span>
      </p>
      <button
        type="button"
        onClick={onToggleActions}
        aria-expanded={actionsOpen}
        className="g-btn g-btn--ghost shrink-0 text-muted"
      >
        {actionsOpen ? 'Done' : 'Settings'}
        <KeyHint>⌘K</KeyHint>
      </button>
    </footer>
  );
}
