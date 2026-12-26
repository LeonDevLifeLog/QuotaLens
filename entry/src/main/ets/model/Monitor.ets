import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import { newKey, queryCodex, startCommand, stopCommand } from './Codex';
import { grant, grantId, queryGranted, revoke, savedUri } from './Grant';
import { refreshSeconds, saveSeconds } from './Refresh';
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

// A fresh instance also identifies the request, even when a file is reselected.
class Connection {
  kind: string;
  secret: string;
  id: string;
  ids: string[] = [];
  querying: boolean = true;
  autoForm: boolean = false;

  constructor(kind: string, secret: string = '', id: string = '') {
    this.kind = kind;
    this.secret = secret;
    this.id = id;
  }

  matches(other: Connection): boolean {
    return this.kind === other.kind && this.secret === other.secret && this.id === other.id;
  }

  initialStatus(manual: boolean = false): string {
    if (this.kind === 'file' && !this.id) return 'grant';
    if (this.kind === 'none') return 'pair';
    if (this.kind === 'storage') return 'storage';
    return manual ? 'manual' : 'loading';
  }

  addForm(id: string): void {
    if (id && !this.ids.includes(id)) this.ids.push(id);
  }

  async query(ctx: common.Context): Promise<Reading> {
    try {
      if (this.kind === 'file' && this.id) return await queryGranted(ctx, this.secret, this.id);
      if (this.kind === 'cli') return await queryCodex(this.secret);
      return new Reading(this.initialStatus());
    } catch {
      return new Reading(this.kind === 'file' ? 'network' : 'offline');
    }
  }
}

// UIAbilities in the same process share a request, one timer and a single reading.
// A FormExtension can also refresh independently with the same local credential.
export class Monitor {
  private static timer: number = -1;
  private static completed: number = -1;
  private static seconds: number = 60;
  private static writes: Promise<void> = Promise.resolve();
  private static visible: number = 0;
  private static resident: boolean = false;
  private static pending?: Promise<void>;
  private static current: Reading = new Reading('loading');
  private static active: Connection = new Connection('none');
  private static displayed: Connection = Monitor.active;

  private static cliFlushing: boolean = false;

  private static prefs(ctx: common.Context): preferences.Preferences {
    try {
      return preferences.getPreferencesSync(ctx, { name: 'local_service' });
    } catch {
      throw new Error('storage unavailable');
    }
  }

  private static saved(ctx: common.Context): string {
    try {
      // Keep legacy XML, but don't trust a Form process's cached capability.
      // A local write must keep its Preferences instance through flush().
      if (!Monitor.cliFlushing) preferences.removePreferencesFromCacheSync(ctx, 'local_service');
      const key = Monitor.prefs(ctx).getSync('capability', '') as string;
      return /^[0-9a-f]{64}$/.test(key) ? key : '';
    } catch {
      throw new Error('cannot read connection');
    }
  }

  private static async writeCli(ctx: common.Context, key: string): Promise<void> {
    if (Monitor.cliFlushing) throw new Error('connection busy');
    Monitor.cliFlushing = true;
    try {
      const store = Monitor.prefs(ctx);
      if (key) {
        store.putSync('capability', key);
        store.deleteSync('code');
      } else {
        store.deleteSync('capability');
      }
      await store.flush();
    } catch {
      throw new Error('cannot persist connection');
    } finally {
      Monitor.cliFlushing = false;
    }
  }

  static async command(ctx: common.Context, stop: boolean): Promise<string> {
    let key = Monitor.saved(ctx);
    if (!key) {
      if (stop) throw new Error('not configured');
      key = newKey();
      await Monitor.writeCli(ctx, key);
    }
    return stop ? stopCommand(key) : startCommand(key);
  }

  private static connection(ctx: common.Context): Connection {
    try {
      const uri = savedUri(ctx);
      if (uri) return new Connection('file', uri, grantId(ctx));
      const key = Monitor.saved(ctx);
      return key ? new Connection('cli', key) : new Connection('none');
    } catch {
      // Unreadable settings are not evidence that the file was revoked.
      return new Connection('storage');
    }
  }

  // In manual mode a changed identity invalidates the old reading, but must not
  // query the replacement (including a CLI revealed by revoking a file).
  private static async idle(ctx: common.Context, actual: Connection, publish: boolean): Promise<void> {
    if (!publish && actual.matches(Monitor.active) && (Monitor.pending || Monitor.current.status !== 'loading')) {
      Monitor.display();
      return;
    }
    Monitor.pending = undefined;
    Monitor.completed = -1;
    actual.querying = false;
    Monitor.active = actual;
    Monitor.current = new Reading(actual.initialStatus(true));
    Monitor.display();
    if (publish) await Monitor.publish(ctx, actual, Monitor.current);
  }

