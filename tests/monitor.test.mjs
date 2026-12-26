import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate as flush } from 'node:timers/promises';

const source = ['model/Quota', 'model/Refresh', 'model/Monitor', 'widget/QuotaFormAbility'].map(name => readFileSync(
  new URL(`../entry/src/main/ets/${name}.ets`, import.meta.url), 'utf8'
).replace(/^import .*;$/gm, '')).join('\n');
const code = stripTypeScriptTypes(source).replace(/^export (default )?/gm, '');
const ctx = { getApplicationContext: () => ctx };
const data = { status: 'ok', time: Date.now(), periods: [{ used: 13, minutes: 10080, reset: 0 }] };

const uri = 'mock://private/file';
const key = 'b'.repeat(64);
const fileData = { ...data, plan: 'mock-plan' };

function app(saved, query, overrides = {}) {
  let now = data.time;
  const ui = new Map(), cards = new Map(), timers = new Map();
  const env = {
    FormExtensionAbility: class { context = ctx; },
    formInfo: { FormParam: { IDENTITY_KEY: 'id' } },
    setTimeout: () => assert.fail('unexpected delayed placement'),
    Date: class extends Date { static now() { return now; } },
    savedUri: () => saved.get('uri') ?? '',
    grantId: () => saved.get('id') ?? '',
    grant: async (_, value) => { saved.set('uri', value); saved.set('id', 'new-generation'); return ''; },
    revoke: async () => { saved.delete('uri'); saved.delete('id'); },
    queryGranted: async () => fileData,
    AppStorage: { setOrCreate: (key, value) => ui.set(key, value) },
    formBindingData: { createFormBindingData: fields => fields },
    formProvider: {
      getPublishedRunningFormInfos: async () => [{ formId: 'old' }],
      updateForm: async (id, fields) => cards.set(id, fields)
    },
    preferences: { removePreferencesFromCacheSync() {}, StorageType: { GSKV: 1 }, isStorageTypeSupported: () => true,
      getPreferencesSync: () => ({
      getSync: (k, fallback) => saved.get(k) ?? fallback,
      putSync: (k, v) => saved.set(k, v),
      deleteSync: k => saved.delete(k),
      flush: async () => {}
    }) },
    setInterval: (fn, interval) => { timers.set(fn, interval); return fn; },
    clearInterval: fn => timers.delete(fn),
    newKey: () => 'a'.repeat(64), startCommand: () => 'start', stopCommand: () => 'stop',
    queryCodex: async key => key ? query(key) : { status: 'pair', time: 0, periods: [] },
    ...overrides
  };
  const api = Function(...Object.keys(env), code + '\nreturn { Monitor, message, Reading, form: new QuotaFormAbility() };')(...Object.values(env));
  async function tick(ms) {
    now += ms;
    for (const fn of timers.keys()) fn();
    await flush();
  }
  return { ...api, ui, cards, timers, tick };
}

test('first launch, retry without input, one shared timer and persisted form access after relaunch', async () => {
  const saved = new Map([['code', 'legacy']]);
  let calls = 0;
  const { Monitor, timers, ui, cards } = app(saved, () => ++calls > 1 ? data : {status:'offline', periods:[]});
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('reading').status, 'pair');
  assert.equal(ui.get('source'), 'none');
  assert.equal(await Monitor.command(ctx, false), 'start');
  assert.equal(saved.has('code'), false);
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('source'), 'cli');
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
  await Monitor.forget(ctx, 'cli');
  reply(data);
  await ongoing;
  assert.equal(ui.get('reading').status, 'pair');
  assert.equal(ui.get('syncing'), false);
  assert.equal(cards.get('old').count, 0);
  Monitor.hide();
});

test('file wins over CLI; windows and new widgets share a request without leaking connection data', async () => {
  const saved = new Map([['capability', key]]);
  let cli = 0, files = 0;
  const { Monitor, ui, cards, Reading, message } = app(saved, () => { cli++; return data; }, {
    queryGranted: async (context, value, id) => {
      files++;
      assert.equal(context, ctx);
      assert.equal(value, uri);
      assert.equal(id, 'new-generation');
      return fileData;
    }
  });
  assert.equal(new Reading().plan, '');
  assert.equal(message('pair'), '连接 Codex');
  assert.equal(message('replace'), '请先解除原文件授权');
  for (const status of ['file', 'grant', 'format', 'network', 'limited', 'forbidden']) {
    assert.notEqual(message(status), message('loading'));
  }
  assert.equal(await Monitor.connect(ctx, uri), '');
  assert.equal(files, 1);
  assert.equal(ui.size, 0);
  Monitor.show(ctx);
  Monitor.show(ctx);
  await Promise.all(['one', 'two', ''].map(id => Monitor.refresh(ctx, id)));
  assert.equal(files, 2);
  assert.equal(cli, 0);
  assert.equal(ui.get('source'), 'file');
  assert.equal(ui.get('reading').plan, fileData.plan);
  assert.equal(await Monitor.command(ctx, true), 'stop');
  assert.equal(saved.get('capability'), key);
  const card = cards.get('old');
  assert.deepEqual(cards.get('one'), card);
  assert.deepEqual(cards.get('two'), card);
  assert.deepEqual(Object.keys(card).sort(), ['count', 'labelA', 'labelB', 'leftA', 'leftB', 'resetA', 'resetB', 'statusText']);
  assert.ok(!JSON.stringify(card).includes(fileData.plan));
  for (const secret of [uri, key, 'new-generation']) assert.ok(!JSON.stringify([...ui, ...cards]).includes(secret));
});

