// Test-only adapters: execute the actual ArkTS protocol and request with Node TCP.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createHash, randomBytes } from 'node:crypto';
import { Socket } from 'node:net';
import { spawnSync } from 'node:child_process';
import { setTimeout as pause } from 'node:timers/promises';
import test from 'node:test';
import assert from 'node:assert/strict';

class Tcp {
  socket = new Socket();
  on(event, cb) {
    if (event === 'message') this.socket.on('data', b => cb({message:Uint8Array.from(b).buffer}));
    else this.socket.on(event, cb);
  }
  connect({address}) {
    return new Promise((resolve,reject) => this.socket.once('error',reject).connect(address.port,address.address,resolve));
  }
  send({data}) { this.socket.write(new Uint8Array(data)); }
  async close() { this.socket.destroy(); }
}
const kit = {
  canIUse:()=>true,
  socket:{constructTCPSocketInstance:()=>new Tcp()},
  cryptoFramework:{
    createRandom:()=>({generateRandomSync:n=>({data:randomBytes(n)})}),
    createMd:algorithm=>{
      const md=createHash(algorithm);
      return {updateSync:({data})=>md.update(data),digestSync:()=>({data:md.digest()})};
    }
  },
  util:{
    Base64Helper:class {encodeToStringSync(bytes){return Buffer.from(bytes).toString('base64');}},
    TextEncoder:class {encodeInto(s){return new TextEncoder().encode(s);}},
    TextDecoder:{create:()=>({decodeToString:b=>new TextDecoder().decode(b)})}
  }
};
const source=['Quota','Protocol','Codex'].map(name=>readFileSync(new URL(`../entry/src/main/ets/model/${name}.ets`,import.meta.url),'utf8').replace(/^import .*;$/gm,'')).join('\n');
export const model=Function('{socket,cryptoFramework,util,canIUse}',stripTypeScriptTypes(source).replace(/^export /gm,'')+
  '\nreturn {queryCodex, newKey, startCommand, stopCommand, response, Frames, encode, verifyUpgrade, periodName, left, percent, resetText};')(kit);

test('only Codex windows reach the UI; one or two periods and no credentials',()=>{
  const primary={usedPercent:0,windowDurationMins:300,resetsAt:1900000000};
  const secondary={usedPercent:100,windowDurationMins:10080};
  const r=model.response(JSON.stringify({id:2,result:{rateLimitsByLimitId:{codex:{primary,secondary,credits:{balance:'private'}}}}}),2);
  assert.deepEqual(r.periods,[{minutes:300,reset:1900000000000,used:0},{minutes:10080,reset:0,used:100}]);
  assert.ok(!JSON.stringify(r).includes('private'));
  const one=model.response(JSON.stringify({id:2,result:{rateLimits:{secondary}}}),2);
  assert.equal(one.periods.length,1);
  assert.equal(model.periodName(one.periods[0],0),'每周');
});

test('ignore unrelated events, malformed numbers, non-Codex windows and detect expired login',()=>{
  for(const usedPercent of [null,NaN,-1,105,'40']) {
    assert.equal(model.response(JSON.stringify({id:2,result:{rateLimits:{primary:{usedPercent}}}}),2).status,'unavailable');
  }
  assert.equal(model.response('{"id":2,"result":{"rateLimits":{"limitId":"other","primary":{"usedPercent":5}}}}',2).status,'unavailable');
  assert.equal(model.response('{"id":2,"error":{"message":"401 Unauthorized"}}',2).status,'auth');
  assert.equal(model.response('{"method":"event"}',2),undefined);
  assert.equal(model.response('{"id":1,"result":{}}',2),undefined);
});

test('fragmented TCP, ping between fragments, bounded frames and upgrade authentication',()=>{
  const decoder=new model.Frames();
  const chunks=[1,2,65,66,137,0,128,1,67,129,126,0,126,...Array(126).fill(68)];
  const frames=chunks.flatMap(x=>decoder.push(Uint8Array.of(x)));
  assert.deepEqual(frames.map(f=>f.opcode),[9,1,1]);
  assert.equal(Buffer.from(frames[1].data).toString(),'ABC');
  assert.equal(frames[2].data.length,126);
  assert.throws(()=>decoder.push(Uint8Array.of(129,127)));
  assert.equal(model.verifyUpgrade('HTTP/1.1 401 Unauthorized','abc'),'denied');
  assert.equal(model.verifyUpgrade('HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: bad','abc'),'invalid');
});

test('no secret in shell, stable verifier, no Node dependency',async()=>{
  const key=model.newKey(), cmd=model.startCommand(key);
  assert.equal(key.length,64);
  assert.ok(!cmd.includes(key));assert.ok(!cmd.includes('node'));
  assert.match(cmd,/ws:\/\/127\.0\.0\.1:\d+ .*--ws-token-sha256 [0-9a-f]{64}/);
  assert.equal(cmd,model.startCommand(key));
  assert.equal((await model.queryCodex('')).status,'pair');
  assert.equal((await model.queryCodex(key)).status,'offline');
});

test('live: closed terminal, real Codex RPC, duplicate start, stop and reconnect', {skip: !process.env.QUOTA_LIVE},async t=>{
  const key=model.newKey();
  const run=cmd=>spawnSync('zsh',['-fc',cmd],{stdio:'ignore',timeout:5000}).status;
  const stop=()=>run(model.stopCommand(key));
  t.after(stop);
  for(let i=0;i<2;i++) {
    assert.equal(run(model.startCommand(key)),0);
    let reading;
    for(let attempt=0;attempt<35;attempt++) {
      await pause(150);reading=await model.queryCodex(key);
      if(reading.status!=='offline') break;
    }
    assert.equal(reading.status,'ok');
    assert.ok(reading.periods.length>0);
    assert.equal(run(model.startCommand(key)),0);
    assert.equal(stop(),0);
    await pause(500);
    assert.equal((await model.queryCodex(key)).status,'offline');
  }
});

test('actual display model: remaining, relative time and expiry',()=>{
  const time=Date.now();
  const a={used:28,minutes:300,reset:time+5400000};
  assert.equal(model.periodName(a,0),'5 小时');
  assert.equal(model.percent(model.left(a,time)),'72%');
  assert.equal(model.resetText(a,time,true),'1 小时30 分后重置');
  assert.equal(model.percent(model.left(a,a.reset)),'待更新');
});
