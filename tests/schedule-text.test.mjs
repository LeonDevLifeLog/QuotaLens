import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = readFileSync(new URL('../entry/src/main/ets/model/ScheduleText.ets', import.meta.url), 'utf8');
const { frequencyLabel, scheduleText } = await import(`data:text/javascript,${encodeURIComponent(stripTypeScriptTypes(source))}`);
const defaults = { seconds: 60, status: 'ok', enabled: true, busy: false, failed: false, error: '' };
const describe = overrides => scheduleText({ ...defaults, ...overrides });

const intervals = [[30, '每 30 秒'], [60, '每 1 分钟'], [300, '每 5 分钟'], [900, '每 15 分钟']];

test('resident attempts use the selected frequency, not a background guarantee', () => {
  for (const [seconds, label] of intervals) {
    assert.equal(frequencyLabel(seconds), label);
    const text = describe({ seconds });
    assert.match(text, /主窗口和悬浮窗均关闭后.*驻留时/);
    assert.ok(text.includes(`${label}尝试刷新`));
    assert.doesNotMatch(text, /30 分钟|保证|成功/);
  }
});

test('without residency only the system card schedule applies after both windows close', () => {
  for (const [seconds, label] of intervals) {
    const text = describe({ enabled: false, seconds });
    assert.match(text, /均关闭后不驻留.*桌面卡片.*系统约每 30 分钟调度/);
    assert.ok(!text.includes(label));
  }
});

test('manual stays manual after a successful read, with or without tray', () => {
  assert.equal(frequencyLabel(0), '纯手动');
  for (const status of ['manual', 'ok']) {
    for (const enabled of [false, true]) {
      const text = describe({ enabled, status, seconds: 0 });
      assert.match(text, enabled ? /驻留时仍需手动刷新/ : /不驻留.*手动刷新/);
      assert.doesNotMatch(text, /调度|尝试刷新|分钟|秒/);
    }
  }
});

test('pending and failed changes never show a successful schedule; retain the system reason', () => {
  const error = '系统已停止后台刷新，主窗口回到前台时将重试。';
  for (const enabled of [false, true]) {
    assert.match(describe({ busy: true, enabled, failed: true, error }), /正在更新/);
    assert.equal(describe({ enabled, failed: true, error }), error);
    assert.match(describe({ enabled, failed: true }), /保存失败/);
    assert.equal(describe({ seconds: 0, enabled, error }), error);
  }
});

test('disconnected or blocked reads do not promise background queries', () => {
  for (const [status, reason] of [['pair', /连接 Codex/], ['grant', /重新授权/], ['auth', /重新登录/],
    ['loading', /正在检查/], ['storage', /无法读取/], ['forbidden', /无法访问/]]) {
    for (const enabled of [false, true]) {
      const text = describe({ status, enabled });
      assert.match(text, reason);
      assert.doesNotMatch(text, /尝试刷新|分钟|调度/);
    }
  }
  assert.match(describe({ status: 'limited', seconds: 30 }), /延后重试/);
  assert.match(describe({ status: 'limited', seconds: 0 }), /手动刷新/);
});
