import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate as flush } from 'node:timers/promises';

const source = ['model/Tray', 'entryability/TrayAbility', 'entryability/EntryAbility'].map(name => readFileSync(
  new URL(`../entry/src/main/ets/${name}.ets`, import.meta.url), 'utf8'
).replace(/^import .*;$/gm, '')).join('\n');
const code = stripTypeScriptTypes(source).replace(/^export (default )?/gm, '');
const failure = () => { throw new Error('sensitive OS details'); };

function app(saved = false) {
  const ui = {}, icons = [], launches = [], hosts = [], calls = [], residents = [], tasks = [], removals = [];
  const listeners = new Set();
  const emit = event => { for (const fn of [...listeners]) fn(event); };
  const state = { taskId: 17, saved, cache: saved, writes: [], timer: undefined };
  const store = {
    getSync(_, fallback) {
      if (state.failGet) failure();
      return state.cache ?? fallback;
    },
    putSync(_, value) {
      if (state.failRollback && value === state.saved) failure();
      state.cache = value;
    },
    flushSync() {
      if (state.failSave) failure();
      state.writes.push(state.saved = state.cache);
    }
  };
  const env = {
    UIAbility: class {}, hilog: { info() {} },
    AppStorage: { setOrCreate: (key, value) => { ui[key] = value; } },
    preferences: { getPreferencesSync() { if (state.failRead) failure(); return store; } },
    contextConstant: { ProcessMode: { ATTACH_TO_STATUS_BAR_ITEM: 3 }, StartupVisibility: { STARTUP_HIDE: 0 } },
    wantAgent: { OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 2 },
      getWantAgent: async info => info.wants[0] },
    backgroundTaskManager: {
      ContinuousTaskCancelReason: { USER_CANCEL: 1, SYSTEM_CANCEL: 2, USER_CANCEL_REMOVE_NOTIFICATION: 3 },
      ContinuousTaskDetailedCancelReason: { USER_CANCEL_REMOVE_NOTIFICATION: 3 },
      on(type, fn) { if (type === 'continuousTaskCancel') listeners.add(fn); },
      off(type, fn) { if (type === 'continuousTaskCancel') listeners.delete(fn); },
      async startBackgroundRunning(ctx, mode, agent) {
        tasks.push(['start', ctx, mode, agent]);
        await state.task?.();
        return { continuousTaskId: state.taskId, notificationId: 71 };
      },
      async stopBackgroundRunning(ctx, id) {
        tasks.push(['stop', ctx, id]);
        state.listenersAtStop = listeners.size;
        emit({ id, reason: 1 });
      }
    },
    Monitor: {
      setResident: (ctx, value) => residents.push([ctx, value]),
      refresh: async ctx => calls.push(['refresh', ctx])
    },
    addTrayIcon: async (ctx, open, refresh) => { icons.push({ open, refresh }); await state.add?.(); },
    removeTrayIcon: async ctx => { removals.push(ctx); if (state.failRemove) failure(); },
    setTimeout: fn => { state.timer = fn; return 42; }, clearTimeout: () => { state.timer = undefined; }
  };
  const { Tray, EntryAbility, TrayAbility, save } = Function(...Object.keys(env),
    code + '\nreturn { Tray, EntryAbility, TrayAbility, save };')(...Object.values(env));
  const abilityInfo = { bundleName: 'test.app' };
  function bind(want, method = 'onCreate') {
    const host = new TrayAbility();
    hosts.push(host);
    host.context = {
      abilityInfo, terminated: 0,
      startAbility: async target => calls.push(['open', host.context, target]),
      async terminateSelf() { this.terminated++; host.onDestroy(); }
    };
    host[method](want);
    return host;
  }
  function foreground() {
    const main = new EntryAbility();
    main.context = {
      abilityInfo,
      async startAbility(want, options) {
        if (want.abilityName === 'EntryAbility') return calls.push(['open', main.context, want]);
        launches.push({ want, options, icons: icons.length });
        if (state.launch) return state.launch(want);
        bind(want);
      },
      async terminateSelf() { calls.push('wrong target'); }
    };
    main.onForeground();
    return main;
  }
  return { Tray, save, state, listeners, emit, foreground, bind, ui, icons, launches, hosts, calls, residents, tasks, removals };
}

