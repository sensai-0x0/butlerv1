import type { BridgeOfflineReason, BridgeStatus } from '@/contracts/messages';
import { syncNoteText } from './labels';

type Props = Readonly<{ bridge: BridgeStatus; offline: BridgeOfflineReason | null }>;

export function SyncNote({ bridge, offline }: Props) {
  return (
    <p className="flex items-center gap-2 border-t border-line px-3 py-2 text-[11.5px] text-muted" role="status">
      <span
        aria-hidden="true"
        className="block size-1.5 shrink-0 rounded-full"
        style={{ background: bridge === 'connected' ? 'var(--listen)' : 'var(--line)' }}
      />
      {syncNoteText(bridge, offline)}
    </p>
  );
}
