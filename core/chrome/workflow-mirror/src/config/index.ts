/**
 * Per-environment, non-secret extension settings. Values come from `config/*.yaml` via
 * `shared/config/build_config.py` (config.generated.ts); the WXT mode picks one at build time:
 * `bun run dev` → development, `bun run build` → production, `bun run build:staging` → staging.
 * The manifest and permissions are identical in every mode.
 */
import { z } from 'zod';
import { ENVIRONMENT_CONFIGS } from './config.generated';

export const LogLevelSchema = z.enum(['debug', 'info', 'warning', 'error']);
export type LogLevel = z.infer<typeof LogLevelSchema>;

const ChromeConfigSchema = z
  .object({
    environment: z.enum(['development', 'staging', 'production']),
    logLevel: LogLevelSchema,
  })
  .strict();
export type ChromeConfig = z.infer<typeof ChromeConfigSchema>;

type Environment = keyof typeof ENVIRONMENT_CONFIGS;

function isEnvironment(mode: string | undefined): mode is Environment {
  return mode !== undefined && Object.hasOwn(ENVIRONMENT_CONFIGS, mode);
}

/** Unknown or missing modes fail closed to production. */
export function resolveConfig(mode: string | undefined): ChromeConfig {
  return ChromeConfigSchema.parse(ENVIRONMENT_CONFIGS[isEnvironment(mode) ? mode : 'production']);
}

export const CONFIG: ChromeConfig = resolveConfig(import.meta.env.MODE);
