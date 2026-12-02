import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import type { z } from 'zod';
import {
  BridgeEnvelopeSchema,
  NATIVE_HOST_NAME,
  BRIDGE_PAYLOAD_SCHEMAS,
  makeEnvelope,
  type BridgeEnvelope,
  type BridgeMessageType,
  type BridgePayloadByType,
} from '@/contracts/bridge';
import type { BridgeOfflineReason, BridgeStatus } from '@/contracts/messages';

const PROTOCOL_VERSION = 1;
const BACKOFF_MS = [1_000, 5_000, 15_000, 60_000] as const;
const MAX_BACKOFF_MS = 300_000;
const MAC_NOT_RUNNING = 'mac_not_running';

/** Candidate messages from an older generation describe a context that has moved on. */
const GENERATION_GATED: ReadonlySet<BridgeMessageType> = new Set(['candidate_offer', 'candidate_clear', 'action_result']);

function isUnsupportedVersionReply(raw: unknown): boolean {
  if (!raw || typeof raw !== 'object') return false;
  const rec = raw as { type?: unknown; sourceClient?: unknown; payload?: unknown };
  if (rec.type !== 'hello_ack' || rec.sourceClient !== 'macos' || !rec.payload || typeof rec.payload !== 'object') {
    return false;
  }
  const versions = (rec.payload as { supportedVersions?: unknown }).supportedVersions;
  return Array.isArray(versions) && versions.length > 0 && !versions.includes(PROTOCOL_VERSION);
}

/** Chrome's lastError text for the two setup problems the popup can explain. */
function reasonFromError(message: string | undefined): BridgeOfflineReason | null {
  if (!message) return null;
  if (/native messaging host not found/i.test(message)) return 'not_installed';
  if (/forbidden/i.test(message)) return 'not_allowed';
  return null;
}

type Handlers = Readonly<{
  onEnvelope: (envelope: BridgeEnvelope) => void;
  onStatus: (status: BridgeStatus, offlineReason: BridgeOfflineReason | null) => void;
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
  private reasonValue: BridgeOfflineReason | null = null;
  /** Set when the helper reports the Mac app isn't running, just before it exits. */
  private hostReportedMacDown = false;

  constructor(private readonly handlers: Handlers) {}

  get status(): BridgeStatus {
    return this.statusValue;
  }

  get offlineReason(): BridgeOfflineReason | null {
    return this.reasonValue;
  }

  connect(): void {
    if (this.port) return;
    this.hostReportedMacDown = false;
    this.setStatus('connecting', null);
    try {
      const port = browser.runtime.connectNative(NATIVE_HOST_NAME);
      port.onMessage.addListener((raw: unknown) => this.receive(raw));
      port.onDisconnect.addListener(() => this.handleDisconnect());
      this.port = port;
      this.send('hello', { client: 'chrome-extension' });
    } catch (error) {
      log.warn('bridge connect failed', error);
      this.goOffline(reasonFromError(error instanceof Error ? error.message : String(error)));
    }
  }

  send<T extends BridgeMessageType>(type: T, payload: BridgePayloadByType[T], butlerInitiated?: boolean): boolean {
    if (!this.port) return false;
    const schema = (BRIDGE_PAYLOAD_SCHEMAS as Partial<Record<BridgeMessageType, z.ZodType>>)[type];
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
    if (isUnsupportedVersionReply(raw)) {
      this.goOffline('update_required');
      return;
    }
    const parsed = BridgeEnvelopeSchema.safeParse(raw);
    if (!parsed.success || parsed.data.sourceClient !== 'macos') {
      log.warn('bridge dropped malformed envelope');
      return;
    }
    if (parsed.data.type === 'host_status') {
      this.hostReportedMacDown = parsed.data.payload.status === MAC_NOT_RUNNING;
      return;
    }
    if (parsed.data.type === 'hello_ack') {
      // Authoritative even if lower: the Mac app may have restarted.
      this.attempt = 0;
      this.generation = parsed.data.generation;
      this.setStatus('connected', null);
    } else if (parsed.data.generation < this.generation && GENERATION_GATED.has(parsed.data.type)) {
      return;
    } else {
      this.generation = Math.max(this.generation, parsed.data.generation);
    }
    this.handlers.onEnvelope(parsed.data);
  }

  private handleDisconnect(): void {
    // Reading lastError marks it handled; the Mac app simply not running is expected.
    const message = browser.runtime.lastError?.message;
    if (message) log.warn('bridge disconnected', message);
    this.goOffline(reasonFromError(message));
  }

  private goOffline(fromError: BridgeOfflineReason | null): void {
    const reason = fromError ?? (this.hostReportedMacDown ? MAC_NOT_RUNNING : 'unknown');
    this.port = null;
    this.setStatus('offline', reason);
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

  private setStatus(status: BridgeStatus, reason: BridgeOfflineReason | null): void {
    if (status === this.statusValue && reason === this.reasonValue) return;
    this.statusValue = status;
    this.reasonValue = reason;
    this.handlers.onStatus(status, reason);
  }
}
