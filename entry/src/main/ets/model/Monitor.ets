import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import { http } from '@kit.NetworkKit';
import { Reading, parseReading, clock, left, message, periodName, resetText } from './Quota';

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

async function queryBridge(key: string): Promise<Reading> {
  if (!key) return new Reading('pair');
  const req = http.createHttp();
  const headers: Record<string, string> = { 'Authorization': `Bearer ${key}` };
  const options: http.HttpRequestOptions = {
    method: http.RequestMethod.GET, header: headers, usingCache: false, usingProxy: false,
    maxRedirects: 0, connectTimeout: 1800, readTimeout: 14500, maxLimit: 16384,
    expectDataType: http.HttpDataType.STRING
  };
  try {
    const res = await req.request('http://127.0.0.1:41637/v1/quota', options);
    if (res.responseCode === 401) return new Reading('denied');
    if (res.responseCode !== 200 || typeof res.result !== 'string') return new Reading('invalid');
    try {
      return parseReading(res.result);
    } catch {
      return new Reading('invalid');
    }
  } catch {
    return new Reading('offline');
  } finally {
    req.destroy();
  }
}

// UIAbilities in the same process share a request, one timer and a single reading.
// A FormExtension can also refresh independently with the saved local pairing code.
export class Monitor {
  private static timer: number = -1;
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

  static async setKey(ctx: common.Context, key: string): Promise<void> {
    if (key !== '' && !new RegExp('^[a-f0-9]{16}$').test(key)) throw new Error('invalid key');
    const store = Monitor.prefs(ctx);
    try {
      store.putSync('code', key);
      await store.flush();
    } catch {
      throw new Error('cannot save pairing');
    }
    await Monitor.refresh(ctx);
  }

  static async refresh(ctx: common.Context, formId: string = ''): Promise<void> {
    let key = '';
    try {
      key = Monitor.prefs(ctx).getSync('code', '') as string;
    } catch {
      key = '';
    }
    if (!Monitor.pending || key !== Monitor.activeKey) {
      Monitor.activeKey = key;
      Monitor.pending = queryBridge(key).catch((): Reading => new Reading('offline'));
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
    if (Monitor.visible === 1) {
      const appCtx = ctx.getApplicationContext();
      Monitor.refresh(appCtx);
      Monitor.timer = setInterval(() => { Monitor.refresh(appCtx); }, 60000);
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
