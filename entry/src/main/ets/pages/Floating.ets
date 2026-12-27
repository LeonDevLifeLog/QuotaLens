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
  @State now: number = Date.now();
  private tick: number = -1;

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

  onPageShow(): void {
    Monitor.show(this.host());
    this.updateClock();
  }

  private updateClock(): void {
    clearInterval(this.tick);
    if (this.compact) {
      this.now = Date.now();
      this.tick = setInterval(() => { this.now = Date.now(); }, 15000);
    }
  }

  onPageHide(): void {
    clearInterval(this.tick);
    Monitor.hide();
  }

  private manualEmpty(): boolean {
    return this.reading.status === 'manual' && this.reading.periods.length === 0;
  }

  private summary(): string {
    if (this.notice) return this.notice;
    if (this.manualEmpty() && !this.syncing) return '点右上刷新';
    if (this.reading.periods.length === 0) return this.syncing ? '正在同步' : message(this.reading.status);
    const parts: string[] = [];
    for (let i = 0; i < this.reading.periods.length; i++) {
      const p = this.reading.periods[i];
      parts.push(`${periodName(p, i)} ${percent(left(p, Math.max(this.now, this.reading.time)))}`);
    }
    return `余 ${parts.join('  ·  ')}`;
  }

  private async toggle(): Promise<void> {
    if (this.resizing) return;
    this.resizing = true;
    try {
      await resizePanel(this.panel(), !this.compact);
      this.compact = !this.compact;
      this.updateClock();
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

  private remaining(i: number): number {
    const p = this.reading.periods[i];
    return p ? left(p, Math.max(this.now, this.reading.time)) : -1;
  }

  private valueColor(n: number): Resource {
    if (n >= 0 && n <= 10) return $r('app.color.critical');
    if (n > 10 && n <= 25) return $r('app.color.low');
    return $r('app.color.skyInk');
  }

  @Builder
  dualSummary() {
    Text() {
      Span(`余 ${periodName(this.reading.periods[0], 0)} `)
      Span(percent(this.remaining(0))).fontColor(this.valueColor(this.remaining(0)))
        .fontWeight(this.remaining(0) < 0 ? FontWeight.Medium : 600)
      Span(` · ${periodName(this.reading.periods[1], 1)} `)
      Span(percent(this.remaining(1))).fontColor(this.valueColor(this.remaining(1)))
        .fontWeight(this.remaining(1) < 0 ? FontWeight.Medium : 600)
    }.fontWeight(FontWeight.Medium).fontColor($r('app.color.skyInk'))
    .maxLines(1).minFontSize(10).maxFontSize(13).layoutWeight(1)
    .textOverflow({ overflow: TextOverflow.Ellipsis }).accessibilityText(this.summary())
  }

  @Builder
  header() {
    Row({ space: 4 }) {
      Row({ space: 7 }) {
        Image($r('app.media.mark')).width(20).height(20).draggable(false)
        if (this.compact && !this.notice && this.reading.periods.length === 2) {
          this.dualSummary()
        } else {
          Text(this.compact ? this.summary() : 'Codex 额度').fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.skyInk')).maxLines(1).minFontSize(10).maxFontSize(this.compact ? 13 : 15)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }
      }.layoutWeight(1).height(40).onTouch((e: TouchEvent) => {
        if (e.type === TouchType.Down) {
          this.movePanel();
        }
      })
      if (!this.compact || this.manualEmpty()) {
        ToolButton({ scenic: true, hint: '刷新额度', inactive: this.syncing,
          action: () => { Monitor.refresh(this.host()); } })
      }
      if (!this.compact) {
        ToolButton({ scenic: true, glyph: $r('app.media.ic_collapse'), hint: '折叠', action: () => { this.toggle(); } })
      } else {
        ToolButton({ scenic: true, glyph: $r('app.media.ic_expand'), hint: '展开', action: () => { this.toggle(); } })
      }
      ToolButton({ scenic: true, glyph: $r('app.media.ic_close'), hint: '关闭悬浮窗', action: () => {
        this.host().terminateSelf().catch(() => { this.notice = '无法关闭窗口'; });
      } })
    }.width('100%').padding({ left: 17, right: 10 })
  }

  @Builder
  footer() {
    Row() {
      Text(this.notice || (!this.pinned ? '未置顶' : this.sizeError ? '系统限制窗口尺寸' :
        this.manualEmpty() ? '手动模式' : this.syncing ? '正在同步' :
          this.reading.time ? `${clock(this.reading.time)} 更新` : '尚未同步'))
        .fontSize(12).fontColor($r('app.color.skySoft')).layoutWeight(1).maxLines(1)
      Button('打开余量', { type: ButtonType.Capsule }).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.skyInk')).height(30).padding({ left: 13, right: 13 })
        .backgroundColor($r('app.color.skyGlass')).onClick(() => { this.openMain(); })
    }.width('100%').height(38).padding({ left: 12, right: 4 }).borderRadius(19)
    .backgroundColor($r('app.color.skyGlass'))
  }

  build() {
    Stack() {
      if (!this.compact) {
        Image($r('app.media.peak_tile')).width('100%').height('100%').objectFit(ImageFit.Fill).draggable(false)
      }
      Column() {
        this.header()
        if (!this.compact) {
          Row() {
            Meters({ small: true })
          }.width('58%').layoutWeight(1).margin({ left: 18 })
          Column() { this.footer() }.width('100%').padding({ left: 9, right: 9, top: 4 })
        }
      }.width('100%').height('100%').alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
      .padding({ top: this.compact ? 0 : 6, bottom: this.compact ? 0 : 8 })
    }.width('100%').height('100%').backgroundColor($r('app.color.surface'))
  }
}
