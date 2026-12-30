import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { inflateSync } from 'node:zlib';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate as flush } from 'node:timers/promises';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const app = 'AppScope/resources/base';
const entry = 'entry/src/main/resources/base';
const strings = new Map([app, entry].flatMap(root =>
  JSON.parse(read(`${root}/element/string.json`)).string.map(({ name, value }) => [`app.string.${name}`, value])));
const source = read('entry/src/main/ets/model/TrayIcon.ets');
const code = stripTypeScriptTypes(source.replace(/^import .*;$/gm, '')).replace(/^export /gm, '');
const load = Function('statusBarManager', 'image', 'canIUse', '$r', code + '\nreturn { addTrayIcon, removeTrayIcon };');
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
  const ctx = { resourceManager: {
    getStringSync(id) {
      fail(id);
      assert.ok(strings.has(id));
      return strings.get(id);
    },
    async getRawFileContent(name) {
      files.push(name);
      fail(`read ${name}`);
      return Buffer.from('!' + name + '!').subarray(1, -1);
    }
  } };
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
  }, id => ({ id }));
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
  assert.equal(item.hoverTips, '订阅用量助手');
  assert.equal(item.quickOperation.title, item.hoverTips);
  assert.equal(item.quickOperation.abilityName, '');
  assert.ok(item.quickOperation.height > 0);
  for (const color of ['white', 'black']) {
    const map = item.icons[color];
    assert.equal(map.name, `tray_${color}.svg`);
    assert.deepEqual(map.options, { desiredSize: { width: 24, height: 24 }, desiredPixelFormat: 3 });
    assert.equal(map.releases, 0);
  }
  const menu = item.statusBarGroupMenu.flat();
  assert.deepEqual(menu.map(x => x.title), ['打开主窗口', '刷新额度']);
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
  'app.string.app_name', 'app.string.open_main_window',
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

test('launcher uses matching full-size RGB and RGBA PNG layers in both scopes', () => {
  const asset = (root, name) => readFileSync(new URL(`../${root}/media/${name}.png`, import.meta.url));
  for (const root of [app, entry]) {
    assert.deepEqual(JSON.parse(read(`${root}/media/layered_image.json`))['layered-image'],
      { background: '$media:background', foreground: '$media:foreground' });
  }
  for (const [name, type, channels] of [['background', 2, 3], ['foreground', 6, 4]]) {
    const png = asset(app, name);
    assert.ok(png.equals(asset(entry, name)), `${name} differs between scopes`);
    assert.equal(png.toString('hex', 0, 8), '89504e470d0a1a0a');
    assert.equal(png.toString('ascii', 12, 16), 'IHDR');
    assert.equal(png.readUInt32BE(16), 1024);
    assert.equal(png.readUInt32BE(20), 1024);
    assert.deepEqual([...png.subarray(24, 29)], [8, type, 0, 0, 0]);
    const data = [];
    for (let pos = 8; pos < png.length;) {
      const end = pos + 8 + png.readUInt32BE(pos);
      const chunk = png.toString('ascii', pos + 4, pos + 8);
      assert.notEqual(chunk, 'tRNS');
      if (chunk === 'IDAT') data.push(png.subarray(pos + 8, end));
      pos = end + 4;
    }
    // Each non-interlaced row has one filter byte before its pixel data.
    assert.equal(inflateSync(Buffer.concat(data)).length, 1024 * (1 + 1024 * channels));
  }
});

test('editable Q, rounded mark and monochrome tray use self-contained vector paths', () => {
  const field = read(`${app}/media/field.svg`);
  const dial = read(`${app}/media/dial.svg`);
  const mark = read(`${entry}/media/mark.svg`);
  assert.equal(read(`${entry}/media/field.svg`), field);
  assert.equal(read(`${entry}/media/dial.svg`), dial);
  for (const svg of [field, dial, mark]) {
    assert.match(svg, /width="1024" height="1024" viewBox="0 0 1024 1024"/);
  }
  assert.doesNotMatch(field, /\br[xy]=/);
  assert.match(mark, /<rect [^>]*rx="240"/);
  const tray = color => read(`entry/src/main/resources/rawfile/tray_${color}.svg`);
  const white = tray('white');
  assert.equal(tray('black'), white.replaceAll('#FFFFFF', '#000000'));
  assert.match(white, /width="24" height="24" viewBox="0 0 24 24"/);
  assert.equal(white.match(/fill="#FFFFFF"/g)?.length, 2);
  for (const svg of [field, dial, mark, white]) {
    assert.doesNotMatch(svg, /<(?:text|image|filter|mask|use|script|style)\b|href\s*=|url\((?!#)/i);
  }
  const paths = svg => svg.match(/<path [^>]+>/g);
  assert.deepEqual(paths(mark), paths(dial));
  for (const svg of [dial, white]) {
    assert.doesNotMatch(svg, /<(?:rect|circle)\b/);
    const shapes = paths(svg);
    assert.equal(shapes.length, 2);
    assert.match(shapes[0], /A[^>]+A[^>]+Z/);
    assert.match(shapes[1], /M[^>]+L[^>]+L[^>]+L[^>]+Z/);
  }
});
