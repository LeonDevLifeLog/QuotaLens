import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = readFileSync(new URL('../entry/src/main/ets/model/Grant.ets', import.meta.url), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .*;$/gm, '')).replace(/^export /gm, '');
const uri = 'file://docs/storage/Users/demo/My%20Files/.codex/auth.json';
const other = 'file://docs/other/auth.json';
const fail = () => { throw new Error('private mock details'); };
const ctx = {};

function setup(initialUri = uri) {
  let generation = 0;
  const values = new Map();
  const state = { openUri: initialUri, policyUri: initialUri, text: 'synthetic:A', policy: false, persists: 0, opens: 0, closes: 0, activated: 0, sent: [] };
  const store = {
    getSync: (k, fallback) => values.get(k) ?? fallback,
    putSync: (k, v) => values.set(k, v)
  };
  function check(policies) {
    assert.deepEqual(policies, [{ uri: state.policyUri, operationMode: 1 }]);
  }
  const fileShare = {
    OperationMode: { READ_MODE: 1 },
    persistPermission: async p => {
      check(p);
      state.persists++;
      assert.deepEqual([...values.values()], [state.policyUri]);
      state.policy = true;
    },
    checkPersistentPermission: async p => { check(p); return [state.policy]; },
    activatePermission: async p => { check(p); state.activated++; },
    revokePermission: async p => { check(p); state.policy = false; }
  };
  const fileIo = {
    OpenMode: { READ_ONLY: 0 },
    open: async (path, mode) => {
      state.opens++;
      assert.equal(path, state.openUri);
      assert.equal(mode, 0);
      return { fd: 7 };
    },
    stat: async () => ({ size: state.text.length, isFile: () => true }),
    read: async (fd, bytes) => new TextEncoder().encodeInto(state.text, new Uint8Array(bytes)).written,
    close: async () => { state.closes++; }
  };
  const env = {
    fileIo, fileShare, canIUse: () => true,
    Reading: class { constructor(status) { this.status = status; } },
    validLogin: text => text === 'synthetic:A',
    queryUsage: async text => { state.sent.push(text); return { status: 'ok' }; },
    util: { generateRandomUUID: () => `mock-${++generation}`, TextDecoder: { create: () => ({ decodeToString: b => new TextDecoder().decode(b) }) } },
    preferences: {
      StorageType: { GSKV: 2 }, isStorageTypeSupported: type => type === 2,
      getPreferencesSync: (context, options) => {
        assert.equal(options.storageType, 2);
        assert.equal(options.name, 'quotaGrant');
        return store;
      }
    }
  };
  const launch = () => Function(...Object.keys(env), code + '\nreturn { savedUri, grantId, grant, revoke, queryGranted };')(...Object.values(env));
  return { launch, env, state, values, store, fileShare, fileIo };
}

test('reject non-picker, ambiguous paths and wrong filenames before opening', async () => {
  const { launch, state } = setup();
  const app = launch();
  for (const path of ['', '/auth.json', 'file:///auth.json', 'https://docs/auth.json', 'file://remote/auth.json',
    'file://docs@remote/auth.json', uri + '?networkid=x', uri + '#fragment', uri + '/', uri + '.bak',
    ...['..', '%2e%2e', 'a%2Fb', '%5c', '%00', '%zz', '', '%252f'].map(x => `file://docs/${x}/auth.json`)]) {
    assert.equal(await app.grant(ctx, path), 'file');
    assert.equal((await app.queryGranted(ctx, path, 'mock')).status, 'file');
  }
  assert.equal(state.opens, 0);
});

test('only bounded regular files pass; close even on read or validation failure', async () => {
  const { launch, fileIo, state, values } = setup();
  const app = launch();
  state.text = 'invalid';
  assert.equal(await app.grant(ctx, uri), 'format');
  for (const stat of [{ size: 9, isFile: () => false }, { size: 65537, isFile: () => true },
    { size: 0, isFile: () => true }, { size: 10, isFile: () => true }]) {
    fileIo.stat = async () => stat;
    assert.equal(await app.grant(ctx, uri), 'file');
  }
  fileIo.read = fail;
  assert.equal(await app.grant(ctx, uri), 'file');
  assert.equal(state.opens, state.closes);
  assert.equal(values.size, 0);
  assert.equal(state.policy, false);
});