test('revoking clears UI and widgets before delayed CLI fallback; forgetting again removes only CLI', async () => {
  const saved = new Map([['uri', uri], ['id', 'old-generation'], ['capability', key]]);
  const cli = Promise.withResolvers();
  const { Monitor, ui, cards } = app(saved, () => cli.promise);
  Monitor.show(ctx);
  await flush();
  assert.equal(cards.get('old').count, 1);
  const forgetting = Monitor.forget(ctx, 'file');
  await flush();
  assert.equal(saved.has('uri'), false);
  assert.equal(saved.get('capability'), key);
  assert.equal(ui.get('source'), 'cli');
  assert.equal(ui.get('reading').plan, '');
  assert.equal(cards.get('old').count, 0);
  cli.resolve(data);
  await forgetting;
  assert.equal(cards.get('old').leftA, 87);
  await Monitor.forget(ctx, 'cli');
  assert.equal(saved.size, 0);
  assert.equal(ui.get('source'), 'none');
  assert.equal(ui.get('reading').status, 'pair');
});

test('grant errors preserve existing connection; unreadable settings never select or delete CLI', async () => {
  const saved = new Map([['uri', uri], ['id', 'old-generation'], ['capability', key]]);
  let unreadable = false, calls = 0;
  const { Monitor, ui } = app(saved, () => { calls++; return data; }, {
    grant: async (_, value) => value,
    revoke: async () => { throw Error(); },
    savedUri: () => { if (unreadable) throw Error(); return uri; }
  });
  Monitor.show(ctx);
  await flush();
  for (const error of ['file', 'grant', 'format', 'storage']) assert.equal(await Monitor.connect(ctx, error), error);
  await assert.rejects(Monitor.forget(ctx, 'file'));
  assert.equal(ui.get('reading').plan, fileData.plan);
  unreadable = true;
  await Monitor.refresh(ctx);
  assert.equal(ui.get('reading').status, 'storage');
  await assert.rejects(Monitor.forget(ctx, 'file'));
  assert.equal(saved.get('capability'), key);
  assert.equal(calls, 0);
});

test('late file response after revoke cannot restore UI or cards, including in another process', async () => {
  const saved = new Map([['uri', uri], ['id', 'old-generation']]);
  const delayed = Promise.withResolvers();
  const mocks = { queryGranted: () => delayed.promise };
  const main = app(saved, null, mocks), extension = app(saved, null, mocks);
  main.Monitor.show(ctx);
  const local = main.Monitor.refresh(ctx);
  const remote = extension.Monitor.refresh(ctx, 'new');
  await main.Monitor.forget(ctx, 'file');
  delayed.resolve(fileData);
  await Promise.all([local, remote]);
  assert.equal(main.ui.get('source'), 'none');
  assert.equal(main.ui.get('reading').status, 'pair');
  assert.equal(main.cards.get('old').count, 0);
  assert.equal(extension.cards.size, 0);
  assert.equal(extension.ui.size, 0);
});

test('recheck the grant after asynchronous form discovery', async () => {
  const saved = new Map([['uri', uri], ['id', 'old-generation']]);
  const listing = Promise.withResolvers();
  const updates = [];
  const { Monitor } = app(saved, null, { formProvider: {
    getPublishedRunningFormInfos: () => listing.promise,
    updateForm: async id => updates.push(id)
  } });
  const pending = Monitor.refresh(ctx, 'target');
  await flush();
  saved.delete('uri');
  listing.resolve([{ formId: 'old' }]);
  await pending;
  assert.deepEqual(updates, []);
});

test('file polling backs off without blocking manual refresh or retrying on window activation', async () => {
  for (const status of ['timeout', 'offline', 'network', 'auth', 'forbidden', 'limited']) {
    let calls = 0;
    const { Monitor, tick } = app(new Map([['uri', uri], ['id', 'old-generation']]), null, {
      queryGranted: async () => { calls++; return { status, periods: [] }; }
    });
    Monitor.show(ctx);
    await flush();
    await tick(5000);
    Monitor.hide();
    Monitor.show(ctx);
    await flush();
    assert.equal(calls, 1);
    await tick(55000);
    if (['auth', 'forbidden', 'limited'].includes(status)) {
      assert.equal(calls, 1);
      await tick(240000);
    }
    assert.equal(calls, 2);
    await Monitor.refresh(ctx);
    assert.equal(calls, 3);
  }
});

test('same URI re-granted in main process invalidates the old extension query and pending publication', async () => {
  for (const delay of ['query', 'discovery']) {
    const saved = new Map([['uri', uri], ['id', 'old-generation']]);
    const main = app(saved, null);
    const gate = Promise.withResolvers();
    const calls = [], writes = [];
    const extension = app(saved, null, {
      queryGranted: async (_, value, id) => {
        calls.push([value, id]);
        if (delay === 'query') await gate.promise;
        return { ...data, periods: [] };
      },
      formProvider: {
        getPublishedRunningFormInfos: async () => {
          if (delay === 'discovery') await gate.promise;
          return [{ formId: 'old' }];
        },
        updateForm: async (id, fields) => { writes.push(id); main.cards.set(id, fields); }
      }
    });
    main.Monitor.show(ctx);
    const old = extension.Monitor.refresh(ctx, 'old');
    await flush();
    assert.deepEqual(calls, [[uri, 'old-generation']]);
    await main.Monitor.forget(ctx, 'file');
    assert.equal(await main.Monitor.connect(ctx, uri), '');
    assert.equal(saved.get('id'), 'new-generation');
    gate.resolve();
    await old;
    assert.deepEqual(writes, []);
    assert.equal(main.cards.get('old').leftA, 87);
    assert.equal(extension.ui.size, 0);
  }
});