test('off by default; one hidden host survives Entry destruction and re-opening', async () => {
  const a = app();
  const main = a.foreground();
  assert.deepEqual(a.ui, { trayEnabled: false, trayError: '', trayBusy: false });
  const enable = () => a.Tray.setEnabled(main.context, true);
  await Promise.all([enable(), enable()]);
  assert.equal(a.launches.length, 1);
  const [{ want, options, icons }] = a.launches;
  assert.deepEqual(options, { processMode: 3, startupVisibility: 0 });
  assert.equal(icons, 1);
  assert.equal(want.abilityName, 'TrayAbility');
  assert.equal(want.bundleName, 'test.app');
  const host = a.hosts[0].context;
  main.onBackground();
  main.onDestroy();
  a.icons[0].open(); a.icons[0].refresh();
  const entry = { bundleName: 'test.app', abilityName: 'EntryAbility' };
  assert.deepEqual(a.calls, [['open', host, entry], ['refresh', host]]);
  const next = a.foreground();
  assert.equal(a.icons.length, 1);
  assert.deepEqual(a.residents, [[host, true]]);
  assert.deepEqual(a.tasks, [['start', host, ['taskKeeping'], entry]]);
  assert.equal(a.ui.trayEnabled, true);
  await a.Tray.setEnabled(next.context, false);
  assert.deepEqual(a.state.writes, [true, false]);
  assert.deepEqual(a.tasks[1], ['stop', host, 17]);
  assert.deepEqual(a.residents[1], [host, false]);
  assert.equal(a.state.listenersAtStop, 0);
  assert.equal(host.terminated, 1);
  assert.deepEqual(a.removals, [next.context]);
  a.icons[0].open(); a.icons[0].refresh();
  assert.equal(a.calls.length, 2);
  assert.deepEqual(a.ui, { trayEnabled: false, trayError: '', trayBusy: false });
});

test('restore waits for onNewWant, unexpected destruction releases without changing preference', async () => {
  const a = app(true);
  a.state.launch = () => {};
  a.foreground(); a.foreground();
  await flush();
  assert.equal(a.ui.trayBusy, true);
  assert.equal(a.ui.trayEnabled, false);
  const host = a.bind(a.launches[0].want, 'onNewWant');
  await flush();
  assert.equal(a.ui.trayEnabled, true);
  assert.equal(a.state.timer, undefined);
  host.onDestroy();
  a.icons[0].open();
  await flush();
  assert.deepEqual(a.residents, [[host.context, true], [host.context, false]]);
  assert.deepEqual(a.tasks[1], ['stop', host.context, 17]);
  assert.deepEqual(a.calls, []);
  assert.equal(host.context.terminated, 0);
  assert.equal(a.removals.length, 1);
  assert.equal(a.state.saved, true);
  assert.equal(a.ui.trayEnabled, false);
  assert.equal(a.ui.trayBusy, false);
});

test('disable interrupts unresolved start; stale creation and events cannot hijack a new singleton', async () => {
  const a = app();
  const ctx = a.foreground().context;
  a.state.launch = () => new Promise(() => {});
  const first = a.Tray.setEnabled(ctx, true);
  await flush();
  const stale = a.launches[0].want;
  a.state.launch = undefined;
  await Promise.all([first, a.Tray.setEnabled(ctx, false), a.Tray.setEnabled(ctx, true)]);
  const current = a.hosts[0];
  current.onNewWant(stale);
  const late = a.bind(stale);
  assert.equal(late.context.terminated, 1);
  assert.equal(current.context.terminated, 0);
  a.icons[0].refresh(); a.icons[1].refresh();
  assert.deepEqual(a.calls, [['refresh', current.context]]);
  assert.deepEqual(a.state.writes, [true]);
  assert.equal(a.removals.length, 1);
  assert.equal(a.ui.trayBusy, false);
});

