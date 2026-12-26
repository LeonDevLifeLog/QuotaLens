export interface QuotaPeriod {
  minutes: number;
  used: number;
  reset: number;
}

export class Reading {
  status: string = 'pair';
  time: number = 0;
  plan: string = '';
  periods: QuotaPeriod[] = [];

  constructor(status: string = 'pair') {
    this.status = status;
  }
}

export function message(status: string): string {
  switch (status) {
    case 'manual': return '点击刷新查看额度';
    case 'pair': return '连接 Codex';
    case 'file': return '读取登录文件失败';
    case 'access': return '暂时无法激活文件授权';
    case 'replace': return '请先解除原文件授权';
    case 'grant': return '文件访问权限无效';
    case 'format': return '登录文件格式不符';
    case 'forbidden': return '访问被拒绝（403）';
    case 'limited': return '请求过于频繁（429）';
    case 'network': return '网络错误';
    case 'denied': return '连接凭据不匹配';
    case 'auth': return '请重新登录 Codex';
    case 'storage': return '无法读取本机设置';
    case 'timeout': return '查询超时';
    case 'unavailable': return '账号未提供额度';
    case 'upstream': return '暂时无法查询 Codex';
    case 'invalid': return '额度数据异常';
    case 'offline': return '等待 Codex CLI';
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
