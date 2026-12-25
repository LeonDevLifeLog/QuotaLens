import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';
import assert from 'node:assert/strict';
import { snapshot } from './quota.mjs';

// Quota.ets contains no platform calls; exercise the same source as the native UI.
const code = readFileSync(new URL('../entry/src/main/ets/model/Quota.ets',import.meta.url),'utf8');
const model = await import('data:text/javascript;base64,'+Buffer.from(stripTypeScriptTypes(code)).toString('base64'));
test('bridge response -> displayed remaining quota and reset',()=>{
  const time = Date.now();
  const resetsAt = Math.floor(time/1000)+5400;
  const data = snapshot({rateLimits:{primary:{windowDurationMins:300,usedPercent:28,resetsAt},secondary:{windowDurationMins:10080,usedPercent:100}}},time);
  const reading = model.parseReading(JSON.stringify(data));
  const [a,b] = reading.periods;
  assert.equal(model.periodName(a,0),'5 小时');
  assert.equal(model.periodName(b,1),'每周');
  assert.equal(model.percent(model.left(a,time)),'72%');
  assert.equal(model.percent(model.left(b,time)),'0%');
  assert.equal(model.resetText(a,time,true),'1 小时30 分后重置');
  assert.equal(model.percent(model.left(a,resetsAt*1000)),'待更新');
});
test('expired, malformed and signed-out responses do not display percentages',()=>{
  const now=Date.now();
  const period={minutes:300,used:20,reset:0};
  for (const x of [{status:'auth'},{status:'ok',time:now-180000,windows:[period]}, {status:'ok',time:now,windows:[{...period,used:120}]}]) {
    const r=model.parseReading(JSON.stringify(x));
    assert.equal(r.periods.length,0);
    assert.equal(r.status,x.status==='auth'?'auth':'invalid');
  }
});