test('independent card reactivates and rereads; only URI and generation survive, no replacement', async () => {
  const { launch, state, values } = setup();
  const app = launch();
  assert.equal(app.savedUri(ctx), '');
  assert.equal((await app.queryGranted(ctx, uri, '')).status, 'grant');
  const pending = app.grant(ctx, uri);
  assert.equal(await app.grant(ctx, other), 'grant');
  assert.equal(await pending, '');
  const id = app.grantId(ctx);
  assert.ok(id);
  assert.equal(await app.grant(ctx, other), 'replace');
  assert.equal(state.opens, 1);
  assert.deepEqual(state.sent, []);
  const card = launch();
  assert.equal(card.savedUri({}), uri);
  assert.equal(card.grantId({}), id);
  assert.equal((await app.queryGranted(ctx, uri, id)).status, 'ok');
  state.text = 'synthetic:B';
  assert.equal((await card.queryGranted({}, uri, id)).status, 'ok');
  assert.deepEqual(state.sent, ['synthetic:A', 'synthetic:B']);
  assert.equal(values.size, 1);
  assert.deepEqual(JSON.parse(values.get('uri')), { uri, id });
  assert.equal(state.activated, 2);
  assert.equal(state.opens, state.closes);
  await app.revoke(ctx);
  assert.equal(card.savedUri({}), '');
  assert.equal(card.grantId({}), '');
  assert.equal(state.policy, false);
  assert.equal((await card.queryGranted({}, uri, id)).status, 'grant');
  assert.equal(state.opens, 3);
});

test('storage unavailable fails closed, no fallback or policy before durable write', async () => {
  const { launch, store, state, env } = setup();
  const app = launch();
  store.putSync = fail;
  assert.equal(await app.grant(ctx, uri), 'storage');
  assert.equal(state.policy, false);
  store.getSync = fail;
  assert.throws(() => app.savedUri(ctx), { message: 'storage' });
  assert.throws(() => app.grantId(ctx), { message: 'storage' });
  assert.equal((await app.queryGranted(ctx, uri, 'mock')).status, 'storage');
  await assert.rejects(app.revoke(ctx), { message: 'storage' });
  env.preferences.isStorageTypeSupported = fail;
  assert.throws(() => app.savedUri(ctx), { message: 'storage' });
  assert.throws(() => app.grantId(ctx), { message: 'storage' });
  env.preferences.isStorageTypeSupported = () => false;
  assert.equal(app.savedUri(ctx), '');
  assert.equal(app.grantId(ctx), '');
  assert.equal(await app.grant(ctx, uri), 'storage');
});

test('failed persist: clear on confirmed absence, accept confirmed commit, retain recovery on unknown', async () => {
  const { launch, state, fileShare } = setup();
  const app = launch();
  fileShare.persistPermission = fail;
  assert.equal(await app.grant(ctx, uri), 'grant');
  assert.equal(app.savedUri(ctx), '');
  assert.equal(app.grantId(ctx), '');
  fileShare.persistPermission = async () => { state.policy = true; fail(); };
  assert.equal(await app.grant(ctx, uri), '');
  assert.equal(state.policy, true);
  assert.ok(app.grantId(ctx));
  assert.equal((await launch().queryGranted({}, uri, app.grantId(ctx))).status, 'ok');
  await app.revoke(ctx);
  assert.equal(state.policy, false);
  assert.equal(app.savedUri(ctx), '');
  fileShare.checkPersistentPermission = async () => [];
  assert.equal(await app.grant(ctx, uri), 'grant');
  assert.equal(app.savedUri(ctx), uri);
  assert.equal(app.grantId(ctx), '');
  assert.equal((await launch().queryGranted({}, uri, '')).status, 'grant');
  assert.equal(await app.grant(ctx, other), 'replace');
  await assert.rejects(app.revoke(ctx), { message: 'grant' });
  assert.equal(app.savedUri(ctx), uri);
});

