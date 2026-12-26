import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = readFileSync(new URL('../entry/src/main/ets/model/LoginPicker.ets', import.meta.url), 'utf8');
const code = stripTypeScriptTypes(source.replace(/^import .*;$/gm, '')).replace(/^export /gm, '');
const target = 'file://docs/storage/Users/currentUser/.codex/auth.json';
const custom = 'file://docs/My%20Files/profile/auth.json';
const ctx = {};
const failure = { name: 'Error', message: 'picker' };

function setup(result, saved = '') {
  const contexts = [], reads = [], calls = [];
  const picker = {
    DocumentSelectMode: { FILE: 42 },
    DocumentSelectOptions: class {},
    DocumentViewPicker: class {
      constructor(context) { contexts.push(context); }
      async select(options) {
        calls.push(options);
        if (result instanceof Error) throw result;
        return result;
      }
    }
  };
  function savedUri(context) {
    reads.push(context);
    if (saved instanceof Error) throw saved;
    return saved;
  }
  const pick = Function('picker', 'savedUri', code + '\nreturn pickLogin;')(picker, savedUri);
  function once(manual) {
    assert.equal(contexts.length, 1);
    assert.equal(contexts[0], ctx);
    assert.equal(reads.length, manual ? 0 : 1);
    if (!manual) assert.equal(reads[0], ctx);
    assert.equal(calls.length, 1);
    assert.ok(calls[0] instanceof picker.DocumentSelectOptions);
    assert.deepEqual({ ...calls[0] }, {
      selectMode: picker.DocumentSelectMode.FILE, maxSelectNumber: 1,
      ...(manual ? { fileSuffixFilters: ['.json'] } : { authMode: true, defaultFilePathUri: saved || target })
    });
  }
  return { pick, once, calls, contexts };
}

test('authorize exactly the default or saved file and preserve the returned encoding', async () => {
  for (const [saved, uri] of [['', target], ['', target.replace('auth.json', '%61uth%2Ejson')],
    [custom, custom], [custom.replace('auth.json', '%61uth.json'), custom]]) {
    const mock = setup([uri], saved);
    assert.equal(await mock.pick(ctx, false), uri);
    mock.once(false);
  }
});

test('manual JSON selection has no preset and does not consult storage', async () => {
  const mock = setup([custom], new Error('private storage'));
  assert.equal(await mock.pick(ctx, true), custom);
  mock.once(true);
});

test('cancellation or missing result never substitutes a URI or reopens the picker', async () => {
  for (const manual of [false, true]) {
    for (const result of [[], undefined, null, ['']]) {
      const mock = setup(result, custom);
      assert.equal(await mock.pick(ctx, manual), '');
      mock.once(manual);
    }
  }
});

test('fixed authorization cannot switch paths or accept encoded separators', async () => {
  for (const [saved, uri] of [['', custom], [custom, target], ['', target.replace('/.codex', '%2F.codex')]]) {
    const mock = setup([uri], saved);
    await assert.rejects(mock.pick(ctx, false), failure);
    mock.once(false);
  }
});

test('reject unexpected results and sanitize picker failures without retry', async () => {
  for (const manual of [false, true]) {
    for (const result of [[target, target], target, [null], [target + '/'], [target.slice(0, -10)],
      [target.replace('auth.json', 'other.json')], [target + '?networkid=x'], [target + '#x'],
      ['file://remote/auth.json'], ['https://docs/auth.json'], ['file://docs/%zz/auth.json'],
      Object.assign(new Error('private denial'), { code: 201 }), new Error('private picker details')]) {
      const mock = setup(result);
      await assert.rejects(mock.pick(ctx, manual), failure);
      mock.once(manual);
    }
  }
});

test('storage failure is sanitized and does not fall back to the default file', async () => {
  const mock = setup([target], new Error('private storage details'));
  await assert.rejects(mock.pick(ctx, false), failure);
  assert.equal(mock.contexts.length, 0);
  assert.equal(mock.calls.length, 0);
});
