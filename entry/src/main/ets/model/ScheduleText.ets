// Presentation only. A tray preference is not proof of background execution.
export interface ScheduleState {
  seconds: number;
  status: string;
  enabled: boolean;
  busy: boolean;
  failed: boolean;
  error: string;
}

export function frequencyLabel(seconds: number): string {
  if (seconds === 0) return '纯手动';
  return seconds < 60 ? `每 ${seconds} 秒` : `每 ${seconds / 60} 分钟`;
}

export function scheduleText(state: ScheduleState): string {
  if (state.busy) return '正在更新托盘设置…';
  if (state.error) return state.error;
  if (state.failed) return '托盘设置保存失败，请重试。';

  const setting = state.enabled ? '已启用驻留' : '未启用驻留';
  switch (state.status) {
    case 'loading': return `${setting}，正在检查 Codex 连接…`;
    case 'pair': return `${setting}，连接 Codex 后才能查询额度。`;
    case 'grant': return `${setting}，请先重新授权登录文件。`;
    case 'auth': return `${setting}，请先重新登录 Codex。`;
    case 'forbidden': return `${setting}，当前账号无法访问 Codex。`;
    case 'storage': return '无法读取连接设置，请重试。';
  }

  const closed = '主窗口和悬浮窗均关闭后';
  if (state.seconds === 0) {
    return state.enabled ? `${closed}，托盘驻留时仍需手动刷新。` : `${closed}不驻留，卡片也需手动刷新。`;
  }
  if (!state.enabled) return `${closed}不驻留，桌面卡片由系统约每 30 分钟调度一次。`;
  if (state.status === 'limited') return '请求受限，驻留时可能延后重试。';
  return `${closed}，托盘驻留时${frequencyLabel(state.seconds)}尝试刷新。`;
}
