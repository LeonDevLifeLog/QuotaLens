import { common, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { resizePanel } from '../entryability/FloatAbility';
import { Monitor } from '../model/Monitor';
import { clock, left, message, percent, periodName, Reading } from '../model/Quota';
import { Meters, ToolButton } from './Meters';

@Entry
@Component
struct Floating {
  @StorageProp('reading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  @StorageProp('pinned') pinned: boolean = false;
  @StorageProp('sizeError') sizeError: boolean = false;
  @State compact: boolean = false;
  @State notice: string = '';
  private resizing: boolean = false;

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private panel(): window.Window {
    try {
      return this.host().windowStage.getMainWindowSync();
    } catch {
      throw new Error('window unavailable');
    }
  }

  private async movePanel(): Promise<void> {
    try {
      await this.panel().startMoving();
      this.notice = '';
    } catch {
      this.notice = '无法移动窗口';
    }
  }

  onPageShow(): void { Monitor.show(this.host()); }
  onPageHide(): void { Monitor.hide(); }

  private summary(): string {
    if (this.reading.periods.length === 0) return message(this.reading.status);
    const parts: string[] = [];
    for (let i = 0; i < this.reading.periods.length; i++) {
      const p = this.reading.periods[i];
      parts.push(`${periodName(p, i)} ${percent(left(p, Date.now()))}`);
    }
    return `余 ${parts.join('  ·  ')}`;
  }

  private async toggle(): Promise<void> {
    if (this.resizing) return;
    this.resizing = true;
    try {
      await resizePanel(this.panel(), !this.compact);
      this.compact = !this.compact;
      this.notice = '';
    } catch {
      this.notice = '无法调整窗口大小';
    } finally {
      this.resizing = false;
    }
  }

  private async openMain(): Promise<void> {
    const want: Want = { bundleName: this.host().abilityInfo.bundleName, abilityName: 'EntryAbility' };
    try {
      await this.host().startAbility(want);
    } catch {
      this.notice = '无法打开主窗口';
    }
  }

  build() {
    Column() {
      Row() {
        Row({ space: 7 }) {
          Image($r('app.media.mark')).width(25).height(25)
          Text(this.compact ? this.summary() : 'Codex · 剩余').fontSize(this.compact ? 14 : 16)
            .fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).maxLines(1).minFontSize(11).layoutWeight(1)
        }.layoutWeight(1).height(38).onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            this.movePanel();
          }
        })
        if (!this.compact) {
          ToolButton({ hint: '刷新额度', inactive: this.syncing, action: () => { Monitor.refresh(this.host()); } })
          ToolButton({ glyph: $r('app.media.ic_collapse'), hint: '折叠', action: () => { this.toggle(); } })
        } else {
          ToolButton({ glyph: $r('app.media.ic_expand'), hint: '展开', action: () => { this.toggle(); } })
        }
        ToolButton({ glyph: $r('app.media.ic_close'), hint: '关闭悬浮窗', action: () => {
          this.host().terminateSelf().catch(() => { this.notice = '无法关闭窗口'; });
        } })
      }.width('100%')
      if (!this.compact) {
        Meters({ small: true })
        Row() {
          Text(this.notice || (!this.pinned ? '未置顶' : this.sizeError ? '系统限制窗口尺寸' :
            this.syncing ? '正在同步' : this.reading.time ? `${clock(this.reading.time)} 更新` : 'Codex CLI'))
            .fontSize(12).fontColor($r('app.color.secondary')).layoutWeight(1).maxLines(1)
          Button('打开余量').fontSize(13).fontColor($r('app.color.accent')).height(32)
            .backgroundColor($r('app.color.wash')).onClick(() => { this.openMain(); })
        }.width('100%')
      }
    }.width('100%').height('100%').padding({ left: 16, right: 12, top: 10, bottom: 12 })
    .justifyContent(this.compact ? FlexAlign.Center : FlexAlign.SpaceBetween).backgroundColor($r('app.color.surface'))
  }
}