test('failed grant leaving a recovery URI takes precedence over CLI without any file query', async () => {
  for (const failure of ['grant', 'throw']) {
    const saved = new Map([['capability', key]]);
    let cli = 0, files = 0;
    const mocks = {
      grant: async () => {
        saved.set('uri', uri);
        if (failure === 'throw') throw Error();
        return failure;
      },
      queryGranted: async () => { files++; return fileData; }
    };
    const query = () => { cli++; return data; };
    const { Monitor, ui, cards, message, tick } = app(saved, query, mocks);
    Monitor.show(ctx);
    await flush();
    assert.equal(ui.get('source'), 'cli');
    assert.equal(await Monitor.connect(ctx, uri), failure === 'throw' ? 'storage' : failure);
    assert.equal(ui.get('source'), 'file');
    assert.equal(ui.get('reading').status, 'grant');
    assert.equal(ui.get('syncing'), false);
    assert.equal(cards.get('old').statusText, message('grant'));
    await Monitor.refresh(ctx);
    await tick(60000);
    const extension = app(saved, query, mocks);
    await extension.Monitor.refresh(ctx, 'new');
    assert.equal(extension.cards.get('new').statusText, message('grant'));
    await assert.rejects(Monitor.forget(ctx, 'cli'));
    assert.equal(saved.get('uri'), uri);
    assert.equal(saved.get('capability'), key);
    assert.equal(files, 0);
    assert.equal(cli, 1);
    await Monitor.forget(ctx, 'file');
    assert.equal(saved.has('uri'), false);
    assert.equal(ui.get('source'), 'cli');
    assert.equal(cli, 2);
  }
});

test('forget requires the confirmed source, displayed identity and persistent generation to agree', async () => {
  const saved = new Map([['capability', key]]);
  const { Monitor, ui } = app(saved, () => data);
  Monitor.show(ctx);
  await flush();
  await assert.rejects(Monitor.forget(ctx, 'none'));
  saved.set('uri', uri);
  saved.set('id', 'first');
  // Actual is file, but the user was still looking at CLI.
  await assert.rejects(Monitor.forget(ctx, 'file'));
  assert.equal(ui.get('source'), 'file');
  assert.equal(saved.get('id'), 'first');
  saved.set('id', 'second');
  await assert.rejects(Monitor.forget(ctx, 'file'));
  assert.equal(saved.get('id'), 'second');
  saved.delete('uri');
  saved.delete('id');
  await assert.rejects(Monitor.forget(ctx, 'file'));
  assert.equal(ui.get('source'), 'cli');
  assert.equal(saved.get('capability'), key);
  saved.set('uri', uri);
  await assert.rejects(Monitor.forget(ctx, 'cli'));
  assert.equal(ui.get('source'), 'file');
  assert.equal(ui.get('reading').status, 'grant');
  assert.equal(saved.get('capability'), key);
  assert.equal(saved.get('uri'), uri);
});

test('failed revoke clears stale readings before rejection and the next confirmation retries directly', async () => {
  const saved = new Map([['uri', uri], ['id', 'old-generation']]);
  let attempts = 0, queries = 0;
  const { Monitor, ui, cards, message } = app(saved, null, {
    queryGranted: async () => { queries++; return fileData; },
    revoke: async () => {
      saved.delete('id');
      if (++attempts === 1) throw Error('revoke failed');
      saved.delete('uri');
    }
  });
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('reading').plan, fileData.plan);
  assert.equal(cards.get('old').count, 1);

  await assert.rejects(Monitor.forget(ctx, 'file'), /cannot forget connection/);
  assert.equal(saved.get('uri'), uri);
  assert.equal(ui.get('source'), 'file');
  assert.equal(ui.get('reading').status, 'grant');
  assert.equal(ui.get('reading').plan, '');
  assert.deepEqual(ui.get('reading').periods, []);
  assert.equal(ui.get('syncing'), false);
  assert.equal(cards.get('old').statusText, message('grant'));
  assert.equal(cards.get('old').count, 0);
  assert.equal(cards.get('old').leftA, -1);
  assert.equal(queries, 1);

  await Monitor.forget(ctx, 'file');
  assert.equal(attempts, 2);
  assert.equal(saved.has('uri'), false);
  assert.equal(ui.get('source'), 'none');
  assert.equal(cards.get('old').statusText, message('pair'));
});

