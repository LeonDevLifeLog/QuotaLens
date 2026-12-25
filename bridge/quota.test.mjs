import test from 'node:test';
import assert from 'node:assert/strict';
import { server, snapshot } from './quota.mjs';

test('only Codex windows leave the bridge; seconds become ms', () => {
  const primary = {usedPercent:0,windowDurationMins:300,resetsAt:1900000000};
  const secondary = {usedPercent:100,windowDurationMins:10080};
  const data = snapshot({rateLimitsByLimitId:{codex:{primary,secondary,credits:{balance:'private'}}}},10);
  assert.deepEqual(data,{status:'ok',time:10,windows:[{minutes:300,reset:1900000000000,used:0},{minutes:10080,reset:0,used:100}]});
});
test('no invented numbers when missing or malformed', () => {
  for (const usedPercent of [null,NaN,-1,105,'40']) assert.equal(snapshot({rateLimits:{primary:{usedPercent}}}).status,'unavailable');
  assert.equal(snapshot({rateLimits:{limitId:'other',primary:{usedPercent:1}}}).status,'unavailable');
  assert.deepEqual(snapshot({rateLimits:{secondary:{usedPercent:8.5}}},1).windows,[{minutes:0,reset:0,used:8.5}]);
});
test('reject unauthenticated, cross-origin and unexpected routes, coalesce callers', async t => {
  let calls=0;
  const svc = server('test',async ()=>{calls++;return {status:'auth'};});
  await new Promise(resolve=>svc.listen(0,'127.0.0.1',resolve)); t.after(()=>svc.close());
  const url=`http://127.0.0.1:${svc.address().port}/v1/quota`;
  const headers={authorization:'Bearer test'};
  assert.equal((await fetch(url)).status,401);
  assert.equal((await fetch(url,{headers:{...headers,origin:'https://example.org'}})).status,404);
  assert.equal((await fetch(url+'/other',{headers})).status,404);
  assert.equal(calls,0);
  const res=await Promise.all([fetch(url,{headers}),fetch(url,{headers})]);
  assert.deepEqual(await res[0].json(),{status:'auth'});assert.equal(calls,1);
});
