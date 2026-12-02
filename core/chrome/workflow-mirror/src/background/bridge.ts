import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import type { z } from 'zod';
import {
  BridgeEnvelopeSchema,
  NATIVE_HOST_NAME,
  PAYLOAD_SCHEMAS,
  makeEnvelope,
  type BridgeEnvelope,
  type BridgeMessageType,
} from '@/contracts/bridge';
import type { BridgeStatus } from '@/contracts/messages';

const BACKOFF_MS = [1_000, 5_000, 15_000, 60_000] as const;
const MAX_BACKOFF_MS = 300_000;

type Handlers = Readonly<{
  onEnvelope: (envelope: BridgeEnvelope) => void;
  onStatus: (status: BridgeStatus) => void;
}>;

/**
 * Native Messaging client for butler-bridge. When the Mac app is not running it goes
 * quietly offline and retries with backoff; it never surfaces errors on its own.
 */
export class BridgeClient {
  private port: chrome.runtime.Port | null = null;
  private attempt = 0;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private generation = 0;
  private statusValue: BridgeStatus = 'offline';

  constructor(private readonly handlers: Handlers) {}

  get status(): BridgeStatus {
    return this.statusValue;
  }

  connect(): void {
    if (this.port) return;
    this.setStatus('connecting');
    try {
      const port = browser.runtime.connectNative(NATIVE_HOST_NAME);
      port.onMessage.addListener((raw: unknown) => this.receive(raw));
      port.onDisconnect.addListener(() => this.handleDisconnect());
      this.port = port;
      this.send('hello', { client: 'chrome-extension' });
    } catch (error) {
      log.warn('bridge connect failed', error);
      this.handleDisconnect();
    }
  }

  send(type: BridgeMessageType, payload: Record<string, unknown>, butlerInitiated?: boolean): boolean {
    if (!this.port) return false;
    const schema = (PAYLOAD_SCHEMAS as Partial<Record<BridgeMessageType, z.ZodType>>)[type];
    if (schema && !schema.safeParse(payload).success) {
      log.error(`bridge refused to send malformed ${type}`);
      return false;
    }
    try {
      this.port.postMessage(makeEnvelope(type, payload, this.generation, Date.now(), butlerInitiated));
      return true;
    } catch (error) {
      log.warn(`bridge send ${type} failed`, error);
      return false;
    }
  }

  private receive(raw: unknown): void {
    const parsed = BridgeEnvelopeSchema.safeParse(raw);
    if (!parsed.success || parsed.data.sourceClient !== 'macos') {
      log.warn('bridge dropped malformed envelope');
      return;
    }
    if (parsed.data.type === 'hello_ack') {
      this.attempt = 0;
      this.generation = parsed.data.generation;
      this.setStatus('connected');
    }
    this.handlers.onEnvelope(parsed.data);
  }

  private handleDisconnect(): void {
    // Reading lastError marks it handled; the Mac app simply not running is expected.
    const reason = browser.runtime.lastError?.message;
    if (reason) log.warn('bridge disconnected', reason);
    this.port = null;
    this.setStatus('offline');
    this.scheduleRetry();
  }

  private scheduleRetry(): void {
    if (this.retryTimer) return;
    const delay = BACKOFF_MS[this.attempt] ?? MAX_BACKOFF_MS;
    this.attempt += 1;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null;
      this.connect();
    }, delay);
  }

  private setStatus(status: BridgeStatus): void {
    if (status === this.statusValue) return;
    this.statusValue = status;
    this.handlers.onStatus(status);
  }
}