test('only supported intervals persist; reactivation and switching use last completion, not selection time', async () => {
  const saved = new Map([['capability', key]]);
  let calls = 0;
  const query = () => { calls++; return data; };
  const { Monitor, ui, timers, tick } = app(saved, query);
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('refreshSeconds'), 60);
  for (const value of [-1, 1, 29, 30.1, 120, '30', NaN, Infinity]) {
    await assert.rejects(Monitor.setRefreshSeconds(ctx, value), /invalid refresh interval/);
  }
  assert.equal(saved.has('refreshSeconds'), false);
  await Monitor.setRefreshSeconds(ctx, 30);
  await tick(25000);
  await Monitor.setRefreshSeconds(ctx, 900);
  await tick(80000);
  Monitor.show(ctx);
  assert.equal(calls, 1);
  assert.equal(timers.size, 1);
  await Monitor.setRefreshSeconds(ctx, 300);
  await tick(194999);
  assert.equal(calls, 1);
  await tick(1);
  assert.equal(calls, 2);
  await tick(40000);
  await Monitor.setRefreshSeconds(ctx, 30);
  await flush();
  assert.equal(calls, 3);
  await tick(30000);
  assert.equal(calls, 4);
  await Monitor.setRefreshSeconds(ctx, 60);
  await tick(59999);
  assert.equal(calls, 4);
  await tick(1);
  assert.equal(calls, 5);
  await Monitor.setRefreshSeconds(ctx, 900);
  const cold = app(saved, query);
  cold.Monitor.show(ctx);
  await flush();
  assert.equal(cold.ui.get('refreshSeconds'), 900);
  await cold.tick(899999);
  assert.equal(calls, 6);
  await cold.tick(1);
  assert.equal(calls, 7);
});

test('settings, windows and forms share a pending request; interval starts on completion', async () => {
  const saved = new Map([['uri', uri], ['id', 'first']]);
  let calls = 0;
  const delayed = Promise.withResolvers();
  const { Monitor, form, tick, cards, timers } = app(saved, null, {
    queryGranted: () => { calls++; return delayed.promise; }
  });
  Monitor.show(ctx);
  await Promise.all([900, 0, 30].map(value => Monitor.setRefreshSeconds(ctx, value)));
  Monitor.show(ctx);
  form.onUpdateForm('new');
  await tick(900000);
  assert.equal(calls, 1);
  assert.equal(timers.size, 1);
  delayed.resolve(fileData);
  await flush();
  assert.equal(cards.get('new').leftA, 87);
  await tick(29999);
  assert.equal(calls, 1);
  await tick(1);
  assert.equal(calls, 2);
});

test('auth, forbidden and limited keep a five minute minimum, never shortening fifteen minutes', async () => {
  for (const status of ['auth', 'forbidden', 'limited']) {
    let calls = 0;
    const saved = new Map([['uri', uri], ['id', 'first']]);
    const { Monitor, tick, form } = app(saved, null, {
      queryGranted: async () => { calls++; return { status, periods: [] }; }
    });
    Monitor.show(ctx);
    await flush();
    await Monitor.setRefreshSeconds(ctx, 30);
    await tick(299999);
    form.onUpdateForm('old');
    assert.equal(calls, 1);
    await tick(1);
    assert.equal(calls, 2);
    await Monitor.setRefreshSeconds(ctx, 900);
    await tick(899999);
    assert.equal(calls, 2);
    await tick(1);
    assert.equal(calls, 3);
    await Monitor.refresh(ctx);
    assert.equal(calls, 4);
  }
});

test('manual CLI never retries, including cold start and second window; explicit refresh still works', async () => {
  let calls = 0;
  const saved = new Map();
  const query = () => ++calls === 1 ? { status: 'offline', periods: [] } : data;
  const { Monitor, tick, ui, timers } = app(saved, query);
  await Monitor.setRefreshSeconds(ctx, 0);
  Monitor.show(ctx);
  assert.equal(ui.get('reading').status, 'pair');
  await Monitor.command(ctx, false);
  await Monitor.refresh(ctx);
  Monitor.show(ctx);
  await tick(1800000);
  assert.equal(calls, 1);
  assert.equal(timers.size, 0);
  assert.equal(ui.get('reading').status, 'offline');
  const cold = app(saved, query);
  cold.Monitor.show(ctx);
  cold.Monitor.show(ctx);
  await cold.tick(900000);
  assert.equal(cold.ui.get('refreshSeconds'), 0);
  assert.equal(cold.ui.get('reading').status, 'manual');
  assert.equal(cold.ui.get('syncing'), false);
  assert.equal(calls, 1);
  await cold.Monitor.refresh(ctx);
  cold.Monitor.hide();
  cold.Monitor.show(ctx);
  assert.equal(cold.ui.get('reading').time, data.time);
  assert.equal(calls, 2);
});

test('manual grant waits for a click; fallback, revoke, recovery and identity changes never query or reuse old data', async () => {
  const saved = new Map([['capability', key], ['refreshSeconds', 0]]);
  let cli = 0, files = 0;
  const { Monitor, ui, cards, form } = app(saved, () => { cli++; return data; }, {
    queryGranted: async () => { files++; return fileData; }
  });
  Monitor.show(ctx);
  assert.equal(await Monitor.connect(ctx, uri), '');
  assert.equal(files, 0);
  assert.equal(ui.get('source'), 'file');
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(ui.get('syncing'), false);
  assert.equal(cards.get('old').statusText, '点击刷新查看额度');
  assert.equal(cards.get('old').count, 0);
  await Monitor.refresh(ctx);
  assert.equal(files, 1);
  assert.equal(ui.get('reading').plan, fileData.plan);
  Monitor.hide();
  saved.set('id', 'replacement');
  Monitor.show(ctx);
  await flush();
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(ui.get('reading').plan, '');
  assert.equal(cards.get('old').count, 0);
  saved.delete('id');
  Monitor.show(ctx);
  assert.equal(ui.get('reading').status, 'grant');
  await Monitor.forget(ctx, 'file');
  assert.equal(ui.get('source'), 'cli');
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(cards.get('old').statusText, '点击刷新查看额度');
  await Monitor.forget(ctx, 'cli');
  assert.equal(cards.get('old').statusText, '连接 Codex');
  assert.equal(form.onAddForm({ parameters: { id: 'new' } }).statusText, '连接 Codex');
  assert.equal(cli, 0);
  assert.equal(files, 1);
});

