/**
 * Minimal leveled logger. Never pass URLs, paths, or page content: logs are visible to anyone
 * who opens the service-worker console. The threshold comes from config/*.yaml (`logging.chrome`).
 */
import { CONFIG, type LogLevel } from '../config';

const PREFIX = '[butler]';
const RANK: Readonly<Record<LogLevel, number>> = { debug: 10, info: 20, warning: 30, error: 40 };

export interface Logger {
  debug(message: string, error?: unknown): void;
  info(message: string, error?: unknown): void;
  warn(message: string, error?: unknown): void;
  error(message: string, error?: unknown): void;
}

export function createLogger(threshold: LogLevel): Logger {
  const enabled = (level: LogLevel): boolean => RANK[level] >= RANK[threshold];
  return {
    debug(message, error) {
      if (enabled('debug')) console.debug(PREFIX, message, describe(error));
    },
    info(message, error) {
      if (enabled('info')) console.info(PREFIX, message, describe(error));
    },
    warn(message, error) {
      if (enabled('warning')) console.warn(PREFIX, message, describe(error));
    },
    error(message, error) {
      if (enabled('error')) console.error(PREFIX, message, describe(error));
    },
  };
}

export const log: Logger = createLogger(CONFIG.logLevel);

function describe(error: unknown): string {
  if (error === undefined) return '';
  if (error instanceof Error) return error.message;
  return String(error);
}