  private static async reconcile(ctx: common.Context, actual: Connection): Promise<void> {
    if (actual.matches(Monitor.active)) {
      Monitor.display();
      // A request may already have noticed revocation while revoke() was awaiting
      // the OS. That stale request deliberately did not publish to the widgets.
      if (!Monitor.pending && Monitor.completed < 0 && actual.initialStatus() === 'grant') {
        await Monitor.publish(ctx, Monitor.active, Monitor.current);
      }
    } else if (refreshSeconds(ctx) === 0) {
      await Monitor.idle(ctx, actual, true);
    } else {
      await Monitor.start(ctx, actual, '', false);
    }
  }

  static async connect(ctx: common.Context, uri: string): Promise<string> {
    let error = '';
    try {
      error = await grant(ctx, uri);
    } catch {
      error = 'storage';
    }
    // A failed grant may still leave a recovery record ahead of the CLI.
    const actual = Monitor.connection(ctx);
    if (error) {
      await Monitor.reconcile(ctx, actual);
      return error;
    }
    if (refreshSeconds(ctx) === 0) {
      // Reselecting the same URI can still switch accounts.
      await Monitor.idle(ctx, actual, true);
    } else {
      await Monitor.start(ctx, actual, '', true);
    }
    return '';
  }

  static async forget(ctx: common.Context, expected: string): Promise<void> {
    const actual = Monitor.connection(ctx);
    if ((expected !== 'file' && expected !== 'cli') || actual.kind !== expected ||
      !actual.matches(Monitor.displayed)) {
      await Monitor.reconcile(ctx, actual);
      throw new Error('connection changed');
    }
    try {
      if (expected === 'file') {
        await revoke(ctx);
      } else {
        await Monitor.writeCli(ctx, '');
      }
    } catch {
      await Monitor.reconcile(ctx, Monitor.connection(ctx));
      throw new Error('cannot forget connection');
    }
    const next = Monitor.connection(ctx);
    if (refreshSeconds(ctx) === 0) {
      await Monitor.idle(ctx, next, true);
    } else {
      await Monitor.start(ctx, next, '', true);
    }
  }

  private static display(): void {
    if (!Monitor.visible) return;
    Monitor.displayed = Monitor.active;
    const kind = Monitor.active.kind;
    AppStorage.setOrCreate('source', kind === 'storage' ? 'none' : kind);
    AppStorage.setOrCreate('reading', Monitor.current);
    AppStorage.setOrCreate('syncing', Monitor.active.querying);
  }

  private static async publish(ctx: common.Context, request: Connection, data: Reading): Promise<void> {
    try {
      const forms = await formProvider.getPublishedRunningFormInfos();
      for (const form of forms) request.addForm(form.formId);
    } catch {
      // A newly placed form may only be known by its explicit ID.
    }
    for (let i = 0; i < request.ids.length; i++) {
      if (Monitor.active !== request || !request.matches(Monitor.connection(ctx))) return;
      if (request.autoForm && refreshSeconds(ctx) === 0) return;
      try {
        await formProvider.updateForm(request.ids[i], cardData(data));
      } catch {
        // Removing a widget must not interrupt other widgets.
      }
    }
  }

  private static async sync(ctx: common.Context, request: Connection, clear: boolean): Promise<void> {
    const result = request.query(ctx);
    // Clear the previous account on widgets even if the fallback CLI is slow.
    if (clear) await Monitor.publish(ctx, request, new Reading('loading'));
    const data = await result;
    if (Monitor.active !== request) return;
    const latest = Monitor.connection(ctx);
    if (!request.matches(latest)) {
      // Another process changed the grant. Never republish over its newer cards.
      Monitor.pending = undefined;
      latest.querying = false;
      Monitor.active = latest;
      Monitor.current = new Reading(latest.initialStatus(refreshSeconds(ctx) === 0));
      Monitor.completed = -1;
      Monitor.display();
      return;
    }
    request.querying = false;
    if (request.autoForm && refreshSeconds(ctx) === 0) {
      Monitor.pending = undefined;
      if (Monitor.current.status === 'loading') Monitor.current = new Reading(request.initialStatus(true));
      Monitor.display();
      return;
    }
    Monitor.current = data;
    Monitor.completed = Date.now();
    Monitor.display();
    await Monitor.publish(ctx, request, data);
    if (Monitor.active === request) Monitor.pending = undefined;
  }

  private static start(ctx: common.Context, request: Connection, formId: string, force: boolean): Promise<void> {
    const changed = force || !request.matches(Monitor.active);
    if (!changed && Monitor.pending) {
      // An explicit tap can join an automatic query even after switching to manual.
      if (!request.autoForm) Monitor.active.autoForm = false;
      Monitor.active.addForm(formId);
      return Monitor.pending;
    }
    const clear = changed && (force || Monitor.active.kind === 'file' || Monitor.active.kind === 'cli') &&
      request.initialStatus() === 'loading';
    if (changed) {
      Monitor.completed = -1;
      Monitor.current = new Reading(request.initialStatus());
    }
    Monitor.active = request;
    request.addForm(formId);
    Monitor.display();
    Monitor.pending = Monitor.sync(ctx, request, clear);
    return Monitor.pending;
  }