test('manual reauthorization clears the previous account and ignores late results until a fresh click', async () => {
  const saved = new Map([['uri', uri], ['id', 'first'], ['refreshSeconds', 0]]);
  const late = Promise.withResolvers();
  const queries = [];
  const { Monitor, ui, cards, form } = app(saved, null, {
    queryGranted: async (_, value, id) => {
      queries.push(id);
      if (queries.length === 2) return late.promise;
      return { ...fileData, plan: id };
    }
  });
  Monitor.show(ctx);
  await Monitor.refresh(ctx);
  assert.equal(ui.get('reading').plan, 'first');
  assert.equal(cards.get('old').count, 1);
  const pending = Monitor.refresh(ctx);
  assert.equal(await Monitor.connect(ctx, uri), '');
  assert.deepEqual(queries, ['first', 'first']);
  assert.equal(ui.get('source'), 'file');
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(ui.get('reading').plan, '');
  assert.equal(ui.get('reading').time, 0);
  assert.deepEqual(ui.get('reading').periods, []);
  assert.equal(ui.get('syncing'), false);
  assert.equal(cards.get('old').count, 0);
  assert.equal(cards.get('old').statusText, '点击刷新查看额度');
  late.resolve(fileData);
  await pending;
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(cards.get('old').count, 0);
  form.onFormEvent('old', 'refresh');
  await flush();
  assert.deepEqual(queries, ['first', 'first', 'new-generation']);
  assert.equal(ui.get('reading').plan, 'new-generation');
  assert.equal(cards.get('old').count, 1);
});

test('independent Form respects manual mode at placement and update, including explicit clicks', async () => {
  const saved = new Map([['uri', uri], ['id', 'first']]);
  let calls = 0;
  const queryGranted = async () => { calls++; return fileData; };
  const main = app(saved, null, { queryGranted });
  const want = { parameters: { id: 'new' } };
  await main.Monitor.setRefreshSeconds(ctx, 0);
  const cold = app(saved, null, { queryGranted });
  assert.equal(cold.form.onAddForm(want).statusText, '点击刷新查看额度');
  cold.form.onUpdateForm('new');
  await flush();
  assert.equal(calls, 0);
  assert.equal(cold.cards.size, 0);
  cold.form.onFormEvent('new', 'refresh');
  await flush();
  assert.equal(calls, 1);
  const previous = cold.cards.get('new');
  assert.equal(previous.leftA, 87);
  await cold.tick(1800000);
  cold.form.onUpdateForm('new');
  await flush();
  assert.equal(cold.cards.get('new'), previous);
  assert.equal(calls, 1);
  assert.equal(cold.ui.size, 0);
  assert.equal(cold.timers.size, 0);
  await main.Monitor.setRefreshSeconds(ctx, 30);
  cold.form.onUpdateForm('new');
  await flush();
  assert.equal(calls, 2);
  assert.equal(cold.timers.size, 0);
});

test('GSKV settings use a separate store; failures are sanitized and cannot change the active schedule', async () => {
  const saved = new Map([['capability', key]]);
  let calls = 0, failWrite = false, failRead = false;
  const disk = new Map();
  const options = [];
  const preferences = {
    StorageType: { GSKV: 1 }, isStorageTypeSupported: () => true,
    removePreferencesFromCacheSync() {},
    getPreferencesSync: (_, opts) => {
      if (opts.name === 'local_service') return { getSync: k => saved.get(k) };
      options.push(opts);
      return {
        getSync: (k, fallback) => {
          if (failRead) throw Error(key);
          return disk.get(k) ?? fallback;
        },
        putSync: (k, v) => {
          if (failWrite) throw Error(key);
          disk.set(k, v);
        }
      };
    }
  };
  const { Monitor, ui, tick, timers } = app(saved, () => { calls++; return data; }, { preferences });
  Monitor.show(ctx);
  await flush();
  await Monitor.setRefreshSeconds(ctx, 30);
  failWrite = true;
  await assert.rejects(Monitor.setRefreshSeconds(ctx, 0), { message: 'cannot save refresh interval' });
  assert.equal(ui.get('refreshSeconds'), 30);
  assert.equal(disk.get('refreshSeconds'), 30);
  await tick(30000);
  assert.equal(calls, 2);
  failWrite = false;
  await Monitor.setRefreshSeconds(ctx, 0);
  assert.equal(ui.get('reading').time, data.time);
  assert.equal(timers.size, 0);
  failWrite = true;
  await assert.rejects(Monitor.setRefreshSeconds(ctx, 60));
  assert.equal(ui.get('refreshSeconds'), 0);
  assert.equal(disk.get('refreshSeconds'), 0);
  assert.ok(options.every(o => o.storageType === 1 && o.name === 'quotaRefresh'));
  failRead = true;
  const cold = app(saved, () => { calls++; return data; }, { preferences });
  cold.Monitor.show(ctx);
  cold.form.onUpdateForm('old');
  await cold.tick(60000);
  assert.equal(calls, 2);
  assert.equal(cold.ui.get('reading').status, 'manual');
});

