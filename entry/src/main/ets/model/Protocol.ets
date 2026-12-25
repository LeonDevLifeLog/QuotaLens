import { Reading, QuotaPeriod } from './Quota';

interface Limit {
  usedPercent: number;
  windowDurationMins?: number;
  resetsAt?: number;
}
interface Limits {
  limitId?: string;
  primary?: Limit;
  secondary?: Limit;
}
interface LimitsById {
  codex?: Limits;
}
interface Result {
  rateLimits?: Limits;
  rateLimitsByLimitId?: LimitsById;
}
interface RpcError {
  message?: string;
}
interface Response {
  id?: number;
  result?: Result;
  error?: RpcError;
}

function addPeriod(reading: Reading, item?: Limit): void {
  if (!item || !Number.isFinite(item.usedPercent) || item.usedPercent < 0 || item.usedPercent > 100) return;
  const mins = item.windowDurationMins ?? 0;
  const reset = item.resetsAt ?? 0;
  const p: QuotaPeriod = {
    used: item.usedPercent,
    minutes: Number.isSafeInteger(mins) && mins > 0 ? mins : 0,
    reset: Number.isSafeInteger(reset) && reset > 0 && reset < 1e11 ? reset * 1000 : 0
  };
  reading.periods.push(p);
}

// Only these two fields of each window and its duration reach the UI or a form.
function snapshot(result: Result): Reading {
  const limits = result.rateLimitsByLimitId?.codex ?? result.rateLimits;
  if (!limits || (limits.limitId && limits.limitId !== 'codex')) return new Reading('unavailable');
  const reading = new Reading('ok');
  addPeriod(reading, limits.primary);
  addPeriod(reading, limits.secondary);
  if (reading.periods.length === 0) return new Reading('unavailable');
  reading.time = Date.now();
  return reading;
}

export const INIT = '{"method":"initialize","id":1,"params":{"clientInfo":{"name":"quota_lens","version":"1.1.0"}}}';
export const READY = '{"method":"initialized"}';
export const LIMITS = '{"method":"account/rateLimits/read","id":2}';

export function response(text: string, expected: number): Reading | undefined {
  const msg = JSON.parse(text) as Response;
  if (msg.id !== expected) return undefined;
  if (msg.error) {
    const auth = /\b401\b|unauthorized|not authenticated|login required|not logged in|sign in|requires.*auth/i;
    return new Reading(auth.test(msg.error.message ?? '') ? 'auth' : 'upstream');
  }
  if (!msg.result || typeof msg.result !== 'object') return new Reading('invalid');
  return expected === 1 ? new Reading('ready') : snapshot(msg.result);
}

export function join(a: Uint8Array, b: Uint8Array): Uint8Array {
  if (a.length + b.length > 131072) throw new Error('message too large');
  const out = new Uint8Array(a.length + b.length);
  out.set(a);
  out.set(b, a.length);
  return out;
}

// Client frames are small, fixed RPCs or pong responses. Every frame has a fresh mask.
export function encode(data: Uint8Array, mask: Uint8Array, opcode: number): Uint8Array {
  if (data.length > 125 || mask.length !== 4) throw new Error('invalid frame');
  const out = new Uint8Array(data.length + 6);
  out[0] = 128 | opcode;
  out[1] = 128 | data.length;
  out.set(mask, 2);
  for (let i = 0; i < data.length; i++) out[i + 6] = data[i] ^ mask[i % 4];
  return out;
}

export interface Frame {
  opcode: number;
  data: Uint8Array;
}

// A TCP chunk can end inside a header, a UTF-8 character or a fragmented message.
export class Frames {
  private pending = new Uint8Array(0);
  private partial?: Uint8Array;

  push(chunk: Uint8Array): Frame[] {
    const frames: Frame[] = [];
    const buf = join(this.pending, chunk);
    let start = 0;
    while (buf.length - start >= 2) {
      const op = buf[start] & 15;
      const fin = (buf[start] & 128) !== 0;
      let size = buf[start + 1];
      let offset = start + 2;
      if ((buf[start] & 112) || size >= 127 || (op >= 8 && (!fin || size > 125))) {
        throw new Error('unsupported frame');
      }
      if (size === 126) {
        if (buf.length < offset + 2) break;
        size = buf[offset] * 256 + buf[offset + 1];
        offset += 2;
      }
      if (buf.length < offset + size) break;
      const data = buf.slice(offset, offset + size);
      start = offset + size;
      if (op === 8 || op === 9 || op === 10) {
        frames.push({ opcode: op, data: data });
        continue;
      }
      if (op !== (this.partial ? 0 : 1)) throw new Error('unexpected frame');
      this.partial = this.partial ? join(this.partial, data) : data;
      if (fin) {
        frames.push({ opcode: 1, data: this.partial });
        this.partial = undefined;
      }
    }
    this.pending = buf.slice(start);
    return frames;
  }
}

export function verifyUpgrade(header: string, expected: string): string {
  const lines = header.split('\r\n');
  if (lines[0].startsWith('HTTP/1.1 401 ')) return 'denied';
  if (!lines[0].startsWith('HTTP/1.1 101 ')) return 'invalid';
  const fields = new Map<string, string>();
  for (const line of lines.slice(1)) {
    const colon = line.indexOf(':');
    if (colon > 0) fields.set(line.slice(0, colon).toLowerCase(), line.slice(colon + 1).trim());
  }
  if (fields.get('upgrade')?.toLowerCase() !== 'websocket' ||
    fields.get('connection')?.toLowerCase() !== 'upgrade' || fields.get('sec-websocket-accept') !== expected) {
    return 'invalid';
  }
  return 'ready';
}
