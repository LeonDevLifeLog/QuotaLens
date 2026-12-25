// Only rate-limit data crosses the loopback boundary. Codex owns authentication.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { createInterface } from 'node:readline';
import { homedir } from 'node:os';

export function snapshot(result, now = Date.now()) {
  const quota = result?.rateLimitsByLimitId?.codex ?? result?.rateLimits;
  if (!quota || (quota.limitId && quota.limitId !== 'codex')) return { status: 'unavailable' };
  const windows = [];
  for (const period of [quota.primary, quota.secondary]) {
    if (!period || !Number.isFinite(period.usedPercent) || period.usedPercent < 0 || period.usedPercent > 100) continue;
    const minutes = Number.isSafeInteger(period.windowDurationMins) && period.windowDurationMins > 0 ? period.windowDurationMins : 0;
    const reset = Number.isSafeInteger(period.resetsAt) && period.resetsAt > 0 && period.resetsAt < 1e11 ? period.resetsAt * 1000 : 0;
    windows.push({ minutes, reset, used: period.usedPercent });
  }
  return windows.length ? { status: 'ok', time: now, windows } : { status: 'unavailable' };
}

export function query() {
  return new Promise(resolve => {
    const child = spawn('codex', ['app-server'], { cwd: homedir(), stdio: ['pipe','pipe','ignore'] });
    const lines = createInterface({ input: child.stdout });
    let done = false;
    const timer = setTimeout(() => finish({status:'timeout'}), 12000);
    function finish(value) {
      if (done) return;
      done = true;
      clearTimeout(timer);
      lines.close();
      child.stdin.end();
      child.kill();
      resolve(value);
    }
    function send(data) { child.stdin.write(JSON.stringify({jsonrpc:'2.0', ...data}) + '\n'); }
    child.on('error', () => finish({status:'cli'}));
    child.stdin.on('error', () => finish({status:'cli'}));
    child.on('close', () => finish({status:'cli'}));
    lines.on('line', line => {
      let msg;
      try { msg = JSON.parse(line); } catch { return; }
      if (done || (msg.id !== 1 && msg.id !== 2)) return;
      if (msg.error) {
        const auth = /\b401\b|unauthorized|not authenticated|login required|not logged in|sign in|requires.*auth/i.test(msg.error.message);
        finish({status: auth ? 'auth' : 'upstream'});
      } else if (msg.id === 1) {
        send({method:'initialized'});
        send({method:'account/rateLimits/read', id:2});
      } else finish(snapshot(msg.result));
    });
    send({method:'initialize', id:1, params:{clientInfo:{name:'quota_lens',title:'QuotaLens',version:'1.0.0'}}});
  });
}

export function server(key, read = query) {
  let pending, until = 0;
  return createServer(async (req,res) => {
    res.setHeader('Cache-Control','no-store');
    res.setHeader('Content-Type','application/json');
    if (req.method !== 'GET' || req.url !== '/v1/quota' || req.headers.host !== `127.0.0.1:${req.socket.localPort}` || req.headers.origin) {
      res.writeHead(404).end('{}'); return;
    }
    if (req.headers.authorization !== `Bearer ${key}`) { res.writeHead(401).end('{}'); return; }
    if (!pending || Date.now() >= until) {
      until = Infinity;
      pending = Promise.resolve().then(read).catch(() => ({status:'cli'})).then(value => {
        until = Date.now() + (value.status === 'ok' ? 15000 : 3000);
        return value;
      });
    }
    res.end(JSON.stringify(await pending));
  });
}

if (import.meta.main) {
  if (process.argv.includes('--check')) {
    const result = await query();
    console.log(result.status, result.windows?.length ?? 0);
    process.exitCode = result.status === 'ok' ? 0 : 1;
  } else {
    const key = randomBytes(8).toString('hex');
    const listener = server(key);
    listener.on('error', err => { console.error('无法启动本机服务：', err.code); process.exitCode = 1; });
    listener.listen(41637, '127.0.0.1', () => {
      console.log(`余量 · 本机配对码：${key}\n在应用中输入此码，请勿分享。保持此终端运行，按 Ctrl+C 停止。`);
    });
  }
}
