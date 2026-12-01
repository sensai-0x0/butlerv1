/**
 * Minimal logger. Never pass URLs, paths, or page content: logs are visible to anyone
 * who opens the service-worker console.
 */
const PREFIX = '[butler]';

export const log = {
  warn(message: string, error?: unknown): void {
    console.warn(PREFIX, message, describe(error));
  },
  error(message: string, error?: unknown): void {
    console.error(PREFIX, message, describe(error));
  },
};

function describe(error: unknown): string {
  if (error === undefined) return '';
  if (error instanceof Error) return error.message;
  return String(error);
}
