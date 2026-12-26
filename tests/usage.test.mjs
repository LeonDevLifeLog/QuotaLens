import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = ['Quota', 'Usage'].map(name => readFileSync(
  new URL(`../entry/src/main/ets/model/${name}.ets`, import.meta.url), 'utf8'
).replace(/^import .*;$/gm, '')).join('\n');
const code = stripTypeScriptTypes(source).replace(/^export /gm, '');
const tokens = { access_token: 'fake.header-sig_x.123', account_id: 'workspace-123',
  refresh_token: 'private-refresh', id_token: 'private-id' };
const login = JSON.stringify({ auth_mode: 'chatgpt', tokens, OPENAI_API_KEY: 'private-key' });
const primary = { limit_window_seconds: 7200, used_percent: 0, reset_at: 1800000000, reset_after_seconds: 19 };
const secondary = { limit_window_seconds: 604800, used_percent: 100, reset_after_seconds: 42 };
const payload = { plan_type: 'plus', rate_limit: { primary_window: primary, secondary_window: secondary },
  additional_rate_limits: [{ rate_limit: { primary_window: primary } }], user_id: 'private-user' };

function mock(result = JSON.stringify(payload), responseCode = 200, error) {
  const calls = [], logs = [];
  const count = { created: 0, destroyed: 0 };
  const http = {
    RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'STRING' },
    createHttp() {
      count.created++;
      return {
        async request(url, options) {
          calls.push({ url, options });
          if (error) throw error;
          return { responseCode, result };
        },
        destroy() { count.destroyed++; }
      };
    }
  };
  const api = Function('http', 'console', code + '\nreturn { validLogin, queryUsage };')(
    http, new Proxy({}, { get: () => (...args) => logs.push(args) })
  );
  return { ...api, calls, logs, count };
}

test('only ChatGPT tokens; reject malformed or injectable login before creating HTTP', async () => {
  const api = mock();
  assert.ok(api.validLogin(login));
  assert.ok(api.validLogin(JSON.stringify({ tokens })));
  const bad = ['{', 'null', '{}', JSON.stringify({ OPENAI_API_KEY: 'private-key' })];
  for (const auth_mode of ['apikey', 'chatgptAuthTokens', null, 1]) bad.push(JSON.stringify({ auth_mode, tokens }));
  for (const key of ['access_token', 'account_id']) {
    for (const value of [undefined, '', 1, null, [], 'a\r\nX-Other:b', 'a\n', 'a\0', 'a b', 'a\t', 'é', 'a'.repeat(17000)]) {
      bad.push(JSON.stringify({ tokens: { ...tokens, [key]: value } }));
    }
  }
  for (const text of bad) {
    assert.equal(api.validLogin(text), false);
    assert.equal((await api.queryUsage(text)).status, 'format');
  }
  assert.equal(api.count.created, 0);
  assert.deepEqual(api.logs, []);
});

test('single fixed GET, explicit safety options, no extra credentials, only ordinary periods', async () => {
  const api = mock();
  const start = Date.now();
  const reading = await api.queryUsage(login);
  assert.deepEqual(api.count, { created: 1, destroyed: 1 });
  assert.equal(api.calls.length, 1);
  const [{ url, options }] = api.calls;
  assert.equal(url, 'https://chatgpt.com/backend-api/wham/usage');
  assert.deepEqual(options, {
    method: 'GET', header: { Authorization: 'Bearer ' + tokens.access_token, 'ChatGPT-Account-Id': tokens.account_id,
      'User-Agent': 'QuotaLens/1.5.1', Accept: 'application/json', 'Cache-Control': 'no-store' },
    maxRedirects: 0, usingCache: false, maxLimit: 262144, connectTimeout: 5000, readTimeout: 10000, expectDataType: 'STRING'
  });
  assert.ok(reading.time >= start && reading.time <= Date.now());
  assert.deepEqual({ ...reading }, { status: 'ok', time: reading.time, plan: 'Plus', periods: [
    { minutes: 120, used: 0, reset: 1800000000000 },
    { minutes: 10080, used: 100, reset: reading.time + 42000 }
  ] });
  assert.deepEqual(api.logs, []);
});

test('single secondary window, unknown plan never reflected, empty limits unavailable', async () => {
  for (const plan_type of [tokens.access_token, 'constructor', '__proto__', ['plus']]) {
    const value = { plan_type, rate_limit: { primary_window: null, secondary_window: { used_percent: 15.5, limit_window_seconds: 5400 } } };
    const reading = await mock(JSON.stringify(value)).queryUsage(JSON.stringify({ tokens }));
    assert.equal(reading.status, 'ok');
    assert.equal(reading.plan, '');
    assert.deepEqual(reading.periods, [{ minutes: 90, used: 15.5, reset: 0 }]);
  }
  for (const rate_limit of [undefined, null, {}, { primary_window: null, secondary_window: null }]) {
    const api = mock(JSON.stringify({ ...payload, rate_limit }));
    assert.equal((await api.queryUsage(login)).status, 'unavailable');
    assert.equal(api.count.destroyed, 1);
  }
});

test('bad payloads fail closed, including oversize and invalid second window', async () => {
  const bodies = ['null', '[]', '<html>', null, {}, '{"rate_limit":[]}', JSON.stringify(payload) + ' '.repeat(262144)];
  for (const patch of [{ used_percent: '20' }, { used_percent: -1 }, { used_percent: 101 },
    { limit_window_seconds: 0 }, { reset_at: 1800000000000 }, { reset_at: null, reset_after_seconds: -5 }]) {
    bodies.push(JSON.stringify({ rate_limit: { primary_window: primary, secondary_window: { ...primary, ...patch } } }));
  }
  for (const body of bodies) {
    const api = mock(body);
    const reading = await api.queryUsage(login);
    assert.equal(reading.status, 'invalid');
    assert.deepEqual(reading.periods, []);
    assert.equal(api.count.destroyed, 1);
  }
});

test('status and SDK errors: no retry, credential propagation, body reflection or logging', async () => {
  for (const [code, status] of [[401, 'auth'], [403, 'forbidden'], [429, 'limited'], [302, 'upstream'], [500, 'upstream'],
    [2300028, 'timeout'], [2300047, 'upstream'], [2300063, 'invalid'], [2300060, 'network'], [2300999, 'network']]) {
    const api = mock(login, code, code > 999 ? { code, message: login } : undefined);
    const reading = await api.queryUsage(login);
    assert.deepEqual({ ...reading }, { status, time: 0, periods: [], plan: '' });
    assert.equal(api.calls.length, 1);
    assert.equal(api.count.destroyed, 1);
    assert.deepEqual(api.logs, []);
  }
});