test('legacy XML settings survive restart, roll back failed flush and bypass the extension cache', async () => {
  const saved = new Map([['capability', key]]);
  const disk = new Map();
  let calls = 0, fail = false;
  function process() {
    let cache;
    const preferences = {
      StorageType: { GSKV: 1 }, isStorageTypeSupported: () => false,
      removePreferencesFromCacheSync: (_, name) => {
        if (name === 'local_service') return;
        assert.equal(name, 'quotaRefresh');
        cache = undefined;
      },
      getPreferencesSync: (_, { name, storageType }) => {
        if (name === 'local_service') return { getSync: k => saved.get(k) };
        assert.equal(storageType, undefined);
        cache ??= new Map(disk);
        return {
          getSync: (k, fallback) => cache.get(k) ?? fallback,
          putSync: (k, value) => cache.set(k, value),
          flush: async () => {
            if (fail) throw Error(key);
            for (const [k, v] of cache) disk.set(k, v);
          }
        };
      }
    };
    return app(saved, () => { calls++; return data; }, { preferences });
  }
  const main = process(), ext = process();
  main.Monitor.show(ctx);
  ext.form.onUpdateForm('old');
  await flush();
  assert.equal(calls, 2);
  await main.Monitor.setRefreshSeconds(ctx, 0);
  fail = true;
  await assert.rejects(main.Monitor.setRefreshSeconds(ctx, 30), { message: 'cannot save refresh interval' });
  assert.equal(main.ui.get('refreshSeconds'), 0);
  assert.equal(disk.get('refreshSeconds'), 0);
  await ext.tick(1800000);
  ext.form.onUpdateForm('old');
  const cold = process();
  cold.Monitor.show(ctx);
  await flush();
  assert.equal(cold.ui.get('refreshSeconds'), 0);
  assert.equal(calls, 2);
  fail = false;
  await main.Monitor.setRefreshSeconds(ctx, 300);
  ext.form.onUpdateForm('old');
  await flush();
  assert.equal(calls, 3);
});

test('manual mode rejects delayed results from a revoked generation and does not poll the fallback', async () => {
  const saved = new Map([['uri', uri], ['id', 'first'], ['capability', key], ['refreshSeconds', 0]]);
  let calls = 0;
  const late = Promise.withResolvers();
  const { Monitor, ui, cards, tick } = app(saved, () => { calls++; return data; }, {
    queryGranted: () => late.promise
  });
  Monitor.show(ctx);
  const pending = Monitor.refresh(ctx);
  await Monitor.forget(ctx, 'file');
  late.resolve(fileData);
  await pending;
  await tick(1800000);
  assert.equal(calls, 0);
  assert.equal(ui.get('source'), 'cli');
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(cards.get('old').count, 0);
  assert.equal(cards.get('old').statusText, '点击刷新查看额度');
});

test('normal placement joins a single query and adds no autonomous Form timer', async () => {
  let calls = 0;
  const result = Promise.withResolvers();
  const ext = app(new Map([['capability', key]]), () => { calls++; return result.promise; });
  assert.equal(ext.form.onAddForm({ parameters: { id: '42' } }).statusText, '点击刷新查看额度');
  assert.equal(calls, 1);
  ext.form.onUpdateForm('other');
  assert.equal(calls, 1);
  result.resolve(data);
  await flush();
  assert.equal(ext.cards.get('42').leftA, 87);
  assert.deepEqual(ext.cards.get('other'), ext.cards.get('42'));
  assert.equal(ext.timers.size, 0);
  assert.equal(ext.ui.size, 0);
});

test('manual revoke clears cards even when an in-flight query observes the recovery record first', async () => {
  const saved = new Map([['uri', uri], ['id', 'first'], ['refreshSeconds', 0]]);
  const permission = Promise.withResolvers(), late = Promise.withResolvers();
  let calls = 0;
  const { Monitor, cards, ui, message } = app(saved, null, {
    queryGranted: async () => ++calls === 1 ? fileData : late.promise,
    revoke: async () => { saved.delete('id'); await permission.promise; }
  });
  Monitor.show(ctx);
  await Monitor.refresh(ctx);
  assert.equal(cards.get('old').count, 1);
  const pending = Monitor.refresh(ctx);
  const revoke = Monitor.forget(ctx, 'file');
  late.resolve(fileData);
  await pending;
  permission.reject(Error('revoke failed'));
  await assert.rejects(revoke, /cannot forget connection/);
  assert.equal(ui.get('reading').status, 'grant');
  assert.equal(cards.get('old').statusText, message('grant'));
  assert.equal(cards.get('old').count, 0);
});