  static syncConnection(ctx: common.Context): Promise<void> {
    const actual = Monitor.connection(ctx);
    return Monitor.idle(ctx, actual, !actual.matches(Monitor.active));
  }

  static refresh(ctx: common.Context, formId: string = ''): Promise<void> {
    return Monitor.start(ctx, Monitor.connection(ctx), formId, false);
  }

  private static due(seconds: number): boolean {
    if (!seconds || Monitor.pending) return false;
    if (Monitor.completed < 0) return true;
    const status = Monitor.current.status;
    const backoff = status === 'auth' || status === 'forbidden' || status === 'limited';
    const delay = backoff ? Math.max(300, seconds) : seconds;
    return Date.now() - Monitor.completed >= delay * 1000;
  }

  private static activeScheduler(): boolean {
    return Monitor.visible > 0 || Monitor.resident;
  }

  private static poll(ctx: common.Context): void {
    if (!Monitor.activeScheduler() || !Monitor.seconds || Monitor.pending) return;
    const status = Monitor.current.status;
    const retry = Monitor.visible > 0 && Monitor.active.kind === 'cli' &&
      (status === 'offline' || status === 'timeout');
    if (status !== 'pair' && (retry || Monitor.due(Monitor.seconds))) Monitor.refresh(ctx);
  }

  private static schedule(ctx: common.Context, seconds: number): void {
    Monitor.seconds = seconds;
    if (Monitor.visible) AppStorage.setOrCreate('refreshSeconds', seconds);
    if (!Monitor.activeScheduler()) return;
    const request = Monitor.connection(ctx);
    if (!seconds) {
      Monitor.stopTimer();
      const hadSource = Monitor.active.kind === 'file' || Monitor.active.kind === 'cli';
      Monitor.idle(ctx, request, hadSource && !request.matches(Monitor.active));
      return;
    }
    if (!request.matches(Monitor.active) || Monitor.due(seconds)) {
      Monitor.start(ctx, request, '', false);
    } else {
      Monitor.display();
    }
    if (Monitor.timer === -1) {
      Monitor.timer = setInterval(() => { Monitor.poll(ctx); }, 5000);
    }
  }

  static setRefreshSeconds(ctx: common.Context, seconds: number): Promise<void> {
    const appCtx = ctx.getApplicationContext();
    const write = Monitor.writes.then(async (): Promise<void> => {
      await saveSeconds(appCtx, seconds);
      Monitor.schedule(appCtx, seconds);
    });
    // Serialize overlapping XML flushes without poisoning subsequent writes.
    Monitor.writes = write.catch(() => {});
    return write;
  }

  // The timer and even the first query may outlive the ability that started them.
  private static resume(ctx: common.Context): void {
    const appCtx = ctx.getApplicationContext();
    Monitor.schedule(appCtx, refreshSeconds(appCtx));
  }

  static setResident(ctx: common.Context, enabled: boolean): void {
    if (Monitor.resident === enabled) return;
    Monitor.resident = enabled;
    if (Monitor.visible) return;
    if (enabled) Monitor.resume(ctx);
    else Monitor.stopTimer();
  }

  static show(ctx: common.Context): void {
    Monitor.visible++;
    Monitor.resume(ctx);
  }

  // Placement starts the asynchronous query now. Return a usable placeholder
  // even if manual mode cancels the update before the result arrives.
  static initialForm(ctx: common.Context, id: string): Reading {
    const request = Monitor.connection(ctx);
    const seconds = refreshSeconds(ctx);
    const same = request.matches(Monitor.active);
    const initial = same && Monitor.current.status !== 'loading' ? Monitor.current :
      new Reading(request.initialStatus(true));
    if (seconds && request.initialStatus() === 'loading' && (!same || Monitor.pending || Monitor.due(seconds))) {
      request.autoForm = true;
      Monitor.start(ctx, request, id, false);
    }
    return initial;
  }

  // Only system updates use this gate. User taps always use refresh.
  static async updateForm(ctx: common.Context, id: string): Promise<void> {
    const seconds = refreshSeconds(ctx);
    if (!seconds) return;
    const request = Monitor.connection(ctx);
    if (request.matches(Monitor.active) && !Monitor.pending && !Monitor.due(seconds)) return;
    request.autoForm = true;
    await Monitor.start(ctx, request, id, false);
  }

  private static stopTimer(): void {
    if (Monitor.timer !== -1) clearInterval(Monitor.timer);
    Monitor.timer = -1;
  }

  static hide(): void {
    Monitor.visible = Math.max(0, Monitor.visible - 1);
    if (!Monitor.activeScheduler()) Monitor.stopTimer();
  }
}
