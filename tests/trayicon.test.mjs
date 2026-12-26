import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate as flush } from 'node:timers/promises';

const source = readFileSync(new URL('../entry/src/main/ets/model/TrayIcon.ets', import.meta.url), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .*;$/gm, '')).replace(/^export /gm, '');
const load = Function('statusBarManager', 'image', 'canIUse', code + '\nreturn { addTrayIcon, removeTrayIcon };');
const failure = new Error('private SDK details');
const addError = { message: '添加状态栏图标失败' };
const noop = () => {};

function mock(fault = '') {
  const listeners = new Map(), resources = [], adds = [], removes = [], checks = [], files = [];
  function fail(stage) {
    if (fault === stage) throw failure;
  }
  function resource(fields) {
    const value = { ...fields, releases: 0, async release() { this.releases++; fail('release'); } };
    resources.push(value);
    return value;
  }
  const image = {
    PixelMapFormat: { RGBA_8888: 3 },
    createImageSource(buffer) {
      const name = Buffer.from(buffer).toString();
      return resource({ async createPixelMap(options) {
        fail(name);
        return resource({ name, options });
      } });
    }
  };
  const ctx = { resourceManager: { async getRawFileContent(name) {
    files.push(name);
    fail(`read ${name}`);
    return Buffer.from('!' + name + '!').subarray(1, -1);
  } } };
  const manager = {
    async isStatusBarCapabilitySupported(context) {
      checks.push(context);
      fail('probe');
      return fault !== 'unsupported';
    },
    on(event, fn) {
      listeners.set(fn, event);
      fail(event);
    },
    off(event, fn) {
      if (listeners.get(fn) === event) listeners.delete(fn);
      fail('off');
    },
    addToStatusBar(context, item, done) {
      adds.push({ context, item, done });
      fail('add');
      if (fault === 'callback') done(failure);
    },
    removeFromStatusBar(context, done) { removes.push({ context, done }); }
  };
  const api = load(manager, image, cap => {
    checks.push(cap);
    return fault !== 'syscap';
  });
  function emit(event, data) {
    for (const [fn, type] of listeners) if (type === event) fn({ data });
  }
  function clean() {
    assert.equal(listeners.size, 0);
    for (const resource of resources) assert.equal(resource.releases, 1);
  }
  return { ...api, ctx, checks, files, listeners, adds, removes, emit, clean };
}

test('API 26 menu, transparent decode and clicks outlive the installing ability', async () => {
  const m = mock(), actions = [];
  let ready = false;
  const added = m.addTrayIcon(m.ctx, () => actions.push('open'), () => actions.push('refresh'))
    .then(() => { ready = true; });
  await flush();
  assert.equal(ready, false);
  assert.deepEqual(m.checks, ['SystemCapability.PCService.StatusBarManager', m.ctx]);
  assert.deepEqual(m.files, ['tray_white.svg', 'tray_black.svg']);
  const { context, item, done } = m.adds[0];
  assert.equal(context, m.ctx);
  assert.equal(item.hoverTips, 'QuotaLens');
  assert.equal(item.quickOperation.abilityName, '');
  assert.ok(item.quickOperation.height > 0);
  for (const color of ['white', 'black']) {
    const map = item.icons[color];
    assert.equal(map.name, `tray_${color}.svg`);
    assert.deepEqual(map.options, { desiredSize: { width: 24, height: 24 }, desiredPixelFormat: 3 });
    assert.equal(map.releases, 0);
  }
  const menu = item.statusBarGroupMenu.flat();
  assert.deepEqual(menu.map(x => x.title), ['打开余量', '刷新额度']);
  assert.notEqual(menu[0].menuCode, menu[1].menuCode);
  for (const entry of menu) {
    assert.ok(entry.menuCode);
    assert.deepEqual(entry.menuAction, { abilityName: '', notifyOnly: true });
  }
  done();
  await added;
  delete m.ctx.resourceManager;
  m.emit('statusBarIconClick', { iconClickType: 'rightClick' });
  m.emit('rightMenuClick', { menuCode: 'other' });
  m.emit('rightMenuClick');
  m.emit('statusBarIconClick', { iconClickType: 'leftClick' });
  for (const entry of menu) m.emit('rightMenuClick', { menuCode: entry.menuCode });
  assert.deepEqual(actions, ['open', 'open', 'refresh']);
  const other = {};
  const removed = m.removeTrayIcon(other);
  await flush();
  assert.equal(m.removes[0].context, other);
  assert.equal(m.listeners.size, 2);
  m.removes[0].done();
  await removed;
  m.clean();
});

