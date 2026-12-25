export interface QuotaPeriod {
  minutes: number;
  used: number;
  reset: number;
}

interface BridgeResult {
  status: string;
  time?: number;
  windows?: QuotaPeriod[];
}

export class Reading {
  status: string = 'pair';
  time: number = 0;
  periods: QuotaPeriod[] = [];

  constructor(status: string = 'pair') {
    this.status = status;
  }
}

export function parseReading(raw: string): Reading {
  const data = JSON.parse(raw) as BridgeResult;
  if (['auth', 'cli', 'timeout', 'upstream', 'unavailable'].includes(data.status)) {
    return new Reading(data.status);
  }
  if (data.status !== 'ok' || !data.time || !Number.isSafeInteger(data.time) ||
    Math.abs(data.time - Date.now()) > 120000 || !Array.isArray(data.windows) ||
    data.windows.length < 1 || data.windows.length > 2) {
    return new Reading('invalid');
  }
  const result = new Reading('ok');
  for (const p of data.windows) {
    if (!p || !Number.isFinite(p.used) || p.used < 0 || p.used > 100 ||
      !Number.isSafeInteger(p.minutes) || p.minutes < 0 || !Number.isSafeInteger(p.reset) ||
      p.reset < 0 || p.reset > 100000000000000) {
      return new Reading('invalid');
    }
    result.periods.push(p);
  }
  result.time = data.time;
  return result;
}

export function message(status: string): string {
  switch (status) {
    case 'pair': return '等待本机配对';
    case 'denied': return '配对码已失效';
    case 'auth': return '请重新登录 Codex';
    case 'cli': return '请检查 Codex CLI';
    case 'timeout': return '查询超时';
    case 'unavailable': return '账号未提供额度';
    case 'upstream': return '暂时无法查询 Codex';
    case 'invalid': return '额度数据异常';
    case 'offline': return '本机服务未连接';
    case 'ok': return '已同步';
    default: return '正在同步';
  }
}

export function periodName(p: QuotaPeriod, i: number): string {
  if (p.minutes === 10080) return '每周';
  if (p.minutes === 1440) return '每日';
  if (!p.minutes) return `周期 ${i + 1}`;
  return p.minutes % 60 === 0 ? `${p.minutes / 60} 小时` : `${p.minutes} 分钟`;
}

export function left(p: QuotaPeriod, now: number): number {
  if (p.reset > 0 && p.reset <= now) return -1;
  return Math.round((100 - p.used) * 10) / 10;
}

export function percent(n: number): string {
  return n < 0 ? '待更新' : `${n}%`;
}

export function clock(ms: number): string {
  const d = new Date(ms);
  return `${d.getHours().toString().padStart(2, '0')}:${d.getMinutes().toString().padStart(2, '0')}`;
}

export function resetText(p: QuotaPeriod, now: number, relative: boolean): string {
  if (!p.reset) return '重置时间未知';
  if (p.reset <= now) return '等待新周期';
  const m = Math.ceil((p.reset - now) / 60000);
  if (relative && m < 1440) {
    const hours = Math.floor(m / 60);
    return `${hours ? hours + ' 小时' : ''}${m % 60 ? m % 60 + ' 分' : ''}后重置`;
  }
  const d = new Date(p.reset);
  return `${d.getMonth() + 1}/${d.getDate()} ${clock(p.reset)} 重置`;
}
