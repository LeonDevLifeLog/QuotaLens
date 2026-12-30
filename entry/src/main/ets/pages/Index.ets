import { common, Want } from '@kit.AbilityKit';
import { KeyCode } from '@kit.InputKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { pickLogin } from '../model/LoginPicker';
import { Monitor } from '../model/Monitor';
import { frequencyLabel, scheduleText } from '../model/ScheduleText';
import { Tray } from '../model/Tray';
import { clock, message, Reading } from '../model/Quota';
import { Meters } from './Meters';

enum ShellPage { Overview, Tools, Settings }

interface RefreshChoice {
  seconds: number;
  name: string;
}

const REFRESH_CHOICES: RefreshChoice[] = [
  { seconds: 0, name: '纯手动' },
  { seconds: 30, name: '快速' },
  { seconds: 60, name: '标准（默认）' },
  { seconds: 300, name: '节能' },
  { seconds: 900, name: '低频' }
];

@Entry
@Component
struct Index {
  @StorageProp('reading') @Watch('onReading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  @StorageProp('source') @Watch('onSourceChanged') source: string = 'none';
  @StorageProp('refreshSeconds') refreshSeconds: number = 60;
  @StorageProp('trayEnabled') trayEnabled: boolean = false;
  @StorageProp('trayBusy') trayBusy: boolean = false;
  @StorageProp('trayError') trayError: string = '';
  @State savingTray: boolean = false;
  @State traySaveFailed: boolean = false;
  @State traySwitchKey: number = 0;
  @State savingFrequency: boolean = false;
  @State frequencyFailed: boolean = false;
  @State choosing: boolean = false;
  @State failure: string = '';
  @State widthVp: number = 0;
  @State heightVp: number = 0;
  @State paneVp: number = 0;
  @State section: ShellPage = ShellPage.Overview;
  @State focusedNav: number = -1;
  @State opening: boolean = false;
  @State note: string = '';
  @State copied: boolean = false;
  @State busy: boolean = false;
  @State confirm: string = '';
  @State advanced: boolean = false;
  @State renew: boolean = false;
  @State showPath: boolean = false;
  @State showGuide: boolean = false;
  private pendingSetting: string = '';
  private scroll: Scroller = new Scroller();

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  onPageShow(): void { Monitor.show(this.host()); }
  onPageHide(): void {
    this.pendingSetting = '';
    Monitor.hide();
  }

  private closeCli(): void {
    this.copied = false;
    this.advanced = false;
  }

  private onSourceChanged(): void {
    this.renew = false;
    this.confirm = '';
    if (this.source !== 'cli') this.closeCli();
    if (this.source === 'file') {
      this.showPath = false;
    }
  }

  private onReading(): void {
    // A successful background poll must not take over an unrelated settings task.
    if (this.advanced && this.copied && this.source === 'cli' && this.reading.status === 'ok' &&
      !this.choosing && !this.confirm && !this.savingFrequency && !this.savingTray && !this.showPath &&
      (this.section === ShellPage.Settings || this.section === ShellPage.Overview)) {
      this.navigate(ShellPage.Overview);
    }
  }

  onBackPress(): boolean {
    if (this.busy || this.savingTray) return true;
    if (this.confirm) this.confirm = '';
    else if (this.showPath) this.showPath = false;
    else if (this.advanced) this.closeCli();
    else if (this.renew) this.renew = false;
    else if (this.showGuide) this.showGuide = false;
    else if (this.section !== ShellPage.Overview) this.navigate(ShellPage.Overview);
    else return false;
    return true;
  }

  private navigate(target: ShellPage, setting: string = ''): void {
    this.pendingSetting = target === ShellPage.Settings ? setting : '';
    this.scroll.scrollEdge(Edge.Top);
    this.section = target;
    this.frequencyFailed = false;
    this.showGuide = false;
    this.showPath = false;
    this.renew = false;
    this.confirm = '';
    this.failure = '';
    this.closeCli();
    this.note = '';
  }

  // Resolve a shortcut once, after the settings control has a layout and can receive focus.
  private focusSetting(id: string): void {
    if (this.section !== ShellPage.Settings || this.pendingSetting !== id) return;
    this.pendingSetting = '';
    // Navigation already positioned the page at the settings group. Never retry on a later layout.
    if (this.busy || (id === 'tray-setting' && (this.trayBusy || this.savingTray))) return;
    try {
      this.getUIContext().getFocusController().requestFocus(id);
    } catch {
      // The target can be removed or disabled between layout and focus dispatch.
      if (this.section === ShellPage.Settings) this.scroll.scrollEdge(Edge.Top);
    }
  }

  private async saveFrequency(seconds: number): Promise<void> {
    if (this.busy || seconds === this.refreshSeconds) return;
    this.busy = true;
    this.copied = false;
    this.savingFrequency = true;
    this.frequencyFailed = false;
    try {
      // Only the persisted value published by Monitor controls selection.
      await Monitor.setRefreshSeconds(this.host(), seconds);
    } catch {
      this.frequencyFailed = true;
    } finally {
      this.savingFrequency = false;
      this.busy = false;
    }
  }

  private async saveTray(value: boolean): Promise<void> {
    if (this.savingTray || this.trayBusy || this.busy || value === this.trayEnabled) return;
    this.copied = false;
    this.savingTray = true;
    this.traySaveFailed = false;
    try {
      await Tray.setEnabled(this.host(), value);
    } catch {
      this.traySaveFailed = true;
    } finally {
      // A rejected change leaves the native switch toggled even if StorageProp never changed.
      if (this.traySaveFailed || this.trayEnabled !== value) this.traySwitchKey++;
      this.savingTray = false;
    }
  }

  private traySummary(): string {
    return scheduleText({ seconds: this.refreshSeconds, status: this.reading.status,
      enabled: this.trayEnabled, busy: this.trayBusy || this.savingTray,
      failed: this.traySaveFailed, error: this.trayError });
  }

  private trayWarning(): boolean {
    return !this.trayBusy && !this.savingTray && (this.trayError !== '' || this.traySaveFailed);
  }

  private async chooseFile(manual: boolean): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.closeCli();
    this.choosing = true;
    this.failure = '';
    this.confirm = '';
    this.note = '';
    try {
      const ctx = this.host();
      const uri = await pickLogin(ctx, manual);
      if (!uri) {
        this.note = '已取消，授权未更改。';
        return;
      }
      this.failure = await Monitor.connect(ctx, uri);
      if (!this.failure) this.navigate(ShellPage.Overview);
      else if (this.section === ShellPage.Overview) this.scroll.scrollEdge(Edge.Top);
    } catch {
      this.note = this.source === 'file' ? '请确认原文件存在并允许只读访问。若系统不支持一键授权，可手动选择原文件。' :
        manual ? '请先运行 codex login，再选择名为 auth.json 的登录文件并允许只读访问。' :
        '未能完成一键授权。请先运行 codex login 并允许只读访问。若系统不支持或文件不在默认位置，请手动选择 auth.json。';
    } finally {
      this.choosing = false;
      this.busy = false;
    }
  }