test('revoke requires confirmation; failed storage cleanup can be retried', async () => {
  const { launch, fileShare, store, state } = setup();
  const app = launch();
  await app.grant(ctx, uri);
  const revoke = fileShare.revokePermission;
  for (const fn of [fail, async () => {}]) {
    fileShare.revokePermission = fn;
    await assert.rejects(app.revoke(ctx), { message: 'grant' });
    assert.equal(app.savedUri(ctx), uri);
    assert.equal(app.grantId(ctx), '');
  }
  fileShare.revokePermission = revoke;
  const put = store.putSync;
  store.putSync = fail;
  await assert.rejects(app.revoke(ctx), { message: 'storage' });
  assert.equal(state.policy, false);
  assert.equal(app.savedUri(ctx), uri);
  store.putSync = put;
  await app.revoke(ctx);
  assert.equal(app.savedUri(ctx), '');
});

test('activation failure or policy/URI loss during read prevents transmission', async () => {
  for (const mode of ['activate', 'policy', 'uri', 'read']) {
    const { launch, state, fileShare, fileIo, values } = setup();
    const app = launch();
    await app.grant(ctx, uri);
    if (mode === 'activate') fileShare.activatePermission = fail;
    if (mode === 'read') fileIo.read = fail;
    if (mode === 'policy') fileIo.close = async () => { state.policy = false; };
    if (mode === 'uri') fileIo.close = async () => { values.clear(); };
    const result = await launch().queryGranted({}, uri, app.grantId(ctx));
    const exhausted = mode === 'activate' || mode === 'read';
    assert.deepEqual({ ...result }, { status: exhausted ? 'access' : 'grant' });
    assert.equal(state.opens, mode === 'activate' ? 1 : mode === 'read' ? 3 : 2);
    if (mode === 'read') assert.equal(state.closes, state.opens);
    assert.deepEqual(state.sent, []);
  }
});

test('same URI rotates generation and rejects stale or empty queries before activation', async () => {
  const { launch, state } = setup();
  const app = launch(), card = launch();
  assert.equal(await app.grant(ctx, uri), '');
  const first = card.grantId(ctx);
  assert.equal(await app.grant(ctx, uri), '');
  const second = card.grantId(ctx);
  assert.ok(first && second && first !== second);
  for (const id of ['', first]) {
    assert.equal((await card.queryGranted(ctx, uri, id)).status, 'grant');
  }
  assert.equal(state.activated, 0);
  assert.equal(state.opens, 2);
  assert.deepEqual(state.sent, []);
  assert.equal((await card.queryGranted(ctx, uri, second)).status, 'ok');
});

test('reselection while checking permission immediately before send blocks the old request', async () => {
  const { launch, fileShare, state } = setup();
  const app = launch(), card = launch();
  await app.grant(ctx, uri);
  const id = card.grantId(ctx);
  const original = fileShare.checkPersistentPermission;
  let checks = 0;
  fileShare.checkPersistentPermission = async p => {
    if (++checks === 2) {
      fileShare.checkPersistentPermission = original;
      await app.grant(ctx, uri);
    }
    return original(p);
  };
  assert.equal((await card.queryGranted(ctx, uri, id)).status, 'grant');
  assert.ok(card.grantId(ctx) && card.grantId(ctx) !== id);
  assert.deepEqual(state.sent, []);
});

test('delayed card response is discarded after revoke and same-URI regrant', async () => {
  const { launch, env } = setup();
  const app = launch();
  await app.grant(ctx, uri);
  const id = app.grantId(ctx);
  const sent = Promise.withResolvers(), reply = Promise.withResolvers();
  env.queryUsage = () => { sent.resolve(); return reply.promise; };
  const pending = launch().queryGranted({}, uri, id);
  await sent.promise;
  await app.revoke(ctx);
  assert.equal(await app.grant(ctx, uri), '');
  assert.notEqual(app.grantId(ctx), id);
  reply.resolve({ status: 'ok', stale: true });
  assert.deepEqual({ ...await pending }, { status: 'grant' });
});

