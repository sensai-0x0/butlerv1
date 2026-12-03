import { describe, expect, it } from 'vitest';
import { resolveConfig } from './index';

describe('resolveConfig', () => {
  it('selects the generated config for each WXT mode', () => {
    expect(resolveConfig('development')).toEqual({ environment: 'development', logLevel: 'debug' });
    expect(resolveConfig('staging').environment).toBe('staging');
    expect(resolveConfig('production').logLevel).toBe('warning');
  });

  it('fails closed to production for unknown or missing modes', () => {
    expect(resolveConfig('prod').environment).toBe('production');
    expect(resolveConfig(undefined).environment).toBe('production');
    expect(resolveConfig('__proto__').environment).toBe('production');
  });
});
