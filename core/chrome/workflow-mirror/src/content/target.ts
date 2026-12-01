import { describeTarget } from '@/core/anonymize';

const INTERACTIVE = 'a,button,input,select,textarea,summary,[role]';

/**
 * Reduces a click target to its control kind ("button", "link"). Reads tag, role and
 * input type only — never text, values, labels, or attributes that could identify content.
 */
export function clickedControl(eventTarget: EventTarget | null): string | null {
  if (!(eventTarget instanceof Element)) return null;
  const el = eventTarget.closest(INTERACTIVE);
  if (!el) return null;
  if (el.closest('[contenteditable=""],[contenteditable="true"]')) return null;
  return describeTarget({
    tag: el.tagName,
    role: el.getAttribute('role'),
    type: el instanceof HTMLInputElement ? el.type : null,
  });
}