test('legacy URI and failed rebind after OS policy loss are recovery-only', async () => {
  const { launch, values, state, fileShare } = setup();
  values.set('uri', uri);
  state.policy = true;
  const app = launch(), card = launch();
  assert.equal(app.savedUri(ctx), uri);
  assert.equal(app.grantId(ctx), '');
  assert.equal(await app.grant(ctx, uri), '');
  const id = card.grantId(ctx);
  assert.ok(id);
  state.policy = false;
  fileShare.persistPermission = fail;
  assert.equal(await app.grant(ctx, uri), 'grant');
  assert.equal(card.savedUri(ctx), uri);
  assert.equal(card.grantId(ctx), '');
  state.policy = true; // OS access alone cannot resurrect a retired generation.
  assert.equal((await card.queryGranted(ctx, uri, id)).status, 'grant');
  assert.equal((await card.queryGranted(ctx, uri, '')).status, 'grant');
  assert.deepEqual(state.sent, []);
  assert.equal(await app.grant(ctx, other), 'replace');
  await app.revoke(ctx);
  assert.equal(card.savedUri(ctx), '');
  assert.equal(state.policy, false);
});

test('failed generation write keeps a revocable URI and no valid generation', async () => {
  const { launch, store, state } = setup();
  const app = launch();
  const put = store.putSync;
  store.putSync = (key, value) => value === uri ? put(key, value) : fail();
  assert.equal(await app.grant(ctx, uri), 'storage');
  assert.equal(state.policy, true);
  assert.equal(app.savedUri(ctx), uri);
  assert.equal(app.grantId(ctx), '');
  store.putSync = put;
  await app.revoke(ctx);
  assert.equal(state.policy, false);
  assert.equal(app.savedUri(ctx), '');
});

test('file-open, restarted window and card use app GSKV, never repersist or cache tokens', async () => {
  const { launch, env, state } = setup();
  const appContext = {};
  const context = () => ({ getApplicationContext: () => appContext });
  const get = env.preferences.getPreferencesSync;
  env.preferences.getPreferencesSync = (owner, options) => {
    assert.equal(owner, appContext);
    return get(owner, options);
  };
  assert.equal(await launch().grant(context(), uri), '');
  for (const text of ['synthetic:B', 'synthetic:C']) {
    state.text = text;
    const restarted = launch(), window = context();
    const result = await restarted.queryGranted(window, restarted.savedUri(window), restarted.grantId(window));
    assert.equal(result.status, 'ok');
  }
  assert.equal(state.persists, 1);
  assert.equal(state.activated, 2);
  assert.deepEqual(state.sent, ['synthetic:B', 'synthetic:C']);
});

test('explicit renewal validates first, rotates atomically without a raw write or second persist', async () => {
  const { launch, env, store, fileShare, state } = setup();
  const app = launch(), card = launch();
  assert.equal(await app.grant(ctx, uri), '');
  const old = app.grantId(ctx);
  const writes = [], put = store.putSync;
  store.putSync = (key, value) => { writes.push(value); put(key, value); };
  let duplicates = 0;
  fileShare.persistPermission = () => { duplicates++; fail(); };
  state.text = 'invalid';
  assert.equal(await app.grant(ctx, uri), 'format');
  assert.equal(card.grantId(ctx), old);
  assert.deepEqual(writes, []);
  state.text = 'synthetic:B';
  env.validLogin = text => text === 'synthetic:B';
  assert.equal(await launch().grant(ctx, uri), '');
  const id = card.grantId(ctx);
  assert.ok(id && id !== old);
  assert.equal(duplicates, 0);
  assert.deepEqual(writes.map(value => JSON.parse(value)), [{ uri, id }]);
  assert.equal((await card.queryGranted(ctx, uri, old)).status, 'grant');
  assert.equal((await card.queryGranted(ctx, uri, id)).status, 'ok');
  assert.deepEqual(state.sent, ['synthetic:B']);
});

test('uncertain policy or failed atomic rotation never demotes a valid grant', async () => {
  const { launch, fileShare, store, state } = setup();
  const app = launch();
  await app.grant(ctx, uri);
  const id = app.grantId(ctx), check = fileShare.checkPersistentPermission;
  fileShare.checkPersistentPermission = fail;
  assert.equal(await app.grant(ctx, uri), 'grant');
  assert.equal(app.grantId(ctx), id);
  fileShare.checkPersistentPermission = check;
  store.putSync = fail;
  assert.equal(await app.grant(ctx, uri), 'storage');
  assert.equal(app.grantId(ctx), id);
  assert.equal(state.persists, 1);
  assert.equal((await launch().queryGranted({}, uri, id)).status, 'ok');
});