// Each simulated process owns its own cached XML snapshot. Only flush writes
// through to the shared disk, and a cache eviction must precede the next read.
function cliXml(disk) {
  let cached;
  return {
    StorageType: { GSKV: 1 }, isStorageTypeSupported: () => true,
    removePreferencesFromCacheSync: (_, name) => {
      assert.equal(name, 'local_service');
      cached = undefined;
    },
    getPreferencesSync: (_, { name, storageType }) => {
      if (name === 'quotaRefresh') return { getSync: (_, fallback) => fallback };
      assert.equal(name, 'local_service');
      assert.equal(storageType, undefined);
      const snapshot = cached ??= new Map(disk);
      return {
        getSync: (k, fallback) => snapshot.get(k) ?? fallback,
        putSync: (k, v) => snapshot.set(k, v),
        deleteSync: k => snapshot.delete(k),
        flush: async () => {
          disk.clear();
          for (const [k, v] of snapshot) disk.set(k, v);
        }
      };
    }
  };
}

test('CLI Form click reloads independent XML cache after forget and after creating a new capability', async () => {
  const disk = new Map([['capability', key]]);
  const main = app(disk, () => data, { preferences: cliXml(disk) });
  const calls = [];
  const ext = app(disk, token => { calls.push(token); return data; }, { preferences: cliXml(disk) });
  main.Monitor.show(ctx);
  await ext.Monitor.refresh(ctx, 'old');
  assert.equal(ext.cards.get('old').count, 1);
  await main.Monitor.forget(ctx, 'cli');
  ext.form.onFormEvent('old', 'refresh');
  await flush();
  assert.deepEqual(calls, [key]);
  assert.equal(ext.cards.get('old').statusText, '连接 Codex');
  await main.Monitor.command(ctx, false);
  ext.form.onFormEvent('old', 'refresh');
  await flush();
  assert.deepEqual(calls, [key, 'a'.repeat(64)]);
});

test('CLI Form rejects a late query or publication after another XML cache forgets the CLI', async () => {
  for (const stage of ['query', 'discovery']) {
    const disk = new Map([['capability', key]]);
    const main = app(disk, () => data, { preferences: cliXml(disk) });
    const gate = Promise.withResolvers();
    const writes = [];
    const ext = app(disk, async () => {
      if (stage === 'query') await gate.promise;
      return data;
    }, {
      preferences: cliXml(disk),
      formProvider: {
        getPublishedRunningFormInfos: async () => {
          if (stage === 'discovery') await gate.promise;
          return [{ formId: 'old' }];
        },
        updateForm: async (id, fields) => { writes.push(id); main.cards.set(id, fields); }
      }
    });
    main.Monitor.show(ctx);
    const pending = ext.Monitor.refresh(ctx, 'old');
    await flush();
    await main.Monitor.forget(ctx, 'cli');
    gate.resolve();
    await pending;
    assert.deepEqual(writes, []);
    assert.equal(main.cards.get('old').count, 0);
  }
});

test('automatic placement cannot overwrite a later manual refresh, even during form discovery', async () => {
  for (const stage of ['query', 'discovery']) {
    const saved = new Map([['uri', uri], ['id', 'first']]);
    const main = app(saved, null);
    const gate = Promise.withResolvers();
    let calls = 0, writes = 0;
    const ext = app(saved, null, {
      queryGranted: async () => {
        calls++;
        if (stage === 'query') await gate.promise;
        return { status: 'network', periods: [] };
      },
      formProvider: {
        getPublishedRunningFormInfos: async () => {
          if (stage === 'discovery') await gate.promise;
          return [{ formId: 'old' }];
        },
        updateForm: async (id, fields) => { writes++; main.cards.set(id, fields); }
      }
    });
    ext.form.onAddForm({ parameters: { id: 'old' } });
    assert.equal(calls, 1);
    await flush();
    await main.Monitor.setRefreshSeconds(ctx, 0);
    await main.Monitor.refresh(ctx);
    assert.equal(main.cards.get('old').count, 1);
    gate.resolve();
    await flush();
    assert.equal(writes, 0);
    assert.equal(main.cards.get('old').count, 1);
  }
});

test('syncConnection aligns copied CLI command without querying and preserves readings for the same identity', async () => {
  const saved = new Map([['refreshSeconds', 0]]);
  let calls = 0;
  const { Monitor, ui, timers } = app(saved, () => { calls++; return data; });
  Monitor.show(ctx);
  await Monitor.command(ctx, false);
  await Monitor.syncConnection(ctx);
  assert.equal(calls, 0);
  assert.equal(ui.get('source'), 'cli');
  assert.equal(ui.get('reading').status, 'manual');
  assert.equal(ui.get('syncing'), false);
  assert.equal(timers.size, 0);
  await Monitor.refresh(ctx);
  await Monitor.command(ctx, true);
  await Monitor.syncConnection(ctx);
  assert.equal(ui.get('reading').time, data.time);
  saved.delete('capability');
  await Monitor.syncConnection(ctx);
  assert.equal(ui.get('reading').status, 'pair');
  assert.equal(calls, 1);
});

