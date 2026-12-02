import type { ActiveReflectionView, PresenceView } from '@/contracts/messages';
import { Button } from '@/ui/primitives';

type Props = Readonly<{
  activeReflection: ActiveReflectionView;
  workflowSaved: PresenceView['workflowSaved'];
  onOpen: () => void;
}>;

function statusText(activeReflection: ActiveReflectionView): string | null {
  switch (activeReflection.status) {
    case 'idle':
      return null;
    case 'opening':
      return 'Opening Active Reflection…';
    case 'opened':
      return 'Active Reflection opened in Butler for Mac.';
    case 'unavailable':
      return 'Active Reflection is unavailable in Butler for Mac.';
  }
}

/**
 * Explicitly asks Butler for Mac to open Active Reflection, where a recording becomes a
 * reviewed workflow. The background owns the bridge; this only renders and asks.
 */
export function ActiveReflectionAction({ activeReflection, workflowSaved, onOpen }: Props) {
  const message = statusText(activeReflection);
  return (
    <div className="space-y-1.5 px-2">
      <Button className="w-full" loading={activeReflection.status === 'opening'} onClick={onOpen}>
        Active Reflection
      </Button>
      {(message || workflowSaved) && (
        <div role="status" aria-live="polite" className="space-y-0.5 text-[11.5px] text-muted">
          {message && <p>{message}</p>}
          {workflowSaved && (
            <p>
              Saved “{workflowSaved.name}” · version {workflowSaved.version}.
            </p>
          )}
        </div>
      )}
    </div>
  );
}