test('one local recovery handles activation, open, read or short read; only fresh bytes sent once', async () => {
  for (const operation of ['activatePermission', 'open', 'read', 'short']) {
    const { launch, state, fileIo, fileShare } = setup();
    const app = launch();
    await app.grant(ctx, uri);
    const target = operation === 'activatePermission' ? fileShare : fileIo;
    const key = operation === 'short' ? 'read' : operation;
    const original = target[key];
    const check = fileShare.checkPersistentPermission;
    let checks = 0, calls = 0;
    fileShare.checkPersistentPermission = p => { checks++; return check(p); };
    target[key] = async (...args) => {
      if (++calls === 1) {
        state.text = 'synthetic:B';
        if (operation === 'short') return 1;
        fail();
      }
      return original(...args);
    };
    const result = await launch().queryGranted({}, uri, app.grantId(ctx));
    assert.equal(result.status, 'ok');
    assert.equal(calls, 2);
    assert.equal(checks, 3); // initial, before retry, before send
    assert.equal(state.opens, state.closes);
    assert.equal(state.persists, 1);
    assert.deepEqual(state.sent, ['synthetic:B']);
  }
});

test('exhaustion is access only with confirmed permission; network and structural errors never retry', async () => {
  for (const mode of ['activate', 'open', 'directory', 'oversize', 'network']) {
    const { launch, env, state, fileIo, fileShare } = setup();
    const app = launch();
    await app.grant(ctx, uri);
    let attempts = 0;
    fileShare.activatePermission = async () => { attempts++; if (mode === 'activate') fail(); };
    if (mode === 'open') fileIo.open = fail;
    if (mode === 'directory' || mode === 'oversize') {
      fileIo.stat = async () => ({ isFile: () => mode !== 'directory', size: mode === 'oversize' ? 65537 : 1 });
    }
    env.queryUsage = text => { state.sent.push(text); fail(); };
    const result = await launch().queryGranted({}, uri, app.grantId(ctx));
    const retry = mode === 'activate' || mode === 'open';
    assert.equal(result.status, retry ? 'access' : mode === 'network' ? 'upstream' : 'file');
    assert.equal(attempts, retry ? 2 : 1);
    assert.equal(state.opens, state.closes);
    assert.equal(state.sent.length, mode === 'network' ? 1 : 0);
  }
});

test('no reactivation across policy loss, revocation, or same-URI rotation during recovery', async () => {
  for (const mode of ['absent', 'revoked', 'rotated', 'lost', 'lostOnLast']) {
    const { launch, state, fileShare } = setup();
    const app = launch(), card = launch();
    await app.grant(ctx, uri);
    const id = card.grantId(ctx);
    let attempts = 0;
    if (mode === 'absent') state.policy = false;
    fileShare.activatePermission = async () => {
      attempts++;
      if (mode === 'revoked') await app.revoke(ctx);
      if (mode === 'rotated') await app.grant(ctx, uri);
      if (mode === 'lost' || (mode === 'lostOnLast' && attempts === 2)) state.policy = false;
      fail();
    };
    assert.equal((await card.queryGranted(ctx, uri, id)).status, 'grant');
    assert.equal(attempts, mode === 'absent' ? 0 : mode === 'lostOnLast' ? 2 : 1);
    assert.equal(state.persists, 1);
    assert.deepEqual(state.sent, []);
  }
});

test('pending revocation is invisible to automatic reads even while OS policy remains true', async () => {
  const { launch, state, fileShare } = setup();
  const app = launch();
  await app.grant(ctx, uri);
  const id = app.grantId(ctx);
  const started = Promise.withResolvers(), release = Promise.withResolvers();
  fileShare.revokePermission = async () => { started.resolve(); await release.promise; state.policy = false; };
  const pending = app.revoke(ctx);
  await started.promise;
  const card = launch();
  assert.equal(card.savedUri(ctx), uri);
  assert.equal(card.grantId(ctx), '');
  for (const stale of [id, '']) assert.equal((await card.queryGranted(ctx, uri, stale)).status, 'grant');
  assert.equal(state.activated, 0);
  assert.deepEqual(state.sent, []);
  release.resolve();
  await pending;
  assert.equal(card.savedUri(ctx), '');
});