test('late icon and late task completions are released after disable', async () => {
  const a = app();
  const ctx = a.foreground().context;
  let done;
  a.state.add = () => new Promise(resolve => { done = resolve; });
  const start = a.Tray.setEnabled(ctx, true);
  await flush();
  const stop = a.Tray.setEnabled(ctx, false);
  done();
  await Promise.all([start, stop]);
  assert.equal(a.launches.length, 0);
  assert.equal(a.removals.length, 1);
  a.state.add = undefined;
  a.state.task = () => new Promise(resolve => { done = resolve; });
  await a.Tray.setEnabled(ctx, true);
  await a.Tray.setEnabled(ctx, false);
  done();
  await flush();
  assert.deepEqual(a.tasks[1], ['stop', a.hosts[0].context, 17]);
});

for (const step of ['add', 'launch', 'timeout', 'save']) {
  test(`${step} failure rolls back without persisting success or exposing OS errors`, async () => {
    const a = app();
    const ctx = a.foreground().context;
    if (step === 'save') a.state.failSave = true;
    else if (step === 'timeout') a.state.launch = () => {};
    else a.state[step] = failure;
    const pending = a.Tray.setEnabled(ctx, true);
    await flush();
    a.state.timer?.();
    await pending;
    assert.equal(a.ui.trayBusy, false);
    assert.equal(a.ui.trayEnabled, false);
    assert.match(a.ui.trayError, /[\u4e00-\u9fff]/);
    assert.doesNotMatch(a.ui.trayError, /sensitive/);
    assert.equal(a.state.cache, false);
    assert.deepEqual(a.state.writes, []);
    assert.equal(a.removals.length, 1);
    if (step === 'save') assert.equal(a.hosts[0].context.terminated, 1);
    if (step === 'timeout') assert.equal(a.bind(a.launches[0].want).context.terminated, 1);
  });
}

test('read failure defaults off; task denial degrades gracefully; foreground retries task and removal', async () => {
  const a = app(true);
  a.state.failRead = true;
  const ctx = a.foreground().context;
  assert.equal(a.ui.trayEnabled, false);
  assert.match(a.ui.trayError, /读取/);
  a.state.failRead = false;
  a.state.task = failure;
  a.foreground();
  await flush();
  assert.equal(a.ui.trayEnabled, true);
  assert.match(a.ui.trayError, /后台/);
  assert.equal(a.listeners.size, 0);
  a.state.task = undefined;
  a.foreground();
  await flush();
  assert.equal(a.tasks.length, 2);
  assert.equal(a.ui.trayError, '');
  a.state.failRemove = true;
  await a.Tray.setEnabled(ctx, false);
  assert.match(a.ui.trayError, /移除/);
  assert.equal(a.state.saved, false);
  a.state.failRemove = false;
  a.foreground();
  await flush();
  assert.equal(a.state.saved, false);
  assert.equal(a.removals.length, 2);
  assert.equal(a.icons.length, 1);
});

test('hidden host has the same required startup resources as EntryAbility', () => {
  const { module } = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8'));
  const entry = module.abilities.find(a => a.name === 'EntryAbility');
  const host = module.abilities.find(a => a.name === 'TrayAbility');
  for (const field of ['startWindowIcon', 'startWindowBackground']) {
    assert.ok(host[field]);
    assert.equal(host[field], entry[field]);
  }
  assert.equal(host.exported, false);
  assert.equal(host.launchType, 'singleton');
  assert.deepEqual(host.backgroundModes, ['taskKeeping']);
});

test('failed removal persists off, releases polling and lets the foreground window clean up the icon', async () => {
  const a = app(true);
  const main = a.foreground();
  await flush();
  a.state.failRemove = true;
  await a.Tray.setEnabled(main.context, false);
  assert.equal(a.ui.trayEnabled, false);
  assert.deepEqual(a.state.writes, [false]);
  const cold = app(a.state.saved);
  cold.foreground();
  await flush();
  assert.equal(cold.icons.length, 0);
  assert.deepEqual(a.residents.map(r => r[1]), [true, false]);
  assert.equal(a.hosts[0].context.terminated, 0);
  assert.equal(a.listeners.size, 0);
  a.icons[0].refresh();
  await flush();
  assert.deepEqual(a.calls, []);
  assert.match(a.ui.trayError, /移除/);
  a.state.failRemove = false;
  a.icons[0].open();
  await flush();
  assert.deepEqual(a.calls, [['open', main.context, { bundleName: 'test.app', abilityName: 'EntryAbility' }]]);
  assert.equal(a.removals.length, 3);
  assert.equal(a.hosts[0].context.terminated, 1);
  assert.equal(a.ui.trayError, '');
  a.icons[0].open();
  assert.equal(a.calls.length, 1);
});

