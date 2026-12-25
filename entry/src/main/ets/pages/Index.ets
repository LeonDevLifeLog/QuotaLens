import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { Monitor } from '../model/Monitor';
import { clock, message, Reading } from '../model/Quota';
import { Meters, ToolButton } from './Meters';

@Entry
@Component
struct Index {
  @StorageProp('reading') @Watch('onReading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  @State widthVp: number = 0;
  @State settings: boolean = false;
  @State note: string = '';
  @State copied: boolean = false;
  @State busy: boolean = false;
  @State confirm: boolean = false;
  @State advanced: boolean = false;

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  onPageShow(): void { Monitor.show(this.host()); }
  onPageHide(): void { Monitor.hide(); }

  private onReading(): void {
    if (this.copied && this.reading.status === 'ok') {
      this.showSettings(false);
    }
  }

  private showSettings(value: boolean): void {
    this.settings = value;
    this.confirm = false;
    this.copied = false;
    this.advanced = false;
    this.note = '';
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
      const command = await Monitor.command(this.host(), stop);
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, command);
      await pasteboard.getSystemPasteboard().setData(data);
      this.note = stop ? '已复制停止命令，请在终端执行。' : this.advanced ? '已复制启动命令。' : '';
      this.copied = !stop && !this.advanced;
      Monitor.refresh(this.host());
    } catch {
      this.note = '无法复制命令，请检查剪贴板和应用存储后重试。';
    } finally {
      this.busy = false;
    }
  }

  private async forget(): Promise<void> {
    this.busy = true;
    try {
      await Monitor.forget(this.host());
      this.showSettings(false);
    } catch {
      this.note = '无法清除连接，请重试。';
    } finally {
      this.busy = false;
    }
  }

  private hint(): string {
    switch (this.reading.status) {
      case 'auth': return '在终端运行 codex login，然后刷新额度。';
      case 'unavailable': return '当前账号没有返回订阅额度，请检查 Codex 的登录方式和套餐。';
      case 'denied': return '请检查本机端口是否被占用，必要时忘记连接后重新设置。';
      case 'invalid': return '本机响应异常，请检查 Codex CLI 版本和端口占用。';
      case 'storage': return '请检查应用的本机存储后重试。';
      case 'upstream': return '暂时无法获取额度，请检查网络。稍后会自动刷新。';
      case 'timeout': return '本机响应超时，正在自动重试。';
      case 'offline': return '正在自动重连。如果刚重启过电脑，请重新运行启动命令。';
      case 'ok': return '已连接本机 Codex CLI。打开余量或悬浮窗时，每分钟刷新一次。';
      default: return '使用这台电脑上已登录的 Codex CLI，无需再登录或输入配对码。';
    }
  }

  @Builder
  icon(glyph: Resource, size: number) {
    Image(glyph).width(size).height(size).fillColor($r('app.color.secondary'))
  }

  @Builder
  nav(isSettings: boolean) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 9 }) {
        this.icon(isSettings ? $r('app.media.ic_link') : $r('app.media.ic_chart'), 17)
        Text(isSettings ? '本机连接' : '额度概览').fontSize(14).fontColor($r('app.color.ink'))
          .fontWeight(this.settings === isSettings ? FontWeight.Medium : FontWeight.Regular)
      }.width('100%')
    }.width('100%').height(36).borderRadius(7).padding({ left: 11, right: 10 })
    .backgroundColor(this.settings === isSettings ? $r('app.color.track') : Color.Transparent)
    .onClick(() => { this.showSettings(isSettings); })
  }

  @Builder
  side() {
    Column({ space: 4 }) {
      Row({ space: 9 }) {
        Image($r('app.media.mark')).width(26).height(26)
        Text('余量').fontWeight(FontWeight.Bold).fontSize(18).fontColor($r('app.color.ink'))
      }.width('100%').height(52).padding({ left: 8 }).margin({ bottom: 14 })
      this.nav(false)
      this.nav(true)
      Blank()
      Divider().color($r('app.color.line'))
      Row({ space: 8 }) {
        Circle().width(7).height(7).fill(this.reading.status === 'ok' ? $r('app.color.accent') : $r('app.color.low'))
        Text(this.reading.status === 'ok' ? 'Codex 已连接' : message(this.reading.status))
          .fontSize(12).fontColor($r('app.color.secondary')).maxLines(1)
      }.height(46).width('100%').padding({ left: 10 })
    }.width(176).height('100%').padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor($r('app.color.rail'))
  }

  @Builder
  topBar() {
    Row({ space: 5 }) {
      if (this.widthVp < 730) {
        ToolButton({ glyph: this.settings ? $r('app.media.ic_chart') : $r('app.media.ic_link'),
          hint: this.settings ? '额度概览' : '本机连接', action: () => { this.showSettings(!this.settings); } })
      }
      if (this.widthVp >= 460) {
        Text('Codex').fontSize(14).fontColor($r('app.color.secondary'))
        this.icon($r('app.media.ic_next'), 15)
      }
      Text(this.settings ? '本机连接' : '额度概览').fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink')).maxLines(1)
      Blank()
      ToolButton({ hint: '刷新额度', inactive: this.syncing, action: () => { Monitor.refresh(this.host()); } })
      Button({ type: ButtonType.Normal }) {
        Row({ space: 7 }) {
          this.icon($r('app.media.ic_pop'), 15)
          Text('悬浮窗').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        }
      }.height(32).padding({ left: 11, right: 11 }).backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.line'), radius: 7 }).onClick(() => { this.openFloat(); })
    }.width('100%').height(56).padding({ left: this.widthVp >= 730 ? 24 : 10, right: 15 })
    .backgroundColor($r('app.color.surface'))
  }

  @Builder
  connection() {
    Column({ space: 15 }) {
      Row({ space: 10 }) {
        Image($r('app.media.mark')).width(27).height(27)
        Text(this.reading.status === 'ok' ? 'Codex CLI' : message(this.reading.status))
          .fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      }.width('100%')
      Text(this.hint()).fontSize(14).lineHeight(22).fontColor($r('app.color.secondary'))
      if (this.reading.status === 'pair' || this.reading.status === 'offline') {
        Divider().color($r('app.color.line'))
        Text('在本机 zsh 终端粘贴启动命令并按回车。连接成功后，可以关闭终端。')
          .fontSize(14).lineHeight(22).fontColor($r('app.color.ink'))
        Button(this.copied ? '已复制，再次复制' : '复制启动命令', { type: ButtonType.Normal })
          .height(36).borderRadius(7).backgroundColor($r('app.color.ink')).fontColor($r('app.color.reverse'))
          .fontSize(14).enabled(!this.busy).onClick(() => { this.copyCommand(false); })
        if (this.copied) {
          Text('等待命令执行，每 5 秒自动检查连接。').fontSize(13).fontColor($r('app.color.accent'))
        }
      } else if (this.reading.status === 'ok') {
        Button('查看额度', { type: ButtonType.Normal }).height(34).borderRadius(7).fontSize(14)
          .fontColor($r('app.color.accent')).backgroundColor($r('app.color.wash'))
          .onClick(() => { this.showSettings(false); })
      }
      if (this.settings && this.reading.status !== 'pair') {
        Divider().color($r('app.color.line'))
        Button(this.advanced ? '收起管理选项' : '管理启动与连接', { type: ButtonType.Normal })
          .height(30).padding(0).fontSize(13).fontColor($r('app.color.accent')).backgroundColor(Color.Transparent)
          .onClick(() => { this.advanced = !this.advanced; this.confirm = false; })
        if (this.advanced) {
          Text('命令在本机后台启动 Codex 自带的接口。若要随终端恢复，可将启动命令单独一行加入 ~/.zshrc。取消时删除该行，再执行停止命令。')
            .fontSize(13).lineHeight(21).fontColor($r('app.color.secondary'))
          Row({ space: 8 }) {
            Button('复制启动命令', { type: ButtonType.Normal }).borderRadius(6).height(34).fontSize(13)
              .backgroundColor($r('app.color.track')).fontColor($r('app.color.ink')).enabled(!this.busy)
              .onClick(() => { this.copyCommand(false); })
            Button('复制停止命令', { type: ButtonType.Normal }).borderRadius(6).height(34).fontSize(13)
              .backgroundColor($r('app.color.track')).fontColor($r('app.color.ink')).enabled(!this.busy)
              .onClick(() => { this.copyCommand(true); })
          }
          if (this.confirm) {
            Text('忘记连接不会结束后台进程，请先执行停止命令。再次连接需要新的启动命令。')
              .fontSize(13).lineHeight(21).fontColor($r('app.color.secondary'))
          }
          Button(this.confirm ? '确认忘记连接' : '忘记连接', { type: ButtonType.Normal }).height(30).fontSize(13)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.critical')).enabled(!this.busy).padding(0)
            .onClick(() => { if (this.confirm) this.forget(); else this.confirm = true; })
        }
      }
    }.width('100%').constraintSize({ maxWidth: 520 }).padding(22).alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.surface')).border({ width: 1, color: $r('app.color.line'), radius: 11 })
    .shadow({ radius: 6, offsetY: 2, color: $r('app.color.shadow') })
  }

  @Builder
  desktop() {
    Column({ space: 16 }) {
      Row({ space: 9 }) {
        this.icon($r('app.media.ic_grid'), 18)
        Text('桌面组件').fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium).fontSize(15)
      }.width('100%')
      Divider().color($r('app.color.line'))
      Text('全局悬浮窗').fontSize(14).fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
      Text('拖动标题栏移动窗口，折叠后只保留剩余额度。').fontSize(13).lineHeight(20)
        .fontColor($r('app.color.secondary')).margin({ top: -9 })
      Button('打开悬浮窗', { type: ButtonType.Normal }).height(32).borderRadius(6).fontSize(13)
        .backgroundColor($r('app.color.wash')).fontColor($r('app.color.accent')).onClick(() => { this.openFloat(); })
      Divider().color($r('app.color.line'))
      Text('桌面卡片').fontSize(14).fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
      Text('在系统卡片管理中添加「余量」。卡片随系统调度更新，也可点击刷新。').fontSize(13).lineHeight(20)
        .fontColor($r('app.color.secondary')).margin({ top: -9 })
    }.width('100%').padding(18).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.surface'))
    .border({ width: 1, color: $r('app.color.line'), radius: 10 })
    .shadow({ radius: 7, offsetY: 2, color: $r('app.color.shadow') })
  }

  @Builder
  overview() {
    Column({ space: 16 }) {
      Row({ space: 8 }) {
        Image($r('app.media.mark')).width(23).height(23)
        Text('Codex').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Blank()
        Text(this.syncing ? '正在同步' : `${clock(this.reading.time)} 更新`).fontSize(13)
          .fontColor($r('app.color.secondary'))
      }.width('100%')
      Meters()
    }.width('100%')
  }

  build() {
    Row() {
      if (this.widthVp >= 730) {
        this.side()
        Divider().vertical(true).color($r('app.color.line'))
      }
      Column() {
        this.topBar()
        Divider().color($r('app.color.line'))
        Scroll() {
          Column({ space: 16 }) {
            if (this.note) {
              Text(this.note).fontSize(13).fontColor($r('app.color.secondary'))
            }
            if (this.reading.status === 'loading') {
              Text('正在连接 Codex…').fontSize(14).fontColor($r('app.color.secondary'))
            } else if (this.settings || this.reading.status !== 'ok') {
              this.connection()
            } else if (this.widthVp >= 920) {
              Row({ space: 22 }) {
                Column() { this.overview() }.layoutWeight(1)
                Column() { this.desktop() }.width(272)
              }.width('100%').alignItems(VerticalAlign.Top)
            } else {
              this.overview()
              this.desktop()
            }
          }.width('100%').constraintSize({ maxWidth: 1024 }).padding(this.widthVp >= 600 ? 26 : 14)
        }.align(Alignment.Top).width('100%').layoutWeight(1)
      }.layoutWeight(1).height('100%')
    }.width('100%').height('100%').backgroundColor($r('app.color.start_window_background'))
    .onAreaChange((_old: Area, area: Area) => { this.widthVp = Number(area.width); })
  }
}