test('resident and both windows share one timer and pending query across close, reopen and disable', async () => {
  const saved = new Map([['uri', uri], ['id', 'first'], ['refreshSeconds', 30]]);
  const application = { scope: 'application' };
  const main = { getApplicationContext: () => application };
  const floating = { getApplicationContext: () => application };
  const tray = { getApplicationContext: () => application };
  const contexts = [], writes = [];
  const pending = Promise.withResolvers();
  const { Monitor, tick, timers, cards, form } = app(saved, null, {
    AppStorage: { setOrCreate: (k, v) => writes.push([k, v]) },
    queryGranted: async context => {
      contexts.push(context);
      return contexts.length === 1 ? pending.promise : { ...fileData, periods: [{ used: 21, minutes: 1440, reset: 0 }] };
    }
  });
  Monitor.show(main);
  Monitor.setResident(tray, true);
  Monitor.show(floating);
  Monitor.setResident(tray, true);
  const [timer] = timers.keys();
  Monitor.hide();
  Monitor.setResident(tray, false);
  Monitor.setResident(tray, false);
  assert.deepEqual([...timers.keys()], [timer]);
  Monitor.setResident(tray, true);
  Monitor.hide();
  writes.length = 0;
  form.onUpdateForm('new');
  await tick(60000);
  assert.deepEqual(contexts, [application]);
  pending.resolve(fileData);
  await flush();
  assert.equal(cards.get('old').leftA, 87);
  assert.deepEqual(cards.get('new'), cards.get('old'));
  await tick(30000);
  assert.equal(cards.get('old').leftA, 79);
  assert.deepEqual(contexts, [application, application]);
  assert.deepEqual(writes, []);
  Monitor.show(main);
  assert.equal(new Map(writes).get('reading').periods[0].used, 21);
  assert.deepEqual([...timers.keys()], [timer]);
  Monitor.setResident(tray, false);
  assert.equal(timers.size, 1);
  Monitor.hide();
  assert.equal(timers.size, 0);
  await tick(60000);
  assert.equal(contexts.length, 2);
});

test('tray-only scheduling uses application context, respects manual mode and reschedules from completion', async () => {
  const saved = new Map([['uri', uri], ['id', 'first'], ['refreshSeconds', 0]]);
  const application = {};
  const host = { getApplicationContext: () => application };
  const contexts = [];
  const { Monitor, tick, timers, ui, cards } = app(saved, null, {
    queryGranted: async context => { contexts.push(context); return fileData; }
  });
  Monitor.setResident(host, true);
  Monitor.setResident(host, true);
  await tick(900000);
  assert.equal(contexts.length, 0);
  assert.equal(timers.size, 0);
  await Monitor.refresh(application);
  assert.equal(cards.get('old').leftA, 87);
  await Monitor.setRefreshSeconds(host, 30);
  await tick(20000);
  await Monitor.setRefreshSeconds(host, 900);
  await tick(50000);
  assert.equal(contexts.length, 1);
  await Monitor.setRefreshSeconds(host, 60);
  await flush();
  assert.deepEqual(contexts, [application, application]);
  assert.equal(timers.size, 1);
  await Monitor.setRefreshSeconds(host, 0);
  assert.equal(timers.size, 0);
  await tick(900000);
  assert.equal(contexts.length, 2);
  await Monitor.setRefreshSeconds(host, 30);
  await flush();
  Monitor.setResident(host, false);
  Monitor.setResident(host, true);
  Monitor.setResident(host, true);
  assert.equal(timers.size, 1);
  assert.equal(contexts.length, 3);
  await tick(30000);
  assert.equal(contexts.length, 4);
  const [queued] = timers.keys();
  const destroyed = { getApplicationContext: () => assert.fail('destroyed host') };
  Monitor.setResident(destroyed, false);
  Monitor.setResident(destroyed, false);
  assert.equal(timers.size, 0);
  await tick(900000);
  queued();
  assert.equal(contexts.length, 4);
  assert.equal(ui.size, 0);
});

test('resident CLI offline retry follows the selected interval unless a window is visible', async () => {
  let calls = 0;
  const { Monitor, tick, timers, ui } = app(new Map([['capability', key], ['refreshSeconds', 300]]), () => {
    calls++;
    return { status: calls === 1 ? 'offline' : 'timeout', periods: [] };
  });
  Monitor.setResident(ctx, true);
  await flush();
  await tick(5000);
  await tick(290000);
  assert.equal(calls, 1);
  assert.equal(ui.size, 0);
  await tick(5000);
  assert.equal(calls, 2);
  Monitor.show(ctx);
  await tick(5000);
  assert.equal(calls, 3);
  Monitor.hide();
  await tick(5000);
  assert.equal(calls, 3);
  Monitor.setResident(ctx, false);
  assert.equal(timers.size, 0);
});

test('resident restarts preserve file backoff and a revoked generation cannot publish late data', async () => {
  const saved = new Map([['uri', uri], ['id', 'first'], ['refreshSeconds', 30]]);
  const late = Promise.withResolvers();
  let calls = 0;
  const { Monitor, tick, cards, ui } = app(saved, null, {
    queryGranted: async () => ++calls === 1 ? { status: 'limited', periods: [] } : late.promise
  });
  Monitor.setResident(ctx, true);
  await flush();
  const previous = cards.get('old');
  await tick(295000);
  Monitor.setResident(ctx, false);
  Monitor.setResident(ctx, true);
  assert.equal(calls, 1);
  await tick(5000);
  assert.equal(calls, 2);
  saved.delete('id');
  saved.delete('uri');
  late.resolve(fileData);
  await flush();
  assert.equal(cards.get('old'), previous);
  assert.equal(ui.size, 0);
  Monitor.setResident(ctx, false);
});