  private async retry(): Promise<void> {
    if (this.busy || this.syncing || this.needsGrant()) return;
    this.note = '';
    this.failure = '';
    this.confirm = '';
    try {
      await Monitor.refresh(this.host());
    } catch {
      this.note = '刷新失败，请稍后重试。';
    }
  }

  private async openFloat(): Promise<void> {
    if (this.opening) return;
    const origin = this.section;
    this.closeCli();
    this.opening = true;
    this.note = '';
    try {
      const want: Want = { bundleName: this.host().abilityInfo.bundleName, abilityName: 'FloatAbility' };
      await this.host().startAbility(want);
    } catch {
      if (this.section === origin) this.note = '无法打开悬浮窗，请检查系统多窗支持。';
    } finally {
      this.opening = false;
    }
  }

  private async copyCommand(stop: boolean): Promise<void> {
    if (this.busy || !this.advanced) return;
    const origin = this.section;
    this.busy = true;
    try {
      this.confirm = '';
      this.failure = '';
      this.copied = false;
      this.note = '';
      const command = await Monitor.command(this.host(), stop);
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, command);
      await pasteboard.getSystemPasteboard().setData(data);
      if (!this.advanced || this.section !== origin || this.source === 'file') return;
      this.note = stop ? '已复制停止命令，请在终端执行。' : '已复制启动命令，请在终端执行。';
      this.copied = !stop && this.reading.status !== 'ok';
      if (this.refreshSeconds === 0) {
        this.note += stop ? '纯手动模式不会自动查询额度。' : '执行后请点击刷新查看额度。';
        try {
          await Monitor.syncConnection(this.host());
        } catch {
          this.note = '命令已复制，但本地连接状态同步失败。请在终端执行命令后检查连接。';
        }
      } else {
        Monitor.refresh(this.host()).catch(() => {
          if (this.advanced) this.note = '请在终端执行命令，然后手动重试刷新。';
        });
      }
    } catch {
      this.note = '无法复制命令，请检查剪贴板和应用存储后重试。';
    } finally {
      this.busy = false;
    }
  }

  private async forget(): Promise<void> {
    if (this.busy || this.confirm !== this.source || (this.confirm !== 'file' && this.confirm !== 'cli')) return;
    const file = this.confirm === 'file';
    this.copied = false;
    this.busy = true;
    try {
      await Monitor.forget(this.host(), this.confirm);
      this.navigate(ShellPage.Overview);
      this.note = file ? '已解除文件授权。' : '已忘记 CLI 连接。';
    } catch {
      this.confirm = '';
      this.note = '操作未完成，请刷新并核对当前连接方式后重试。';
    } finally {
      this.busy = false;
    }
  }

  private hint(status: string): string {
    switch (status) {
      case 'replace': return '请先解除旧文件授权，再选择新路径下的 auth.json。';
      case 'access': return '已保留文件授权，请稍后重试，无需重新授权。';
      case 'file': return this.source === 'file' ? '请检查原位置的 auth.json 是否存在且可读，然后重试。' :
        '请确认已运行 codex login 且 auth.json 存在。若使用自定义位置，请手动选择文件。';
      case 'grant': return this.source === 'file' ? '请为已记住的登录文件重新授予只读权限。' :
        '请允许只读访问登录文件。若系统不支持一键授权，请手动选择 auth.json。';
      case 'upstream': return 'Codex 服务暂时不可用，请稍后重试。';
      case 'format': return '请运行 codex login，使用 ChatGPT 账号登录后选择生成的 auth.json。仅含 API 密钥的文件无法查询订阅额度。';
      case 'auth': return '登录可能已过期。请在终端运行 codex login，登录后重试。';
      case 'forbidden': return '请确认当前账号有权使用 Codex，必要时运行 codex login 切换账号。';
      case 'limited': return '请求过于频繁，请稍后再试。';
      case 'network': return '请检查网络能否访问 chatgpt.com，然后重试。';
      case 'unavailable': return '当前账号没有返回订阅额度，请检查登录方式和套餐。';
      case 'denied': return '请检查本机端口是否被占用，必要时忘记 CLI 连接后重新设置。';
      case 'invalid': return '额度响应异常，请稍后重试。';
      case 'storage': return '请检查应用的本机存储后重试。';
      case 'timeout': return '查询超时，请检查连接后重试。';
      case 'offline': return '请检查 CLI 是否运行。若已停止，可在设置中展开 CLI 命令重新启动，然后重试。';
      default: return '暂时无法查询额度，请稍后重试。';
    }
  }

  private fileAction(): string {
    if (this.choosing) return '正在授权…';
    if (this.source === 'file') return '一键重新授权原文件';
    return this.source === 'cli' ? '一键切换至登录文件' : '一键连接 Codex';
  }

  private needsGrant(): boolean {
    return this.reading.status === 'grant';
  }

  private gutter(): number {
    return this.paneVp >= 800 ? 40 : this.paneVp >= 520 ? 24 : 16;
  }

  private contentWidth(): number {
    return Math.min(960, this.paneVp - this.gutter() * 2);
  }

  private inset(): number {
    return this.contentWidth() >= 540 ? 24 : 16;
  }

  private errorStatus(): string {
    const status = this.reading.status;
    if (status === 'ok') return this.reading.periods.length ? '' : 'unavailable';
    return status === 'pair' || status === 'loading' || status === 'manual' ? '' : status;
  }

  private sidebarStatus(): string {
    if (!this.choosing && !this.syncing && this.reading.status === 'ok' && !this.errorStatus()) {
      if (this.source === 'file') return '登录文件已连接';
      if (this.source === 'cli') return 'CLI 已连接';
    }
    return this.stateLabel();
  }

  private stateLabel(): string {
    if (this.choosing) return '正在授权…';
    if (this.syncing || this.reading.status === 'loading') return '正在同步…';
    if (this.errorStatus()) return '连接待检查';
    if (this.reading.status === 'pair') return '尚未连接';
    if (this.reading.status === 'manual') return '等待手动刷新';
    if (!this.reading.time) return '已获取额度';
    const updated = new Date(this.reading.time);
    const today = new Date();
    const day = updated.toDateString() === today.toDateString() ? '' : `${updated.getMonth() + 1}/${updated.getDate()} `;
    return `上次刷新 ${day}${clock(this.reading.time)}`;
  }

  @Builder
  heading(title: string) {
    Text(title).fontSize(this.contentWidth() >= 520 ? 30 : 24)
      .fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
  }

  @Builder
  caption(text: string) {
    Text(text).fontSize(14).lineHeight(22).fontColor($r('app.color.secondary'))
  }

  @Builder
  notice(text: string) {
    Text(text).fontSize(14).lineHeight(22).fontColor($r('app.color.ink')).width('100%')
      .padding(12).backgroundColor($r('app.color.wash')).borderRadius(12)
  }

  @Builder
  groupTitle(icon: Resource, title: string) {
    Row({ space: 8 }) {
      Image(icon).width(24).height(24).accessibilityLevel('no')
      Text(title).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
    }.width('100%')
  }

  @Builder
  navItem(target: ShellPage, title: string, icon: Resource) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        if (this.widthVp >= 520) {
          Image(icon).width(20).height(20).accessibilityLevel('no')
        }
        Text(title).fontSize(this.widthVp >= 840 ? 16 : 14).fontWeight(FontWeight.Medium)
          .fontColor(this.section === target ? $r('app.color.accent') : $r('app.color.ink'))
      }.width('100%').justifyContent(this.widthVp >= 840 ? FlexAlign.Start : FlexAlign.Center)
    }.width('100%').constraintSize({ minHeight: this.widthVp >= 840 ? 48 : 40 })
    .padding({ left: this.widthVp >= 840 ? 16 : 4, right: this.widthVp >= 840 ? 16 : 4, top: 8, bottom: 8 })
    .backgroundColor(this.section === target ? $r('app.color.wash') : Color.Transparent)
    .hoverEffect(HoverEffect.Highlight).focusable(true)
    .border({ width: 2, radius: 12, color: this.focusedNav === target ? $r('app.color.focus') : Color.Transparent })
    .onFocus(() => { this.focusedNav = target; })
    .onBlur(() => { if (this.focusedNav === target) this.focusedNav = -1; })
    .accessibilityText(this.section === target ? `${title}，当前页面` : title)
    .enabled(!this.busy && !this.savingTray)
    .onClick(() => {
      if (target === this.section) {
        this.pendingSetting = '';
        this.copied = false;
        this.scroll.scrollEdge(Edge.Top);
      }
      else this.navigate(target);
    })
  }

  @Builder
  planTag() {
    Text(this.reading.plan).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
      .padding({ left: 12, right: 12, top: 4, bottom: 4 }).backgroundColor($r('app.color.wash'))
      .constraintSize({ maxWidth: '100%' }).wordBreak(WordBreak.BREAK_ALL)
      .borderRadius(16).accessibilityText(`套餐 ${this.reading.plan}`)
  }

  @Builder
  sidebar() {
    Scroll() {
      Column({ space: 24 }) {
        Column({ space: 8 }) {
          this.navItem(ShellPage.Overview, '用量概览', $r('app.media.ic_chart'))
          this.navItem(ShellPage.Tools, '桌面工具', $r('app.media.ic_grid'))
          this.navItem(ShellPage.Settings, '设置', $r('app.media.ic_settings'))
        }.width('100%')
        Row({ space: 8 }) {
          Circle().width(8).height(8).fill(this.errorStatus() ? $r('app.color.low') :
            this.reading.status === 'ok' ? $r('app.color.accent') : $r('app.color.secondary'))
          Text(this.sidebarStatus()).layoutWeight(1).fontSize(14).fontColor($r('app.color.secondary'))
        }.width('100%').padding(16)
      }.width('100%').constraintSize({ minHeight: this.heightVp }).justifyContent(FlexAlign.SpaceBetween)
      .padding({ top: 24, bottom: 8, left: 16, right: 16 })
    }.width(this.widthVp >= 1120 ? 240 : 216).height('100%').align(Alignment.Top)
    .backgroundColor($r('app.color.surface'))
  }

  @Builder
  tabs() {
    Row({ space: 4 }) {
      Column() { this.navItem(ShellPage.Overview, '用量概览', $r('app.media.ic_chart')) }.layoutWeight(1)
      Column() { this.navItem(ShellPage.Tools, '桌面工具', $r('app.media.ic_grid')) }.layoutWeight(1)
      Column() { this.navItem(ShellPage.Settings, '设置', $r('app.media.ic_settings')) }.layoutWeight(1)
    }.width('100%').padding(8).backgroundColor($r('app.color.surface'))
  }

  @Builder
  frequencyChoice(choice: RefreshChoice) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 5 }) {
        Text(choice.name).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(this.refreshSeconds === choice.seconds ? $r('app.color.reverse') : $r('app.color.ink'))
        Text(choice.seconds === 0 ? '仅点击刷新' : frequencyLabel(choice.seconds)).fontSize(13)
          .fontColor(this.refreshSeconds === choice.seconds ? $r('app.color.reverse') : $r('app.color.secondary'))
      }
    }.width('100%').constraintSize({ minHeight: 68 }).padding(6).borderRadius(12)
    .backgroundColor(this.refreshSeconds === choice.seconds ? $r('app.color.accent') : $r('app.color.rail'))
    .hoverEffect(HoverEffect.Highlight).focusable(true)
    .enabled(!this.busy)
    .id(`frequency-${choice.seconds}`)
    .onAreaChange(() => { this.focusSetting(`frequency-${choice.seconds}`); })
    .accessibilityText(`${choice.name}，${choice.seconds === 0 ? '仅点击刷新' : frequencyLabel(choice.seconds)}${this.refreshSeconds === choice.seconds ? '，当前选择' : ''}`)
    .onClick(() => { this.saveFrequency(choice.seconds); })
  }

  @Builder
  traySetting() {
    Row({ space: 8 }) {
      Image($r('app.media.ic_tray_accent')).width(24).height(24).accessibilityLevel('no')
      Text('系统托盘驻留').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
      if (this.savingTray || this.trayBusy) {
        LoadingProgress().width(18).height(18).color($r('app.color.accent')).accessibilityText('正在更新托盘设置')
      }
      ForEach([this.traySwitchKey], (key: number) => {
        Toggle({ type: ToggleType.Switch, isOn: this.trayEnabled })
          .selectedColor($r('app.color.accent')).focusable(true).accessibilityText('系统托盘驻留')
          .enabled(!this.busy && !this.trayBusy && !this.savingTray)
          .id('tray-setting').onAreaChange(() => { this.focusSetting('tray-setting'); })
          .onChange((value: boolean) => { this.saveTray(value); })
      }, (key: number) => key.toString())
    }.width('100%')
    Text(this.traySummary()).fontSize(14).lineHeight(22)
      .fontColor(this.trayWarning() ? $r('app.color.critical') : $r('app.color.secondary'))
    if (this.trayEnabled && !this.trayWarning() && !this.trayBusy && !this.savingTray) {
      this.caption('单击托盘图标打开主窗口，右键可刷新。选择系统「退出」结束本次驻留。')
    }
  }

  @Builder
  frequencySettings() {
    Column({ space: 16 }) {
      Row({ space: 8 }) {
        Text('刷新频率').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
        Text(this.savingFrequency ? '正在保存…' : frequencyLabel(this.refreshSeconds))
          .fontSize(14).fontColor($r('app.color.accent'))
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        ForEach(REFRESH_CHOICES, (choice: RefreshChoice) => {
          Column() {
            this.frequencyChoice(choice)
          }.width(this.contentWidth() >= 680 ? '19%' : choice.seconds === 0 ? '100%' : '49%')
          .margin({ bottom: this.contentWidth() >= 680 ? 0 : 6 })
        }, (choice: RefreshChoice) => choice.seconds.toString())
      }.width('100%')
      if (this.frequencyFailed) {
        Text('刷新频率保存失败，已保留原设置。请重新选择。').fontSize(14).fontColor($r('app.color.critical'))
      }
      Divider().color($r('app.color.line'))
      this.traySetting()
    }.width('100%').alignItems(HorizontalAlign.Start)
    .padding(this.inset()).borderRadius(16).backgroundColor($r('app.color.surface'))
  }

  @Builder
  chooseButton() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 8 }) {
        if (this.choosing) {
          LoadingProgress().width(18).height(18).color($r('app.color.reverse'))
        } else {
          Image($r('app.media.ic_link')).width(20).height(20).accessibilityLevel('no')
        }
        Text(this.fileAction()).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.reverse'))
      }
    }.constraintSize({ minHeight: 48 }).padding({ left: 16, right: 16, top: 10, bottom: 10 }).backgroundColor($r('app.color.accent'))
    .hoverEffect(HoverEffect.Highlight).enabled(!this.busy).focusable(true).defaultFocus(this.section === ShellPage.Overview && this.source === 'none')
    .accessibilityText(this.fileAction()).accessibilityDescription('确认只读授权单个 Codex 登录文件')
    .onClick(() => { this.chooseFile(false); })
  }


  @Builder
  privacy() {
    Row({ space: 8 }) {
      Image($r('app.media.ic_shield')).width(20).height(20)
        .accessibilityLevel('no')
      Column({ space: 6 }) {
        Text('仅申请登录文件的持久只读权限')
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text('助手不缓存令牌。通过文件查询时，访问令牌和账号 ID 仅发送至 chatgpt.com。')
          .fontSize(14).fontColor($r('app.color.secondary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.alignItems(VerticalAlign.Top).width('100%')
  }

  @Builder
  disclosure(path: boolean) {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 8 }) {
        Text(path ? '找不到 .codex？' : this.source === 'cli' ? '管理 CLI 命令' : '高级方式：Codex CLI')
          .fontSize(14).fontColor($r('app.color.secondary')).layoutWeight(1)
        Image($r('app.media.ic_next')).width(16).height(16)
          .rotate({ angle: (path ? this.showPath : this.advanced) ? 90 : 0 })
      }.width('100%')
    }.width('100%').height(42).padding({ left: 10, right: 10 }).backgroundColor(Color.Transparent)
    .hoverEffect(HoverEffect.Highlight).enabled(!this.busy)
    .accessibilityText(path ? (this.showPath ? '收起隐藏目录提示' : '展开隐藏目录提示') :
      (this.advanced ? '收起 CLI 命令' : '展开 CLI 命令'))
    .onClick(() => {
      if (path) {
        this.closeCli();
        this.showPath = !this.showPath;
      } else if (this.advanced) {
        this.closeCli();
      } else {
        this.showPath = false;
        this.advanced = true;
      }
      this.confirm = '';
    })
  }

  @Builder
  manualChoice() {
    Button(this.source === 'file' ? '手动选择原文件' : '手动选择 auth.json').height(40).fontSize(14).fontColor($r('app.color.accent'))
      .backgroundColor($r('app.color.wash')).hoverEffect(HoverEffect.Highlight).enabled(!this.busy)
      .accessibilityDescription(this.source === 'file' ? '只可重新授权原位置的文件' : '选择自定义位置的登录文件')
      .onClick(() => { this.chooseFile(true); })
  }

  @Builder
  options() {
    this.disclosure(true)
    if (this.showPath) {
      Text('默认位置为 ~/.codex/auth.json。在系统文件选择器中打开用户主目录，开启「显示隐藏文件」，进入 .codex 并选择 auth.json。若文件不存在，请先运行 codex login 登录。')
        .fontSize(14).lineHeight(22).padding(10).fontColor($r('app.color.secondary'))
    }
    this.disclosure(false)
    if (this.advanced) {
      this.caption('助手仅通过本机回环地址连接 Codex CLI，由 CLI 联网查询。启动命令会运行本地后台服务，退出助手不会停止服务。')
      this.caption('命令含配对校验值，不含登录令牌。请勿分享，仅在本机 zsh 终端粘贴执行，用后清理剪贴板。')
      Column({ space: 8 }) {
        Button(this.copied ? '再次复制启动命令' : '复制启动命令')
          .width('100%').height(40).fontSize(13).padding(4)
          .backgroundColor($r('app.color.wash')).fontColor($r('app.color.ink')).enabled(!this.busy)
          .hoverEffect(HoverEffect.Highlight).onClick(() => { this.copyCommand(false); })
        if (this.source === 'cli') {
          Button('复制停止命令').width('100%').height(40)
            .fontSize(13).padding(4).backgroundColor($r('app.color.wash')).fontColor($r('app.color.ink'))
            .enabled(!this.busy).hoverEffect(HoverEffect.Highlight).onClick(() => { this.copyCommand(true); })
        }
      }.width('100%')
      if (this.copied && this.refreshSeconds !== 0) {
        this.caption('执行启动命令后，等待自动同步或点击刷新。')
      }
    }
  }

  @Builder
  revokeAccess() {
    if (this.confirm === this.source) {
      Text(this.source === 'file' ? '解除后将停止读取文件，不会删除 auth.json。若已配对 CLI，将恢复使用该连接。' :
        '忘记连接不会停止 CLI。请先执行停止命令，再确认忘记。')
        .fontSize(14).lineHeight(22).fontColor($r('app.color.ink'))
      Flex({ wrap: FlexWrap.Wrap }) {
        Button('取消').margin({ right: 10, bottom: 6 }).height(38).fontSize(14)
          .backgroundColor($r('app.color.wash')).fontColor($r('app.color.ink')).enabled(!this.busy)
          .hoverEffect(HoverEffect.Highlight).onClick(() => { this.confirm = ''; })
        Button(this.source === 'file' ? '确认解除授权' : '确认忘记连接')
          .height(38).fontSize(14).fontColor($r('app.color.reverse'))
          .backgroundColor($r('app.color.critical')).enabled(!this.busy).hoverEffect(HoverEffect.Highlight).onClick(() => { this.forget(); })
      }
    } else {
      Button(this.source === 'file' ? '解除文件授权' : '忘记 CLI 连接')
        .fontSize(14).height(38).fontColor($r('app.color.secondary')).backgroundColor($r('app.color.rail'))
        .enabled(!this.busy).hoverEffect(HoverEffect.Highlight).onClick(() => { this.confirm = this.source; this.copied = false; this.note = ''; })
    }
  }

  private refreshLabel(): string {
    if (this.syncing) return '刷新中…';
    if (this.failure && this.source === 'file') return '重新读取并刷新';
    if (this.failure && this.source === 'cli') return '刷新当前 CLI';
    return this.errorStatus() ? '重试' : '刷新额度';
  }

  @Builder
  refreshAction() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 8 }) {
        if (this.syncing) {
          LoadingProgress().width(18).height(18).color($r('app.color.reverse'))
        } else {
          Image($r('app.media.ic_refresh_onaccent')).width(20).height(20)
            .accessibilityLevel('no')
        }
        Text(this.refreshLabel()).flexShrink(1)
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.reverse'))
      }
    }.padding({ left: this.contentWidth() < 320 ? 10 : 18, right: this.contentWidth() < 320 ? 10 : 18,
      top: 10, bottom: 10 }).constraintSize({ minHeight: 44, maxWidth: '100%' })
    .backgroundColor($r('app.color.accent')).hoverEffect(HoverEffect.Highlight).focusable(true)
    .enabled(!this.busy && !this.syncing).onClick(() => { this.retry(); })
  }

  @Builder
  authorizationFailure() {
    Column({ space: 6 }) {
      Text(`本次授权未完成：${message(this.failure)}`).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.critical'))
      this.caption(this.failure === 'grant' ? '请检查所选文件的只读权限，或手动选择 auth.json。' : this.hint(this.failure))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(12)
    .backgroundColor($r('app.color.rail'))
  }

  @Builder
  problem() {
    Column({ space: 6 }) {
      Text(message(this.errorStatus())).fontSize(17).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.critical'))
      this.caption(this.hint(this.errorStatus()))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  connection() {
    Column({ space: 16 }) {
      if (this.section === ShellPage.Overview && this.source === 'none') {
        this.groupTitle($r('app.media.ic_link_accent'), '连接 Codex')
      } else {
        this.groupTitle($r('app.media.ic_link_accent'), 'Codex 连接')
      }
      if (this.failure) {
        this.authorizationFailure()
      }
      if (this.errorStatus() && this.errorStatus() !== this.failure) {
        this.problem()
      }
      if (this.note && !this.advanced) {
        this.notice(this.note)
      }
      if (this.source === 'none' && this.reading.status === 'loading') {
        this.caption('正在读取连接信息…')
      } else if (this.source === 'none' && this.reading.status === 'storage') {
        this.refreshAction()
      } else {
        if (this.source !== 'none') {
          this.caption(`${this.source === 'file' ? '登录文件' : 'Codex CLI'} · ${this.stateLabel()}`)
          if (!this.needsGrant() && this.reading.status !== 'loading') {
            this.refreshAction()
          }
          if (this.source === 'cli') {
            this.caption('切换到登录文件不会停止 CLI。解除文件授权后，将优先恢复已有的 CLI 连接。')
          }
        }
        if (this.source !== 'file') {
          Text('请先在本机终端运行 codex login 完成登录。').fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text('默认登录文件：~/.codex/auth.json').fontSize(15).fontColor($r('app.color.ink'))
            .padding(12).width('100%').borderRadius(12).backgroundColor($r('app.color.rail'))
        }
        this.privacy()
        this.caption('本应用为非官方工具，与 OpenAI 无隶属关系。可在「设置 → Codex 连接」撤销授权。')
        if (this.source === 'file') {
          if (!this.needsGrant()) {
            Button(this.renew ? '收起重新授权' : '重新授权原文件').height(40).fontSize(14)
              .backgroundColor($r('app.color.wash')).fontColor($r('app.color.accent')).enabled(!this.busy)
              .hoverEffect(HoverEffect.Highlight).onClick(() => { this.renew = !this.renew; this.confirm = ''; })
          }
          if (this.needsGrant() || this.renew) {
            this.chooseButton()
            this.manualChoice()
          }
          this.caption('如需更换文件位置，请先解除授权。')
        } else {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            Column() { this.chooseButton() }.margin({ right: 12, bottom: 6 })
            Column() { this.manualChoice() }.margin({ bottom: 6 })
          }.width('100%')
          this.options()
        }
        if (this.section === ShellPage.Settings && this.source !== 'none') {
          Divider().color($r('app.color.line'))
          this.revokeAccess()
        }
      }
      if (this.note && this.advanced) {
        this.notice(this.note)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .padding(this.inset()).borderRadius(16).backgroundColor($r('app.color.surface'))
  }

  @Builder
  trayShortcut() {
    this.linkRow($r('app.media.ic_tray_accent'), '系统托盘驻留', this.traySummary(), ShellPage.Settings,
      this.trayWarning(), 'tray-setting')
  }

  private destination(target: ShellPage): string {
    return target === ShellPage.Settings ? '设置' : '用量概览';
  }

  @Builder
  linkRow(icon: Resource, title: string, detail: string, target: ShellPage, warning: boolean, setting: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 16 }) {
        Image(icon).width(24).height(24).accessibilityLevel('no')
        Column({ space: 4 }) {
          Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(detail).fontSize(14).lineHeight(20)
            .fontColor(warning ? $r('app.color.critical') : $r('app.color.secondary'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.contentWidth() >= 480) {
          Text(this.destination(target)).fontSize(14).fontColor($r('app.color.secondary'))
        }
        Image($r('app.media.ic_next')).width(16).height(16).accessibilityLevel('no')
      }.width('100%')
    }.width('100%').padding({ left: this.inset(), right: this.inset(), top: 16, bottom: 16 })
    .borderRadius(16).backgroundColor($r('app.color.surface')).hoverEffect(HoverEffect.Highlight).focusable(true)
    .accessibilityText(`${title}，${detail}，前往${this.destination(target)}`)
    .enabled(!this.busy && !this.savingTray).onClick(() => { this.navigate(target, setting); })
  }

  @Builder
  tools() {
    this.heading('桌面工具')
    if (this.reading.status === 'pair') {
      this.linkRow($r('app.media.ic_link_accent'), '先连接 Codex', '连接后即可在桌面查看额度', ShellPage.Overview, false, '')
    }
    Column({ space: 12 }) {
      this.groupTitle($r('app.media.ic_grid'), '桌面卡片')
      this.caption('在桌面查看剩余额度和重置时间，无需打开主窗口。')
      Button(this.showGuide ? '收起添加指南' : '查看添加指南').height(40).fontSize(15)
        .fontColor($r('app.color.accent')).backgroundColor($r('app.color.wash'))
        .hoverEffect(HoverEffect.Highlight).onClick(() => { this.showGuide = !this.showGuide; })
      if (this.showGuide) {
        Column({ space: 8 }) {
          this.caption('1. 打开系统「卡片管理」，找到「订阅用量助手」。')
          this.caption('2. 选择卡片样式并添加到桌面。')
          this.caption('3. 点击卡片右上角刷新，点击其他区域打开主窗口。')
        }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(12)
        .backgroundColor($r('app.color.rail'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .padding(this.inset()).borderRadius(16).backgroundColor($r('app.color.surface'))
    Column({ space: 12 }) {
      this.groupTitle($r('app.media.ic_pop'), '悬浮窗')
      this.caption('用可折叠的小窗查看额度，与主窗口共享刷新结果。')
      Button(this.opening ? '正在打开…' : '打开悬浮窗').height(40).fontSize(15)
        .fontColor($r('app.color.accent')).backgroundColor($r('app.color.wash'))
        .enabled(!this.opening).hoverEffect(HoverEffect.Highlight).onClick(() => { this.openFloat(); })
      if (this.note) {
        this.notice(this.note)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .padding(this.inset()).borderRadius(16).backgroundColor($r('app.color.surface'))
    this.trayShortcut()
  }

  @Builder
  floatAction() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_pop')).width(18).height(18)
          .accessibilityLevel('no')
        Text('悬浮窗').flexShrink(1).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
      }
    }.padding({ left: this.contentWidth() < 320 ? 10 : 16, right: this.contentWidth() < 320 ? 10 : 16,
      top: 10, bottom: 10 }).constraintSize({ minHeight: 44, maxWidth: '100%' })
    .backgroundColor($r('app.color.wash')).hoverEffect(HoverEffect.Highlight).focusable(true)
    .accessibilityText('打开悬浮窗').enabled(!this.opening).onClick(() => { this.openFloat(); })
  }

  @Builder
  quotaHeader() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, justifyContent: FlexAlign.SpaceBetween }) {
      Column({ space: 8 }) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          Text('Codex 订阅额度').fontSize(this.contentWidth() >= 520 ? 30 : 24)
            .fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            .constraintSize({ maxWidth: '100%' }).padding({ right: 8 })
          if (this.reading.status === 'ok' && !this.errorStatus() && this.reading.plan) {
            this.planTag()
          }
        }.width('100%')
        if (this.reading.status === 'ok' && !this.errorStatus()) {
          this.caption(this.stateLabel())
        }
      }.width(this.contentWidth() >= 624 ? this.contentWidth() - 296 : '100%').alignItems(HorizontalAlign.Start)
      if (!this.errorStatus() && (this.reading.status === 'ok' || this.reading.status === 'manual')) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
          justifyContent: this.contentWidth() >= 624 ? FlexAlign.End : FlexAlign.Start }) {
          Column() { this.floatAction() }.margin({ right: 8, bottom: 4, top: 4 })
          Column() { this.refreshAction() }.margin({ bottom: 4, top: 4 })
        }.width(this.contentWidth() >= 624 ? 288 : '100%').margin({ top: this.contentWidth() >= 624 ? 0 : 8 })
      }
    }.width('100%')
  }

  @Builder
  overview() {
    if (this.reading.status === 'pair' || (this.advanced && this.reading.status !== 'ok' &&
      this.reading.status !== 'manual') || (this.failure && this.source === 'none') || this.choosing) {
      Column({ space: 8 }) {
        this.heading('Codex 订阅额度')
        this.caption('查看各周期剩余额度与重置时间，也可同步到桌面卡片和悬浮窗。')
      }.width('100%').alignItems(HorizontalAlign.Start)
      this.connection()
    } else {
      this.quotaHeader()
      if (this.failure) {
        this.authorizationFailure()
      }
      if (this.note) {
        this.notice(this.note)
      }
      if (this.reading.status === 'loading') {
        Column({ space: 12 }) {
          LoadingProgress().width(36).height(36).color($r('app.color.accent'))
          this.caption('正在读取额度…')
        }.width('100%').padding(48).borderRadius(16).backgroundColor($r('app.color.surface'))
      } else if (this.errorStatus()) {
        Column({ space: 16 }) {
          this.problem()
          if (!this.needsGrant()) {
            this.refreshAction()
          } else {
            this.privacy()
            this.chooseButton()
            this.manualChoice()
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
        .padding(this.inset()).borderRadius(16).backgroundColor($r('app.color.surface'))
        this.linkRow($r('app.media.ic_settings'), '管理 Codex 连接', '检查授权与登录方式', ShellPage.Settings, false, '')
      } else {
        if (this.reading.status === 'manual') {
          this.notice('点击「刷新额度」获取最新用量并同步到桌面卡片。')
        } else {
          Meters()
        }
        Column({ space: 8 }) {
          Text('同步与驻留').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Column() {
            this.linkRow($r('app.media.ic_clock'), '刷新频率',
              frequencyLabel(this.refreshSeconds), ShellPage.Settings, false, `frequency-${this.refreshSeconds}`)
            Divider().color($r('app.color.line')).margin({ left: this.inset() + 40, right: this.inset() })
            this.trayShortcut()
          }.width('100%').borderRadius(16).backgroundColor($r('app.color.surface'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
  }

  build() {
    Row() {
      if (this.widthVp >= 840) {
        this.sidebar()
      }
      Column() {
        if (this.widthVp < 840) {
          this.tabs()
        }
        Scroll(this.scroll) {
          Column({ space: this.contentWidth() >= 540 ? 24 : 16 }) {
            if (this.section === ShellPage.Settings) {
              this.heading('设置')
              this.frequencySettings()
              this.connection()
            } else if (this.section === ShellPage.Tools) {
              this.tools()
            } else {
              if (!this.trayBusy && !this.savingTray && this.trayError &&
                (this.errorStatus() || this.choosing || (this.reading.status !== 'ok' && this.reading.status !== 'manual'))) {
                this.notice(this.trayError)
              }
              this.overview()
            }
          }.width('100%').constraintSize({ maxWidth: 960 }).alignItems(HorizontalAlign.Start)
          .padding({ top: this.contentWidth() >= 540 ? 32 : 16, bottom: 40 })
        }.align(Alignment.Top).width('100%').layoutWeight(1).padding({ left: this.gutter(), right: this.gutter() })
      }.height('100%').layoutWeight(1)
      .onAreaChange((_old: Area, area: Area) => { this.paneVp = Number(area.width); })
    }.width('100%').height('100%').backgroundColor($r('app.color.start_window_background'))
    .onKeyEvent((event: KeyEvent) => {
      if (event.type === KeyType.Down && event.keyCode === KeyCode.KEYCODE_ESCAPE && this.onBackPress()) {
        event.stopPropagation();
      }
    })
    .onAreaChange((_old: Area, area: Area) => {
      this.widthVp = Number(area.width);
      this.heightVp = Number(area.height);
    })
  }
}
