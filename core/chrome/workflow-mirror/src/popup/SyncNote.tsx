import type { BridgeStatus } from '@/contracts/messages';
import { COPY } from '@/ui/copy.generated';

const SYNC: Readonly<Record<BridgeStatus, string>> = {
  connected: COPY.syncConnected,
  connecting: COPY.syncConnecting,
  offline: COPY.syncOffline,
};

/** Persistent privacy and sync status, shared copy with macOS (task-uiux 5.4). */
export function SyncNote({ bridge, paused = false }: { bridge: BridgeStatus; paused?: boolean }) {
  const privacy = paused ? COPY.privacyPaused : COPY.privacyLocalOnly;
  return (
    <p className="flex items-center gap-2 border-t border-line px-3 py-2 text-[11.5px] text-muted" role="status">
      <span
        aria-hidden="true"
        className="block size-1.5 shrink-0 rounded-full"
        style={{ background: bridge === 'connected' ? 'var(--listen)' : 'var(--line)' }}
      />
      <span>
        <span className="text-ink">{privacy}.</span> {SYNC[bridge]}
      </span>
    </p>
  );
}
