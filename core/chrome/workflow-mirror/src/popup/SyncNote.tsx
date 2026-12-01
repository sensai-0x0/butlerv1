import type { BridgeStatus } from '@/contracts/messages';

const COPY: Readonly<Record<BridgeStatus, string>> = {
  connected: 'Settings synced with Butler for Mac',
  connecting: 'Connecting to Butler for Mac',
  offline: 'Butler for Mac isn’t running. Showing your last synced settings.',
};

export function SyncNote({ bridge }: { bridge: BridgeStatus }) {
  return (
    <p className="flex items-center gap-2 border-t border-line px-3 py-2 text-[11.5px] text-muted" role="status">
      <span
        aria-hidden="true"
        className="block size-1.5 shrink-0 rounded-full"
        style={{ background: bridge === 'connected' ? 'var(--listen)' : 'var(--line)' }}
      />
      {COPY[bridge]}
    </p>
  );
}
