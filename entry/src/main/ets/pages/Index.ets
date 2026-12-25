import { common, Want } from '@kit.AbilityKit';
import { Monitor } from '../model/Monitor';
import { clock, Reading } from '../model/Quota';
import { Meters, ToolButton } from './Meters';

@Entry
@Component
struct Index {
  @StorageProp('reading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  @State code: string = '';
  @State note: string = '';
  @State saving: boolean = false;
  @State editPairing: boolean = false;

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  onPageShow(): void { Monitor.show(this.host()); }
  onPageHide(): void { Monitor.hide(); }

  private async openFloat(): Promise<void> {
    this.note = '';
    try {
      const want: Want = { bundleName: this.host().abilityInfo.bundleName, abilityName: 'FloatAbility' };
      await this.host().startAbility(want);
    } catch {
      this.note = '无法打开悬浮窗，请检查系统多窗支持';
    }
  }

  private async pair(key: string): Promise<void> {
    if (this.saving || this.syncing) return;
    this.saving = true;
    this.note = '';
    try {
      await Monitor.setKey(this.host(), key);
      this.code = '';
      this.editPairing = false;
    } catch {
      this.note = '配对失败，请核对本机配对码';
    } finally {
      this.saving = false;
    }
  }

  @Builder
  connection() {
    Column({ space: 12 }) {
      Row() {
        Text('本机连接').fontWeight(FontWeight.Bold).fontSize(16).fontColor($r('app.color.ink'))
        Blank()
        if (this.reading.status !== 'pair') {
          Button('断开').height(32).fontSize(13).fontColor($r('app.color.secondary')).backgroundColor(Color.Transparent)
            .enabled(!this.syncing && !this.saving).onClick(() => { this.pair(''); })
        }
      }.width('100%')
      if (this.reading.status !== 'ok' || this.editPairing) {
        Text('在工程目录的终端中运行下方命令。使用与 BitFun 相同的账号登录，保持服务运行。')
          .fontColor($r('app.color.secondary')).fontSize(14).lineHeight(22)
        Text('codex login\nnode bridge/quota.mjs').fontFamily('monospace').fontSize(14).lineHeight(22)
          .copyOption(CopyOptions.LocalDevice).width('100%').padding(12)
          .fontColor($r('app.color.ink')).backgroundColor($r('app.color.start_window_background')).borderRadius(12)
        Text('输入终端显示的配对码。服务重启后需重新配对。').fontSize(13).fontColor($r('app.color.secondary'))
        Row({ space: 10 }) {
          TextInput({ text: this.code, placeholder: '16 位本机配对码' }).type(InputType.Password)
            .maxLength(16).layoutWeight(1).height(42).fontSize(14).fontColor($r('app.color.ink'))
            .backgroundColor($r('app.color.start_window_background')).onChange((s: string) => {
              this.code = s.trim().toLowerCase();
            })
          Button('连接').height(42).fontSize(14).fontColor($r('app.color.reverse')).backgroundColor($r('app.color.ink'))
            .enabled(!this.syncing && !this.saving && this.code.length === 16).onClick(() => { this.pair(this.code); })
        }.width('100%')
      } else {
        Row() {
          Text('Codex CLI · 每分钟同步').fontColor($r('app.color.secondary')).fontSize(14).layoutWeight(1)
          Button('重新配对').height(34).fontSize(13).backgroundColor($r('app.color.wash'))
            .fontColor($r('app.color.accent')).onClick(() => { this.editPairing = true; })
        }.width('100%')
      }
    }.alignItems(HorizontalAlign.Start).padding(22).width('100%').backgroundColor($r('app.color.surface')).borderRadius(24)
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Row({ space: 10 }) {
          Image($r('app.media.mark')).width(35).height(35)
          Text('余量').fontWeight(FontWeight.Bold).fontSize(25).fontColor($r('app.color.ink'))
          Blank()
          Button({ type: ButtonType.Capsule }) {
            Row({ space: 7 }) {
              Image($r('app.media.ic_pop')).width(16).height(16).fillColor($r('app.color.reverse'))
              Text('打开悬浮窗').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.reverse'))
            }
          }.height(40).padding({ left: 16, right: 16 }).backgroundColor($r('app.color.ink'))
          .onClick(() => { this.openFloat(); })
        }.width('100%').margin({ bottom: 6 })
        if (this.note) {
          Text(this.note).fontSize(14).fontColor($r('app.color.critical'))
        }
        Column({ space: 18 }) {
          Row({ space: 6 }) {
            Text('Codex').fontWeight(FontWeight.Bold).fontSize(20).fontColor($r('app.color.ink'))
            Text('剩余额度').fontSize(13).fontColor($r('app.color.secondary'))
            Blank()
            if (this.reading.time > 0) {
              Text(this.syncing ? '正在同步' : `${clock(this.reading.time)} 更新`).fontSize(12).fontColor($r('app.color.secondary'))
            }
            ToolButton({ hint: '刷新额度', inactive: this.syncing, action: () => { Monitor.refresh(this.host()); } })
          }.width('100%')
          Meters()
        }.padding(22).width('100%').backgroundColor($r('app.color.surface')).borderRadius(24)
        this.connection()
        Text('桌面卡片  ·  在系统卡片管理中选择「余量」添加到桌面。卡片按系统调度更新，也可点击刷新。')
          .fontSize(13).lineHeight(21).fontColor($r('app.color.secondary')).width('100%').padding({ left: 8, right: 8 })
      }.width('100%').constraintSize({ maxWidth: 540 }).padding({ top: 32, bottom: 32, left: 20, right: 20 })
    }.width('100%').height('100%').backgroundColor($r('app.color.start_window_background'))
  }
}
