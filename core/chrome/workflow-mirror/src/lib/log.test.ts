import { afterEach, describe, expect, it, vi } from 'vitest';
import { createLogger } from './log';

afterEach(() => vi.restoreAllMocks());

describe('createLogger', () => {
  it('drops messages below the configured level', () => {
    const debug = vi.spyOn(console, 'debug').mockImplementation(() => {});
    const info = vi.spyOn(console, 'info').mockImplementation(() => {});
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    const logger = createLogger('warning');
    logger.debug('hidden');
    logger.info('hidden');
    logger.warn('shown');
    expect(debug).not.toHaveBeenCalled();
    expect(info).not.toHaveBeenCalled();
    expect(warn).toHaveBeenCalledWith('[butler]', 'shown', '');
  });

  it('emits debug in development and reduces errors to their message', () => {
    const debug = vi.spyOn(console, 'debug').mockImplementation(() => {});
    const error = vi.spyOn(console, 'error').mockImplementation(() => {});
    const logger = createLogger('debug');
    logger.debug('sync');
    logger.error('failed', new Error('boom'));
    expect(debug).toHaveBeenCalledWith('[butler]', 'sync', '');
    expect(error).toHaveBeenCalledWith('[butler]', 'failed', 'boom');
  });
});
