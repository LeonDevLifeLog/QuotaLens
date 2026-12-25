import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { Reading } from './Quota';
import { encode, Frames, INIT, join, LIMITS, READY, response, verifyUpgrade } from './Protocol';

function random(n: number): Uint8Array {
  try {
    if (canIUse('SystemCapability.Security.CryptoFramework.Rand')) {
      return cryptoFramework.createRandom().generateRandomSync(n).data;
    }
  } catch {
    throw new Error('random unavailable');
  }
  throw new Error('secure randomness unsupported');
}

function hex(data: Uint8Array): string {
  let text = '';
  for (let i = 0; i < data.length; i++) text += data[i].toString(16).padStart(2, '0');
  return text;
}

function digest(algorithm: string, text: string): Uint8Array {
  try {
    if (canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
      const md = cryptoFramework.createMd(algorithm);
      md.updateSync({ data: new util.TextEncoder().encodeInto(text) });
      return md.digestSync().data;
    }
  } catch {
    throw new Error('digest unavailable');
  }
  throw new Error('digest unsupported');
}

export function newKey(): string {
  return hex(random(32));
}

function portFor(hash: string): number {
  return 49152 + (parseInt(hash.substring(0, 4), 16) % 16384);
}

// The command/clipboard only contains a verifier. The capability stays in the app sandbox.
export function startCommand(key: string): string {
  const hash = hex(digest('SHA256', key));
  return `if ! pgrep -f 'codex app-server .*--ws-token-sha256 ${hash}$' >/dev/null; then ` +
    `(cd ~ && nohup codex app-server -c 'sandbox_mode="read-only"' --listen ws://127.0.0.1:${portFor(hash)} ` +
    `--ws-auth capability-token --ws-token-sha256 ${hash} </dev/null >/dev/null 2>&1 &! ); fi`;
}

export function stopCommand(key: string): string {
  const hash = hex(digest('SHA256', key));
  return `pkill -f 'codex app-server .*--ws-token-sha256 ${hash}$'`;
}

// The platform WebSocket client adds a browser Origin, which Codex rejects. Use a native,
// loopback-only RFC 6455 client without proxies, redirects, extensions or browser cookies.
class Request {
  private tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
  private frames: Frames = new Frames();
  private header: Uint8Array = new Uint8Array(0);
  private expected: string = '';
  private stage: number = 0;
  private timer: number = -1;
  private complete?: (value: Reading) => void;
  private writes: Promise<void> = Promise.resolve();

  private finish(value: Reading): void {
    if (!this.complete) return;
    clearTimeout(this.timer);
    this.complete(value);
    this.complete = undefined;
    this.tcp.close().catch(() => {});
  }

  private write(data: ArrayBuffer): void {
    this.writes = this.writes.then(async () => {
      if (this.complete) await this.tcp.send({ data: data });
    }).catch(() => { this.finish(new Reading('offline')); });
  }

  private rpc(text: string): void {
    this.write(encode(new util.TextEncoder().encodeInto(text), random(4), 1).buffer as ArrayBuffer);
  }

  private receive(chunk: Uint8Array): void {
    let bytes = chunk;
    if (this.stage === 0) {
      this.header = join(this.header, chunk);
      let i = 0;
      while (i + 3 < this.header.length && i < 8192) {
        if (this.header[i] === 13 && this.header[i + 1] === 10 &&
          this.header[i + 2] === 13 && this.header[i + 3] === 10) break;
        i++;
      }
      if (i >= 8192) throw new Error('oversized header');
      if (i + 3 >= this.header.length) return;
      const status = verifyUpgrade(util.TextDecoder.create().decodeToString(this.header.slice(0, i)), this.expected);
      if (status !== 'ready') return this.finish(new Reading(status));
      this.stage = 1;
      bytes = this.header.slice(i + 4);
      this.rpc(INIT);
    }
    for (const frame of this.frames.push(bytes)) {
      if (frame.opcode === 8) return this.finish(new Reading('offline'));
      if (frame.opcode === 9) this.write(encode(frame.data, random(4), 10).buffer as ArrayBuffer);
      if (frame.opcode !== 1) continue;
      const result = response(util.TextDecoder.create().decodeToString(frame.data), this.stage);
      if (!result) continue;
      if (result.status !== 'ready') return this.finish(result);
      this.stage = 2;
      this.rpc(READY);
      this.rpc(LIMITS);
    }
  }

  run(key: string): Promise<Reading> {
    const port = portFor(hex(digest('SHA256', key)));
    const base64 = new util.Base64Helper();
    const nonce = base64.encodeToStringSync(random(16));
    this.expected = base64.encodeToStringSync(digest('SHA1', nonce + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'));
    const request = `GET / HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n` +
      `Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ${nonce}\r\nAuthorization: Bearer ${key}\r\n\r\n`;
    return new Promise<Reading>((resolve) => {
      this.complete = resolve;
      this.timer = setTimeout(() => { this.finish(new Reading('timeout')); }, 14000);
      this.tcp.on('message', (info: socket.SocketMessageInfo) => {
        if (!this.complete) return;
        try {
          this.receive(new Uint8Array(info.message));
        } catch {
          this.finish(new Reading('invalid'));
        }
      });
      this.tcp.on('close', () => { this.finish(new Reading('offline')); });
      this.tcp.on('error', () => { this.finish(new Reading('offline')); });
      this.tcp.connect({ address: { address: '127.0.0.1', port: port, family: 1 }, timeout: 1800 })
        .then(() => { this.write(new util.TextEncoder().encodeInto(request).buffer as ArrayBuffer); })
        .catch(() => { this.finish(new Reading('offline')); });
    });
  }
}

export async function queryCodex(key: string): Promise<Reading> {
  if (!key) return new Reading('pair');
  return new Request().run(key);
}