test('system cancellation pauses polling; only foreground retries, stale callbacks and unrelated IDs ignored', async () => {
  const a = app(true);
  const main = a.foreground();
  await flush();
  const [old] = a.listeners;
  a.emit({ id: 71, reason: 1 }); // notificationId is not continuousTaskId
  assert.equal(a.listeners.size, 1);
  main.onBackground();
  a.emit({ id: 17, reason: 2 });
  await flush();
  assert.equal(a.listeners.size, 0);
  assert.deepEqual(a.residents.map(r => r[1]), [true, false]);
  assert.equal(a.tasks.length, 1);
  assert.equal(a.state.saved, true);
  assert.equal(a.ui.trayEnabled, true);
  assert.match(a.ui.trayError, /系统.*前台/);
  a.state.taskId = 18;
  main.onForeground(); main.onForeground();
  await flush();
  assert.equal(a.tasks.length, 2);
  assert.equal(a.listeners.size, 1);
  assert.equal(a.ui.trayError, '');
  assert.deepEqual(a.residents.map(r => r[1]), [true, false, true]);
  old({ id: 18, reason: 1 });
  a.emit({ id: 17, reason: 1 });
  await flush();
  assert.equal(a.ui.trayEnabled, true);
  await a.Tray.setEnabled(main.context, false);
  assert.deepEqual(a.tasks[2], ['stop', a.hosts[0].context, 18]);
  assert.equal(a.listeners.size, 0);
  assert.equal(a.state.listenersAtStop, 0);
});

for (const event of [{ reason: 1 }, { reason: 2, detailedReason: 3 }]) {
  test(`user dismissal persists off without restarting (${JSON.stringify(event)})`, async () => {
    const a = app(true);
    const main = a.foreground();
    await flush();
    main.onDestroy();
    a.state.failRemove = true;
    a.emit({ id: 17, ...event });
    await flush();
    assert.equal(a.state.saved, false);
    assert.equal(a.ui.trayEnabled, false);
    assert.equal(a.listeners.size, 0);
    const host = a.hosts[0].context;
    assert.equal(host.terminated, 0);
    assert.deepEqual(a.residents.map(r => r[1]), [true, false]);
    a.icons[0].refresh();
    assert.deepEqual(a.calls, []);
    a.icons[0].open();
    await flush();
    assert.deepEqual(a.calls, [['open', host, { bundleName: 'test.app', abilityName: 'EntryAbility' }]]);
    assert.equal(a.removals.length, 1);
    assert.equal(host.terminated, 0);
    a.state.failRemove = false;
    const reopened = a.foreground();
    await flush();
    assert.deepEqual(a.removals, [host, reopened.context]);
    assert.equal(host.terminated, 1);
    assert.equal(a.tasks.length, 1);
    assert.equal(a.icons.length, 1);
    assert.equal(a.listeners.size, 0);
    assert.deepEqual(a.residents.map(r => r[1]), [true, false]);
    assert.deepEqual(a.state.writes, [false]);
    assert.equal(a.ui.trayEnabled, false);
    a.icons[0].open();
    assert.equal(a.calls.length, 1);
  });
}

test('cancellation before task ID resolves is matched after start, including ID zero', async () => {
  const a = app(true);
  a.state.taskId = 0;
  a.state.task = () => {
    a.emit({ id: 71, reason: 2 });
    a.emit({ id: 0, reason: 1 });
  };
  a.foreground();
  await flush();
  assert.equal(a.state.saved, false);
  assert.equal(a.ui.trayEnabled, false);
  assert.equal(a.listeners.size, 0);
  assert.equal(a.tasks.length, 1);
});

