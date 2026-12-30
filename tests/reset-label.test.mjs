import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = ['Quota', 'ResetLabel'].map(name => readFileSync(
  new URL(`../entry/src/main/ets/model/${name}.ets`, import.meta.url), 'utf8'
).replace(/^import .*;$/gm, '')).join('\n');
const { resetLabel, left, percent } = await import('data:text/javascript,' +
  encodeURIComponent(stripTypeScriptTypes(source)));
const reset = new Date(2026, 0, 6, 9, 48).getTime();
const minute = 60000;

test('one reset marker, separate semantic parts and a compact countdown', () => {
  assert.deepEqual(resetLabel(reset, reset - (6 * 24 + 10) * 60 * minute), {
    absolute: '1月6日 09:48 重置', relative: '约6天10小时后', compact: '6天10小时后重置'
  });
});

test('local date crosses midnight and the year while duration stays short', () => {
  const next = new Date(2027, 0, 1, 0, 8).getTime();
  assert.deepEqual(resetLabel(next, next - 68 * minute), {
    absolute: '1月1日 00:08 重置', relative: '约1小时8分钟后', compact: '1小时8分钟后重置'
  });
});

test('round up partial minutes without a zero countdown', () => {
  for (const [ms, expected] of [[1, '1分钟'], [minute + 1, '2分钟'], [60 * minute, '1小时'],
    [1439 * minute, '23小时59分钟'], [1440 * minute, '1天'], [1500 * minute, '1天1小时']]) {
    const parts = resetLabel(reset, reset - ms);
    assert.equal(parts.relative, `约${expected}后`);
    assert.equal(parts.compact, `${expected}后重置`);
  }
});

test('expired and unknown have no date or second label', () => {
  for (const value of [0, NaN, reset - 1, reset]) {
    const state = value ? '等待新周期' : '重置时间未知';
    assert.deepEqual(resetLabel(value, reset), { absolute: state, relative: '', compact: state });
  }
});

test('zero is distinct from expired; unknown reset does not hide the quota', () => {
  for (const [used, label] of [[0, '100%'], [0.1, '99.9%'], [75, '25%'], [90, '10%'], [100, '0%']]) {
    const period = { minutes: 300, used, reset };
    assert.equal(percent(left(period, reset - 1)), label);
    assert.equal(percent(left({ ...period, reset: 0 }, reset)), label);
    assert.equal(percent(left(period, reset)), '待更新');
  }
});
