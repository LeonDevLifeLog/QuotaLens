import { common, contextConstant, StartOptions, Want, wantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { Monitor } from './Monitor';
import { addTrayIcon, removeTrayIcon } from './TrayIcon';

const TASK_WARNING = '托盘已开启，但后台刷新可能暂停，请将主窗口切回前台重试。';
const SAVE_ERROR = '无法保存托盘设置，请重试。';

function settings(ctx: common.Context): preferences.Preferences {
  try {
    return preferences.getPreferencesSync(ctx, { name: 'quotaTray' });
  } catch {
    throw new Error('storage');
  }
}

function readEnabled(store: preferences.Preferences): boolean {
  try {
    return store.getSync('enabled', false) === true;
  } catch {
    throw new Error('storage');
  }
}

function save(ctx: common.Context, enabled: boolean): void {
  const store = settings(ctx);
  const previous = readEnabled(store);
  if (previous === enabled) return;
  try {
    store.putSync('enabled', enabled);
    store.flushSync();
  } catch {
    // A failed XML flush must not turn the cached value into a successful restore.
    try {
      store.putSync('enabled', previous);
    } catch {
      // Never expose the native rollback error to callers.
    }
    throw new Error('storage');
  }
}

function entry(ctx: common.UIAbilityContext): Want {
  return { bundleName: ctx.abilityInfo.bundleName, abilityName: 'EntryAbility' };
}

async function terminate(ctx: common.UIAbilityContext): Promise<void> {
  try {
    await ctx.terminateSelf();
  } catch {
    AppStorage.setOrCreate('trayError', '托盘宿主未能正常退出。');
  }
}

class Session {
  id: number;
  host?: common.UIAbilityContext;
  resident: boolean = false;
  cancelled: boolean = false;
  private taskId?: number;
  private listener?: (event: backgroundTaskManager.ContinuousTaskCancelInfo) => void;
  private paused: boolean = false;
  requesting: boolean = false;
  wake?: () => void;

  constructor(id: number) {
    this.id = id;
  }

  cancel(): void {
    this.cancelled = true;
    this.unsubscribe();
    this.wake?.();
  }

  // Neither the icon nor these callbacks retain the window which created it.
  async invoke(open: boolean): Promise<void> {
    if (!this.resident || this.cancelled || !this.host) return;
    try {
      if (open) await this.host.startAbility(entry(this.host));
      else await Monitor.refresh(this.host);
    } catch {
      if (!this.cancelled) AppStorage.setOrCreate('trayError', open ? '无法打开主窗口。' : '刷新失败，请重试。');
    }
  }

  async launch(ctx: common.UIAbilityContext): Promise<void> {
    const want: Want = {
      bundleName: ctx.abilityInfo.bundleName, abilityName: 'TrayAbility', parameters: { traySession: this.id }
    };
    const options: StartOptions = {
      processMode: contextConstant.ProcessMode.ATTACH_TO_STATUS_BAR_ITEM,
      startupVisibility: contextConstant.StartupVisibility.STARTUP_HIDE
    };
    // startAbility acceptance and onCreate/onNewWant can arrive in either order.
    let accepted = false;
    let timer = -1;
    try {
      await new Promise<void>((resolve, reject) => {
        this.wake = (): void => {
          if (this.cancelled || (accepted && this.host)) resolve();
        };
        timer = setTimeout(() => reject(new Error('timeout')), 10000);
        ctx.startAbility(want, options).then(() => {
          accepted = true;
          this.wake?.();
        }).catch(() => reject(new Error('launch')));
      });
    } finally {
      clearTimeout(timer);
      this.wake = undefined;
    }
  }

  private unsubscribe(): void {
    const listener = this.listener;
    this.listener = undefined;
    if (!listener) return;
    try {
      backgroundTaskManager.off('continuousTaskCancel', listener);
    } catch {
      // The identity check also rejects queued callbacks after off().
    }
  }

  private revoked(event: backgroundTaskManager.ContinuousTaskCancelInfo): void {
    const host = this.host;
    if (!host || this.cancelled || this.taskId === undefined || event.id !== this.taskId) return;
    this.taskId = undefined;
    this.unsubscribe();
    if (event.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL ||
      event.reason === backgroundTaskManager.ContinuousTaskCancelReason.USER_CANCEL_REMOVE_NOTIFICATION ||
      event.detailedReason === backgroundTaskManager.ContinuousTaskDetailedCancelReason.USER_CANCEL_REMOVE_NOTIFICATION) {
      // A dismissed task must not come back on the next foreground or cold start.
      Tray.setEnabled(host, false);
      return;
    }
    this.paused = true;
    Monitor.setResident(host, false);
    AppStorage.setOrCreate('trayError', '系统已停止后台刷新，主窗口回到前台时将重试。');
  }

  // Status-bar attachment is not a CPU guarantee. Request the PC continuous
  // task while the app is foreground, but own it exclusively on the hidden UIAbility.
  async keep(inForeground: () => boolean): Promise<void> {
    const host = this.host;
    if (!host || this.cancelled || this.taskId !== undefined || this.requesting) return;
    this.requesting = true;
    try {
      const agent = await wantAgent.getWantAgent({
        wants: [entry(host)], actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 1, actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (this.cancelled) return;
      if (!inForeground()) {
        AppStorage.setOrCreate('trayError', TASK_WARNING);
        return;
      }
      // Subscribe before start: cancellation can precede the promise carrying the task ID.
      const early: backgroundTaskManager.ContinuousTaskCancelInfo[] = [];
      const listener = (event: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
        if (this.listener !== listener || this.cancelled) return;
        if (this.taskId === undefined) early.push(event);
        else this.revoked(event);
      };
      this.listener = listener;
      backgroundTaskManager.on('continuousTaskCancel', listener);
      // Unlike the single-enum overload, this returns the task ID (not notificationId).
      const result = await backgroundTaskManager.startBackgroundRunning(host, ['taskKeeping'], agent);
      this.taskId = result.continuousTaskId;
      if (this.taskId === undefined) {
        this.unsubscribe();
        // This hidden UIAbility owns no other tasks. Do not keep an untrackable task.
        if (!this.cancelled) AppStorage.setOrCreate('trayError', TASK_WARNING);
        await backgroundTaskManager.stopBackgroundRunning(host);
        return;
      }
      if (this.cancelled) {
        await this.stopTask(host);
        return;
      }
      for (const event of early) this.revoked(event);
      early.length = 0;
      if (this.taskId === undefined) return;
      if (this.paused) {
        this.paused = false;
        Monitor.setResident(host, true);
      }
      AppStorage.setOrCreate('trayError', '');
    } catch {
      this.unsubscribe();
      if (!this.cancelled) AppStorage.setOrCreate('trayError', TASK_WARNING);
    } finally {
      this.requesting = false;
    }
  }

  async stopTask(host: common.UIAbilityContext): Promise<void> {
    const id = this.taskId;
    this.taskId = undefined;
    this.unsubscribe();
    if (id === undefined) return;
    try {
      await backgroundTaskManager.stopBackgroundRunning(host, id);
    } catch {
      // The task may already have been revoked or its owning UIAbility destroyed.
    }
  }
}

export class Tray {
  private static foreground?: common.UIAbilityContext;
  private static session?: Session;
  // A disabled host owns no task, monitor or listener. Keep only its launch capability
  // until the system allows removal of the remaining icon.
  private static cleanupHost?: common.UIAbilityContext;
  private static serial: number = 0;
  private static pending: number = 0;
  private static iconId?: number;
  private static retryRemoval: boolean = false;
  private static retryDisable: boolean = false;
  private static tail: Promise<void> = Promise.resolve();

  static restore(ctx: common.UIAbilityContext): void {
    Tray.foreground = ctx;
    if (Tray.pending) return;
    if (Tray.session?.resident) {
      Tray.session.keep(() => Tray.foreground !== undefined);
      return;
    }
    AppStorage.setOrCreate('trayEnabled', false);
    AppStorage.setOrCreate('trayBusy', false);
    AppStorage.setOrCreate('trayError', '');
    if (Tray.retryDisable) {
      Tray.setEnabled(ctx, false);
      return;
    }
    try {
      if (readEnabled(settings(ctx))) Tray.setEnabled(ctx, true);
      else if (Tray.retryRemoval) Tray.enqueue(() => Tray.remove(ctx));
    } catch {
      AppStorage.setOrCreate('trayError', '无法读取托盘设置，请重试。');
    }
  }

  static background(ctx: common.UIAbilityContext): void {
    if (Tray.foreground === ctx) Tray.foreground = undefined;
  }

  // Serialize icon ownership, never lifecycle callbacks.
  private static enqueue(work: () => Promise<void>): Promise<void> {
    Tray.pending++;
    AppStorage.setOrCreate('trayBusy', true);
    Tray.tail = Tray.tail.then(work).catch(() => {
      AppStorage.setOrCreate('trayError', '托盘操作失败，请重试。');
    }).finally(() => {
      if (--Tray.pending === 0) AppStorage.setOrCreate('trayBusy', false);
    });
    return Tray.tail;
  }

  static setEnabled(ctx: common.UIAbilityContext, enabled: boolean): Promise<void> {
    if (!enabled) {
      Tray.serial++;
      Tray.session?.cancel();
      // An in-flight restore can still be waiting for native icon cleanup. Persist
      // the user's decision now, before the host or its context can disappear.
      Tray.retryDisable = true;
      try {
        save(ctx, false);
        Tray.retryDisable = false;
      } catch {
        // Retry persistence on foreground independently of native cleanup.
      }
      AppStorage.setOrCreate('trayEnabled', false);
      AppStorage.setOrCreate('trayError', Tray.retryDisable ? SAVE_ERROR : '');
      return Tray.enqueue(async (): Promise<void> => {
        if (Tray.session) await Tray.release(Tray.session, ctx, false);
        else if (Tray.retryRemoval) await Tray.remove(ctx);
      });
    }
    const id = Tray.serial;
    return Tray.enqueue(async (): Promise<void> => {
      if (id !== Tray.serial || Tray.session?.resident) return;
      AppStorage.setOrCreate('trayError', '');
      await Tray.start(ctx, id);
    });
  }

  // Callbacks capture only the icon generation. A failed removal can outlive the host.
  private static click(id: number, open: boolean): void {
    if (Tray.iconId !== id) return;
    const session = Tray.session;
    if (session && session.id === id) {
      session.invoke(open);
      return;
    }
    if (!Tray.retryRemoval || Tray.pending) return;
    const ctx = Tray.foreground;
    const launcher = ctx ?? Tray.cleanupHost;
    if (open && launcher) Tray.openForCleanup(launcher, id);
    // startAbility acceptance is not a foreground guarantee. EntryAbility.onForeground
    // retries removal; no delayed continuation may close a newly reused singleton.
    if (!ctx) return;
    if (Tray.retryDisable) Tray.setEnabled(ctx, false);
    else Tray.enqueue(() => Tray.remove(ctx));
  }

  private static async openForCleanup(ctx: common.UIAbilityContext, id: number): Promise<void> {
    try {
      await ctx.startAbility(entry(ctx));
    } catch {
      if (Tray.iconId === id && Tray.retryRemoval) AppStorage.setOrCreate('trayError', '无法打开主窗口，请重试。');
    }
  }

  private static async start(ctx: common.UIAbilityContext, id: number): Promise<void> {
    const session = new Session(id);
    Tray.session = session;
    AppStorage.setOrCreate('trayEnabled', false);
    let error = '无法添加系统托盘图标，请重试。';
    try {
      await addTrayIcon(ctx, () => Tray.click(id, true), () => Tray.click(id, false));
      Tray.iconId = id;
      Tray.retryRemoval = false;
      if (session.cancelled) return;
      error = '无法启动托盘宿主，请重试。';
      await session.launch(ctx);
      if (session.cancelled || !session.host) return;
      session.resident = true;
      Monitor.setResident(session.host, true);
      error = SAVE_ERROR;
      save(session.host, true);
      Tray.retryDisable = false;
      AppStorage.setOrCreate('trayEnabled', true);
      if (Tray.foreground) session.keep(() => Tray.foreground !== undefined);
      else AppStorage.setOrCreate('trayError', TASK_WARNING);
    } catch {
      if (!session.cancelled) AppStorage.setOrCreate('trayError', error);
      session.cancel();
    } finally {
      if (session.cancelled && Tray.session === session) await Tray.release(session, ctx, false);
    }
  }

  static bind(ctx: common.UIAbilityContext, want: Want): void {
    const session = Tray.session;
    if (!session || session.cancelled || want.parameters?.['traySession'] !== session.id ||
      (session.host && session.host !== ctx)) {
      // A stale onNewWant must not terminate a singleton already reused by a new launch.
      if (session?.host !== ctx && Tray.cleanupHost !== ctx) terminate(ctx);
      return;
    }
    // An explicit re-enable may deliver onNewWant to the same hidden singleton.
    const previous = Tray.cleanupHost;
    Tray.cleanupHost = undefined;
    session.host = ctx;
    if (previous && previous !== ctx) terminate(previous);
    session.wake?.();
  }

  static unbind(ctx: common.UIAbilityContext): void {
    if (Tray.cleanupHost === ctx) Tray.cleanupHost = undefined;
    const session = Tray.session;
    if (!session || session.host !== ctx) return;
    const unexpected = !session.cancelled;
    const cleanup = Tray.release(session, ctx, true);
    if (unexpected) AppStorage.setOrCreate('trayError', '托盘宿主已退出，请重新开启。');
    Tray.enqueue(() => cleanup);
  }

  // StatusBarManager 1010710004: removing an icon requires a foreground window.
  private static async remove(ctx: common.UIAbilityContext): Promise<void> {
    try {
      await removeTrayIcon(ctx);
      if (Tray.retryRemoval && !Tray.retryDisable) AppStorage.setOrCreate('trayError', '');
      Tray.iconId = undefined;
      Tray.retryRemoval = false;
      const host = Tray.cleanupHost;
      Tray.cleanupHost = undefined;
      if (host && Tray.session?.host !== host) await terminate(host);
    } catch {
      Tray.retryRemoval = true;
      AppStorage.setOrCreate('trayError', Tray.retryDisable ? '托盘设置保存和图标移除失败，回到前台时将重试。' :
        '未能移除托盘图标，将在主窗口回到前台时重试。');
    }
  }

  private static async release(session: Session, fallback: common.UIAbilityContext, destroyed: boolean): Promise<void> {
    session.cancel();
    Tray.session = undefined;
    if (Tray.serial === session.id) Tray.serial++;
    const host = session.host;
    session.host = undefined;
    AppStorage.setOrCreate('trayEnabled', false);
    if (host && session.resident) Monitor.setResident(host, false);
    session.resident = false;
    if (host && !destroyed) Tray.cleanupHost = host;
    if (host) await session.stopTask(host);
    await Tray.remove(Tray.foreground ?? host ?? fallback);
  }
}