test('missing task ID does not bind cancellation to an arbitrary task', async () => {
  const a = app(true);
  a.state.taskId = undefined;
  a.foreground();
  await flush();
  assert.equal(a.listeners.size, 0);
  assert.deepEqual(a.tasks[1], ['stop', a.hosts[0].context, undefined]);
  assert.match(a.ui.trayError, /后台/);
  assert.equal(a.ui.trayEnabled, true);
});

test('disable during a pending restore saves immediately, independent of delayed native cleanup', async () => {
  const a = app(true);
  let done;
  a.state.add = () => new Promise(resolve => { done = resolve; });
  const main = a.foreground();
  await flush();
  const stop = a.Tray.setEnabled(main.context, false);
  assert.equal(a.state.saved, false);
  done();
  await stop;
  assert.equal(a.launches.length, 0);
  assert.equal(a.removals.length, 1);
});

test('failed off write retries independently of icon removal without resuming the host', async () => {
  const a = app(true);
  const main = a.foreground();
  await flush();
  a.state.failSave = true;
  await a.Tray.setEnabled(main.context, false);
  assert.match(a.ui.trayError, /保存/);
  assert.equal(a.state.saved, true);
  assert.equal(a.ui.trayEnabled, false);
  assert.equal(a.listeners.size, 0);
  a.state.failSave = false;
  main.onForeground();
  await flush();
  assert.equal(a.state.saved, false);
  assert.equal(a.removals.length, 1);
  assert.equal(a.launches.length, 1);
});

test('explicit re-enable reclaims the cleanup singleton; a late open cannot terminate it', async () => {
  const a = app(true);
  const main = a.foreground();
  await flush();
  main.onDestroy();
  a.state.failRemove = true;
  a.emit({ id: 17, reason: 1 });
  await flush();
  const host = a.hosts[0];
  let rejectOpen;
  host.context.startAbility = () => new Promise((_, reject) => { rejectOpen = reject; });
  a.icons[0].open();
  const next = a.foreground();
  await flush();
  assert.equal(host.context.terminated, 0);
  assert.equal(a.state.saved, false);
  a.state.launch = want => host.onNewWant(want);
  a.state.taskId = 18;
  await a.Tray.setEnabled(next.context, true);
  rejectOpen(new Error('late'));
  a.icons[0].refresh();
  a.icons[0].open();
  host.onNewWant(a.launches[0].want);
  await flush();
  assert.equal(host.context.terminated, 0);
  assert.equal(a.ui.trayEnabled, true);
  assert.equal(a.ui.trayError, '');
  assert.equal(a.listeners.size, 1);
  assert.deepEqual(a.calls, []);
  a.icons[1].refresh();
  assert.deepEqual(a.calls, [['refresh', host.context]]);
  a.state.failRemove = false;
  await a.Tray.setEnabled(next.context, false);
  assert.equal(host.context.terminated, 1);
});

test('external destruction invalidates cleanup context without terminating any replacement', async () => {
  const a = app(true);
  const main = a.foreground();
  await flush();
  main.onDestroy();
  a.state.failRemove = true;
  a.emit({ id: 17, reason: 1 });
  await flush();
  const old = a.hosts[0];
  old.onDestroy();
  a.icons[0].open();
  assert.deepEqual(a.calls, []);
  a.state.failRemove = false;
  const next = a.foreground();
  await a.Tray.setEnabled(next.context, true);
  old.onDestroy();
  a.icons[0].open();
  assert.equal(old.context.terminated, 0);
  assert.equal(a.hosts[1].context.terminated, 0);
  assert.equal(a.ui.trayEnabled, true);
  assert.equal(a.listeners.size, 1);
});

test('preference open, read and rollback failures are sanitized locally', () => {
  for (const fault of ['failRead', 'failGet', 'failRollback']) {
    const a = app();
    const main = a.foreground();
    a.state[fault] = true;
    a.state.failSave = true;
    assert.throws(() => a.save(main.context, true), { message: 'storage' });
    assert.equal(a.state.saved, false);
  }
});
