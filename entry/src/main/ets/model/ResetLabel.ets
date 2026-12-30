import { clock } from './Quota';

export interface ResetLabel {
  absolute: string;
  relative: string;
  compact: string;
}

// Calendar fields use local time; durations use elapsed milliseconds even across midnight.
export function resetLabel(reset: number, now: number): ResetLabel {
  if (reset <= 0 || !Number.isFinite(new Date(reset).getTime())) {
    return { absolute: '重置时间未知', relative: '', compact: '重置时间未知' };
  }
  if (reset <= now) {
    return { absolute: '等待新周期', relative: '', compact: '等待新周期' };
  }
  const date = new Date(reset);
  const absolute = `${date.getMonth() + 1}月${date.getDate()}日 ${clock(reset)} 重置`;
  const minutes = Math.ceil((reset - now) / 60000);
  const days = Math.floor(minutes / 1440);
  const hours = Math.floor(minutes % 1440 / 60);
  const mins = minutes % 60;
  const duration = (days ? `${days}天` : '') + (hours ? `${hours}小时` : '') +
    (!days && mins ? `${mins}分钟` : '');
  return { absolute: absolute, relative: `约${duration}后`, compact: `${duration}后重置` };
}
