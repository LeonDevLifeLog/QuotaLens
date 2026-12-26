import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { pickLogin } from '../model/LoginPicker';
import { Monitor } from '../model/Monitor';
import { Tray } from '../model/Tray';
import { clock, message, Reading } from '../model/Quota';
import { Meters, ToolButton } from './Meters';

interface RefreshChoice {
  seconds: number;
  name: string;
  interval: string;
}

const REFRESH_CHOICES: RefreshChoice[] = [
  { seconds: 0, name: '纯手动', interval: '仅点击刷新' },
  { seconds: 30, name: '实时', interval: '每 30 秒' },
  { seconds: 60, name: '标准（默认）', interval: '每 1 分钟' },
  { seconds: 300, name: '节能', interval: '每 5 分钟' },
  { seconds: 900, name: '低频', interval: '每 15 分钟' }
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
  @State settings: boolean = false;
  @State note: string = '';
  @State copied: boolean = false;
  @State busy: boolean = false;
  @State confirm: string = '';
  @State advanced: boolean = false;
  @State renew: boolean = false;
  @State showPath: boolean = false;
  @State showGuide: boolean = false;
  private scroll: Scroller = new Scroller();

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  onPageShow(): void { Monitor.show(this.host()); }
  onPageHide(): void { Monitor.hide(); }

  private onSourceChanged(): void {
    this.renew = false;
    this.confirm = '';
  }

  private onReading(): void {
    if (!this.choosing && this.copied && this.reading.status === 'ok') {
      this.showSettings(false);
    }
  }

  private showSettings(value: boolean): void {
    this.scroll.scrollEdge(Edge.Top);
    this.settings = value;
    this.frequencyFailed = false;
    this.showGuide = false;
    this.showPath = false;
    this.renew = false;
    this.confirm = '';
    this.failure = '';
    this.copied = false;
    this.advanced = false;
    this.note = '';
  }

  private frequencyLabel(): string {
    const current = REFRESH_CHOICES.find((choice: RefreshChoice) => choice.seconds === this.refreshSeconds);
    return current ? `当前 · ${current.name}` : '';
  }

  private async saveFrequency(seconds: number): Promise<void> {
    if (this.busy || seconds === this.refreshSeconds) return;
    this.busy = true;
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

  private scheduleText(): string {
    if (this.refreshSeconds === 0) {
      return '纯手动模式仅在点击刷新时查询，结果同步到桌面卡片。开启托盘驻留也不会自动查询。';
    }
    const windows = '主窗口和悬浮窗共用刷新频率。两个窗口都关闭后，';
    return windows + (this.trayEnabled ? '余量仍按所选频率同步桌面卡片。' : '桌面卡片仅由系统约每 30 分钟调度一次。');
  }

  private async chooseFile(manual: boolean): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.choosing = true;
    this.confirm = '';
    this.note = '';
    this.copied = false;
    try {
      const ctx = this.host();
      const uri = await pickLogin(ctx, manual);
      if (!uri) {
        this.note = '已取消，授权未更改。';
        return;
      }
      this.failure = await Monitor.connect(ctx, uri);
      this.renew = false;
      if (!this.failure) this.showSettings(false);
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
    if (this.busy || this.syncing) return;
    this.note = '';
    this.failure = '';
    this.renew = false;
    this.confirm = '';
    try {
      await Monitor.refresh(this.host());
    } catch {
      this.note = '刷新失败，请稍后重试。';
    }
  }

  private async openFloat(): Promise<void> {
    this.note = '';
    try {
      const want: Want = { bundleName: this.host().abilityInfo.bundleName, abilityName: 'FloatAbility' };
      await this.host().startAbility(want);
    } catch {
      this.note = '无法打开悬浮窗，请检查系统多窗支持';
    }
  }

  private async copyCommand(stop: boolean): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      this.confirm = '';
      this.failure = '';
      const command = await Monitor.command(this.host(), stop);
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, command);
      await pasteboard.getSystemPasteboard().setData(data);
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
        Monitor.refresh(this.host());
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
      this.showSettings(false);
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
      case 'format': return '请确认选择的是 Codex 登录生成的 auth.json，而不是其他 JSON 文件。';
      case 'auth': return '登录可能已过期。请在终端运行 codex login，登录后重试。';
      case 'forbidden': return '请确认当前账号有权使用 Codex，必要时运行 codex login 切换账号。';
      case 'limited': return '请求过于频繁，请稍后再试。';
      case 'network': return '请检查网络能否访问 chatgpt.com，然后重试。';
      case 'unavailable': return '当前账号没有返回订阅额度，请检查登录方式和套餐。';
      case 'denied': return '请检查本机端口是否被占用，必要时忘记 CLI 连接后重新设置。';
      case 'invalid': return '额度响应异常，请稍后重试。';
      case 'storage': return '请检查应用的本机存储后重试。';
      case 'timeout': return '查询超时，请检查连接后重试。';
      case 'offline': return '请检查 CLI 是否运行。若已停止，可展开下方命令重新启动，然后重试。';
      default: return '暂时无法查询额度，请稍后重试。';
    }
  }

  private fileAction(): string {
    if (this.choosing) return '正在授权…';
    if (this.source === 'file') return '一键重新授权原文件';
    return this.source === 'cli' ? '一键切换至登录文件' : '一键连接 Codex';
  }

  private needsGrant(): boolean {
    return this.reading.status === 'grant' || this.failure === 'grant';
  }

  private gutter(): number {
    return this.widthVp >= 760 ? 40 : this.widthVp >= 500 ? 26 : 16;
  }

  @Builder
  topBar() {
    Row({ space: 8 }) {
      if (this.settings) {
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 6 }) {
            Image($r('app.media.ic_back')).width(20).height(20)
            Text('返回').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          }
        }.height(40).padding({ left: 8, right: 14 }).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).accessibilityText('返回首页').enabled(!this.busy)
        .onClick(() => { this.showSettings(false); })
      } else {
        Image($r('app.media.mark')).width(32).height(32).accessibilityLevel('no')
        Text('余量').fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      }
      Blank()
      if (this.syncing) {
        LoadingProgress().width(24).height(24).margin({ left: 5, right: 5 })
          .color($r('app.color.accent')).accessibilityText('正在刷新额度')
      } else {
        ToolButton({ hint: '刷新额度', inactive: this.busy || this.reading.status === 'pair',
          action: () => { this.retry(); } })
      }
      if (this.widthVp >= 480) {
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 7 }) {
            Image($r('app.media.ic_pop')).width(18).height(18)
            Text('悬浮窗').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          }
        }.height(38).padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).accessibilityText('打开悬浮窗').onClick(() => { this.openFloat(); })
      } else {
        ToolButton({ glyph: $r('app.media.ic_pop'), hint: '打开悬浮窗', action: () => { this.openFloat(); } })
      }
      if (!this.settings) {
        ToolButton({ glyph: $r('app.media.ic_settings'), hint: '设置', inactive: this.busy,
          action: () => { this.showSettings(true); } })
      }
    }.width('100%').constraintSize({ maxWidth: 920 }).height(this.widthVp >= 600 ? 78 : 62)
  }

  @Builder
  frequencyChoice(choice: RefreshChoice) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 5 }) {
        Text(choice.name).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(this.refreshSeconds === choice.seconds ? $r('app.color.reverse') : $r('app.color.ink'))
        Text(choice.interval).fontSize(13)
          .fontColor(this.refreshSeconds === choice.seconds ? $r('app.color.reverse') : $r('app.color.secondary'))
      }
    }.width('100%').constraintSize({ minHeight: 68 }).padding(6).borderRadius(16)
    .backgroundColor(this.refreshSeconds === choice.seconds ? $r('app.color.accent') : $r('app.color.rail'))
    .hoverEffect(HoverEffect.Highlight).focusable(true).defaultFocus(this.refreshSeconds === choice.seconds)
    .enabled(!this.busy)
    .accessibilityText(`${choice.name}，${choice.interval}${this.refreshSeconds === choice.seconds ? '，当前选择' : ''}`)
    .onClick(() => { this.saveFrequency(choice.seconds); })
  }

  @Builder
  scheduleHint() {
    Text(this.scheduleText()).fontSize(14).lineHeight(22).fontColor($r('app.color.secondary'))
    if (this.trayEnabled) {
      Text('单击托盘图标打开余量，右键可刷新，选择系统「退出」可结束本次驻留。').fontSize(14).fontColor($r('app.color.secondary'))
    }
  }

  @Builder
  traySetting() {
    Row({ space: 10 }) {
      Text('系统托盘驻留').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).layoutWeight(1)
      if (this.savingTray || this.trayBusy) {
        LoadingProgress().width(18).height(18).color($r('app.color.accent')).accessibilityText('正在更新托盘设置')
      }
      ForEach([this.traySwitchKey], (key: number) => {
        Toggle({ type: ToggleType.Switch, isOn: this.trayEnabled })
          .selectedColor($r('app.color.accent')).focusable(true).accessibilityText('系统托盘驻留')
          .enabled(!this.busy && !this.trayBusy && !this.savingTray)
          .onChange((value: boolean) => { this.saveTray(value); })
      }, (key: number) => key.toString())
    }.width('100%')
    if (!this.savingTray && !this.trayBusy && (this.trayError || this.traySaveFailed)) {
      Text(this.trayError || '未能更改托盘驻留设置，请稍后重试。').fontSize(14).fontColor($r('app.color.critical'))
    }
  }

  @Builder
  frequencySettings() {
    Column({ space: 16 }) {
      Row({ space: 10 }) {
        Text('刷新频率').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text(this.savingFrequency ? '正在保存…' : this.frequencyLabel())
          .fontSize(14).fontColor($r('app.color.accent'))
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        ForEach(REFRESH_CHOICES, (choice: RefreshChoice) => {
          Column() {
            this.frequencyChoice(choice)
          }.width(this.widthVp >= 640 ? '19%' : choice.seconds === 0 ? '100%' : '49%')
          .margin({ bottom: this.widthVp >= 640 ? 0 : 6 })
        }, (choice: RefreshChoice) => choice.seconds.toString())
      }.width('100%')
      if (this.frequencyFailed) {
        Text('刷新频率保存失败，已保留原设置。请重新选择。').fontSize(14).fontColor($r('app.color.critical'))
      }
      this.traySetting()
      this.scheduleHint()
    }.width('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
    .padding(this.widthVp >= 600 ? 32 : 18).borderRadius(26).backgroundColor($r('app.color.surface'))
  }

  @Builder
  chooseButton() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 9 }) {
        if (this.choosing) {
          LoadingProgress().width(18).height(18).color($r('app.color.reverse'))
        } else {
          Image($r('app.media.ic_link')).width(18).height(18)
        }
        Text(this.fileAction()).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.reverse'))
      }
    }.height(48).padding({ left: 24, right: 24 }).backgroundColor($r('app.color.accent'))
    .hoverEffect(HoverEffect.Highlight).enabled(!this.busy).focusable(true).defaultFocus(!this.settings && this.source === 'none')
    .accessibilityText(this.fileAction()).accessibilityDescription('确认只读授权单个 Codex 登录文件')
    .onClick(() => { this.chooseFile(false); })
  }

  @Builder
  welcomeAction() {
    if (this.reading.status === 'manual') {
      Button(this.syncing ? '正在刷新…' : '刷新额度').height(48).padding({ left: 28, right: 28 })
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.reverse'))
        .backgroundColor($r('app.color.accent')).hoverEffect(HoverEffect.Highlight)
        .enabled(!this.busy && !this.syncing).defaultFocus(true).onClick(() => { this.retry(); })
    } else {
      this.chooseButton()
      Text(this.refreshSeconds === 0 ? '一次授权，重启后点击刷新即可' : '一次授权，重启后自动读取').fontSize(14)
        .fontColor(this.widthVp >= 700 ? $r('app.color.skySoft') : $r('app.color.secondary'))
    }
  }

  @Builder
  welcome() {
    Stack({ alignContent: Alignment.Start }) {
      Image($r('app.media.summit')).width('100%').aspectRatio(2.5).objectFit(ImageFit.Fill)
        .accessibilityLevel('no')
      Column({ space: this.widthVp >= 700 ? 14 : 6 }) {
        Text(this.reading.status === 'loading' ? '余量' : this.reading.status === 'manual' ? '手动刷新' : '连接 Codex')
          .fontSize(this.widthVp >= 850 ? 42 : this.widthVp >= 540 ? 32 : 22)
          .fontWeight(FontWeight.Bold).fontColor($r('app.color.skyInk'))
        if (this.reading.status === 'loading') {
          Text('正在连接…').fontSize(15).fontColor($r('app.color.skySoft'))
        } else {
          Text(this.reading.status === 'manual' ? message('manual') :
            this.widthVp >= 620 ? '随时查看剩余额度与重置时间' : '查看剩余额度')
            .fontSize(this.widthVp >= 620 ? 17 : 14).fontColor($r('app.color.skySoft'))
          if (this.widthVp >= 700) {
            Column({ space: 10 }) {
              this.welcomeAction()
            }.margin({ top: 8 })
          }
        }
      }.alignItems(HorizontalAlign.Start).width('48%').padding({ left: '5%' }).translate({ y: '-6%' })
    }.width('100%').borderRadius(26).clip(true)
    if (this.reading.status !== 'loading' && this.widthVp < 700) {
      Column({ space: 10 }) {
        this.welcomeAction()
      }
    }
  }

  @Builder
  privacy() {
    Row({ space: 10 }) {
      Image($r('app.media.ic_shield')).width(20).height(20)
        .accessibilityLevel('no')
      Column({ space: 6 }) {
        Text('只读持久授权 · 只保存文件位置 · 无需后台服务')
          .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text('不缓存令牌。令牌仅发送至 chatgpt.com 查询 Codex 额度。')
          .fontSize(14).fontColor($r('app.color.secondary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.alignItems(VerticalAlign.Top).width('100%')
  }

  @Builder
  disclosure(path: boolean) {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 8 }) {
        Text(path ? '找不到 .codex？' : this.source === 'cli' ? '管理 CLI 命令' : '其他方式：Codex CLI')
          .fontSize(14).fontColor($r('app.color.secondary')).layoutWeight(1)
        Image($r('app.media.ic_next')).width(16).height(16)
          .rotate({ angle: (path ? this.showPath : this.advanced) ? 90 : 0 })
      }.width('100%')
    }.width('100%').height(42).padding({ left: 10, right: 10 }).backgroundColor(Color.Transparent)
    .hoverEffect(HoverEffect.Highlight).enabled(!this.busy)
    .accessibilityText(path ? (this.showPath ? '收起隐藏目录提示' : '展开隐藏目录提示') :
      (this.advanced ? '收起 CLI 命令' : '展开 CLI 命令'))
    .onClick(() => {
      if (path) this.showPath = !this.showPath;
      else this.advanced = !this.advanced;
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
    this.manualChoice()
    this.disclosure(true)
    if (this.showPath) {
      Text('默认位置为 ~/.codex/auth.json。在系统文件选择器中打开用户主目录，开启「显示隐藏文件」，进入 .codex 并选择 auth.json。若文件不存在，请先运行 codex login 登录。')
        .fontSize(14).lineHeight(22).padding(10).fontColor($r('app.color.secondary'))
    }
    if (this.source !== 'file') {
      this.disclosure(false)
    }
    if (this.source !== 'file' && this.advanced) {
      Text('仅在使用旧版连接时需要。复制命令后，在本机 zsh 终端粘贴并按回车执行。')
        .fontSize(14).fontColor($r('app.color.secondary')).lineHeight(22)
      Row({ space: 10 }) {
        Button(this.copied ? '再次复制启动命令' : '复制启动命令')
          .layoutWeight(1).height(40).fontSize(13).padding(4)
          .backgroundColor($r('app.color.wash')).fontColor($r('app.color.ink')).enabled(!this.busy)
          .onClick(() => { this.copyCommand(false); })
        if (this.source === 'cli') {
          Button('复制停止命令').layoutWeight(1).height(40)
            .fontSize(13).padding(4).backgroundColor($r('app.color.wash')).fontColor($r('app.color.ink'))
            .enabled(!this.busy).onClick(() => { this.copyCommand(true); })
        }
      }.width('100%')
      if (this.copied && this.refreshSeconds !== 0) {
        Text('执行启动命令后，请点击刷新查看额度。').fontSize(13).fontColor($r('app.color.accent'))
      }
    }
  }

  @Builder
  revokeAccess() {
    if (this.confirm === this.source) {
      Text(this.source === 'file' ? '解除后将停止读取文件，不会删除 auth.json。若已配对 CLI，将恢复使用该连接。' :
        '忘记连接不会停止 CLI。请先执行停止命令，再确认忘记。')
        .fontSize(14).lineHeight(22).fontColor($r('app.color.ink'))
      Row({ space: 10 }) {
        Button('取消').height(38).fontSize(14)
          .backgroundColor($r('app.color.wash')).fontColor($r('app.color.ink')).enabled(!this.busy)
          .onClick(() => { this.confirm = ''; })
        Button(this.source === 'file' ? '确认解除授权' : '确认忘记连接')
          .height(38).fontSize(14).fontColor($r('app.color.reverse'))
          .backgroundColor($r('app.color.critical')).enabled(!this.busy).onClick(() => { this.forget(); })
      }
    } else {
      Button(this.source === 'file' ? '解除文件授权' : '忘记 CLI 连接')
        .fontSize(14).height(38).fontColor($r('app.color.secondary')).backgroundColor($r('app.color.rail'))
        .enabled(!this.busy).onClick(() => { this.confirm = this.source; this.copied = false; })
    }
  }

  @Builder
  rememberedLogin() {
    Text('已记住登录文件').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
    if (!this.needsGrant()) {
      Button(this.syncing ? '正在刷新…' : '重新读取并刷新').height(44).fontSize(15)
        .backgroundColor($r('app.color.accent')).fontColor($r('app.color.reverse'))
        .hoverEffect(HoverEffect.Highlight).enabled(!this.busy && !this.syncing).onClick(() => { this.retry(); })
    }
    this.privacy()
    if (this.settings && !this.needsGrant()) {
      Button(this.renew ? '收起重新授权' : '需要重新授权？').height(38).fontSize(14)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.accent')).enabled(!this.busy)
        .hoverEffect(HoverEffect.Highlight).onClick(() => { this.renew = !this.renew; this.confirm = ''; })
    }
    if (this.needsGrant() || this.renew) {
      this.chooseButton()
      this.manualChoice()
    }
    Text('如需更换文件位置，请先解除授权。').fontSize(14).fontColor($r('app.color.secondary'))
    this.revokeAccess()
  }

  @Builder
  connection() {
    if (!this.settings && !this.failure && this.source !== 'file' && this.reading.status === 'pair') {
      this.welcome()
      Column({ space: 6 }) {
        Column() { this.privacy() }.padding(10).width('100%')
        this.options()
      }.width('100%').constraintSize({ maxWidth: 600 }).alignItems(HorizontalAlign.Start)
    } else {
      Column({ space: 18 }) {
        Text(this.settings || this.source === 'file' ? 'Codex 连接' : '连接 Codex')
          .fontSize(this.settings ? 20 : 28).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        if (this.failure || (this.reading.status !== 'ok' && this.reading.status !== 'pair' &&
          this.reading.status !== 'manual' && this.reading.status !== 'loading')) {
          Column({ space: 10 }) {
            Text(message(this.failure || this.reading.status)).fontSize(18).fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
            Text(this.hint(this.failure || this.reading.status)).fontSize(15).lineHeight(23)
              .fontColor($r('app.color.secondary'))
            if (!this.failure && this.source !== 'file') {
              Button(this.syncing ? '正在重试…' : '重试').height(38).fontSize(14)
                .backgroundColor($r('app.color.wash')).fontColor($r('app.color.accent'))
                .enabled(!this.busy && !this.syncing).onClick(() => { this.retry(); })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        if (this.source === 'file') {
          this.rememberedLogin()
        } else {
          if (this.source === 'cli') {
            Text('当前连接 · Codex CLI').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            Text('切换至文件不会停止 CLI。解除文件授权后，可恢复已有的 CLI 连接。')
              .fontSize(14).lineHeight(22).fontColor($r('app.color.secondary'))
          }
          this.privacy()
          Text('默认位置：~/.codex/auth.json').fontSize(15).fontColor($r('app.color.secondary'))
          this.chooseButton()
          Column({ space: 6 }) {
            this.options()
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        if (this.settings && this.source === 'cli') {
          this.revokeAccess()
        }
      }.width('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
      .padding(this.widthVp >= 600 ? 32 : 18).borderRadius(26).backgroundColor($r('app.color.surface'))
    }
  }

  @Builder
  miniature(card: boolean) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Image($r('app.media.peak_tile')).width(card ? 58 : 46).height(card ? 58 : 46)
        .objectFit(ImageFit.Fill).borderRadius(card ? 15 : 12).clip(true)
        .margin({ right: card ? 0 : 14, bottom: card ? 0 : 12 })
      if (card) {
        Image($r('app.media.ic_grid')).width(16).height(16)
          .margin({ right: 34, bottom: 33 })
      } else {
        Row({ space: 4 }) {
          Circle().width(5).height(5).fill($r('app.color.accent'))
          Image($r('app.media.ic_pop')).width(16).height(16)
        }.width(42).height(28).justifyContent(FlexAlign.Center).borderRadius(9)
        .backgroundColor($r('app.color.surface')).shadow({ radius: 9, offsetY: 3, color: $r('app.color.shadow') })
      }
    }.accessibilityLevel('no-hide-descendants')
  }

  @Builder
  shortcut(card: boolean) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 14 }) {
        this.miniature(card)
        Column({ space: 6 }) {
          Text(card ? '桌面卡片' : '悬浮窗').fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          Text(card ? (this.showGuide ? '收起添加指南' : '查看添加指南') : '打开可折叠的小窗')
            .fontSize(14).fontColor($r('app.color.secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Image($r('app.media.ic_next')).width(18).height(18)
          .rotate({ angle: card && this.showGuide ? 90 : 0 })
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 100 }).padding(18).borderRadius(22)
    .backgroundColor($r('app.color.surface')).hoverEffect(HoverEffect.Highlight)
    .accessibilityText(card ? (this.showGuide ? '收起桌面卡片添加指南' : '展开桌面卡片添加指南') : '打开悬浮窗')
    .onClick(() => {
      if (card) this.showGuide = !this.showGuide;
      else this.openFloat();
    })
  }

  @Builder
  guide() {
    Column({ space: 9 }) {
      Text('在桌面查看余量').fontWeight(FontWeight.Bold).fontSize(17).fontColor($r('app.color.ink'))
      Text('打开系统「卡片管理」，找到「余量」，选择卡片样式并添加到桌面。')
        .fontSize(15).lineHeight(23).fontColor($r('app.color.ink'))
      this.scheduleHint()
      Text('点右上角刷新，点卡片其他区域打开余量。').fontSize(14).fontColor($r('app.color.secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(22).borderRadius(22)
    .backgroundColor($r('app.color.wash'))
  }

  @Builder
  syncTime() {
    Text(this.syncing ? '正在同步…' : this.reading.time ? `${clock(this.reading.time)} 更新` : '已连接')
      .fontSize(14).fontColor($r('app.color.secondary'))
  }

  @Builder
  overview() {
    Column({ space: 6 }) {
      Row({ space: 12 }) {
        Text('Codex 额度').fontSize(this.widthVp >= 500 ? 30 : 24).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        if (this.reading.plan) {
          Text(this.reading.plan).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
            .padding({ left: 12, right: 12, top: 5, bottom: 5 }).backgroundColor($r('app.color.wash'))
            .borderRadius(20).constraintSize({ maxWidth: '36%' }).accessibilityText(`套餐 ${this.reading.plan}`)
        }
        if (this.widthVp >= 500) {
          Blank()
          this.syncTime()
        }
      }.width('100%')
      if (this.widthVp < 500) {
        this.syncTime()
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    if (this.reading.status === 'manual') {
      this.welcome()
    } else {
      Meters()
    }
    if (this.widthVp >= 680) {
      Row({ space: 18 }) {
        Column() { this.shortcut(true) }.layoutWeight(1)
        Column() { this.shortcut(false) }.layoutWeight(1)
      }.width('100%')
      if (this.showGuide) {
        this.guide()
      }
    } else {
      this.shortcut(true)
      if (this.showGuide) {
        this.guide()
      }
      this.shortcut(false)
    }
  }

  build() {
    Column() {
      this.topBar()
      if (!this.settings && !this.trayBusy && !this.savingTray && this.trayError) {
        Text(this.trayError).fontSize(14).fontColor($r('app.color.ink')).padding(12)
          .backgroundColor($r('app.color.wash')).borderRadius(18)
      }
      if (this.note) {
        Text(this.note).fontSize(14).fontColor($r('app.color.ink')).padding(12)
          .backgroundColor($r('app.color.wash')).borderRadius(18)
      }
      Scroll(this.scroll) {
        Column({ space: this.widthVp >= 680 ? 22 : 14 }) {
          if (this.settings) {
            Text('设置').width('100%').constraintSize({ maxWidth: 680 }).fontSize(28)
              .fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            this.frequencySettings()
            this.connection()
          } else if (this.reading.status === 'loading') {
            this.welcome()
          } else if (this.failure !== '' || (this.reading.status !== 'ok' && this.reading.status !== 'manual')) {
            this.connection()
          } else {
            this.overview()
          }
        }.width('100%').constraintSize({ maxWidth: 920 }).padding({ top: this.widthVp >= 680 ? 20 : 10, bottom: 40 })
      }.align(Alignment.Top).width('100%').layoutWeight(1)
    }.width('100%').height('100%').padding({ left: this.gutter(), right: this.gutter() })
    .backgroundColor($r('app.color.start_window_background'))
    .onAreaChange((_old: Area, area: Area) => { this.widthVp = Number(area.width); })
  }
}