const pickerSource = readFileSync(new URL('../entry/src/main/ets/model/LoginPicker.ets', import.meta.url), 'utf8');
const pickerCode = stripTypeScriptTypes(pickerSource.replace(/^import .*;$/gm, '')).replace(/^export /gm, '');

// Exercise the actual LoginPicker -> Grant boundary; mock only the OS selection.
function pick(app, selected, manual = false) {
  const picker = {
    DocumentSelectMode: { FILE: 1 }, DocumentSelectOptions: class {},
    DocumentViewPicker: class {
      async select(options) {
        if (!manual) {
          assert.equal(options.authMode, true);
          assert.equal(options.defaultFilePathUri, app.savedUri(ctx));
        }
        return [selected];
      }
    }
  };
  const pickLogin = Function('picker', 'savedUri', pickerCode + '\nreturn pickLogin;')(picker, app.savedUri);
  return pickLogin(ctx, manual);
}

for (const valid of [true, false]) {
  test(`LoginPicker equivalent encoding: ${valid ? 'reuse original policy' : 'persist new selection after expiration'}`, async () => {
    for (const [saved, selected] of [
      [uri.replace('auth.json', '%61uth.json'), uri],
      [uri, uri.replace('auth.json', '%61uth%2Ejson')],
      [uri, uri.replace('My%20Files', '%4Dy Files')]
    ]) {
      const { launch, state, fileShare, values } = setup(saved);
      const app = launch(), card = launch();
      assert.equal(await app.grant(ctx, saved), '');
      const first = app.grantId(ctx);
      const result = await pick(app, selected);
      assert.equal(result, selected);
      state.openUri = selected;
      state.policy = valid;
      const persist = fileShare.persistPermission, check = fileShare.checkPersistentPermission;
      const checks = [], writes = [];
      fileShare.checkPersistentPermission = p => { checks.push(p[0].uri); return check(p); };
      fileShare.persistPermission = p => {
        writes.push(p[0].uri);
        state.policyUri = selected;
        return persist(p);
      };
      assert.equal(await app.grant(ctx, result), '');
      assert.deepEqual(checks, valid ? [saved] : [saved, selected]);
      assert.deepEqual(writes, valid ? [] : [selected]);
      const active = valid ? saved : selected;
      const id = card.grantId(ctx);
      assert.ok(id && id !== first);
      assert.deepEqual(JSON.parse(values.get('uri')), { uri: active, id });
      assert.equal((await card.queryGranted(ctx, valid ? selected : saved, id)).status, 'grant');
      assert.equal((await card.queryGranted(ctx, active, first)).status, 'grant');
      assert.equal(state.activated, 0);
      state.openUri = active;
      assert.equal((await card.queryGranted(ctx, active, id)).status, 'ok');
      assert.deepEqual(state.sent, ['synthetic:A']);
      await app.revoke(ctx);
      assert.equal(state.policy, false);
      assert.equal(card.savedUri(ctx), '');
    }
  });
}

test('LoginPicker manual paths cannot bypass strict eligibility or replace another file', async () => {
  const { launch, state } = setup();
  const app = launch();
  await app.grant(ctx, uri);
  const original = app.grantId(ctx);
  await assert.rejects(pick(app, other), { message: 'picker' });
  assert.equal(await app.grant(ctx, await pick(app, other, true)), 'replace');
  for (const path of ['a%2Fb', 'a%5Cb', '%2E%2E', '..', '%252F', '%00']) {
    const selected = await pick(app, `file://docs/${path}/auth.json`, true);
    assert.equal(await app.grant(ctx, selected), 'file');
  }
  assert.equal(state.opens, 1);
  assert.equal(state.persists, 1);
  assert.equal(app.grantId(ctx), original);
});

test('equivalent spelling cannot bypass the exact concurrent record check', async () => {
  const { launch, state, values, fileShare } = setup();
  const app = launch();
  await app.grant(ctx, uri);
  const selected = await pick(app, uri.replace('auth.json', '%61uth.json'));
  const concurrent = JSON.stringify({ uri: selected, id: app.grantId(ctx) });
  state.openUri = selected;
  fileShare.checkPersistentPermission = async () => {
    values.set('uri', concurrent);
    return [true];
  };
  assert.equal(await app.grant(ctx, selected), 'grant');
  assert.equal(values.get('uri'), concurrent);
  assert.equal(state.persists, 1);
});
