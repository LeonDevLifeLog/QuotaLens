import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate as flush } from 'node:timers/promises';

const source = ['Quota', 'Monitor'].map(name => readFileSync(
  new URL(`../entry/src/main/ets/model/${name}.ets`, import.meta.url), 'utf8'
).replace(/^import .*;$/gm, '')).join('\n');
const code = stripTypeScriptTypes(source).replace(/^export /gm, '');
const ctx = { getApplicationContext: () => ctx };
const data = { status: 'ok', time: Date.now(), periods: [{ used: 13, minutes: 10080, reset: 0 }] };

function app(saved, query) {
  const ui = new Map(), cards = new Map(), timers = new Map();
  const env = {
    AppStorage: { setOrCreate: (key, value) => ui.set(key, value) },
    formBindingData: { createFormBindingData: fields => fields },
    formProvider: {
      getPublishedRunningFormInfos: async () => [{ formId: 'old' }],
      updateForm: async (id, fields) => cards.set(id, fields)
    },
    preferences: { getPreferencesSync: () => ({
      getSync: (k, fallback) => saved.get(k) ?? fallback,
      putSync: (k, v) => saved.set(k, v),
      deleteSync: k => saved.delete(k),
      flush: async () => {}
    }) },
    setInterval: (fn, interval) => { timers.set(fn, interval); return fn; },
    clearInterval: fn => timers.delete(fn),
    newKey: () => 'a'.repeat(64), startCommand: () => 'start', stopCommand: () => 'stop',
    queryCodex: async key => key ? query(key) : { status: 'pair', time: 0, periods: [] }
  };
  const Monitor = Function(...Object.keys(env), code + '\nreturn Monitor;')(...Object.values(env));
  return { Monitor, ui, cards, timers };
}

test('first launch, retry without input, one shared timer and persisted form access after relaunch', async () => {
  const saved = new Map([['code', 'legacy']]);
  let calls = 0;
  const { Monitor, timers, ui, cards } = app(saved, () => ++calls > 1 ? data : {status:'offline', periods:[]});
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('reading').status, 'pair');
  assert.equal(await Monitor.command(ctx, false), 'start');
  assert.equal(saved.has('code'), false);
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('reading').status, 'offline');
  assert.deepEqual([...timers.values()], [5000]);
  const [retry] = timers.keys();
  retry();
  await flush();
  assert.equal(ui.get('reading').status, 'ok');
  assert.equal(cards.get('old').leftA, 87);
  retry();
  assert.equal(calls, 2);
  Monitor.hide();
  assert.equal(timers.size, 1);
  Monitor.hide();
  assert.equal(timers.size, 0);
  const other = app(saved, () => data);
  await other.Monitor.refresh(ctx, 'new');
  assert.deepEqual(other.cards.get('new'), other.cards.get('old'));
  assert.equal(other.cards.get('new').labelA, '每周');
  assert.ok(!JSON.stringify(other.cards.get('new')).includes(saved.get('capability')));
  assert.equal(other.ui.size, 0);
});

test('concurrent refreshes share a query; forgetting a connection ignores a delayed response', async () => {
  let reply, calls = 0;
  const { Monitor, ui, cards } = app(new Map([['capability', 'b'.repeat(64)]]), () => {
    calls++;
    return new Promise(resolve => { reply = resolve; });
  });
  Monitor.show(ctx);
  const ongoing = Monitor.refresh(ctx);
  assert.equal(calls, 1);
  await Monitor.forget(ctx);
  reply(data);
  await ongoing;
  assert.equal(ui.get('reading').status, 'pair');
  assert.equal(ui.get('syncing'), false);
  assert.equal(cards.get('old').count, 0);
  Monitor.hide();
});
