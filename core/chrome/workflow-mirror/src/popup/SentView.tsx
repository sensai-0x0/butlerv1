import type { PresenceView } from '@/contracts/messages';
import { ActiveReflectionAction } from './ActiveReflectionAction';
import { ViewHeader } from './GlassParts';

type Props = Readonly<{
  view: PresenceView;
  onBack: () => void;
  onOpenActiveReflection: () => void;
}>;

/** What Chrome has handed to the Mac. You review and keep recordings there; nothing runs from here. */
export function SentView({ view, onBack, onOpenActiveReflection }: Props) {
  const { total, unsynced } = view.drafts;
  const sent = total - unsynced;
  return (
    <section aria-label="Sent to your Mac">
      <ViewHeader title="Sent to your Mac" backTitle="Butler" onBack={onBack} />
      <div className="space-y-1 px-4 pb-3">
        <p className="text-[13px] font-medium">
          {total === 0 ? 'Nothing sent yet' : `${sent} recording${sent === 1 ? '' : 's'} on your Mac`}
        </p>
        <p className="text-[11px] leading-snug text-muted">
          {total === 0
            ? 'Record a workflow with Building and it arrives here.'
            : unsynced > 0
              ? `${unsynced} waiting to send. They go as soon as your Mac is connected.`
              : 'You review and keep these in Butler on your Mac. Nothing runs from here.'}
        </p>
      </div>
      <div className="border-t border-[var(--g-line)] pt-3">
        <ActiveReflectionAction
          activeReflection={view.activeReflection}
          workflowSaved={view.workflowSaved}
          onOpen={onOpenActiveReflection}
        />
      </div>
    </section>
  );
}
