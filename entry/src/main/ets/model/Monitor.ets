import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import { newKey, queryCodex, startCommand, stopCommand } from './Codex';
import { Reading, clock, left, message, periodName, resetText } from './Quota';

export function cardData(data: Reading): formBindingData.FormBindingData {
  const now = Date.now();
  const a = data.periods[0];
  const b = data.periods[1];
  const fields: Record<string, Object> = {
    'statusText': data.time ? `${clock(data.time)} 更新` : message(data.status),
    'count': data.periods.length,
    'labelA': a ? periodName(a, 0) : '', 'labelB': b ? periodName(b, 1) : '',
    'leftA': a ? left(a, now) : -1, 'leftB': b ? left(b, now) : -1,
    'resetA': a ? resetText(a, now, false) : '', 'resetB': b ? resetText(b, now, false) : ''
  };
  return formBindingData.createFormBindingData(fields);
}

async function publish(data: Reading, target: string): Promise<void> {
  const ids: string[] = target ? [target] : [];
  try {
    const forms = await formProvider.getPublishedRunningFormInfos();
    for (const form of forms) {
      if (form.formId !== target) ids.push(form.formId);
    }
  } catch {
    // During initial placement the new form may not be listed yet.
  }
  for (const id of ids) {
    try {
      await formProvider.updateForm(id, cardData(data));
    } catch {
      // Removing a widget during a sync must not interrupt other widgets.
    }
  }
}

// UIAbilities in the same process share a request, one timer and a single reading.
// A FormExtension can also refresh independently with the same local credential.
export class Monitor {
  private static timer: number = -1;
  private static lastPoll: number = 0;
  private static visible: number = 0;
  private static pending?: Promise<Reading>;
  private static current: Reading = new Reading('loading');
  private static activeKey: string = '';

  private static prefs(ctx: common.Context): preferences.Preferences {
    try {
      return preferences.getPreferencesSync(ctx, { name: 'local_service' });
    } catch {
      throw new Error('storage unavailable');
    }
  }

  private static saved(ctx: common.Context): string {
    try {
      const key = Monitor.prefs(ctx).getSync('capability', '') as string;
      return /^[0-9a-f]{64}$/.test(key) ? key : '';
    } catch {
      throw new Error('cannot read connection');
    }
  }

  static async command(ctx: common.Context, stop: boolean): Promise<string> {
    let key = Monitor.saved(ctx);
    if (!key) {
      if (stop) throw new Error('not configured');
      key = newKey();
      try {
        const store = Monitor.prefs(ctx);
        store.putSync('capability', key);
        store.deleteSync('code');
        await store.flush();
      } catch {
        throw new Error('cannot persist connection');
      }
    }
    return stop ? stopCommand(key) : startCommand(key);
  }

  static async forget(ctx: common.Context): Promise<void> {
    try {
      const store = Monitor.prefs(ctx);
      store.deleteSync('capability');
      await store.flush();
    } catch {
      throw new Error('cannot forget connection');
    }
    await Monitor.refresh(ctx);
  }

  static async refresh(ctx: common.Context, formId: string = ''): Promise<void> {
    let key = '';
    try {
      key = Monitor.saved(ctx);
    } catch {
      key = 'storage';
    }
    if (!Monitor.pending || key !== Monitor.activeKey) {
      Monitor.activeKey = key;
      Monitor.lastPoll = Date.now();
      Monitor.pending = key === 'storage' ? Promise.resolve(new Reading('storage')) :
        queryCodex(key).catch((): Reading => new Reading('offline'));
    }
    const task = Monitor.pending;
    if (Monitor.visible > 0) AppStorage.setOrCreate('syncing', true);
    const data = await task;
    if (Monitor.activeKey !== key) return;
    if (task === Monitor.pending) {
      Monitor.pending = undefined;
      Monitor.current = data;
      if (Monitor.visible > 0) {
        AppStorage.setOrCreate('reading', data);
        AppStorage.setOrCreate('syncing', false);
      }
      await publish(data, formId);
    } else if (formId) {
      await publish(data, formId);
    }
  }

  static show(ctx: common.Context): void {
    Monitor.visible++;
    AppStorage.setOrCreate('reading', Monitor.current);
    Monitor.refresh(ctx);
    if (Monitor.visible === 1) {
      const appCtx = ctx.getApplicationContext();
      Monitor.timer = setInterval(() => {
        const status = Monitor.current.status;
        const retry = status === 'offline' || status === 'timeout';
        if (status !== 'pair' && (retry || Date.now() - Monitor.lastPoll >= 60000)) {
          Monitor.refresh(appCtx);
        }
      }, 5000);
    }
  }

  static hide(): void {
    Monitor.visible = Math.max(0, Monitor.visible - 1);
    if (Monitor.visible === 0) {
      clearInterval(Monitor.timer);
      Monitor.timer = -1;
    }
  }
}
