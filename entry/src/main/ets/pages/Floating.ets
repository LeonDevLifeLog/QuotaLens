import { common, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { resizePanel } from '../entryability/FloatAbility';
import { Monitor } from '../model/Monitor';
import { clock, left, message, percent, periodName, Reading } from '../model/Quota';
import { Meters, ToolButton } from './Meters';
import { MountainScene } from './MountainScene';

@Entry
@Component
struct Floating {
  @StorageProp('reading') @Watch('checkRefreshHint') reading: Reading = new Reading('loading');
  @StorageProp('syncing') @Watch('checkRefreshHint') syncing: boolean = false;
  @State hoverHint: string = '';
  @State focusHint: string = '';
  @StorageProp('pinned') pinned: boolean = false;
  @StorageProp('sizeError') sizeError: boolean = false;
  @StorageProp('refreshSeconds') refreshSeconds: number = 60;
  @State mainFocused: boolean = false;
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
    this.clearHints();
    clearInterval(this.tick);
    Monitor.hide();
  }

  private clearHints(): void {
    this.hoverHint = '';
    this.focusHint = '';
  }

  private hintAvailable(value: string): boolean {
    if (value === '刷新额度') return !this.syncing && (!this.compact || this.manualEmpty());
    if (value === '展开') return this.compact;
    if (value === '折叠') return !this.compact;
    return value === '关闭悬浮窗';
  }

  private checkRefreshHint(): void {
    if (!this.hintAvailable('刷新额度')) {
      this.setHoverHint('刷新额度', false);
      this.setFocusHint('刷新额度', false);
    }
  }

  private setHoverHint(value: string, active: boolean): void {
    if (active && this.hintAvailable(value)) this.hoverHint = value;
    else if (this.hoverHint === value) this.hoverHint = '';
  }

  private setFocusHint(value: string, active: boolean): void {
    if (active && this.hintAvailable(value)) this.focusHint = value;
    else if (this.focusHint === value) this.focusHint = '';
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
      this.clearHints();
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
      this.notice = '';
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
      if (this.remaining(0) < 0) {
        Span('待更新')
      } else {
        Span(`${this.remaining(0)}`).fontColor(this.valueColor(this.remaining(0))).fontWeight(600)
        Span('%').fontColor(this.valueColor(this.remaining(0))).fontWeight(FontWeight.Normal)
      }
      Span(` · ${periodName(this.reading.periods[1], 1)} `)
      if (this.remaining(1) < 0) {
        Span('待更新')
      } else {
        Span(`${this.remaining(1)}`).fontColor(this.valueColor(this.remaining(1))).fontWeight(600)
        Span('%').fontColor(this.valueColor(this.remaining(1))).fontWeight(FontWeight.Normal)
      }
    }.fontWeight(FontWeight.Medium).fontColor($r('app.color.skyInk'))
    .maxLines(1).minFontSize(10).maxFontSize(13).width('100%').lineHeight(20)
    .textOverflow({ overflow: TextOverflow.Ellipsis }).accessibilityText(this.summary())
  }

  @Builder
  header() {
    Row({ space: 4 }) {
      Row({ space: 7 }) {
        Image($r('app.media.mark')).width(20).height(20).draggable(false)
        Column({ space: 1 }) {
          if (this.compact && !this.notice && this.reading.periods.length === 2) {
            this.dualSummary()
          } else {
            Text(this.compact ? this.summary() : this.notice || $r('app.string.app_name')).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.skyInk')).maxLines(1).minFontSize(10).maxFontSize(this.compact ? 13 : 15)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').lineHeight(20)
          }
          if (this.hoverHint || this.focusHint) {
            Text(this.hoverHint || this.focusHint).fontSize(11).fontColor($r('app.color.skySoft'))
              .width('100%').lineHeight(15).maxLines(1).accessibilityLevel('no')
          }
        }.layoutWeight(1).height(40).justifyContent(FlexAlign.Center)
      }.layoutWeight(1).height(40).onTouch((e: TouchEvent) => {
        if (e.type === TouchType.Down) {
          this.movePanel();
        }
      })
      if (!this.compact || this.manualEmpty()) {
        ToolButton({ hint: '刷新额度', inactive: this.syncing,
          onHintHover: (value: string, active: boolean) => { this.setHoverHint(value, active); },
          onHintFocus: (value: string, active: boolean) => { this.setFocusHint(value, active); },
          action: () => { Monitor.refresh(this.host()); } })
      }
      if (!this.compact) {
        ToolButton({ glyph: $r('app.media.ic_collapse'), hint: '折叠',
          onHintHover: (value: string, active: boolean) => { this.setHoverHint(value, active); },
          onHintFocus: (value: string, active: boolean) => { this.setFocusHint(value, active); },
          action: () => { this.toggle(); } })
      } else {
        ToolButton({ glyph: $r('app.media.ic_expand'), hint: '展开',
          onHintHover: (value: string, active: boolean) => { this.setHoverHint(value, active); },
          onHintFocus: (value: string, active: boolean) => { this.setFocusHint(value, active); },
          action: () => { this.toggle(); } })
      }
      ToolButton({ glyph: $r('app.media.ic_close'), hint: '关闭悬浮窗',
        onHintHover: (value: string, active: boolean) => { this.setHoverHint(value, active); },
        onHintFocus: (value: string, active: boolean) => { this.setFocusHint(value, active); },
        action: () => { this.host().terminateSelf().catch(() => { this.notice = '无法关闭窗口'; }); } })
    }.width('100%').padding({ left: 17, right: 10 })
  }

  private updateLabel(): string {
    const time = this.reading.time;
    if (!time) return '尚未同步';
    const date = new Date(time);
    return `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()} ${clock(time)} 更新`;
  }

  private panelStatus(): string {
    const status = this.reading.status;
    const parts: string[] = [];
    if (this.syncing || status === 'loading') {
      parts.push('正在同步');
    } else if (status !== 'ok' && status !== 'manual') {
      parts.push(status === 'limited' ? '请求受限' : message(status));
    } else if (status === 'manual' || this.refreshSeconds === 0) {
      parts.push('手动刷新');
    }
    if (!this.pinned) parts.push('未置顶');
    if (this.sizeError) parts.push('尺寸受限');
    return parts.join(' · ');
  }

  @Builder
  footer() {
    Row({ space: 6 }) {
      Column({ space: 1 }) {
        Text(this.updateLabel()).fontColor($r('app.color.skyInk')).width('100%')
          .maxLines(1).minFontSize(10).maxFontSize(12).lineHeight(16)
        if (this.panelStatus()) {
          Text(this.panelStatus()).fontColor($r('app.color.skySoft')).width('100%')
            .maxLines(1).minFontSize(10).maxFontSize(11).lineHeight(15)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).accessibilityText(this.panelStatus())
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button($r('app.string.open_main_window'), { type: ButtonType.Normal })
        .width(96).height(36).padding(0).borderRadius(8).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.skyInk')).backgroundColor(Color.Transparent)
        .border({ width: 2, color: this.mainFocused ? $r('app.color.skyFill') : Color.Transparent })
        .hoverEffect(HoverEffect.Highlight).focusable(true)
        .accessibilityText($r('app.string.open_main_window')).accessibilityDescription($r('app.string.open_app_hint'))
        .onFocus(() => { this.mainFocused = true; }).onBlur(() => { this.mainFocused = false; })
        .onClick(() => { this.openMain(); })
    }.width('100%').height(38).padding({ left: 10, right: 3 }).borderRadius(10)
    .backgroundColor($r('app.color.skyGlass'))
  }

  build() {
    Stack() {
      if (!this.compact) {
        MountainScene({ wide: false }).width('100%').height('100%')
          .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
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