test('serialize rebinding, failed removal and foreground retry without stale listeners', async () => {
  const m = mock('off'), calls = [];
  const first = m.addTrayIcon(m.ctx, () => calls.push('old'), noop);
  const second = m.addTrayIcon({}, () => calls.push('new'), noop);
  const remove = m.removeTrayIcon({});
  await flush();
  assert.equal(m.removes.length, 0);
  m.adds[0].done();
  await Promise.all([first, second]);
  await flush();
  assert.equal(m.adds.length, 1);
  assert.equal(m.listeners.size, 2);
  const stale = [...m.listeners.keys()];
  m.removes[0].done(failure);
  await assert.rejects(remove, { message: '移除状态栏图标失败' });
  m.emit('statusBarIconClick', { iconClickType: 'leftClick' });
  const retry = m.removeTrayIcon({});
  await flush();
  m.removes[1].done();
  await retry;
  await m.removeTrayIcon({});
  assert.equal(m.removes.length, 2);
  for (const fn of stale) fn({ data: { iconClickType: 'leftClick' } });
  assert.deepEqual(calls, ['new']);
  m.clean();
});

test('add after failed removal redirects both existing listeners to the replacement host', async () => {
  const m = mock(), calls = [];
  const added = m.addTrayIcon(m.ctx, () => calls.push('old open'), () => calls.push('old refresh'));
  await flush();
  const { item, done } = m.adds[0];
  done();
  await added;
  const listeners = [...m.listeners.keys()];
  const removal = m.removeTrayIcon(m.ctx);
  await flush();
  m.removes[0].done(failure);
  await assert.rejects(removal, { message: '移除状态栏图标失败' });

  delete m.ctx.resourceManager;
  const replacement = {};
  await m.addTrayIcon(replacement, () => calls.push('new open'), () => calls.push('new refresh'));
  assert.equal(m.adds.length, 1);
  assert.deepEqual([...m.listeners.keys()], listeners);
  m.emit('statusBarIconClick', { iconClickType: 'leftClick' });
  for (const entry of item.statusBarGroupMenu.flat()) m.emit('rightMenuClick', { menuCode: entry.menuCode });
  assert.deepEqual(calls, ['new open', 'new open', 'new refresh']);

  const retry = m.removeTrayIcon(replacement);
  await flush();
  assert.equal(m.removes[1].context, replacement);
  m.removes[1].done();
  await retry;
  m.clean();
});

for (const stage of ['syscap', 'unsupported', 'probe', 'read tray_white.svg', 'read tray_black.svg',
  'tray_white.svg', 'tray_black.svg',
  'statusBarIconClick', 'rightMenuClick', 'add', 'callback']) {
  test(`fixed error and complete cleanup on ${stage} failure`, async () => {
    const m = mock(stage);
    await assert.rejects(m.addTrayIcon(m.ctx, noop, noop), addError);
    if (stage === 'syscap') assert.equal(m.checks.length, 1);
    if (['syscap', 'unsupported', 'probe'].includes(stage)) assert.deepEqual(m.files, []);
    if (stage !== 'add' && stage !== 'callback') assert.equal(m.adds.length, 0);
    m.clean();
  });
}

test('release exceptions do not mask add failure or skip another resource', async () => {
  const m = mock('release');
  const add = m.addTrayIcon(m.ctx, noop, noop);
  await flush();
  m.adds[0].done(failure);
  await assert.rejects(add, addError);
  m.clean();
});
